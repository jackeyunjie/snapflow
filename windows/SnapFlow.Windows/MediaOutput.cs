using System.Security.Cryptography;

namespace SnapFlow.Windows;

public sealed class MediaOutput
{
    private bool completed;

    public string OutputPath { get; }
    public string TemporaryPath { get; }
    public bool Overwrite { get; }

    public MediaOutput(string outputPath, string expectedExtension, bool overwrite)
    {
        OutputPath = Path.GetFullPath(outputPath);
        Overwrite = overwrite;
        if (!string.Equals(Path.GetExtension(OutputPath), expectedExtension, StringComparison.OrdinalIgnoreCase))
            throw new RecordingException("INVALID_INPUT", $"输出扩展名必须是 {expectedExtension}。", 2);
        if (Path.GetDirectoryName(OutputPath) is not string directory || Directory.Exists(OutputPath))
            throw new RecordingException("INVALID_INPUT", "输出路径必须是文件，不能是目录。", 2);
        Directory.CreateDirectory(directory);
        if (!overwrite && File.Exists(OutputPath)) throw new OutputExistsException($"输出文件已存在：{OutputPath}");
        TemporaryPath = Path.Combine(directory, $".{Guid.NewGuid():N}{expectedExtension}");
        CleanupStaleTemporaryFiles();
    }

    public RecordingDescriptor Publish(
        RecordingFormat format, int width, int height, double duration, int frameCount, int droppedFrames,
        RecordingAudioMode audioMode = RecordingAudioMode.None, int audioFrameCount = 0, int droppedAudioFrames = 0)
    {
        if (completed) throw new RecordingException("ALREADY_COMPLETED", "录制已经结束，不能重复发布。");
        if (!File.Exists(TemporaryPath) || new FileInfo(TemporaryPath).Length == 0)
            throw new RecordingException("NO_FRAMES", "没有收到可录制的画面，未生成视频。", 4);
        if (!Overwrite && File.Exists(OutputPath)) throw new OutputExistsException($"输出文件已存在：{OutputPath}");
        Compat.MoveFile(TemporaryPath, OutputPath, Overwrite);
        completed = true;
        using var hashStream = File.OpenRead(OutputPath);
        return new RecordingDescriptor(
            OutputPath, RecordingOptionsValidator.Extension(format).TrimStart('.'), new FileInfo(OutputPath).Length,
            width, height, duration, frameCount, droppedFrames,
            Compat.ToHexString(Compat.Sha256HashData(hashStream)).ToLowerInvariant(),
            audioMode.ToString().ToLowerInvariant(), audioMode != RecordingAudioMode.None, audioFrameCount, droppedAudioFrames);
    }

    public void Abort()
    {
        completed = true;
        if (File.Exists(TemporaryPath)) File.Delete(TemporaryPath);
    }

    private static void CleanupStaleTemporaryFiles()
    {
        var root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SnapFlow", "Temp");
        if (!Directory.Exists(root)) return;
        var cutoff = DateTime.UtcNow.AddHours(-24);
        foreach (var directory in Directory.EnumerateDirectories(root))
        {
            if (Directory.GetCreationTimeUtc(directory) >= cutoff) continue;
            try { Directory.Delete(directory, true); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }
}
