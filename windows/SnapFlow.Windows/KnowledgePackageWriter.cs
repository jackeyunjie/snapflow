using System.Text;
using System.Text.Json;

namespace SnapFlow.Windows;

public sealed class KnowledgePackageWriter
{
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true, PropertyNamingPolicy = JsonNamingPolicy.CamelCase };

    public async Task<KnowledgePackageDescriptor> PublishAsync(IngestJob job, ExtractionResult result, CancellationToken cancellationToken)
    {
        Validate(result);
        var output = Path.GetFullPath(job.Options.OutputPath);
        if (Directory.Exists(output) || File.Exists(output)) throw new IngestException("OUTPUT_EXISTS", $"知识包已存在：{output}", 6);
        var parent = Path.GetDirectoryName(output) ?? throw new IngestException("INVALID_INPUT", "知识包输出路径无效。", 2);
        Directory.CreateDirectory(parent);
        var temporary = Path.Combine(parent, $".{Path.GetFileName(output)}-{Guid.NewGuid():N}.tmp");
        Directory.CreateDirectory(temporary);
        try
        {
            var assets = Path.Combine(temporary, "assets", "original");
            Directory.CreateDirectory(assets);
            Directory.CreateDirectory(Path.Combine(temporary, "assets", "cropped"));
            Directory.CreateDirectory(Path.Combine(temporary, "assets", "contact-sheets"));
            var pathMap = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (var image in result.Images)
            {
                var original = image.OriginalPath;
                var target = Path.Combine(assets, Path.GetFileName(original));
                File.Copy(original, target, true);
                var relative = $"assets/original/{Path.GetFileName(target)}";
                pathMap[original] = relative;
                image.OutputPath = relative;
                if (image.CroppedPath is not null)
                {
                    var croppedName = Path.GetFileName(image.CroppedPath);
                    File.Copy(image.CroppedPath, Path.Combine(temporary, "assets", "cropped", croppedName), true);
                    image.CroppedPath = $"assets/cropped/{croppedName}";
                }
                if (image.ContactSheetPath is not null)
                {
                    var sheetName = Path.GetFileName(image.ContactSheetPath);
                    File.Copy(image.ContactSheetPath, Path.Combine(temporary, "assets", "contact-sheets", sheetName), true);
                    image.ContactSheetPath = $"assets/contact-sheets/{sheetName}";
                }
            }
            RemapImages(result.KeyPoints, pathMap);
            RemapImages(result.Methods, pathMap);
            RemapImages(result.ActionItems, pathMap);
            if (result.Media.PlaybackEventsPath is not null && File.Exists(result.Media.PlaybackEventsPath))
                File.Copy(result.Media.PlaybackEventsPath, Path.Combine(temporary, "playback-events.jsonl"), true);
            var manifest = new
            {
                schemaVersion = "1.0",
                jobId = job.JobId,
                source = result.Media.SourceUrl ?? result.Media.SourcePath,
                capturedMedia = result.Media.SourcePath,
                title = result.Media.Title,
                durationSeconds = result.Media.DurationSeconds,
                acquisition = result.Media.Acquisition,
                depth = job.Options.Depth.ToString().ToLowerInvariant(),
                transcript = job.Options.Transcript.ToString().ToLowerInvariant(),
                provider = result.Provider,
                createdAt = DateTimeOffset.UtcNow,
                warnings = result.ReviewItems
            };
            await WriteJson(Path.Combine(temporary, "manifest.json"), manifest, cancellationToken);
            await WriteJson(Path.Combine(temporary, "chapters.json"), result.Chapters, cancellationToken);
            await using (var stream = File.Create(Path.Combine(temporary, "images.jsonl")))
            using (var writer = new StreamWriter(stream, new UTF8Encoding(false)))
                foreach (var image in result.Images)
                    await writer.WriteLineAsync(JsonSerializer.Serialize(image, JsonOptions));
            if (job.Options.Transcript == TranscriptMode.Full)
            {
                await using var stream = File.Create(Path.Combine(temporary, "transcript.jsonl"));
                using var writer = new StreamWriter(stream, new UTF8Encoding(false));
                foreach (var segment in result.Transcript)
                    await writer.WriteLineAsync(JsonSerializer.Serialize(segment, JsonOptions));
            }
            var noteName = job.Options.Depth == ExtractionDepth.Deep ? "知识笔记.md" : "一页速查.md";
            var notePath = Path.Combine(temporary, noteName);
            await File.WriteAllTextAsync(notePath, Markdown(job, result), new UTF8Encoding(false), cancellationToken);
            if (job.Options.Depth == ExtractionDepth.Deep && result.ActionItems.Count > 0)
            {
                var checklist = string.Join(Environment.NewLine, result.ActionItems.Select(point => $"- [ ] [{Time(point.Start)}–{Time(point.End)}] {point.Text}"));
                await File.WriteAllTextAsync(Path.Combine(temporary, "执行清单.md"), "# 执行清单" + Environment.NewLine + checklist, new UTF8Encoding(false), cancellationToken);
            }
            ObsidianKnowledgeWriter.WriteInPackage(temporary, job, result);
            Directory.Move(temporary, output);
            return new KnowledgePackageDescriptor(output, Path.Combine(output, "manifest.json"), notePath.Replace(temporary, output), result.Images.Count);
        }
        catch
        {
            if (Directory.Exists(temporary)) Directory.Delete(temporary, true);
            throw;
        }
    }

    private static void Validate(ExtractionResult result)
    {
        if (string.IsNullOrWhiteSpace(result.Summary) || result.Chapters.Count == 0 || result.KeyPoints.Count == 0)
            throw new IngestException("EXTRACTION_FAILED", "萃取结果缺少摘要、章节或关键观点。", 5);
        var invalidChapter = result.Chapters.Any(chapter => chapter.Start < 0 || chapter.End < chapter.Start || chapter.End > result.Media.DurationSeconds + 1);
        var points = result.KeyPoints.Concat(result.Methods).Concat(result.ActionItems).ToArray();
        var invalidPoint = points.Any(point => string.IsNullOrWhiteSpace(point.Text) || point.Start < 0 || point.End < point.Start || point.End > result.Media.DurationSeconds + 1);
        if (invalidChapter || invalidPoint) throw new IngestException("EXTRACTION_FAILED", "萃取结果包含无证据或越界时间。", 5);
    }

    private static void RemapImages(IEnumerable<KnowledgePoint> points, IReadOnlyDictionary<string, string> paths)
    {
        foreach (var point in points)
            for (var index = 0; index < point.Images.Count; index++)
                if (paths.TryGetValue(point.Images[index], out var path)) point.Images[index] = path;
    }

    private static async Task WriteJson(string path, object value, CancellationToken cancellationToken) =>
        await File.WriteAllTextAsync(path, JsonSerializer.Serialize(value, JsonOptions), new UTF8Encoding(false), cancellationToken);

    private static string Markdown(IngestJob job, ExtractionResult result)
    {
        var text = new StringBuilder();
        text.AppendLine($"# {result.Media.Title}");
        text.AppendLine($"> 来源：`{result.Media.SourcePath}`  ").AppendLine($"> 档位：{job.Options.Depth.ToString().ToLowerInvariant()}；整理器：{result.Provider}");
        text.AppendLine("## 摘要").AppendLine(result.Summary);
        text.AppendLine("## 章节");
        foreach (var chapter in result.Chapters) text.AppendLine($"### [{Time(chapter.Start)}–{Time(chapter.End)}] {chapter.Title}").AppendLine(chapter.Summary);
        text.AppendLine("## 关键观点");
        foreach (var point in result.KeyPoints) text.AppendLine($"- [{Time(point.Start)}–{Time(point.End)}] {point.Text}");
        if (result.Methods.Count > 0)
        {
            text.AppendLine("## 方法与步骤");
            foreach (var point in result.Methods) text.AppendLine($"- [{Time(point.Start)}–{Time(point.End)}] {point.Text}");
        }
        if (result.ActionItems.Count > 0)
        {
            text.AppendLine("## 行动清单");
            foreach (var point in result.ActionItems) text.AppendLine($"- [ ] [{Time(point.Start)}–{Time(point.End)}] {point.Text}");
        }
        text.AppendLine("## 关键画面");
        foreach (var image in result.Images.Where(image => image.IsRepresentative))
        {
            text.AppendLine($"### [{Time(image.TimeSeconds)}] 画面").AppendLine($"![{image.Caption}]({image.OutputPath})");
            if (!string.IsNullOrWhiteSpace(image.OcrText)) text.AppendLine("**OCR**").AppendLine(image.OcrText);
            if (image.NeedsReview) text.AppendLine("> 待复核：未识别到可靠文字。");
        }
        if (result.ReviewItems.Count > 0)
        {
            text.AppendLine("## 待复核");
            foreach (var item in result.ReviewItems) text.AppendLine($"- {item}");
        }
        return text.ToString();
    }

    private static string Time(double seconds) => TimeSpan.FromSeconds(seconds).ToString(@"mm\:ss");
}
