using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace SnapFlow.Windows;

public static class FeedbackInfoBuilder
{
    public static string Build(
        string appVersionText,
        string windowsText,
        string memoryText,
        string screenText,
        string ffmpegStatus,
        string lastError,
        string userNote)
    {
        var sb = new System.Text.StringBuilder();
        sb.AppendLine("【SnapFlow 试用反馈】");
        sb.AppendLine("时间：" + DateTime.Now.ToString("yyyy-MM-dd HH:mm"));
        sb.AppendLine("软件版本：" + Sanitize(appVersionText));
        sb.AppendLine("系统：" + Sanitize(windowsText));
        sb.AppendLine("内存：" + Sanitize(memoryText));
        sb.AppendLine("屏幕分辨率：" + Sanitize(screenText));
        sb.AppendLine("内置音频组件(ffmpeg)：" + Sanitize(ffmpegStatus));
        sb.AppendLine("最近一次程序报错：" + (string.IsNullOrWhiteSpace(lastError) ? "（无）" : Sanitize(lastError)));
        sb.AppendLine("用户补充描述：" + (string.IsNullOrWhiteSpace(userNote) ? "（未填）" : Sanitize(userNote)));
        return sb.ToString();
    }

    public static string Sanitize(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return "";
        var s = text!.Trim();
        s = Regex.Replace(s, @"sk-[A-Za-z0-9_\-]{6,}", "sk-***");
        s = Regex.Replace(s, @"(?i)(api[_ -]?key|token|password|authorization)\s*[:=]\s*[^\s,;，。]{4,}", "$1=***");
        if (s.Length > 600) s = s.Substring(0, 600) + "…";
        return s;
    }

    public static string ReadMemorySummary()
    {
        try
        {
            var m = new MemoryStatusEx();
            if (GlobalMemoryStatusEx(m))
            {
                var totalGb = m.ullTotalPhys / 1073741824.0;
                var availGb = m.ullAvailPhys / 1073741824.0;
                return $"总物理内存约 {totalGb:F1} GB，当前可用约 {availGb:F1} GB";
            }
        }
        catch { }
        return $"GC 可用内存信息（工作集 {Environment.WorkingSet / 1048576} MB）";
    }

    public static string ReadWindowsFriendlyText()
    {
        try
        {
            var name = Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion", "ProductName", "") as string;
            var build = Registry.GetValue(@"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion", "CurrentBuild", "") as string;
            if (!string.IsNullOrWhiteSpace(name))
                return $"{name} ({Environment.OSVersion.Version})" + (!string.IsNullOrWhiteSpace(build) ? $" Build {build}" : "") + (Environment.Is64BitOperatingSystem ? " 64位" : " 32位");
        }
        catch { }
        return $"{Environment.OSVersion.VersionString} ({(Environment.Is64BitOperatingSystem ? "64位" : "32位")})";
    }

    public static string ReadFfmpegStatus()
    {
        try
        {
            var tools = new FfmpegMediaService().Discover();
            return File.Exists(tools.Ffmpeg) && File.Exists(tools.Ffprobe) ? "可用（ffmpeg 与 ffprobe 均已找到）" : "异常：路径存在但文件缺失";
        }
        catch (Exception ex)
        {
            return "未找到（" + Sanitize(ex.Message) + "）";
        }
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    private sealed class MemoryStatusEx
    {
        public uint dwLength = (uint)Marshal.SizeOf(typeof(MemoryStatusEx));
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern bool GlobalMemoryStatusEx(MemoryStatusEx lpBuffer);
}
