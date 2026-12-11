// Gives a profile's Claude windows their own taskbar identity (AppUserModelID), title and icon, from outside the app.
// The Store package gives every window the same ID, so Windows groups them under one taskbar button.
// C# 5 syntax only (Windows PowerShell 5.1).
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class WinStamp
{
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct PropertyKey { public Guid fmtid; public uint pid; }

    [StructLayout(LayoutKind.Explicit, Size = 24)]
    struct PropVariant { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore
    {
        void GetCount(out uint c);
        void GetAt(uint i, out PropertyKey k);
        void GetValue(ref PropertyKey k, out PropVariant v);
        void SetValue(ref PropertyKey k, ref PropVariant v);
        void Commit();
    }

    delegate bool EnumProc(IntPtr h, IntPtr l);

    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool SetWindowText(IntPtr h, string s);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadImage(IntPtr hi, string name, uint type, int cx, int cy, uint flags);
    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr h);
    [DllImport("shell32.dll")] static extern int SHGetPropertyStoreForWindow(IntPtr h, ref Guid riid, out IPropertyStore ps);
    [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant pv);

    static readonly HashSet<IntPtr> done = new HashSet<IntPtr>();
    static IntPtr big = IntPtr.Zero, small = IntPtr.Zero;
    static string loadedIcon = null;

    static void Set(IPropertyStore ps, uint pid, string v)
    {
        PropertyKey k = new PropertyKey();
        k.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
        k.pid = pid;
        PropVariant pv = new PropVariant();
        pv.vt = 31;   // VT_LPWSTR
        pv.p = Marshal.StringToCoTaskMemUni(v);
        ps.SetValue(ref k, ref pv);
        PropVariantClear(ref pv);
    }

    // Forget which windows were stamped, so the next Apply re-stamps all of them (used after the icon colour changes).
    public static void Reset()
    {
        done.Clear();
    }

    static void LoadIcons(string icon)
    {
        if (icon == loadedIcon) return;
        if (big != IntPtr.Zero) DestroyIcon(big);
        if (small != IntPtr.Zero) DestroyIcon(small);
        big = IntPtr.Zero;
        small = IntPtr.Zero;
        if (icon != null && System.IO.File.Exists(icon))
        {
            big = LoadImage(IntPtr.Zero, icon, 1, 64, 64, 0x10);     // IMAGE_ICON, LR_LOADFROMFILE
            small = LoadImage(IntPtr.Zero, icon, 1, 32, 32, 0x10);
        }
        loadedIcon = icon;
    }

    // pids: processes of this profile. Returns how many windows were newly stamped.
    public static int Apply(uint[] pids, string aumid, string relaunchCmd, string name, string icon)
    {
        HashSet<uint> mine = new HashSet<uint>(pids);
        int n = 0;
        LoadIcons(icon);
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            uint p;
            GetWindowThreadProcessId(h, out p);
            if (!mine.Contains(p) || !IsWindowVisible(h)) return true;
            StringBuilder cls = new StringBuilder(64);
            GetClassName(h, cls, 64);
            if (cls.ToString() != "Chrome_WidgetWin_1") return true;
            // Re-checked every pass because the app can reset its title back to "Claude".
            StringBuilder title = new StringBuilder(256);
            GetWindowText(h, title, 256);
            if (title.ToString() == "Claude") SetWindowText(h, name);
            if (done.Contains(h)) return true;
            Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            IPropertyStore ps;
            if (SHGetPropertyStoreForWindow(h, ref iid, out ps) != 0) return true;
            Set(ps, 5, aumid);
            Set(ps, 2, relaunchCmd);
            Set(ps, 4, name);
            if (icon != null) Set(ps, 3, icon + ",0");
            ps.Commit();
            Marshal.ReleaseComObject(ps);
            if (big != IntPtr.Zero) SendMessage(h, 0x80, (IntPtr)1, big);     // WM_SETICON, ICON_BIG
            if (small != IntPtr.Zero) SendMessage(h, 0x80, (IntPtr)0, small); // ICON_SMALL
            done.Add(h);
            n++;
            return true;
        }, IntPtr.Zero);
        return n;
    }
}
