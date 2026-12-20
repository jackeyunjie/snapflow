using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.Runtime.InteropServices;
using Windows.Globalization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;

namespace SnapFlow.Windows;

public sealed record OcrAttempt(
    string Strategy,
    double Scale,
    double? Confidence,
    int Characters,
    int Width,
    int Height,
    bool Enhanced,
    string? Error);

public sealed record OcrReport(
    string Text,
    int OriginalWidth,
    int OriginalHeight,
    string SelectedStrategy,
    IReadOnlyList<OcrAttempt> Attempts);

public sealed class OcrNoTextException : Exception
{
    public int OriginalWidth { get; }
    public int OriginalHeight { get; }
    public IReadOnlyList<OcrAttempt> Attempts { get; }

    public OcrNoTextException(int width, int height, IReadOnlyList<OcrAttempt> attempts)
        : base($"未识别到文字（原图 {width}×{height}，已尝试 {attempts.Count} 次）。请包含完整文字并保留少量边缘，避免截断笔画；emoji、模糊和装饰字体可能无法完整识别。")
    {
        OriginalWidth = width;
        OriginalHeight = height;
        Attempts = attempts;
    }
}

public sealed class OcrException : Exception
{
    public string Code { get; }
    public int ExitCode { get; }

    public OcrException(string code, string message, int exitCode) : base(message)
    {
        Code = code;
        ExitCode = exitCode;
    }
}

public static class OcrService
{
    private const int MaximumFileBytes = 128 * 1024 * 1024;

    public static async Task<OcrReport> RecognizeAsync(string path)
    {
        var fullPath = Path.GetFullPath(path);
        if (!File.Exists(fullPath)) throw new OcrException("NOT_FOUND", $"图片不存在：{fullPath}", 4);
        if (Path.GetExtension(fullPath).ToLowerInvariant() is not (".png" or ".jpg" or ".jpeg"))
            throw new OcrException("INVALID_INPUT", "OCR 输入只支持 PNG、JPG 或 JPEG。", 2);
        if (new FileInfo(fullPath).Length is < 1 or > MaximumFileBytes)
            throw new OcrException("INVALID_INPUT", "图片为空或超过 128 MiB 上限。", 2);

        using var source = LoadImage(fullPath);
        try
        {
            CaptureService.ValidateDimensions(source.Width, source.Height);
        }
        catch (ArgumentException error)
        {
            throw new OcrException("INVALID_INPUT", error.Message, 2);
        }
        var engine = CreateEngine();
        var attempts = new List<OcrAttempt>();
        var maximumDimension = (int)OcrEngine.MaxImageDimension;
        Bitmap? bounded = null;
        Bitmap? upscaled = null;
        Bitmap? contrast = null;
        try
        {
            var original = source;
            var originalScale = 1d;
            if (source.Width > maximumDimension || source.Height > maximumDimension)
            {
                originalScale = Math.Min(maximumDimension / (double)source.Width, maximumDimension / (double)source.Height);
                bounded = Resize(source, originalScale);
                original = bounded;
            }

            var text = await RecognizePass(engine, original, originalScale == 1 ? "original" : "bounded", originalScale, false, attempts);
            if (!string.IsNullOrWhiteSpace(text))
                return new OcrReport(text, source.Width, source.Height, originalScale == 1 ? "original" : "bounded", attempts);

            if (source.Width < 768 || source.Height < 256)
            {
                var scale = Math.Min(4, Math.Max(2, Math.Ceiling(96d / original.Height)));
                scale = Math.Min(scale, maximumDimension / (double)original.Width);
                scale = Math.Min(scale, maximumDimension / (double)original.Height);
                scale = Math.Min(scale, Math.Sqrt(50_000_000d / ((double)original.Width * original.Height)));
                if (scale > 1)
                {
                    upscaled = Resize(original, scale);
                    var strategy = $"upscaled-{scale.ToString("0.#", CultureInfo.InvariantCulture)}x";
                    text = await RecognizePass(engine, upscaled, strategy, scale, true, attempts);
                    if (!string.IsNullOrWhiteSpace(text))
                        return new OcrReport(text, source.Width, source.Height, strategy, attempts);

                    contrast = Normalize(upscaled);
                    text = await RecognizePass(engine, contrast, $"contrast-{scale.ToString("0.#", CultureInfo.InvariantCulture)}x", scale, true, attempts);
                    if (!string.IsNullOrWhiteSpace(text))
                        return new OcrReport(text, source.Width, source.Height, $"contrast-{scale.ToString("0.#", CultureInfo.InvariantCulture)}x", attempts);
                }
            }
        }
        finally
        {
            bounded?.Dispose();
            upscaled?.Dispose();
            contrast?.Dispose();
        }

        if (attempts.Count > 0 && attempts.All(attempt => attempt.Error is not null))
            throw new OcrException("OCR_FAILED", $"本机 OCR 引擎执行失败：{attempts[0].Error}", 5);
        throw new OcrNoTextException(source.Width, source.Height, attempts);
    }

    private static Bitmap LoadImage(string path)
    {
        try
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            using var image = Image.FromStream(stream, false, true);
            return new Bitmap(image);
        }
        catch (Exception error) when (error is ArgumentException or IOException or UnauthorizedAccessException or OutOfMemoryException)
        {
            throw new OcrException("INVALID_INPUT", $"无法读取图片：{error.Message}", 2);
        }
    }

    private static OcrEngine CreateEngine()
    {
        try
        {
            var chinese = OcrEngine.TryCreateFromLanguage(new Language("zh-Hans-CN"));
            if (chinese is not null) return chinese;
            var english = OcrEngine.TryCreateFromLanguage(new Language("en-US"));
            if (english is not null) return english;
            throw new OcrException("OCR_UNAVAILABLE", "未安装中文（简体）或英文 Windows OCR 语言包。", 4);
        }
        catch (OcrException)
        {
            throw;
        }
        catch (Exception error)
        {
            throw new OcrException("OCR_FAILED", $"无法初始化本机 OCR 引擎：{error.Message}", 5);
        }
    }

    private static async Task<string?> RecognizePass(
        OcrEngine engine,
        Bitmap image,
        string strategy,
        double scale,
        bool enhanced,
        List<OcrAttempt> attempts)
    {
        try
        {
            using var software = await DecodeAsync(image);
            var result = await engine.RecognizeAsync(software);
            var text = result.Text?.Trim() ?? "";
            attempts.Add(new OcrAttempt(strategy, scale, null, text.Length, image.Width, image.Height, enhanced, null));
            return text;
        }
        catch (Exception error)
        {
            attempts.Add(new OcrAttempt(strategy, scale, null, 0, image.Width, image.Height, enhanced, error.Message));
            return null;
        }
    }

    private static async Task<SoftwareBitmap> DecodeAsync(Bitmap image)
    {
        using var png = new MemoryStream();
        image.Save(png, ImageFormat.Png);
        using var stream = new InMemoryRandomAccessStream();
        using (var writer = new DataWriter(stream))
        {
            writer.WriteBytes(png.ToArray());
            await writer.StoreAsync();
            writer.DetachStream();
        }
        stream.Seek(0);
        var decoder = await BitmapDecoder.CreateAsync(stream);
        return await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
    }

    private static Bitmap Resize(Bitmap source, double scale)
    {
        var width = Math.Max(1, (int)Math.Round(source.Width * scale));
        var height = Math.Max(1, (int)Math.Round(source.Height * scale));
        CaptureService.ValidateDimensions(width, height);
        var output = new Bitmap(width, height, PixelFormat.Format32bppArgb);
        try
        {
            using var graphics = Graphics.FromImage(output);
            graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
            graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
            graphics.DrawImage(source, new Rectangle(0, 0, width, height));
            return output;
        }
        catch
        {
            output.Dispose();
            throw;
        }
    }

    private static Bitmap Normalize(Bitmap source)
    {
        var output = new Bitmap(source.Width, source.Height, PixelFormat.Format32bppArgb);
        try
        {
            using (var graphics = Graphics.FromImage(output))
            {
                graphics.DrawImageUnscaled(source, Point.Empty);
            }
            var data = output.LockBits(new Rectangle(0, 0, output.Width, output.Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            try
            {
                var bytes = new byte[data.Stride * data.Height];
                Marshal.Copy(data.Scan0, bytes, 0, bytes.Length);
                for (var index = 0; index < bytes.Length; index += 4)
                {
                    var gray = bytes[index] * 0.114 + bytes[index + 1] * 0.587 + bytes[index + 2] * 0.299;
                    var value = (byte)Math.Clamp((gray - 128) * 1.6 + 128, 0, 255);
                    bytes[index] = value;
                    bytes[index + 1] = value;
                    bytes[index + 2] = value;
                }
                Marshal.Copy(bytes, 0, data.Scan0, bytes.Length);
            }
            finally
            {
                output.UnlockBits(data);
            }
            return output;
        }
        catch
        {
            output.Dispose();
            throw;
        }
    }
}
