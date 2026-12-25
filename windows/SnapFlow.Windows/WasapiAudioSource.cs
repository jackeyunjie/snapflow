using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public sealed class WasapiAudioSource : IDisposable
{
    private readonly Func<TimeSpan> recordingClock;
    private CancellationTokenSource? cancellation;
    private Task? captureTask;
    private TaskCompletionSource ready = new(TaskCreationOptions.RunContinuationsAsynchronously);

    public event Action<PcmAudioFrame>? SamplesReady;
    public event Action<Exception>? CaptureFailed;

    public WasapiAudioSource(Func<TimeSpan> recordingClock) => this.recordingClock = recordingClock;

    public async Task StartAsync(RecordingAudioMode mode)
    {
        if (mode is not (RecordingAudioMode.System or RecordingAudioMode.Microphone))
            throw new RecordingException("INVALID_INPUT", "单个音频源只支持 system 或 microphone。", 2);
        cancellation = new CancellationTokenSource();
        ready = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        captureTask = Task.Run(() => Capture(mode, cancellation.Token));
        await ready.Task;
    }

    private void Capture(RecordingAudioMode mode, CancellationToken token)
    {
        MMDeviceEnumerator? enumerator = null;
        var device = IntPtr.Zero;
        var client = IntPtr.Zero;
        var capture = IntPtr.Zero;
        var format = IntPtr.Zero;
        var started = false;
        try
        {
            MediaFoundationNative.InitializeCom();
            enumerator = new MMDeviceEnumerator();
            var manager = (IMMDeviceEnumerator)enumerator;
            var flow = mode == RecordingAudioMode.System ? DataFlow.Render : DataFlow.Capture;
            var result = manager.GetDefaultAudioEndpoint(flow, DeviceRole.Multimedia, out device);
            if (result < 0) throw new RecordingException("AUDIO_DEVICE_UNAVAILABLE", mode == RecordingAudioMode.System
                ? "没有可用的默认播放设备，无法录制系统声音。"
                : "没有可用的默认录音设备，无法录制麦克风。");
            var deviceId = new Guid("d666063f-1587-4e43-81f1-b948e807363f");
            var queriedDevice = D3D11Native.QueryInterface(device, deviceId);
            WasapiNative.Release(device);
            device = queriedDevice;
            client = WasapiNative.Activate(device);
            if (client.ToInt64() < 0x10000) throw new InvalidOperationException($"Invalid WASAPI pointers: device=0x{device.ToInt64():X}, client=0x{client.ToInt64():X}");
            format = WasapiNative.GetMixFormat(client);
            var info = Marshal.PtrToStructure<WaveFormatExtensible>(format).ToInfo();
            WasapiNative.Initialize(client, mode == RecordingAudioMode.System, format);
            capture = WasapiNative.GetCaptureClient(client);
            WasapiNative.Start(client);
            started = true;
            var loopStart = recordingClock();
            long emittedFrames = 0;
            ready.TrySetResult();
            while (!token.IsCancellationRequested)
            {
                Thread.Sleep(10);
                var packet = WasapiNative.GetNextPacketSize(capture);
                while (packet > 0 && !token.IsCancellationRequested)
                {
                    WasapiNative.GetBuffer(capture, out var data, out var frames, out var flags);
                    try
                    {
                        var audio = AudioPcmConverter.Convert(data, frames, (flags & WasapiNative.Silent) != 0, info, recordingClock());
                        emittedFrames += audio.Samples.Length / 4;
                        SamplesReady?.Invoke(audio);
                    }
                    finally { WasapiNative.ReleaseBuffer(capture, frames); }
                    packet = WasapiNative.GetNextPacketSize(capture);
                }

                if (!token.IsCancellationRequested)
                {
                    var elapsedSec = (recordingClock() - loopStart).TotalSeconds;
                    var expectedFrames = (long)(elapsedSec * 48000.0);
                    var fill = AudioFrameQueue.ComputeSilenceFillFrames(expectedFrames, emittedFrames);
                    if (fill > 0)
                    {
                        var silentPcm = new PcmAudioFrame(new byte[fill * 4], recordingClock(), TimeSpan.FromSeconds(fill / 48000.0), 48000, 2);
                        emittedFrames += fill;
                        SamplesReady?.Invoke(silentPcm);
                    }
                }
            }
        }
        catch (Exception error)
        {
            if (!ready.Task.IsCompleted) ready.TrySetException(error);
            else CaptureFailed?.Invoke(error);
        }
        finally
        {
            if (started)
            {
                try { WasapiNative.Stop(client); } catch { }
            }
            if (format != IntPtr.Zero) Marshal.FreeCoTaskMem(format);
            WasapiNative.Release(capture);
            WasapiNative.Release(client);
            WasapiNative.Release(device);
            if (enumerator is not null) Marshal.ReleaseComObject(enumerator);
        }
    }

    public async Task StopAsync()
    {
        if (cancellation is not null) cancellation.Cancel();
        if (captureTask is not null)
        {
            try { await captureTask; } catch { }
        }
        captureTask = null;
        cancellation?.Dispose();
        cancellation = null;
    }

    public void Dispose() => StopAsync().GetAwaiter().GetResult();
}
