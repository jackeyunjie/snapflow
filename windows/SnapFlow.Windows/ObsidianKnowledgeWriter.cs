using System.Text;

namespace SnapFlow.Windows;

public static class ObsidianKnowledgeWriter
{
    public static void WriteInPackage(string directory, IngestJob job, ExtractionResult result)
    {
        var note = job.Options.Depth == ExtractionDepth.Deep ? "知识笔记.md" : "一页速查.md";
        var text = new StringBuilder();
        text.AppendLine("---");
        text.AppendLine($"标题: \"{result.Media.Title.Replace("\"", "'")}\"");
        text.AppendLine("类型: 参考文档");
        text.AppendLine("主题: 视频知识萃取");
        text.AppendLine("标签: [视频, 知识萃取, " + job.Options.Depth.ToString().ToLowerInvariant() + "]");
        text.AppendLine("日期: " + DateTime.Now.ToString("yyyy-MM-dd"));
        text.AppendLine("---");
        text.AppendLine($"# {result.Media.Title} 萃取索引");
        text.AppendLine($"主文档：[[{note}|打开知识笔记]]");
        text.AppendLine($"来源：{result.Media.SourcePath}");
        text.AppendLine($"整理器：{result.Provider}");
        text.AppendLine("## 章节");
        foreach (var chapter in result.Chapters) text.AppendLine($"- [{Time(chapter.Start)}–{Time(chapter.End)}] {chapter.Title}");
        File.WriteAllText(Path.Combine(directory, "Obsidian索引.md"), text.ToString(), new UTF8Encoding(false));
    }

    private static string Time(double seconds) => TimeSpan.FromSeconds(seconds).ToString(@"mm\:ss");
}
