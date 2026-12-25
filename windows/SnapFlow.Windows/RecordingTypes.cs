namespace SnapFlow.Windows;

public enum RecordingFormat
{
    Mp4,
    Gif
}

public enum RecordingAudioMode
{
    None,
    System,
    Microphone,
    Mix
}

public sealed record RecordingOptions(
    RecordingFormat Format,
    Rectangle? Region,
    int DisplayIndex,
    int Fps,
    int MaxWidth,
    bool ShowCursor,
    int DurationSeconds,
    RecordingAudioMode AudioMode,
    long WindowId = 0,
    int OutputWidth = 0,
    int OutputHeight = 0);

public sealed record RecordingDescriptor(
    string Path,
    string Format,
    long Bytes,
    int PixelWidth,
    int PixelHeight,
    double Duration,
    int FrameCount,
    int DroppedFrames,
    string Sha256,
    string AudioMode,
    bool HasAudio,
    int AudioFrameCount,
    int DroppedAudioFrames);

public sealed class RecordingException : Exception
{
    public string Code { get; }
    public int ExitCode { get; }
    public RecordingException(string code, string message, int exitCode = 5) : base(message) { Code = code; ExitCode = exitCode; }
}

public sealed class CapturedFrame : IDisposable
{
    public Bitmap Image { get; }
    public TimeSpan Timestamp { get; set; }
    public CapturedFrame(Bitmap image, TimeSpan timestamp) { Image = image; Timestamp = timestamp; }
    public void Dispose() => Image.Dispose();
}

public static class RecordingOptionsValidator
{
    public static void Validate(RecordingOptions options)
    {
        if (options.Region is null && (options.DisplayIndex < 0 || options.DisplayIndex >= Screen.AllScreens.Length))
            throw new RecordingException("INVALID_INPUT", "显示器序号不存在。", 2);
        if (options.Fps is < 1 or > 30) throw new RecordingException("INVALID_INPUT", "录制帧率必须为 1–30 fps。", 2);
        if (options.MaxWidth is < 160 or > 1920) throw new RecordingException("INVALID_INPUT", "GIF 宽度必须为 160–1920 像素。", 2);
        if (options.DurationSeconds is < 1 or > 86400) throw new RecordingException("INVALID_INPUT", "录制时长必须在 1 秒至 24 小时内。", 2);
        if (!Enum.IsDefined(typeof(RecordingAudioMode), options.AudioMode) || options.Format == RecordingFormat.Gif && options.AudioMode != RecordingAudioMode.None)
            throw new RecordingException("INVALID_INPUT", "GIF 只支持静音录制。", 2);
        var autoSize = options.OutputWidth == 0 && options.OutputHeight == 0;
        var presetSize = options.OutputWidth >= 160 && options.OutputWidth <= 3840 && options.OutputHeight >= 160 && options.OutputHeight <= 3840;
        if (!autoSize && !presetSize)
            throw new RecordingException("INVALID_INPUT", "输出尺寸超出支持范围（160–3840）。", 2);
        if (options.Region is Rectangle region)
        {
            CaptureService.ValidateDimensions(region.Width, region.Height);
            if (!SystemInformation.VirtualScreen.Contains(region)) throw new RecordingException("INVALID_INPUT", "录制区域超出虚拟屏幕。", 2);
        }
    }

    public static string Extension(RecordingFormat format) => format == RecordingFormat.Mp4 ? ".mp4" : ".gif";

    public static string RecordingsDirectory()
    {
        var overridePath = Environment.GetEnvironmentVariable("SNAPFLOW_HOME");
        var root = string.IsNullOrWhiteSpace(overridePath)
            ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SnapFlow")
            : overridePath;
        var path = Path.Combine(root, "Recordings");
        Directory.CreateDirectory(path);
        return path;
    }

    public static string NewOutputPath(RecordingFormat format) => Path.Combine(
        RecordingsDirectory(), $"SnapFlow-{DateTime.UtcNow:yyyyMMdd-HHmmss}-{Guid.NewGuid():N}{Extension(format)}");
}
