#if NETFRAMEWORK
using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

internal static class LegacyStartup
{
    public static void InitializeForNetFramework()
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        InitializeDpiAwareness();
    }

    private static void InitializeDpiAwareness()
    {
        try
        {
            if (OsVersionGate.CanExcludeFromCapture(OsVersionGate.Current) || (OsVersionGate.Current.Major == 10 && OsVersionGate.Current.Build >= 15063))
            {
                var user32 = GetModuleHandle("user32.dll");
                var proc = user32 != IntPtr.Zero ? GetProcAddress(user32, "SetProcessDpiAwarenessContext") : IntPtr.Zero;
                if (proc != IntPtr.Zero)
                {
                    var setContext = (SetDpiContextDelegate)Marshal.GetDelegateForFunctionPointer(proc, typeof(SetDpiContextDelegate));
                    setContext(new IntPtr(-4));
                    return;
                }
            }
            if (OsVersionGate.Current >= new Version(6, 3))
            {
                var shcore = LoadLibrary("shcore.dll");
                var proc = shcore != IntPtr.Zero ? GetProcAddress(shcore, "SetProcessDpiAwareness") : IntPtr.Zero;
                if (proc != IntPtr.Zero)
                {
                    var setAwareness = (SetDpiAwarenessDelegate)Marshal.GetDelegateForFunctionPointer(proc, typeof(SetDpiAwarenessDelegate));
                    setAwareness(2);
                    return;
                }
            }
            SetProcessDPIAware();
        }
        catch
        {
        }
    }

    private delegate bool SetDpiContextDelegate(IntPtr value);
    private delegate int SetDpiAwarenessDelegate(int value);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr GetModuleHandle(string lpModuleName);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr LoadLibrary(string lpFileName);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetProcAddress(IntPtr hModule, string lpProcName);

    [DllImport("user32.dll")]
    private static extern bool SetProcessDPIAware();
}
#endif
