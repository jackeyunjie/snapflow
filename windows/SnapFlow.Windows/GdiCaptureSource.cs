using System.Diagnostics;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public sealed class GdiCaptureSource : IRecordingFrameSource
{
    private readonly object sync = new();
    private RecordingOptions? options;
    private Rectangle captureRect;
    private CancellationTokenSource? cts;
    private Task? loopTask;
    private bool started;
    private bool stopped;

    public event Action<CapturedFrame>? FrameReady;
    public event Action<Exception>? CaptureFailed;

    public string BackendName => "gdi-timer";

    public static Rectangle ResolveCaptureRect(RecordingOptions options)
    {
        if (options.WindowId != 0)
        {
            if (GetWindowRect(new IntPtr(options.WindowId), out var nativeRect))
            {
                var rect = Rectangle.FromLTRB(nativeRect.Left, nativeRect.Top, nativeRect.Right, nativeRect.Bottom);
                if (rect.Width > 0 && rect.Height > 0) return rect;
            }
        }
        return options.Region ?? Screen.AllScreens[options.DisplayIndex].Bounds;
    }

    public Task StartAsync(RecordingOptions captureOptions)
    {
        RecordingOptionsValidator.Validate(captureOptions);
        lock (sync)
        {
            if (started && !stopped) throw new RecordingException("ALREADY_RECORDING", "GDI 抓帧源已在运行。", 2);
            options = captureOptions;
            captureRect = ResolveCaptureRect(captureOptions);
            if (captureRect.Width < 1 || captureRect.Height < 1)
                throw new RecordingException("INVALID_INPUT", $"GDI 抓帧区域尺寸无效：{captureRect}。", 2);
            started = true;
            stopped = false;
            cts = new CancellationTokenSource();
            loopTask = Task.Run(() => CaptureLoop(cts.Token), cts.Token);
        }
        return Task.CompletedTask;
    }

    private void CaptureLoop(CancellationToken token)
    {
        var sw = Stopwatch.StartNew();
        var frameIntervalTicks = Stopwatch.Frequency / (double)options!.Fps;
        var nextFrameTick = 0.0;
        try
        {
            while (!token.IsCancellationRequested)
            {
                var now = sw.ElapsedTicks;
                if (now < nextFrameTick)
                {
                    var remainingMs = (int)((nextFrameTick - now) * 1000.0 / Stopwatch.Frequency);
                    if (remainingMs > 0)
                    {
                        try { Task.Delay(remainingMs, token).GetAwaiter().GetResult(); }
                        catch (OperationCanceledException) { break; }
                    }
                    if (token.IsCancellationRequested) break;
                    now = sw.ElapsedTicks;
                }

                var bmp = CaptureOneFrame();
                try
                {
                    if (token.IsCancellationRequested) break;
                    FrameReady?.Invoke(new CapturedFrame(bmp, sw.Elapsed));
                    bmp = null!;
                }
                finally
                {
                    bmp?.Dispose();
                }
                nextFrameTick = Math.Max(nextFrameTick + frameIntervalTicks, now + frameIntervalTicks * 0.5);
            }
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            if (!token.IsCancellationRequested) CaptureFailed?.Invoke(ex);
        }
    }

    private Bitmap CaptureOneFrame()
    {
        var bmp = new Bitmap(captureRect.Width, captureRect.Height, PixelFormat.Format32bppArgb);
        try
        {
            using var g = Graphics.FromImage(bmp);
            g.CopyFromScreen(captureRect.X, captureRect.Y, 0, 0, captureRect.Size, CopyPixelOperation.SourceCopy);
            return bmp;
        }
        catch
        {
            bmp.Dispose();
            throw;
        }
    }

    public async Task StopAsync()
    {
        Task? task;
        lock (sync)
        {
            if (!started) return;
            stopped = true;
            cts?.Cancel();
            task = loopTask;
        }
        if (task is not null)
        {
            try { await task.ConfigureAwait(false); } catch { }
        }
        lock (sync)
        {
            cts?.Dispose();
            cts = null;
            loopTask = null;
        }
    }

    public void Dispose()
    {
        StopAsync().GetAwaiter().GetResult();
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr hWnd, out NativeRect lpRect);
}
