using System.Collections.Specialized;
using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public static class ClipboardService
{
    public static void CopyImage(Bitmap image)
    {
        Exception? lastError = null;
        for (var attempt = 0; attempt < 5; attempt++)
        {
            try
            {
                using var copy = new Bitmap(image);
                Clipboard.SetImage(copy);
                return;
            }
            catch (ExternalException error)
            {
                lastError = error;
                Thread.Sleep(60);
            }
        }
        throw new InvalidOperationException("剪贴板正被其他程序占用，请稍后重试截图。", lastError);
    }

    public static void CopyText(string text)
    {
        Exception? lastError = null;
        for (var attempt = 0; attempt < 5; attempt++)
        {
            try
            {
                Clipboard.SetText(text, TextDataFormat.UnicodeText);
                return;
            }
            catch (ExternalException error)
            {
                lastError = error;
                Thread.Sleep(60);
            }
        }
        throw new InvalidOperationException("剪贴板正被其他程序占用，请稍后重试。", lastError);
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
