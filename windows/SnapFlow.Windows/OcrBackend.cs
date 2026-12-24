using System.Drawing.Imaging;

namespace SnapFlow.Windows;

public interface IOcrBackend
{
    string EngineTag { get; }
    string LanguageTag { get; }
    IReadOnlyList<string> AvailableLanguages { get; }
    uint MaxImageDimension { get; }

    Task<string> RecognizeSingleAsync(Bitmap image);
}

public static class OcrBackendFactory
{
    public static bool TryCreate(out IOcrBackend? backend, out string errorCode, out string message)
    {
#if NETFRAMEWORK
        return TesseractOcrBackend.TryCreate(out backend, out errorCode, out message);
#else
        return WinRtOcrBackend.TryCreate(out backend, out errorCode, out message);
#endif
    }

    public static IOcrBackend CreateOrThrow()
    {
        if (TryCreate(out var backend, out var code, out var message) && backend is not null) return backend;
        throw new OcrException(code, message, code == "OCR_UNAVAILABLE" ? 4 : 5);
    }
}
