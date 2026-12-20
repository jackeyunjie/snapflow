namespace SnapFlow.Windows;

public sealed class AudioFrameQueue
{
    private readonly Queue<PcmAudioFrame> queue = new();
    private readonly SemaphoreSlim signal = new(0);
    private readonly object sync = new();
    private readonly Func<PcmAudioFrame, Task> writer;
    private readonly Task worker;
    private bool finishing;
    private bool cancelled;
    private TimeSpan? timelineEnd;
    private Exception? failure;

    public int DroppedFrames { get; private set; }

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
            if (queue.Count >= 32)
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
                lock (sync)
                {
                    if (queue.Count > 0) frame = queue.Dequeue();
                    else if (finishing || cancelled) break;
                }
                if (frame is null) continue;
                await WriteTimeline(frame);
            }
        }
        catch (Exception error) { failure = error; }
    }

    private async Task WriteTimeline(PcmAudioFrame frame)
    {
        if (timelineEnd is TimeSpan end)
        {
            if (frame.Timestamp > end + TimeSpan.FromMilliseconds(20))
            {
                var gap = frame.Timestamp - end;
                var count = Math.Max(1, (int)Math.Round(gap.TotalSeconds * 48_000));
                await writer(new PcmAudioFrame(new byte[count * 4], end, gap));
            }
            if (frame.Timestamp < end)
            {
                if (frame.Timestamp + frame.Duration <= end) return;
                var skip = Math.Min(frame.Samples.Length / 4, (int)((end - frame.Timestamp).TotalSeconds * 48_000));
                var remaining = frame.Samples.Length / 4 - skip;
                var samples = new byte[remaining * 4];
                Array.Copy(frame.Samples, skip * 4, samples, 0, samples.Length);
                frame = new PcmAudioFrame(samples, end, TimeSpan.FromSeconds(remaining / 48_000.0));
            }
        }
        await writer(frame);
        timelineEnd = frame.Timestamp + frame.Duration;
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
        if (failure is not null) throw failure;
        signal.Dispose();
    }

    public async Task AbortAsync()
    {
        lock (sync)
        {
            if (cancelled || finishing) return;
            cancelled = true;
            queue.Clear();
            signal.Release();
        }
        await worker;
        signal.Dispose();
    }
}
