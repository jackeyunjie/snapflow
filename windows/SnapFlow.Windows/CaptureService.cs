using System.Diagnostics;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace SnapFlow.Windows;

public sealed record WindowInfo(long Id, string Application, string Title, Rectangle Frame, int DisplayIndex);
public sealed record ImageDescriptor(string Path, long Bytes, int PixelWidth, int PixelHeight, string Sha256);
public sealed record HistoryEntry(string Id, string Path, string CreatedAt, int PixelWidth, int PixelHeight);

public sealed class OutputExistsException : IOException
{
    public OutputExistsException(string message) : base(message) { }
}

public sealed class CaptureService
{
    public IReadOnlyList<WindowInfo> ListWindows()
    {
        var windows = new List<WindowInfo>();
        var currentProcess = (uint)Compat.ProcessId;
        EnumWindows((handle, _) =>
        {
            if (!IsWindowVisible(handle) || GetWindowTextLength(handle) == 0) return true;
            GetWindowThreadProcessId(handle, out var processId);
            if (processId == currentProcess || !GetWindowRect(handle, out var nativeRect)) return true;
            var frame = Rectangle.FromLTRB(nativeRect.Left, nativeRect.Top, nativeRect.Right, nativeRect.Bottom);
            if (frame.Width < 60 || frame.Height < 60) return true;
            var title = new StringBuilder(GetWindowTextLength(handle) + 1);
            GetWindowText(handle, title, title.Capacity);
            string application;
            try { application = Process.GetProcessById((int)processId).ProcessName; }
            catch { application = "未知应用"; }
            var screen = Screen.FromHandle(handle);
            var displayIndex = Array.FindIndex(Screen.AllScreens, item => item.DeviceName == screen.DeviceName);
            windows.Add(new WindowInfo(handle.ToInt64(), application, title.ToString(), frame, Math.Max(0, displayIndex)));
            return true;
        }, IntPtr.Zero);
        return windows.OrderBy(item => item.Application).ThenBy(item => item.Title).ToArray();
    }

    public Bitmap CaptureFullscreen(int displayIndex = 0)
    {
        var screens = Screen.AllScreens;
        if (displayIndex < 0 || displayIndex >= screens.Length) throw new ArgumentOutOfRangeException(nameof(displayIndex), "显示器序号不存在。");
        return CaptureRegion(screens[displayIndex].Bounds);
    }

    public Bitmap CaptureRegion(Rectangle region)
    {
        ValidateDimensions(region.Width, region.Height);
        if (!SystemInformation.VirtualScreen.Contains(region)) throw new ArgumentException("截图区域超出虚拟屏幕。", nameof(region));
        var image = new Bitmap(region.Width, region.Height, PixelFormat.Format32bppArgb);
        try
        {
            using var graphics = Graphics.FromImage(image);
            graphics.CopyFromScreen(region.Location, Point.Empty, region.Size, CopyPixelOperation.SourceCopy);
            return image;
        }
        catch
        {
            image.Dispose();
            throw;
        }
    }

    public Bitmap CaptureWindow(long windowId)
    {
        var handle = new IntPtr(windowId);
        if (!IsWindow(handle)) throw new ArgumentException("窗口已经关闭或不存在。", nameof(windowId));
        if (IsIconic(handle)) throw new InvalidOperationException("窗口已最小化，请先还原再截图。");
        if (!GetWindowRect(handle, out var rect)) throw new InvalidOperationException("无法读取窗口边界。");
        var frame = Rectangle.FromLTRB(rect.Left, rect.Top, rect.Right, rect.Bottom);
        ValidateDimensions(frame.Width, frame.Height);
        var image = new Bitmap(frame.Width, frame.Height, PixelFormat.Format32bppArgb);
        using (var graphics = Graphics.FromImage(image))
        {
            var hdc = graphics.GetHdc();
            try
            {
                if (PrintWindow(handle, hdc, 2)) return image;
            }
            finally
            {
                graphics.ReleaseHdc(hdc);
            }
        }
        image.Dispose();
        return CaptureRegion(frame);
    }

    internal static void ValidateDimensions(int width, int height)
    {
        if (width < 1 || height < 1 || width > 32_768 || height > 32_768 || (long)width * height > 50_000_000)
            throw new ArgumentException("图片尺寸无效或超过 32768 像素 / 5000 万像素上限。");
    }

    private delegate bool EnumWindowsProc(IntPtr handle, IntPtr parameter);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr parameter);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr handle);
    [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr handle);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr handle);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowTextLength(IntPtr handle);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr handle, StringBuilder text, int maximumCount);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr handle, out uint processId);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr handle, out NativeRect rect);
    [DllImport("user32.dll")] private static extern bool PrintWindow(IntPtr handle, IntPtr hdc, uint flags);

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect { public int Left, Top, Right, Bottom; }
}

public static class ImageOutput
{
    public static ImageDescriptor Save(Bitmap image, string path, bool overwrite = false)
    {
        CaptureService.ValidateDimensions(image.Width, image.Height);
        var fullPath = Path.GetFullPath(path);
        var extension = Path.GetExtension(fullPath).ToLowerInvariant();
        if (extension is not (".png" or ".jpg" or ".jpeg")) throw new ArgumentException("只支持 PNG、JPG 或 JPEG 输出。");
        if (!overwrite && File.Exists(fullPath)) throw new OutputExistsException("输出文件已存在；如需替换，请明确允许覆盖。");
        Directory.CreateDirectory(Path.GetDirectoryName(fullPath)!);
        var temporary = Path.Combine(Path.GetDirectoryName(fullPath)!, $".{Guid.NewGuid():N}.tmp");
        try
        {
            using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                if (extension == ".png")
                {
                    image.Save(stream, ImageFormat.Png);
                }
                else
                {
                    var codec = ImageCodecInfo.GetImageEncoders().First(item => item.FormatID == ImageFormat.Jpeg.Guid);
                    using var parameters = new EncoderParameters(1);
                    parameters.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 92L);
                    image.Save(stream, codec, parameters);
                }
            }
            try
            {
                Compat.MoveFile(temporary, fullPath, overwrite);
            }
            catch (IOException) when (!overwrite && File.Exists(fullPath))
            {
                throw new OutputExistsException($"输出文件已存在：{fullPath}");
            }
            return new ImageDescriptor(
                fullPath, new FileInfo(fullPath).Length, image.Width, image.Height,
                Compat.ToHexString(Compat.Sha256HashData(File.ReadAllBytes(fullPath))).ToLowerInvariant());
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }
    }
}

public sealed class CaptureHistory
{
    public string DirectoryPath { get; }

    public CaptureHistory()
    {
        var overridePath = Environment.GetEnvironmentVariable("SNAPFLOW_HOME");
        DirectoryPath = string.IsNullOrWhiteSpace(overridePath)
            ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SnapFlow", "Captures")
            : Path.Combine(overridePath, "Captures");
        Directory.CreateDirectory(DirectoryPath);
    }

    public ImageDescriptor Save(Bitmap image)
    {
        var path = Path.Combine(DirectoryPath, $"{DateTime.UtcNow:yyyyMMdd-HHmmss}-{Guid.NewGuid():N}.png");
        return ImageOutput.Save(image, path);
    }

    public IReadOnlyList<HistoryEntry> List()
    {
        if (!Directory.Exists(DirectoryPath)) return Array.Empty<HistoryEntry>();
        return Directory.EnumerateFiles(DirectoryPath, "*.png")
            .OrderByDescending(File.GetCreationTimeUtc)
            .Take(200)
            .Select(path =>
            {
                using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
                using var image = Image.FromStream(stream, false, false);
                return new HistoryEntry(Path.GetFileName(path), path, File.GetCreationTimeUtc(path).ToString("O"), image.Width, image.Height);
            }).ToArray();
    }

    public Bitmap Open(string path)
    {
        var fullPath = Path.GetFullPath(path);
        if (!string.Equals(Path.GetDirectoryName(fullPath), Path.GetFullPath(DirectoryPath), StringComparison.OrdinalIgnoreCase))
            throw new UnauthorizedAccessException("只能打开本地截图历史中的文件。");
        using var stream = new FileStream(fullPath, FileMode.Open, FileAccess.Read, FileShare.Read);
        using var image = Image.FromStream(stream);
        return new Bitmap(image);
    }
}
