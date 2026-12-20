using System.Text.Json;

namespace SnapFlow.Windows;

public sealed class FfmpegMediaService
{
    public MediaTools Discover()
    {
        var ffmpeg = Find("ffmpeg.exe");
        var ffprobe = Find("ffprobe.exe");
        if (ffmpeg is null || ffprobe is null)
            throw new IngestException("MEDIA_TOOL_UNAVAILABLE", "未找到 ffmpeg/ffprobe。请加入 PATH 或设置 SNAPFLOW_FFMPEG_DIR。", 5);
        return new MediaTools(ffmpeg, ffprobe);
    }

    public async Task<MediaManifest> ProbeAsync(string input, CancellationToken cancellationToken)
    {
        var tools = Discover();
        var result = await ExternalProcess.RunAsync(tools.Ffprobe, new[]
        {
            "-v", "error", "-show_streams", "-show_format", "-of", "json", input
        }, TimeSpan.FromMinutes(1), cancellationToken);
        if (result.ExitCode != 0) throw new IngestException("SOURCE_UNAVAILABLE", $"无法读取视频：{result.StandardError.Trim()}", 4);
        try
        {
            using var document = JsonDocument.Parse(result.StandardOutput);
            var root = document.RootElement;
            var streams = root.GetProperty("streams").EnumerateArray().ToArray();
            var video = streams.FirstOrDefault(stream => stream.GetProperty("codec_type").GetString() == "video");
            if (video.ValueKind == JsonValueKind.Undefined) throw new IngestException("SOURCE_UNAVAILABLE", "输入文件没有视频流。", 4);
            var hasAudio = streams.Any(stream => stream.GetProperty("codec_type").GetString() == "audio");
            double.TryParse(root.GetProperty("format").GetProperty("duration").GetString(), out var duration);
            if (duration <= 0) throw new IngestException("SOURCE_UNAVAILABLE", "无法确定视频时长。", 4);
            return new MediaManifest
            {
                SourcePath = Path.GetFullPath(input),
                Title = Path.GetFileNameWithoutExtension(input),
                DurationSeconds = duration,
                Width = video.GetProperty("width").GetInt32(),
                Height = video.GetProperty("height").GetInt32(),
                HasAudio = hasAudio
            };
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or FormatException)
        {
            throw new IngestException("SOURCE_UNAVAILABLE", $"媒体探测结果无效：{error.Message}", 4);
        }
    }

    public async Task ExtractAudioAsync(MediaManifest media, string outputPath, CancellationToken cancellationToken)
    {
        if (!media.HasAudio) throw new IngestException("TRANSCRIPTION_FAILED", "视频没有音轨，无法语音识别。", 5);
        Directory.CreateDirectory(Path.GetDirectoryName(outputPath)!);
        var result = await ExternalProcess.RunAsync(Discover().Ffmpeg, new[]
        {
            "-v", "error", "-y", "-i", media.SourcePath, "-vn", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", outputPath
        }, TimeSpan.FromMinutes(10), cancellationToken);
        if (result.ExitCode != 0 || !File.Exists(outputPath) || new FileInfo(outputPath).Length == 0)
            throw new IngestException("CAPTURE_FAILED", $"音频抽取失败：{result.StandardError.Trim()}", 5);
        media.AudioPath = outputPath;
    }

    public async Task NormalizePlaybackAudioAsync(MediaManifest media, double playbackSpeed, string outputPath, CancellationToken cancellationToken)
    {
        if (media.AudioPath is null || playbackSpeed == 1) return;
        var tempo = (1 / playbackSpeed).ToString("0.########", System.Globalization.CultureInfo.InvariantCulture);
        var result = await ExternalProcess.RunAsync(Discover().Ffmpeg, new[]
        {
            "-v", "error", "-y", "-i", media.AudioPath, "-af", $"atempo={tempo}", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", outputPath
        }, TimeSpan.FromMinutes(10), cancellationToken);
        if (result.ExitCode != 0 || !File.Exists(outputPath))
            throw new IngestException("TRANSCRIPTION_FAILED", $"播放音频恢复语速失败：{result.StandardError.Trim()}", 5);
        media.AudioPath = outputPath;
    }

    public async Task<IReadOnlyList<string>> SplitAudioAsync(string audioPath, string directory, CancellationToken cancellationToken)
    {
        Directory.CreateDirectory(directory);
        var pattern = Path.Combine(directory, "chunk-%05d.wav");
        var result = await ExternalProcess.RunAsync(Discover().Ffmpeg, new[]
        {
            "-v", "error", "-y", "-i", audioPath, "-f", "segment", "-segment_time", "600", "-c", "copy", pattern
        }, TimeSpan.FromMinutes(10), cancellationToken);
        if (result.ExitCode != 0) throw new IngestException("TRANSCRIPTION_FAILED", $"音频切片失败：{result.StandardError.Trim()}", 5);
        return Directory.GetFiles(directory, "chunk-*.wav").OrderBy(path => path, StringComparer.Ordinal).ToArray();
    }

    private static string? Find(string name)
    {
        var configured = Environment.GetEnvironmentVariable("SNAPFLOW_FFMPEG_DIR");
        if (!string.IsNullOrWhiteSpace(configured))
        {
            var candidate = Path.Combine(configured, name);
            if (File.Exists(candidate)) return candidate;
        }
        var paths = Environment.GetEnvironmentVariable("PATH")?.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries) ?? Array.Empty<string>();
        foreach (var path in paths)
        {
            try
            {
                var candidate = Path.Combine(path, name);
                if (File.Exists(candidate)) return candidate;
            }
            catch (ArgumentException) { }
        }
        return null;
    }
}
