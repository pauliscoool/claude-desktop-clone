// Sets System.AppUserModel.ID on a .lnk so a pinned shortcut and the running window share one taskbar button.
// C# 5 syntax only (Windows PowerShell 5.1).
using System;
using System.Runtime.InteropServices;

public static class LnkId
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

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SHGetPropertyStoreFromParsingName(string path, IntPtr bc, int flags, ref Guid riid, out IPropertyStore ps);

    [DllImport("ole32.dll")]
    static extern int PropVariantClear(ref PropVariant pv);

    public static void Set(string lnk, string aumid)
    {
        Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
        IPropertyStore ps;
        int hr = SHGetPropertyStoreFromParsingName(lnk, IntPtr.Zero, 2, ref iid, out ps);   // 2 = GPS_READWRITE
        if (hr != 0) throw new COMException("Cannot open shortcut properties: " + lnk, hr);
        PropertyKey k = new PropertyKey();
        k.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
        k.pid = 5;
        PropVariant pv = new PropVariant();
        pv.vt = 31;
        pv.p = Marshal.StringToCoTaskMemUni(aumid);
        ps.SetValue(ref k, ref pv);
        PropVariantClear(ref pv);
        ps.Commit();
        Marshal.ReleaseComObject(ps);
    }
}
