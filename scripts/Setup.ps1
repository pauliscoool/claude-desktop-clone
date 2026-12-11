<#
.SYNOPSIS
    Installs the "Claude (Account 2)" launcher: blue icon, Desktop shortcut, Start menu entry.

.DESCRIPTION
    Safe to re-run. Needs no admin rights. The shortcuts point at the scripts in this folder,
    so keep the folder where it is after installing.

.PARAMETER Hue
    Icon colour in degrees (0-360). 214 = blue (default), 140 = green, 280 = purple.
#>
param([double]$Hue = 214)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$ico = Join-Path $here 'claude-blue.ico'
$name = 'Claude (Account 2)'

if (-not (Get-AppxPackage -Name Claude)) { throw 'Claude Desktop is not installed. Get it from claude.ai/download first.' }

& (Join-Path $here 'New-BlueIcon.ps1') -Out $ico -Hue $Hue

# Shortcuts carry the same AppUserModelID that Launch-Claude.ps1 stamps on the window (Claude.Account2),
# so a pinned shortcut and the running window share one taskbar button. Keep the two strings in sync.
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class LnkId {
  [StructLayout(LayoutKind.Sequential, Pack=4)] struct PropertyKey { public Guid fmtid; public uint pid; }
  [StructLayout(LayoutKind.Explicit, Size=24)] struct PropVariant { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }
  [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IPropertyStore { void GetCount(out uint c); void GetAt(uint i, out PropertyKey k); void GetValue(ref PropertyKey k, out PropVariant v); void SetValue(ref PropertyKey k, ref PropVariant v); void Commit(); }
  [DllImport("shell32.dll", CharSet=CharSet.Unicode)] static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr bc, int flags, ref Guid riid, out IPropertyStore ps);
  [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant pv);
  public static void Set(string lnk, string aumid) {
    Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"); IPropertyStore ps;
    int hr = SHGetPropertyStoreFromParsingName(lnk, IntPtr.Zero, 2, ref iid, out ps);
    if (hr != 0) throw new COMException("Cannot open shortcut properties: " + lnk, hr);
    var k = new PropertyKey { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 };
    var pv = new PropVariant { vt = 31, p = Marshal.StringToCoTaskMemUni(aumid) };
    ps.SetValue(ref k, ref pv); PropVariantClear(ref pv); ps.Commit(); Marshal.ReleaseComObject(ps);
  }
}
'@

$desktop = Join-Path ([Environment]::GetFolderPath('Desktop')) "$name.lnk"
$startMenu = Join-Path ([Environment]::GetFolderPath('Programs')) "$name.lnk"
foreach ($lnkPath in $desktop, $startMenu) {
    $sc = (New-Object -ComObject WScript.Shell).CreateShortcut($lnkPath)
    $sc.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$here\Launch-Claude.ps1`""
    $sc.WindowStyle = 7
    $sc.IconLocation = "$ico,0"
    $sc.Description = 'Claude Desktop - second account (isolated profile)'
    $sc.Save()
    [LnkId]::Set($lnkPath, 'Claude.Account2')
    "Created: $lnkPath"
}
"Done. Open '$name' from the Desktop or Start menu and sign in with email + code."
