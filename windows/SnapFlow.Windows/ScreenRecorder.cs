namespace SnapFlow.Windows;

public enum RecordingState
{
    Idle,
    Preparing,
    Recording,
    Stopping,
    Cancelled,
    Failed,
    Finished
}

public sealed class ScreenRecorder : IRecordingSession
{
    private readonly object sync = new();
    private readonly SemaphoreSlim terminalGate = new(1, 1);
    private readonly TaskCompletionSource<RecordingDescriptor> completion = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly System.Diagnostics.Stopwatch clock = new();
    private IRecordingFrameSource? source;
    private WasapiAudioSource? audioSource;
    private WasapiAudioSource? microphoneSource;
    private AudioMixer? audioMixer;
    private AudioFrameQueue? audioQueue;
    private IRecordingSink? sink;
    private MediaOutput? output;
    private RecordingOptions? options;
    private int generation;
    private bool terminalStarted;

    public RecordingState State { get; private set; } = RecordingState.Idle;
    public TimeSpan Elapsed => clock.Elapsed;
    public Task<RecordingDescriptor> Completion => completion.Task;

    public async Task StartAsync(RecordingOptions recordingOptions, string outputPath, bool overwrite)
    {
        RecordingOptionsValidator.Validate(recordingOptions);
        lock (sync)
        {
            if (State is RecordingState.Preparing or RecordingState.Recording or RecordingState.Stopping)
                throw new RecordingException("ALREADY_RECORDING", "已有录制任务，请先停止或取消。", 2);
            generation++;
            terminalStarted = false;
            State = RecordingState.Preparing;
            options = recordingOptions;
            output = new MediaOutput(outputPath, RecordingOptionsValidator.Extension(recordingOptions.Format), overwrite);
        }
        try
        {
            var frameSize = GdiCaptureSource.ResolveCaptureRect(recordingOptions).Size;
            var mp4Width = recordingOptions.OutputWidth > 0 ? recordingOptions.OutputWidth : frameSize.Width;
            var mp4Height = recordingOptions.OutputHeight > 0 ? recordingOptions.OutputHeight : frameSize.Height;
            sink = recordingOptions.Format switch
            {
                RecordingFormat.Mp4 => new Mp4Sink(output!.TemporaryPath, mp4Width, mp4Height, recordingOptions.Fps, recordingOptions.AudioMode),
                RecordingFormat.Gif => new GifSink(output!.TemporaryPath, frameSize.Width, frameSize.Height, recordingOptions.Fps, recordingOptions.MaxWidth),
                _ => throw new RecordingException("INVALID_INPUT", "不支持的录制格式。", 2)
            };
            if (recordingOptions.AudioMode != RecordingAudioMode.None)
            {
                audioQueue = new AudioFrameQueue(frame => ((Mp4Sink)sink).AppendAudioAsync(frame));
                if (recordingOptions.AudioMode == RecordingAudioMode.Mix)
                {
                    audioMixer = new AudioMixer(AudioReady);
                    audioSource = new WasapiAudioSource(() => clock.Elapsed);
                    audioSource.SamplesReady += SystemMixReady;
                    audioSource.CaptureFailed += CaptureFailed;
                    microphoneSource = new WasapiAudioSource(() => clock.Elapsed);
                    microphoneSource.SamplesReady += MicrophoneMixReady;
                    microphoneSource.CaptureFailed += CaptureFailed;
                    await audioSource.StartAsync(RecordingAudioMode.System);
                    await microphoneSource.StartAsync(RecordingAudioMode.Microphone);
                }
                else
                {
                    audioSource = new WasapiAudioSource(() => clock.Elapsed);
                    audioSource.SamplesReady += AudioReady;
                    audioSource.CaptureFailed += CaptureFailed;
                    await audioSource.StartAsync(recordingOptions.AudioMode);
                }
            }
            source = CreateFrameSource();
            source.FrameReady += FrameReady;
            source.CaptureFailed += CaptureFailed;
            await source.StartAsync(recordingOptions);
            lock (sync)
            {
                if (State == RecordingState.Cancelled) throw new TaskCanceledException("录制已取消。");
                State = RecordingState.Recording;
                clock.Restart();
            }
            _ = AutoStop(generation);
        }
        catch (Exception error)
        {
            await AbortResources();
            State = error is TaskCanceledException ? RecordingState.Cancelled : RecordingState.Failed;
            if (error is TaskCanceledException) completion.TrySetCanceled();
            else completion.TrySetException(error);
            throw;
        }
    }

    private static IRecordingFrameSource CreateFrameSource()
    {
#if NETFRAMEWORK
        return new GdiCaptureSource();
#else
        return OsVersionGate.UseGdiCaptureSource ? new GdiCaptureSource() : new WindowsGraphicsCaptureSource();
#endif
    }

    private void FrameReady(CapturedFrame frame)
    {
        try
        {
            if (State != RecordingState.Recording || sink is null || options is null) return;
            frame.Timestamp = clock.Elapsed;
            sink.AppendAsync(frame).GetAwaiter().GetResult();
            if (frame.Timestamp.TotalSeconds >= options.DurationSeconds) _ = Task.Run(StopAsync);
        }
        catch (Exception error) { CaptureFailed(error); }
        finally { frame.Dispose(); }
    }

    private void AudioReady(PcmAudioFrame frame)
    {
        if (State == RecordingState.Recording) audioQueue?.Enqueue(frame);
    }

    private void SystemMixReady(PcmAudioFrame frame) => audioMixer?.AddSystem(frame);
    private void MicrophoneMixReady(PcmAudioFrame frame) => audioMixer?.AddMicrophone(frame);

    private void CaptureFailed(Exception error)
    {
        if (terminalStarted) return;
        _ = Task.Run(() => FinishAsync(error));
    }

    private async Task AutoStop(int token)
    {
        if (options is null) return;
        await Task.Delay(TimeSpan.FromSeconds(options.DurationSeconds));
        if (token == generation && State == RecordingState.Recording) await StopAsync();
    }

    public async Task<RecordingDescriptor> StopAsync()
    {
        await FinishAsync(null);
        return await Completion;
    }

    private async Task FinishAsync(Exception? captureError)
    {
        lock (sync)
        {
            if (terminalStarted) return;
            if (State is RecordingState.Idle or RecordingState.Cancelled) return;
            terminalStarted = true;
            State = RecordingState.Stopping;
        }
        await terminalGate.WaitAsync();
        try
        {
            clock.Stop();
            if (source is not null)
            {
                source.FrameReady -= FrameReady;
                source.CaptureFailed -= CaptureFailed;
                await source.StopAsync();
            }
            if (audioSource is not null)
            {
                audioSource.SamplesReady -= AudioReady;
                audioSource.SamplesReady -= SystemMixReady;
                audioSource.CaptureFailed -= CaptureFailed;
                await audioSource.StopAsync();
                audioSource = null;
            }
            if (microphoneSource is not null)
            {
                microphoneSource.SamplesReady -= MicrophoneMixReady;
                microphoneSource.CaptureFailed -= CaptureFailed;
                await microphoneSource.StopAsync();
                microphoneSource = null;
            }
            if (audioMixer is not null) audioMixer.Flush();
            if (audioQueue is not null)
            {
                try { await audioQueue.CompleteAsync(); }
                catch (Exception error) { captureError ??= error; }
            }
            if (sink is not null) await sink.CompleteAsync();
            if (captureError is not null && sink is not null && sink.FrameCount > 0 && output is not null && options is not null)
            {
                var partial = output.Publish(options.Format, sink.Width, sink.Height, Elapsed.TotalSeconds, sink.FrameCount, sink.DroppedFrames, options.AudioMode, sink.AudioFrameCount, audioQueue?.DroppedFrames ?? 0);
                State = RecordingState.Failed;
                var partialError = new RecordingException("PARTIAL_OUTPUT", $"录制中断：{captureError.Message}。已保留可解码片段：{partial.Path}");
                completion.TrySetException(partialError);
                throw partialError;
            }
            if (captureError is not null) throw captureError;
            if (sink is null || sink.FrameCount == 0) throw new RecordingException("NO_FRAMES", "没有收到可录制的画面，未生成视频。", 4);
            if (output is null || options is null) throw new RecordingException("ENCODING_FAILED", "录制输出未初始化。");
            var descriptor = output.Publish(options.Format, sink.Width, sink.Height, Elapsed.TotalSeconds, sink.FrameCount, sink.DroppedFrames, options.AudioMode, sink.AudioFrameCount, audioQueue?.DroppedFrames ?? 0);
            State = RecordingState.Finished;
            completion.TrySetResult(descriptor);
        }
        catch (Exception error)
        {
            output?.Abort();
            State = RecordingState.Failed;
            completion.TrySetException(error);
            if (captureError is null) throw;
        }
        finally { terminalGate.Release(); }
    }

    public async Task CancelAsync()
    {
        lock (sync)
        {
            if (terminalStarted || State is RecordingState.Finished or RecordingState.Failed or RecordingState.Cancelled) return;
            terminalStarted = true;
            State = RecordingState.Cancelled;
            clock.Stop();
        }
        await AbortResources();
        completion.TrySetCanceled();
    }

    private async Task AbortResources()
    {
        if (audioSource is not null)
        {
            audioSource.SamplesReady -= AudioReady;
            audioSource.SamplesReady -= SystemMixReady;
            audioSource.CaptureFailed -= CaptureFailed;
            await audioSource.StopAsync();
            audioSource = null;
        }
        if (microphoneSource is not null)
        {
            microphoneSource.SamplesReady -= MicrophoneMixReady;
            microphoneSource.CaptureFailed -= CaptureFailed;
            await microphoneSource.StopAsync();
            microphoneSource = null;
        }
        if (audioQueue is not null) await audioQueue.AbortAsync();
        if (source is not null)
        {
            source.FrameReady -= FrameReady;
            source.CaptureFailed -= CaptureFailed;
            await source.StopAsync();
            source = null;
        }
        if (sink is not null)
        {
            await sink.AbortAsync();
            sink = null;
        }
        output?.Abort();
    }

    public void Dispose()
    {
        if (State is RecordingState.Preparing or RecordingState.Recording) CancelAsync().GetAwaiter().GetResult();
        source?.Dispose();
        terminalGate.Dispose();
    }
}
