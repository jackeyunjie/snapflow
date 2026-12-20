using System.Text.Json;

namespace SnapFlow.Windows;

public sealed record KnowledgeSearchResult(string Title, string Source, string DocumentPath, string Snippet, double? Start, double? End);

public sealed class KnowledgeSearchService
{
    public IReadOnlyList<KnowledgeSearchResult> Search(string root, string query)
    {
        if (string.IsNullOrWhiteSpace(query) || query.Length > 200) throw new IngestException("INVALID_INPUT", "搜索词必须为 1–200 个字符。", 2);
        if (!Directory.Exists(root)) throw new IngestException("SOURCE_UNAVAILABLE", "知识包根目录不存在。", 4);
        var results = new List<KnowledgeSearchResult>();
        foreach (var manifestPath in Directory.EnumerateFiles(Path.GetFullPath(root), "manifest.json", SearchOption.AllDirectories))
        {
            try
            {
                using var manifest = JsonDocument.Parse(File.ReadAllText(manifestPath));
                var rootElement = manifest.RootElement;
                var title = rootElement.GetProperty("title").GetString() ?? "视频";
                var source = rootElement.GetProperty("source").GetString() ?? "";
                var directory = Path.GetDirectoryName(manifestPath)!;
                var deep = Path.Combine(directory, "知识笔记.md");
                var standard = Path.Combine(directory, "一页速查.md");
                var document = File.Exists(deep) ? deep : standard;
                if (File.Exists(document))
                {
                    var lines = File.ReadLines(document).ToArray();
                    for (var index = 0; index < lines.Length; index++)
                        if (lines[index].Contains(query, StringComparison.OrdinalIgnoreCase))
                            results.Add(new KnowledgeSearchResult(title, source, document, lines[index].Trim(), null, null));
                }
                var images = Path.Combine(directory, "images.jsonl");
                if (File.Exists(images))
                    foreach (var line in File.ReadLines(images))
                    {
                        if (!line.Contains(query, StringComparison.OrdinalIgnoreCase)) continue;
                        using var image = JsonDocument.Parse(line);
                        var text = image.RootElement.TryGetProperty("ocrText", out var ocr) ? ocr.GetString() ?? "" : "";
                        var time = image.RootElement.TryGetProperty("timeSeconds", out var seconds) ? seconds.GetDouble() : 0;
                        if (text.Contains(query, StringComparison.OrdinalIgnoreCase))
                            results.Add(new KnowledgeSearchResult(title, source, images, text, time, time));
                    }
            }
            catch (Exception error) when (error is JsonException or IOException or UnauthorizedAccessException) { }
            if (results.Count >= 50) break;
        }
        return results.Take(50).ToArray();
    }
}
