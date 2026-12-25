using System.Diagnostics;
#if !NETFRAMEWORK
using Windows.Storage;
#endif

namespace SnapFlow.Windows;

public sealed record MediaHistoryEntry(
    string Id,
    string Path,
    string Kind,
    string CreatedAt,
    int PixelWidth,
    int PixelHeight,
    double? Duration,
    int? FrameCount);

public sealed class MediaHistory
{
    private readonly CaptureHistory images = new();

    public IReadOnlyList<MediaHistoryEntry> List()
    {
        var entries = new List<MediaHistoryEntry>();
        foreach (var image in images.List())
            entries.Add(new MediaHistoryEntry(image.Id, image.Path, "image", image.CreatedAt, image.PixelWidth, image.PixelHeight, null, null));
        var paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var root in new[] { RecordingOptionsValidator.RecordingsDirectory(), RecordingUxPlanner.DefaultDirectory() })
        {
            if (!Directory.Exists(root)) continue;
            foreach (var path in Directory.EnumerateFiles(root).Where(path => Path.GetExtension(path).ToLowerInvariant() is ".mp4" or ".gif"))
                paths.Add(path);
        }
        foreach (var path in paths.OrderByDescending(File.GetCreationTimeUtc))
        {
            try { entries.Add(ReadMedia(path)); }
            catch { }
        }
        return entries.OrderByDescending(entry => entry.CreatedAt).Take(200).ToArray();
    }

    private static MediaHistoryEntry ReadMedia(string path)
    {
        var fullPath = ValidatePath(path);
        var width = 0;
        var height = 0;
        double? duration = null;
        int? frameCount = null;
#if !NETFRAMEWORK
        try
        {
            var file = StorageFile.GetFileFromPathAsync(fullPath).AsTask().GetAwaiter().GetResult();
            var properties = file.Properties.GetVideoPropertiesAsync().AsTask().GetAwaiter().GetResult();
            width = (int)properties.Width;
            height = (int)properties.Height;
            if (properties.Duration > TimeSpan.Zero) duration = properties.Duration.TotalSeconds;
        }
        catch { }
#endif
        if (Path.GetExtension(fullPath).Equals(".gif", StringComparison.OrdinalIgnoreCase))
        {
            using var image = Image.FromFile(fullPath);
            width = image.Width;
            height = image.Height;
            var dimension = new System.Drawing.Imaging.FrameDimension(image.FrameDimensionsList[0]);
            frameCount = image.GetFrameCount(dimension);
        }
        return new MediaHistoryEntry(Path.GetFileName(fullPath), fullPath, Path.GetExtension(fullPath).TrimStart('.').ToLowerInvariant(),
            File.GetCreationTimeUtc(fullPath).ToString("O"), width, height, duration, frameCount);
    }

    public Bitmap OpenImage(string path) => images.Open(path);

    public void CopyFile(string path)
    {
        var fullPath = ValidatePath(path);
        ClipboardService.CopyFiles(new[] { fullPath });
    }

    public void OpenContainingDirectory(string path)
    {
        var fullPath = ValidatePath(path);
        Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{fullPath}\"") { UseShellExecute = true });
    }

    public static string SaveMediaAs(string source, string destination, bool overwrite = false)
    {
        var input = ValidatePath(source);
        var output = Path.GetFullPath(destination);
        if (!string.Equals(Path.GetExtension(input), Path.GetExtension(output), StringComparison.OrdinalIgnoreCase))
            throw new ArgumentException("另存文件扩展名必须与原文件一致。");
        if (!overwrite && File.Exists(output)) throw new OutputExistsException($"输出文件已存在：{output}");
        Directory.CreateDirectory(Path.GetDirectoryName(output)!);
        var temporary = Path.Combine(Path.GetDirectoryName(output)!, $".{Guid.NewGuid():N}{Path.GetExtension(output)}");
        try
        {
            File.Copy(input, temporary);
            Compat.MoveFile(temporary, output, overwrite);
            return output;
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }
    }

    public static bool IsAllowedHistoryPath(string fullPath, string captureRoot, string legacyRecordingRoot, string userRecordingRoot) =>
        IsWithin(fullPath, captureRoot) || IsWithin(fullPath, legacyRecordingRoot) || IsWithin(fullPath, userRecordingRoot);

    private static string ValidatePath(string path)
    {
        var fullPath = Path.GetFullPath(path);
        var captureRoot = Path.GetFullPath(imagesDirectory());
        var recordingRoot = Path.GetFullPath(RecordingOptionsValidator.RecordingsDirectory());
        var userRecordingRoot = Path.GetFullPath(RecordingUxPlanner.DefaultDirectory());
        if (!IsAllowedHistoryPath(fullPath, captureRoot, recordingRoot, userRecordingRoot))
            throw new UnauthorizedAccessException("只能访问 SnapFlow 本地历史中的文件。");
        if (!File.Exists(fullPath)) throw new FileNotFoundException("历史文件不存在。", fullPath);
        return fullPath;
    }

    private static string imagesDirectory() => new CaptureHistory().DirectoryPath;

    private static bool IsWithin(string path, string root) => path.StartsWith(
        root.TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
}
