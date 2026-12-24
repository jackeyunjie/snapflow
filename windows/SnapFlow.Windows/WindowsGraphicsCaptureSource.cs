#if !NETFRAMEWORK
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using Windows.Graphics.Capture;
using Windows.Graphics.DirectX;
using Windows.Graphics.DirectX.Direct3D11;
using WinRT;

namespace SnapFlow.Windows;

public sealed class WindowsGraphicsCaptureSource : IRecordingFrameSource
{
    private static readonly Guid DxgiDeviceId = new("54ec77fa-1377-44e6-8c32-88fd5f44c84c");
    private static readonly Guid GraphicsCaptureItemId = new("79c3f95b-31f7-4ec2-a464-632ef5d30760");
    private static readonly Guid Texture2DId = new("6f15aaf2-d208-4e89-9ab4-489535d34f9c");
    private readonly object sync = new();
    private RecordingOptions? options;
    private Screen? screen;
    private IntPtr device;
    private IntPtr context;
    private IDirect3DDevice? direct3DDevice;
    private GraphicsCaptureItem? item;
    private Direct3D11CaptureFramePool? framePool;
    private GraphicsCaptureSession? session;
    private readonly System.Diagnostics.Stopwatch clock = new();
    private TimeSpan nextFrame;
    private bool stopped;

    public event Action<CapturedFrame>? FrameReady;
    public event Action<Exception>? CaptureFailed;

    public Task StartAsync(RecordingOptions captureOptions)
    {
        RecordingOptionsValidator.Validate(captureOptions);
        options = captureOptions;
        screen = captureOptions.WindowId != 0
            ? Screen.FromHandle(new IntPtr(captureOptions.WindowId))
            : captureOptions.Region is Rectangle region
                ? Screen.FromRectangle(region)
                : Screen.AllScreens[captureOptions.DisplayIndex];
        if (captureOptions.Region is Rectangle selected && !screen.Bounds.Contains(selected))
            throw new RecordingException("INVALID_INPUT", "录制区域必须位于单个显示器内。", 2);
        try
        {
            D3D11Native.CreateDevice(out device, out context);
            var dxgi = D3D11Native.QueryInterface(device, DxgiDeviceId);
            try
            {
                D3D11Native.Check(D3D11Native.CreateDirect3D11DeviceFromDXGIDevice(dxgi, out var abi), "CreateDirect3D11DeviceFromDXGIDevice");
                try { direct3DDevice = MarshalInterface<IDirect3DDevice>.FromAbi(abi); }
                finally { D3D11Native.Release(abi); }
            }
            finally { D3D11Native.Release(dxgi); }
            var interop = GraphicsCaptureItem.As<IGraphicsCaptureItemInterop>();
            var id = GraphicsCaptureItemId;
            IntPtr itemAbi;
            if (captureOptions.WindowId != 0)
            {
                D3D11Native.Check(interop.CreateForWindow(new IntPtr(captureOptions.WindowId), ref id, out itemAbi), "GraphicsCaptureItem.CreateForWindow");
            }
            else
            {
                var monitor = MonitorFromPoint(new NativePoint(screen.Bounds.X + screen.Bounds.Width / 2, screen.Bounds.Y + screen.Bounds.Height / 2), 2);
                D3D11Native.Check(interop.CreateForMonitor(monitor, ref id, out itemAbi), "GraphicsCaptureItem.CreateForMonitor");
            }
            try { item = GraphicsCaptureItem.FromAbi(itemAbi); }
            finally { Marshal.Release(itemAbi); }
            framePool = Direct3D11CaptureFramePool.CreateFreeThreaded(
                direct3DDevice, DirectXPixelFormat.B8G8R8A8UIntNormalized, 2, item.Size);
            framePool.FrameArrived += FrameArrived;
            session = framePool.CreateCaptureSession(item);
            if (OsVersionGate.SupportsWgcCursorProperty)
                session.IsCursorCaptureEnabled = captureOptions.ShowCursor;
            clock.Start();
            session.StartCapture();
            return Task.CompletedTask;
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    private void FrameArrived(Direct3D11CaptureFramePool pool, object args)
    {
        lock (sync)
        {
            if (stopped || options is null || screen is null) return;
            try
            {
                using var frame = pool.TryGetNextFrame();
                if (frame is null) return;
                var elapsed = clock.Elapsed;
                if (elapsed < nextFrame) return;
                nextFrame = elapsed + TimeSpan.FromSeconds(1.0 / options.Fps);
                var access = frame.Surface.As<IDirect3DDxgiInterfaceAccess>();
                var id = Texture2DId;
                D3D11Native.Check(access.GetInterface(ref id, out var texture), "IDirect3DDxgiInterfaceAccess.GetInterface");
                try
                {
                    var bitmap = ReadFrame(texture, frame.ContentSize.Width, frame.ContentSize.Height);
                    FrameReady?.Invoke(new CapturedFrame(bitmap, TimeSpan.Zero));
                }
                finally { D3D11Native.Release(texture); }
            }
            catch (Exception error)
            {
                stopped = true;
                CaptureFailed?.Invoke(error);
            }
        }
    }

    private Bitmap ReadFrame(IntPtr texture, int sourceWidth, int sourceHeight)
    {
        if (sourceWidth < 1 || sourceHeight < 1) throw new RecordingException("CAPTURE_FAILED", "图形捕获帧尺寸无效。");
        var description = D3D11Native.GetTextureDescription(texture);
        var staging = D3D11Native.CreateStagingTexture(device, (int)description.Width, (int)description.Height);
        try
        {
            D3D11Native.CopyResource(context, staging, texture);
            var mapped = D3D11Native.Map(context, staging);
            try
            {
                var crop = CaptureRectangle(sourceWidth, sourceHeight);
                var bitmap = new Bitmap(crop.Width, crop.Height, PixelFormat.Format32bppArgb);
                var data = bitmap.LockBits(new Rectangle(0, 0, crop.Width, crop.Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
                try
                {
                    for (var row = 0; row < crop.Height; row++)
                    {
                        var source = mapped.Data + (crop.Y + row) * (int)mapped.RowPitch + crop.X * 4;
                        var destination = data.Scan0 + row * data.Stride;
                        NativeMemoryCopy(destination, source, (uint)(crop.Width * 4));
                    }
                }
                finally { bitmap.UnlockBits(data); }
                return bitmap;
            }
            finally { D3D11Native.Unmap(context, staging); }
        }
        finally { D3D11Native.Release(staging); }
    }

    private Rectangle CaptureRectangle(int sourceWidth, int sourceHeight)
    {
        if (options!.WindowId != 0) return new Rectangle(0, 0, sourceWidth, sourceHeight);
        var bounds = screen!.Bounds;
        var selected = options!.Region ?? bounds;
        var x = (int)((long)(selected.X - bounds.X) * sourceWidth / bounds.Width);
        var y = (int)((long)(selected.Y - bounds.Y) * sourceHeight / bounds.Height);
        var width = (int)((long)selected.Width * sourceWidth / bounds.Width);
        var height = (int)((long)selected.Height * sourceHeight / bounds.Height);
        x = Compat.Clamp(x, 0, sourceWidth - 1);
        y = Compat.Clamp(y, 0, sourceHeight - 1);
        return new Rectangle(x, y, Compat.Clamp(width, 1, sourceWidth - x), Compat.Clamp(height, 1, sourceHeight - y));
    }

    public Task StopAsync()
    {
        Dispose();
        return Task.CompletedTask;
    }

    public void Dispose()
    {
        lock (sync)
        {
            if (stopped && session is null && framePool is null) return;
            stopped = true;
            try { session?.Dispose(); } catch { }
            try
            {
                if (framePool is not null) framePool.FrameArrived -= FrameArrived;
                framePool?.Dispose();
            }
            catch { }
            session = null;
            framePool = null;
            item = null;
            direct3DDevice = null;
            D3D11Native.Release(context);
            D3D11Native.Release(device);
            context = IntPtr.Zero;
            device = IntPtr.Zero;
        }
    }

    [DllImport("user32.dll")] private static extern IntPtr MonitorFromPoint(NativePoint point, uint flags);
    [DllImport("kernel32.dll", EntryPoint = "RtlMoveMemory")] private static extern void NativeMemoryCopy(IntPtr destination, IntPtr source, uint length);

    [StructLayout(LayoutKind.Sequential)] private struct NativePoint { public int X; public int Y; public NativePoint(int x, int y) { X = x; Y = y; } }

    [ComImport]
    [Guid("3628e81b-3cac-4c60-b7f4-23ce0e0c3356")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IGraphicsCaptureItemInterop
    {
        [PreserveSig] int CreateForWindow(IntPtr window, ref Guid id, out IntPtr result);
        [PreserveSig] int CreateForMonitor(IntPtr monitor, ref Guid id, out IntPtr result);
    }

    [ComImport]
    [Guid("a9b3d012-3df2-4ee3-b8d1-8695f457d3c1")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDirect3DDxgiInterfaceAccess
    {
        [PreserveSig] int GetInterface(ref Guid id, out IntPtr result);
    }
}
#endif
