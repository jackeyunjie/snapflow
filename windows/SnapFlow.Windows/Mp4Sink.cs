using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public sealed class Mp4Sink : IRecordingSink
{
    private readonly string path;
    private readonly int fps;
    private readonly object sync = new();
    private readonly object videoLock = new();
    private readonly object audioLock = new();
    private IntPtr sink;
    private int stream;
    private int audioStream;
    private readonly RecordingAudioMode audioMode;
    private bool started;
    private bool ended;

    public int FrameCount { get; private set; }
    public int DroppedFrames => 0;
    public int AudioFrameCount { get; private set; }
    public int DroppedAudioFrames => 0;
    public int Width { get; }
    public int Height { get; }

    public Mp4Sink(string outputPath, int width, int height, int framesPerSecond, RecordingAudioMode recordingAudioMode)
    {
        path = outputPath;
        Width = Math.Max(2, width - width % 2);
        Height = Math.Max(2, height - height % 2);
        fps = framesPerSecond;
        audioMode = recordingAudioMode;
        MediaFoundationNative.InitializeCom();
        MediaFoundationNative.Check(MediaFoundationNative.MFStartup(0x20070), "MFStartup");
        try { Initialize(); }
        catch
        {
            Release();
            MediaFoundationNative.MFShutdown();
            throw;
        }
    }

    private void Initialize()
    {
        MediaFoundationNative.Check(MediaFoundationNative.MFCreateAttributes(out var attributes, 1), "MFCreateAttributes");
        try
        {
            MediaFoundationNative.SetUInt32(attributes, MediaFoundationNative.ReadWriteEnableHardwareTransforms, 1);
            MediaFoundationNative.Check(MediaFoundationNative.MFCreateSinkWriterFromURL(path, IntPtr.Zero, attributes, out sink), "MFCreateSinkWriterFromURL");
        }
        finally { MediaFoundationNative.Release(attributes); }
        var output = CreateVideoType(MediaFoundationNative.VideoFormatH264);
        try { stream = MediaFoundationNative.AddStream(sink, output); }
        finally { MediaFoundationNative.Release(output); }
        var input = CreateVideoType(MediaFoundationNative.VideoFormatNv12);
        try { MediaFoundationNative.SetInputMediaType(sink, stream, input); }
        finally { MediaFoundationNative.Release(input); }
        if (audioMode != RecordingAudioMode.None) InitializeAudio();
        MediaFoundationNative.BeginWriting(sink);
        started = true;
    }

    private void InitializeAudio()
    {
        try
        {
            var output = CreateAudioType(MediaFoundationNative.AudioFormatAac);
            try { audioStream = MediaFoundationNative.AddStream(sink, output); }
            finally { MediaFoundationNative.Release(output); }
            var input = CreateAudioType(MediaFoundationNative.AudioFormatPcm);
            try { MediaFoundationNative.SetInputMediaType(sink, audioStream, input); }
            finally { MediaFoundationNative.Release(input); }
        }
        catch (RecordingException error) { throw AudioEncodingError(error); }
    }

    private static RecordingException AudioEncodingError(RecordingException error) =>
        error.Code == "ENCODING_FAILED"
            ? new RecordingException("AUDIO_ENCODING_FAILED", $"AAC 音频编码失败：{error.Message}")
            : error;

    private IntPtr CreateAudioType(Guid subtype)
    {
        MediaFoundationNative.Check(MediaFoundationNative.MFCreateMediaType(out var type), "MFCreateMediaType");
        try
        {
            MediaFoundationNative.SetGuid(type, MediaFoundationNative.MtMajorType, MediaFoundationNative.MediaTypeAudio);
            MediaFoundationNative.SetGuid(type, MediaFoundationNative.MtSubtype, subtype);
            MediaFoundationNative.SetUInt32(type, MediaFoundationNative.AudioNumChannels, 2);
            MediaFoundationNative.SetUInt32(type, MediaFoundationNative.AudioSamplesPerSecond, 48_000);
            if (subtype == MediaFoundationNative.AudioFormatAac)
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.MtAverageBitrate, 192_000);
            else
            {
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.AudioBitsPerSample, 16);
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.AudioBlockAlignment, 4);
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.AudioAverageBytesPerSecond, 192_000);
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.MtAllSamplesIndependent, 1);
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.MtFixedSizeSamples, 1);
            }
            return type;
        }
        catch
        {
            MediaFoundationNative.Release(type);
            throw;
        }
    }

    private IntPtr CreateVideoType(Guid subtype)
    {
        MediaFoundationNative.Check(MediaFoundationNative.MFCreateMediaType(out var type), "MFCreateMediaType");
        try
        {
            MediaFoundationNative.SetGuid(type, MediaFoundationNative.MtMajorType, MediaFoundationNative.MediaTypeVideo);
            MediaFoundationNative.SetGuid(type, MediaFoundationNative.MtSubtype, subtype);
            MediaFoundationNative.SetUInt64(type, MediaFoundationNative.MtFrameSize, ((ulong)Width << 32) | (uint)Height);
            MediaFoundationNative.SetUInt64(type, MediaFoundationNative.MtFrameRate, ((ulong)fps << 32) | 1u);
            MediaFoundationNative.SetUInt64(type, MediaFoundationNative.MtPixelAspectRatio, (1UL << 32) | 1u);
            MediaFoundationNative.SetUInt32(type, MediaFoundationNative.MtInterlaceMode, 2);
            if (subtype == MediaFoundationNative.VideoFormatRgb32)
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.MtDefaultStride, (uint)(Width * 4));
            if (subtype == MediaFoundationNative.VideoFormatH264)
            {
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.MtAverageBitrate,
                    (uint)Compat.Clamp((double)Width * Height * fps * 0.12, 1_000_000, 20_000_000));
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.MtMpeg2Profile, 77);
            }
            else
            {
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.MtAllSamplesIndependent, 1);
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.MtFixedSizeSamples, 1);
                MediaFoundationNative.SetUInt32(type, MediaFoundationNative.MtSampleSize,
                    (uint)(subtype == MediaFoundationNative.VideoFormatNv12 ? Width * Height * 3 / 2 : Width * Height * 4));
            }
            return type;
        }
        catch
        {
            MediaFoundationNative.Release(type);
            throw;
        }
    }

    public Task AppendAudioAsync(PcmAudioFrame frame)
    {
        lock (audioLock)
        {
            lock (sync)
            {
                if (!started || ended || audioMode == RecordingAudioMode.None) return Task.CompletedTask;
            }
            try
            {
                MediaFoundationNative.Check(MediaFoundationNative.MFCreateSample(out var sample), "MFCreateSample");
                MediaFoundationNative.Check(MediaFoundationNative.MFCreateMemoryBuffer((uint)frame.Samples.Length, out var buffer), "MFCreateMemoryBuffer");
                try
                {
                    var data = MediaFoundationNative.LockBuffer(buffer, frame.Samples.Length);
                    try { Marshal.Copy(frame.Samples, 0, data, frame.Samples.Length); }
                    finally { MediaFoundationNative.UnlockBuffer(buffer); }
                    MediaFoundationNative.SetBufferLength(buffer, frame.Samples.Length);
                    MediaFoundationNative.AddBuffer(sample, buffer);
                    MediaFoundationNative.SetSampleTime(sample, frame.Timestamp.Ticks);
                    MediaFoundationNative.SetSampleDuration(sample, frame.Duration.Ticks);
                    MediaFoundationNative.WriteSample(sink, audioStream, sample);
                    AudioFrameCount++;
                }
                finally
                {
                    MediaFoundationNative.Release(buffer);
                    MediaFoundationNative.Release(sample);
                }
            }
            catch (RecordingException error) { throw AudioEncodingError(error); }
        }
        return Task.CompletedTask;
    }

    public Task AppendAsync(CapturedFrame frame)
    {
        lock (videoLock)
        {
            lock (sync)
            {
                if (!started || ended) return Task.CompletedTask;
            }
            using var scaled = Scale(frame.Image);
            Write(scaled, frame.Timestamp);
            FrameCount++;
        }
        return Task.CompletedTask;
    }

    private Bitmap Scale(Bitmap source)
    {
        var output = new Bitmap(Width, Height, PixelFormat.Format32bppArgb);
        using var graphics = Graphics.FromImage(output);
        graphics.Clear(Color.Black);
        graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
        graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
        var fit = VideoFrameMath.ComputeFitRectangle(source.Width, source.Height, Width, Height);
        if (!fit.IsEmpty) graphics.DrawImage(source, fit);
        return output;
    }

    private void Write(Bitmap bitmap, TimeSpan timestamp)
    {
        var pixels = ToNv12(bitmap);
        MediaFoundationNative.Check(MediaFoundationNative.MFCreateSample(out var sample), "MFCreateSample");
        MediaFoundationNative.Check(MediaFoundationNative.MFCreateMemoryBuffer((uint)pixels.Length, out var buffer), "MFCreateMemoryBuffer");
        try
        {
            var data = MediaFoundationNative.LockBuffer(buffer, pixels.Length);
            try { Marshal.Copy(pixels, 0, data, pixels.Length); }
            finally { MediaFoundationNative.UnlockBuffer(buffer); }
            MediaFoundationNative.SetBufferLength(buffer, pixels.Length);
            MediaFoundationNative.AddBuffer(sample, buffer);
            MediaFoundationNative.SetSampleTime(sample, timestamp.Ticks);
            MediaFoundationNative.SetSampleDuration(sample, TimeSpan.FromSeconds(1.0 / fps).Ticks);
            MediaFoundationNative.WriteSample(sink, stream, sample);
        }
        finally
        {
            MediaFoundationNative.Release(buffer);
            MediaFoundationNative.Release(sample);
        }
    }

    private byte[] ToNv12(Bitmap bitmap)
    {
        var ySize = Width * Height;
        var pixels = new byte[ySize * 3 / 2];
        var bits = bitmap.LockBits(new Rectangle(0, 0, Width, Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            var source = new byte[bits.Stride * Height];
            Marshal.Copy(bits.Scan0, source, 0, source.Length);
            for (var y = 0; y < Height; y++)
            for (var x = 0; x < Width; x++)
            {
                var offset = y * bits.Stride + x * 4;
                var blue = source[offset];
                var green = source[offset + 1];
                var red = source[offset + 2];
                pixels[y * Width + x] = (byte)Compat.Clamp(((66 * red + 129 * green + 25 * blue + 128) >> 8) + 16, 0, 255);
            }
            for (var y = 0; y < Height; y += 2)
            for (var x = 0; x < Width; x += 2)
            {
                int red = 0, green = 0, blue = 0;
                for (var dy = 0; dy < 2; dy++)
                for (var dx = 0; dx < 2; dx++)
                {
                    var offset = (y + dy) * bits.Stride + (x + dx) * 4;
                    blue += source[offset];
                    green += source[offset + 1];
                    red += source[offset + 2];
                }
                red /= 4;
                green /= 4;
                blue /= 4;
                var uv = ySize + y / 2 * Width + x;
                pixels[uv] = (byte)Compat.Clamp(((-38 * red - 74 * green + 112 * blue + 128) >> 8) + 128, 0, 255);
                pixels[uv + 1] = (byte)Compat.Clamp(((112 * red - 94 * green - 18 * blue + 128) >> 8) + 128, 0, 255);
            }
        }
        finally { bitmap.UnlockBits(bits); }
        return pixels;
    }

    public Task CompleteAsync()
    {
        lock (sync)
        {
            if (ended) return Task.CompletedTask;
            ended = true;
        }
        lock (videoLock) { }
        lock (audioLock) { }
        lock (sync)
        {
            if (started && FrameCount > 0) MediaFoundationNative.Finalize(sink);
            Release();
            MediaFoundationNative.MFShutdown();
        }
        return Task.CompletedTask;
    }

    public Task AbortAsync()
    {
        lock (sync)
        {
            if (ended) return Task.CompletedTask;
            ended = true;
        }
        lock (videoLock) { }
        lock (audioLock) { }
        lock (sync)
        {
            Release();
            MediaFoundationNative.MFShutdown();
        }
        return Task.CompletedTask;
    }

    private void Release()
    {
        MediaFoundationNative.Release(sink);
        sink = IntPtr.Zero;
        started = false;
    }
}
