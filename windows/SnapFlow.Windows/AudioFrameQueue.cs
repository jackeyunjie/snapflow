namespace SnapFlow.Windows;

public sealed class AudioFrameQueue
{
    private const int Capacity = 512;
    private readonly Queue<PcmAudioFrame> queue = new();
    private readonly SemaphoreSlim signal = new(0);
    private readonly object sync = new();
    private readonly Func<PcmAudioFrame, Task> writer;
    private readonly Task worker;
    private long samplesWritten;
    private bool finishing;
    private bool cancelled;
    private Exception? failure;

    public int DroppedFrames { get; private set; }

    public static int ComputeSilenceFillFrames(long expectedFrames, long emittedFrames)
    {
        var lag = expectedFrames - emittedFrames;
        if (lag <= 2400) return 0; // <= 50ms normal jitter tolerance, never fill
        return (int)Math.Min(lag, 4800); // max 100ms per poll to stay smooth
    }

    public AudioFrameQueue(Func<PcmAudioFrame, Task> writer)
    {
        this.writer = writer;
        worker = Task.Run(Process);
    }

    public void Enqueue(PcmAudioFrame frame)
    {
        lock (sync)
        {
            if (finishing || cancelled) return;
            if (queue.Count >= Capacity)
            {
                queue.Dequeue();
                DroppedFrames++;
            }
            queue.Enqueue(frame);
            signal.Release();
        }
    }

    private async Task Process()
    {
        try
        {
            while (true)
            {
                await signal.WaitAsync();
                PcmAudioFrame? frame = null;
                var stop = false;
                lock (sync)
                {
                    if (queue.Count > 0) frame = queue.Dequeue();
                    else if (finishing || cancelled) stop = true;
                }
                if (frame is null)
                {
                    if (stop || cancelled) break;
                    continue;
                }
                if (cancelled) break;
                await WriteContinuous(frame);
            }
        }
        catch (Exception error) { failure = error; }
    }

    private async Task WriteContinuous(PcmAudioFrame frame)
    {
        var channels = Math.Max(1, frame.Channels);
        var sampleRate = frame.SampleRate > 0 ? frame.SampleRate : 48000;
        var sampleFrames = frame.Samples.Length / (channels * 2);
        if (sampleFrames <= 0) return;
        var startTicks = samplesWritten * TimeSpan.TicksPerSecond / sampleRate;
        var durationTicks = sampleFrames * TimeSpan.TicksPerSecond / sampleRate;
        samplesWritten += sampleFrames;
        var continuous = new PcmAudioFrame(frame.Samples, TimeSpan.FromTicks(startTicks), TimeSpan.FromTicks(durationTicks), sampleRate, channels);
        await writer(continuous);
    }

    public async Task CompleteAsync()
    {
        lock (sync)
        {
            if (finishing) { }
            else
            {
                finishing = true;
                signal.Release();
            }
        }
        await worker;
        if (failure is not null) throw failure;
    }

    public async Task AbortAsync()
    {
        lock (sync)
        {
            if (cancelled) { }
            else
            {
                cancelled = true;
                queue.Clear();
                signal.Release();
            }
        }
        await worker;
    }
}
