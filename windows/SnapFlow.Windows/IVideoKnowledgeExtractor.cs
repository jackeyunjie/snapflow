namespace SnapFlow.Windows;

public sealed class ExtractedImage
{
    public string OriginalPath { get; set; } = "";
    public string OutputPath { get; set; } = "";
    public double TimeSeconds { get; set; }
    public string TimeBasis { get; set; } = "capture";
    public string Type { get; set; } = "frame";
    public string OcrText { get; set; } = "";
    public bool NeedsReview { get; set; }
    public string Caption { get; set; } = "";
    public string? GroupId { get; set; }
    public string? CroppedPath { get; set; }
    public string? ContactSheetPath { get; set; }
    public bool IsRepresentative { get; set; } = true;
    public List<int> TranscriptIds { get; set; } = new();
}

public sealed record KnowledgeChapter(string Title, double Start, double End, string Summary);
public sealed record KnowledgePoint(string Text, double Start, double End, List<string> Images);

public sealed class ExtractionResult
{
    public required MediaManifest Media { get; init; }
    public required IReadOnlyList<TranscriptSegment> Transcript { get; init; }
    public required IReadOnlyList<ExtractedImage> Images { get; init; }
    public string Provider { get; set; } = "local";
    public string Summary { get; set; } = "";
    public List<KnowledgeChapter> Chapters { get; set; } = new();
    public List<KnowledgePoint> KeyPoints { get; set; } = new();
    public List<KnowledgePoint> Methods { get; set; } = new();
    public List<KnowledgePoint> ActionItems { get; set; } = new();
    public List<string> ReviewItems { get; set; } = new();
}

public sealed record KnowledgePackageDescriptor(string Path, string ManifestPath, string NotePath, int ImageCount);

public interface IVideoKnowledgeExtractor
{
    Task<ExtractionResult> ExtractAsync(
        MediaManifest media,
        IReadOnlyList<TranscriptSegment> transcript,
        IReadOnlyList<ExtractedImage> images,
        ExtractionDepth depth,
        CancellationToken cancellationToken);
}

public sealed class LocalKnowledgeExtractor : IVideoKnowledgeExtractor
{
    public Task<ExtractionResult> ExtractAsync(
        MediaManifest media,
        IReadOnlyList<TranscriptSegment> transcript,
        IReadOnlyList<ExtractedImage> images,
        ExtractionDepth depth,
        CancellationToken cancellationToken)
    {
        if (transcript.Count == 0) throw new IngestException("EXTRACTION_FAILED", "没有可用于萃取的语音片段。", 5);
        var result = new ExtractionResult { Media = media, Transcript = transcript, Images = images, Provider = "local-evidence" };
        var groups = transcript.Select((segment, index) => (segment, index))
            .GroupBy(item => item.index / 3).Select(group => group.Select(item => item.segment).ToArray()).ToArray();
        foreach (var group in groups)
        {
            var start = group[0].Start;
            var end = group[^1].End;
            var text = string.Join("；", group.Select(segment => segment.Text));
            var title = group[0].Text.Length <= 24 ? group[0].Text : group[0].Text[..24] + "…";
            result.Chapters.Add(new KnowledgeChapter(title, start, end, text));
            result.KeyPoints.Add(new KnowledgePoint(text, start, end, ImagesNear(images, start, end)));
            foreach (var segment in group.Where(segment => segment.Text.Contains("选择") || segment.Text.Contains("检查") || segment.Text.Contains("确认") || segment.Text.Contains("行动")))
                result.ActionItems.Add(new KnowledgePoint(segment.Text, segment.Start, segment.End, ImagesNear(images, segment.Start, segment.End)));
        }
        result.Summary = string.Join("；", transcript.Select(segment => segment.Text));
        if (depth == ExtractionDepth.Deep)
            result.Methods = result.KeyPoints.Select(point => new KnowledgePoint("原视频方法与证据：" + point.Text, point.Start, point.End, point.Images)).ToList();
        result.ReviewItems.Add("当前使用本地证据整理器；请复核识别文本、近似时间轴和关键结论。配置 LLM 后可生成语义总结。");
        return Task.FromResult(result);
    }

    private static List<string> ImagesNear(IReadOnlyList<ExtractedImage> images, double start, double end) =>
        images.Where(image => image.TimeSeconds >= start - 5 && image.TimeSeconds <= end + 5).Select(image => image.OutputPath).ToList();
}
