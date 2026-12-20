using System.Text.Json;

namespace SnapFlow.Windows;

public sealed record PlaybackEvent(double CaptureTime, double SourceTime, double Rate, string State);

public sealed class PlaybackTimeline
{
    private readonly List<PlaybackEvent> events;
    public double SourceDurationSeconds { get; }
    public string EventsPath { get; }

    public PlaybackTimeline(IEnumerable<PlaybackEvent> events, double sourceDurationSeconds, string eventsPath)
    {
        this.events = events.OrderBy(item => item.CaptureTime).ToList();
        SourceDurationSeconds = sourceDurationSeconds;
        EventsPath = eventsPath;
    }

    public double? Map(double captureTime)
    {
        if (events.Count == 0) return null;
        var current = events.LastOrDefault(item => item.CaptureTime <= captureTime) ?? events[0];
        if (current.State == "buffering") return null;
        if (current.State != "playing") return current.SourceTime;
        var mapped = current.SourceTime + (captureTime - current.CaptureTime) * current.Rate;
        return mapped >= 0 && mapped <= SourceDurationSeconds + 1 ? mapped : null;
    }

    public IReadOnlyList<TranscriptSegment> Remap(IReadOnlyList<TranscriptSegment> segments) => segments.Select(segment =>
    {
        var start = Map(segment.Start);
        var end = Map(segment.End);
        return start.HasValue && end.HasValue && end >= start
            ? segment with { Start = start.Value, End = end.Value, TimeBasis = "source" }
            : segment with { TimeBasis = "capture" };
    }).ToArray();

    public void Remap(IEnumerable<ExtractedImage> images)
    {
        foreach (var image in images)
        {
            var mapped = Map(image.TimeSeconds);
            if (mapped.HasValue) { image.TimeSeconds = mapped.Value; image.TimeBasis = "source"; }
        }
    }

    public void Save() => File.WriteAllLines(EventsPath, events.Select(item => JsonSerializer.Serialize(item)));
}
