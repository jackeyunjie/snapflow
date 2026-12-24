#if !NETFRAMEWORK
using Windows.Globalization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;
using System.Drawing.Imaging;

namespace SnapFlow.Windows;

internal sealed class WinRtOcrBackend : IOcrBackend
{
    private readonly OcrEngine engine;

    public string EngineTag => "winrt";
    public string LanguageTag { get; }
    public IReadOnlyList<string> AvailableLanguages { get; }
    public uint MaxImageDimension => OcrEngine.MaxImageDimension;

    private WinRtOcrBackend(OcrEngine engine, IReadOnlyList<string> languages)
    {
        this.engine = engine;
        LanguageTag = engine.RecognizerLanguage?.LanguageTag ?? "";
        AvailableLanguages = languages;
    }

    public static bool TryCreate(out IOcrBackend? backend, out string errorCode, out string message)
    {
        backend = null;
        errorCode = "";
        message = "";
        try
        {
            var languages = OcrEngine.AvailableRecognizerLanguages.Select(l => l.LanguageTag).OrderBy(x => x).ToArray();
            var engine = OcrEngine.TryCreateFromLanguage(new Language("zh-Hans-CN")) ?? OcrEngine.TryCreateFromLanguage(new Language("en-US"));
            if (engine is null)
            {
                errorCode = "OCR_UNAVAILABLE";
                message = "未安装中文（简体）或英文 Windows OCR 语言包。";
                return false;
            }
            backend = new WinRtOcrBackend(engine, languages);
            return true;
        }
        catch (Exception ex)
        {
            errorCode = "OCR_FAILED";
            message = $"无法初始化本机 OCR 引擎：{ex.Message}";
            return false;
        }
    }

    public async Task<string> RecognizeSingleAsync(Bitmap image)
    {
        using var software = await DecodeAsync(image);
        var result = await engine.RecognizeAsync(software);
        return result.Text?.Trim() ?? "";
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

    public static async Task<Dictionary<string, object?>> ProbeAsync()
    {
        var sw = System.Diagnostics.Stopwatch.StartNew();
        try
        {
            if (!TryCreate(out var backend, out _, out var reason) || backend is null)
                return new Dictionary<string, object?> { ["ok"] = false, ["engine"] = "winrt", ["error"] = reason, ["ms"] = (int)sw.ElapsedMilliseconds };
            using var bmp = new Bitmap(240, 80, PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(bmp))
            {
                g.Clear(Color.White);
                using var font = new Font("Arial", 40f, FontStyle.Bold, GraphicsUnit.Pixel);
                using var brush = new SolidBrush(Color.Black);
                g.DrawString("123", font, brush, 20f, 14f);
            }
            var text = await backend.RecognizeSingleAsync(bmp);
            return new Dictionary<string, object?>
            {
                ["ok"] = text.Length > 0,
                ["engine"] = backend.EngineTag,
                ["engineLanguage"] = backend.LanguageTag,
                ["availableLanguages"] = backend.AvailableLanguages,
                ["maxImageDimension"] = backend.MaxImageDimension,
                ["recognizedTextSample"] = text,
                ["characters"] = text.Length,
                ["ms"] = (int)sw.ElapsedMilliseconds
            };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["engine"] = "winrt", ["error"] = ex.Message, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
    }
}
#endif
