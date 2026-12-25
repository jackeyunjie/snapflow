namespace SnapFlow.Windows;

public static class BuildInfo
{
#if NETFRAMEWORK
    public const string Version = "0.3.2-legacy.1";
    public const string Distribution = "windows-legacy-net48";
#else
    public const string Version = "0.3.2-preview.3";
    public const string Distribution = "windows-net8-main";
#endif
}
