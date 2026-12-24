using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public static class OsVersionGate
{
    private static readonly Lazy<Version> RealVersion = new(QueryRealVersion);

    public static Version Current => RealVersion.Value;

    public static bool CanExcludeFromCapture(Version version) =>
        CompareNormalized(version, new Version(10, 0, 19041, 0)) >= 0;

    public static bool CanSetWgcCursorProperty(Version version) =>
        CompareNormalized(version, new Version(10, 0, 19041, 0)) >= 0;

    public static bool SupportsWgcCapture(Version version) =>
        CompareNormalized(version, new Version(10, 0, 17763, 0)) >= 0;

    public static bool SupportsClientWebSocket(Version version) =>
        CompareNormalized(version, new Version(6, 2, 0, 0)) >= 0;

    public static string FriendlyName(Version version)
    {
        var name = (version.Major, version.Minor) switch
        {
            (6, 1) => "Windows 7",
            (6, 2) => "Windows 8 / Server 2012",
            (6, 3) => "Windows 8.1",
            (10, 0) when Math.Max(0, version.Build) >= 22000 => "Windows 11",
            (10, 0) => "Windows 10",
            _ => "Windows NT"
        };
        return $"{name} ({version.Major}.{version.Minor}.{Math.Max(0, version.Build)})";
    }

    public static bool SupportsExcludeFromCapture => CanExcludeFromCapture(Current);
    public static bool SupportsWgcCursorProperty => CanSetWgcCursorProperty(Current);
    public static bool SupportsWgc => SupportsWgcCapture(Current);
    public static bool SupportsWebSocket => SupportsClientWebSocket(Current);

    public static bool UseGdiCaptureSource =>
#if NETFRAMEWORK
        true;
#else
        string.Equals(Environment.GetEnvironmentVariable("SNAPFLOW_FORCE_GDI_CAPTURE"), "1", StringComparison.Ordinal) || !SupportsWgc;
#endif

    private static int CompareNormalized(Version a, Version b)
    {
        var na = new Version(a.Major, a.Minor, Math.Max(0, a.Build), Math.Max(0, a.Revision));
        var nb = new Version(b.Major, b.Minor, Math.Max(0, b.Build), Math.Max(0, b.Revision));
        return na.CompareTo(nb);
    }

    private static Version QueryRealVersion()
    {
        try
        {
            var info = new RtlOsVersionInfo();
            info.Size = (uint)Marshal.SizeOf(typeof(RtlOsVersionInfo));
            if (RtlGetVersion(ref info) == 0)
                return new Version((int)info.Major, (int)info.Minor, (int)info.Build, 0);
        }
        catch
        {
        }
        return Environment.OSVersion.Version;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct RtlOsVersionInfo
    {
        public uint Size;
        public uint Major;
        public uint Minor;
        public uint Build;
        public uint PlatformId;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string CSDVersion;
    }

    [DllImport("ntdll.dll", CharSet = CharSet.Unicode)]
    private static extern int RtlGetVersion(ref RtlOsVersionInfo versionInfo);
}
