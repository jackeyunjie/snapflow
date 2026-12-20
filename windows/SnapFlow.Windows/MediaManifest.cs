namespace SnapFlow.Windows;

public sealed class MediaManifest
{
    public string SchemaVersion { get; set; } = "1.0";
    public string SourcePath { get; set; } = "";
    public string? AudioPath { get; set; }
    public string Title { get; set; } = "";
    public double DurationSeconds { get; set; }
    public int Width { get; set; }
    public int Height { get; set; }
    public bool HasAudio { get; set; }
    public string Acquisition { get; set; } = "local";
    public string? SourceUrl { get; set; }
    public string? PlaybackEventsPath { get; set; }
}

public sealed record TranscriptSegment(double Start, double End, string Text, string TimeBasis = "capture");
public sealed record MediaTools(string Ffmpeg, string Ffprobe);
