using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public sealed class GifSink : IRecordingSink
{
    private readonly string path;
    private readonly int fps;
    private readonly Queue<CapturedFrame> queue = new();
    private readonly SemaphoreSlim signal = new(0);
    private readonly object sync = new();
    private readonly Task worker;
    private FileStream? stream;
    private bool finishing;
    private bool cancelled;
    private TimeSpan? previousTimestamp;
    private Exception? failure;

    public int FrameCount { get; private set; }
    public int DroppedFrames { get; private set; }
    public int AudioFrameCount => 0;
    public int DroppedAudioFrames => 0;
    public int Width { get; }
    public int Height { get; }

    public GifSink(string outputPath, int sourceWidth, int sourceHeight, int framesPerSecond, int maximumWidth)
    {
        path = outputPath;
        fps = framesPerSecond;
        Width = Math.Max(2, Math.Min(maximumWidth, sourceWidth));
        Height = Math.Max(2, (int)Math.Round((double)Width * sourceHeight / sourceWidth));
        stream = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        WriteHeader();
        worker = Task.Run(ProcessQueue);
    }

    public Task AppendAsync(CapturedFrame frame)
    {
        lock (sync)
        {
            if (finishing || cancelled) return Task.CompletedTask;
            if (queue.Count >= 4)
            {
                queue.Dequeue().Dispose();
                DroppedFrames++;
            }
            queue.Enqueue(new CapturedFrame(new Bitmap(frame.Image), frame.Timestamp));
            signal.Release();
        }
        return Task.CompletedTask;
    }

    private async Task ProcessQueue()
    {
        try
        {
            while (true)
            {
                await signal.WaitAsync();
                CapturedFrame? frame = null;
                lock (sync)
                {
                    if (queue.Count > 0) frame = queue.Dequeue();
                    else if (finishing || cancelled) break;
                }
                if (frame is null) continue;
                using (frame) WriteFrame(frame);
            }
        }
        catch (Exception error) { failure = error; }
    }

    private void WriteHeader()
    {
        var header = System.Text.Encoding.ASCII.GetBytes("GIF89a");
        Compat.WriteBytes(stream!, header);
        WriteUInt16(Width);
        WriteUInt16(Height);
        stream!.WriteByte(0xf7);
        stream!.WriteByte(0);
        stream!.WriteByte(0);
        for (var index = 0; index < 256; index++)
        {
            stream!.WriteByte((byte)(((index >> 5) & 7) * 255 / 7));
            stream!.WriteByte((byte)(((index >> 2) & 7) * 255 / 7));
            stream!.WriteByte((byte)((index & 3) * 255 / 3));
        }
        Compat.WriteBytes(stream!, new byte[] { 0x21, 0xff, 0x0b });
        Compat.WriteBytes(stream!, System.Text.Encoding.ASCII.GetBytes("NETSCAPE2.0"));
        Compat.WriteBytes(stream!, new byte[] { 3, 1, 0, 0, 0 });
    }

    private void WriteFrame(CapturedFrame frame)
    {
        using var scaled = Scale(frame.Image);
        var delay = previousTimestamp is null
            ? Math.Max(1, (int)Math.Round(100.0 / fps))
            : Compat.Clamp((int)Math.Round((frame.Timestamp - previousTimestamp.Value).TotalSeconds * 100), 1, 65535);
        previousTimestamp = frame.Timestamp;
        Compat.WriteBytes(stream!, new byte[] { 0x21, 0xf9, 4, 4 });
        WriteUInt16(delay);
        stream!.WriteByte(0);
        stream!.WriteByte(0);
        stream!.WriteByte(0x2c);
        WriteUInt16(0);
        WriteUInt16(0);
        WriteUInt16(Width);
        WriteUInt16(Height);
        stream!.WriteByte(0);
        GifLzwEncoder.Encode(Quantize(scaled), stream);
        FrameCount++;
    }

    private Bitmap Scale(Bitmap source)
    {
        var output = new Bitmap(Width, Height, PixelFormat.Format32bppArgb);
        using var graphics = Graphics.FromImage(output);
        graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
        graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
        graphics.DrawImage(source, new Rectangle(0, 0, Width, Height));
        return output;
    }

    private static byte[] Quantize(Bitmap bitmap)
    {
        var data = bitmap.LockBits(new Rectangle(0, 0, bitmap.Width, bitmap.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            var pixels = new byte[data.Stride * data.Height];
            Marshal.Copy(data.Scan0, pixels, 0, pixels.Length);
            var indices = new byte[bitmap.Width * bitmap.Height];
            for (var y = 0; y < bitmap.Height; y++)
            for (var x = 0; x < bitmap.Width; x++)
            {
                var offset = y * data.Stride + x * 4;
                var red = (pixels[offset + 2] * 7 + 127) / 255;
                var green = (pixels[offset + 1] * 7 + 127) / 255;
                var blue = (pixels[offset] * 3 + 127) / 255;
                indices[y * bitmap.Width + x] = (byte)(red << 5 | green << 2 | blue);
            }
            return indices;
        }
        finally { bitmap.UnlockBits(data); }
    }

    private void WriteUInt16(int value)
    {
        stream!.WriteByte((byte)value);
        stream!.WriteByte((byte)(value >> 8));
    }

    public async Task CompleteAsync()
    {
        lock (sync)
        {
            if (finishing) return;
            finishing = true;
            signal.Release();
        }
        await worker;
        if (failure is not null) throw new RecordingException("ENCODING_FAILED", $"GIF 编码失败：{failure.Message}");
        stream!.WriteByte(0x3b);
        stream.Flush();
        stream.Dispose();
        stream = null;
        signal.Dispose();
    }

    public async Task AbortAsync()
    {
        lock (sync)
        {
            if (cancelled) return;
            cancelled = true;
            while (queue.Count > 0) queue.Dequeue().Dispose();
            signal.Release();
        }
        await worker;
        if (stream is not null)
        {
            stream.Dispose();
            stream = null;
        }
        signal.Dispose();
    }
}
