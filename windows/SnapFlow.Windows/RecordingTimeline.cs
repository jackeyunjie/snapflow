using System.Text.Json;

namespace SnapFlow.Windows;

public sealed class RecordingTimeline
{
    public string SchemaVersion { get; set; } = "1.0";
    public string OutputPath { get; set; } = "";
    public int RequestedDurationSeconds { get; set; }
    public int SegmentDurationLimitSeconds { get; set; } = 300;
    public bool Partial { get; set; }
    public List<RecordingSegmentInfo> Segments { get; set; } = new();
}

public sealed class RecordingSegmentInfo
{
    public int Index { get; set; }
    public string Path { get; set; } = "";
    public double Duration { get; set; }
    public int PixelWidth { get; set; }
    public int PixelHeight { get; set; }
    public int FrameCount { get; set; }
    public int DroppedFrames { get; set; }
    public int AudioFrameCount { get; set; }
    public int DroppedAudioFrames { get; set; }
    public bool Completed { get; set; }
}

public static class RecordingTimelineStore
{
    public static RecordingTimeline? Load(string path) => File.Exists(path)
        ? JsonSerializer.Deserialize<RecordingTimeline>(File.ReadAllText(path))
        : null;

    public static void Save(string path, RecordingTimeline timeline)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary = path + ".tmp";
        File.WriteAllText(temporary, JsonSerializer.Serialize(timeline, new JsonSerializerOptions { WriteIndented = true }));
        Compat.MoveFile(temporary, path, true);
    }
}
