# Launches Claude Desktop (Store/MSIX) with its own profile so a second account runs side by side,
# then stamps its windows with their own taskbar identity (separate button, blue icon, pinnable).
# Electron keys its single-instance lock on --user-data-dir: a different dir means a separate window and login.
param([string]$ProfileDir = "$env:APPDATA\Claude-Account2")

# Resolved on every launch because the WindowsApps path changes with each app update.
$pkg = Get-AppxPackage -Name Claude | Sort-Object Version -Descending | Select-Object -First 1
$exe = if ($pkg) { Join-Path $pkg.InstallLocation 'app\Claude.exe' }
if (-not $exe -or -not (Test-Path $exe)) {
    Add-Type -AssemblyName PresentationFramework
    [System.Windows.MessageBox]::Show("Claude Desktop not found. Install it from claude.ai/download.", 'Claude launcher') | Out-Null
    exit 1
}

# Must stay under %APPDATA%: Cowork's VM service looks for its image there, ignoring --user-data-dir.
New-Item -ItemType Directory -Force $ProfileDir | Out-Null
Start-Process $exe "--user-data-dir=`"$ProfileDir`""

# The Store package gives every window the same AppUserModelID, so Windows groups them under one taskbar button.
# SHGetPropertyStoreForWindow lets us set a different ID on this profile's windows from outside the app.
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Text;
public static class WinStamp {
  [StructLayout(LayoutKind.Sequential, Pack=4)] struct PropertyKey { public Guid fmtid; public uint pid; }
  [StructLayout(LayoutKind.Explicit, Size=24)] struct PropVariant { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }
  [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPropertyStore { void GetCount(out uint c); void GetAt(uint i, out PropertyKey k); void GetValue(ref PropertyKey k, out PropVariant v); void SetValue(ref PropertyKey k, ref PropVariant v); void Commit(); }
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern bool SetWindowText(IntPtr h, string s);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr LoadImage(IntPtr hi, string name, uint type, int cx, int cy, uint flags);
  [DllImport("shell32.dll")] static extern int SHGetPropertyStoreForWindow(IntPtr h, ref Guid riid, out IPropertyStore ps);
  [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant pv);
  static readonly HashSet<IntPtr> done = new HashSet<IntPtr>();
  static void Set(IPropertyStore ps, uint pid, string v) {
    var k = new PropertyKey { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = pid };
    var pv = new PropVariant { vt = 31, p = Marshal.StringToCoTaskMemUni(v) };
    ps.SetValue(ref k, ref pv); PropVariantClear(ref pv);
  }
  public static int Apply(uint[] pids, string aumid, string cmd, string name, string icon) {
    var mine = new HashSet<uint>(pids); int n = 0;
    IntPtr big = LoadImage(IntPtr.Zero, icon, 1, 64, 64, 0x10), small = LoadImage(IntPtr.Zero, icon, 1, 32, 32, 0x10);
    EnumWindows((h, l) => {
      uint p; GetWindowThreadProcessId(h, out p);
      if (!mine.Contains(p) || !IsWindowVisible(h)) return true;
      var sb = new StringBuilder(64); GetClassName(h, sb, 64);
      if (sb.ToString() != "Chrome_WidgetWin_1") return true;
      // Re-checked every pass because the app can reset its title back to "Claude".
      var t = new StringBuilder(256); GetWindowText(h, t, 256);
      if (t.ToString() == "Claude") SetWindowText(h, name);
      if (done.Contains(h)) return true;
      Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"); IPropertyStore ps;
      if (SHGetPropertyStoreForWindow(h, ref iid, out ps) != 0) return true;
      Set(ps, 5, aumid); Set(ps, 2, cmd); Set(ps, 4, name); Set(ps, 3, icon + ",0"); ps.Commit();
      Marshal.ReleaseComObject(ps);
      SendMessage(h, 0x80, (IntPtr)1, big); SendMessage(h, 0x80, (IntPtr)0, small);
      done.Add(h); n++; return true;
    }, IntPtr.Zero);
    return n;
  }
}
'@

$ico = Join-Path $PSScriptRoot 'claude-blue.ico'
$relaunch = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $PSCommandPath
$deadline = (Get-Date).AddSeconds(60)
$seen = $false
# Stays alive while this profile runs, to stamp any window Electron opens later; exits when the profile closes.
while ($true) {
    $pids = @(Get-CimInstance Win32_Process -Filter "Name='Claude.exe'" |
        Where-Object { $_.CommandLine -like "*$ProfileDir*" } | ForEach-Object { [uint32]$_.ProcessId })
    if ($pids.Count) {
        $seen = $true
        [void][WinStamp]::Apply($pids, 'Claude.Account2', $relaunch, 'Claude (Account 2)', $ico)
    } elseif ($seen -or (Get-Date) -gt $deadline) { break }
    Start-Sleep -Milliseconds 1500
}
