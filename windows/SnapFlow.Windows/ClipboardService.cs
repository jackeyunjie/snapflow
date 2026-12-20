using System.Collections.Specialized;

namespace SnapFlow.Windows;

public static class ClipboardService
{
    public static void CopyImage(Bitmap image)
    {
        using var copy = new Bitmap(image);
        Clipboard.SetImage(copy);
    }

    public static void CopyFiles(IReadOnlyList<string> paths)
    {
        if (paths.Count == 0) throw new ArgumentException("没有可复制的文件。", nameof(paths));
        var files = new StringCollection();
        foreach (var path in paths)
        {
            var fullPath = Path.GetFullPath(path);
            if (!File.Exists(fullPath)) throw new FileNotFoundException("文件不存在，无法复制。", fullPath);
            files.Add(fullPath);
        }
        Clipboard.SetFileDropList(files);
    }
}
