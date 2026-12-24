namespace SnapFlow.Windows;

public sealed class AudioMixer
{
    private readonly object sync = new();
    private readonly Queue<PcmAudioFrame> system = new();
    private readonly Queue<PcmAudioFrame> microphone = new();
    private readonly Action<PcmAudioFrame> output;

    public AudioMixer(Action<PcmAudioFrame> output) => this.output = output;

    public void AddSystem(PcmAudioFrame frame) => Add(system, microphone, frame);
    public void AddMicrophone(PcmAudioFrame frame) => Add(microphone, system, frame);

    private void Add(Queue<PcmAudioFrame> own, Queue<PcmAudioFrame> other, PcmAudioFrame frame)
    {
        lock (sync)
        {
            own.Enqueue(frame);
            while (own.Count > 32) own.Dequeue();
            while (own.Count > 0 && other.Count > 0) output(Mix(own.Dequeue(), other.Dequeue()));
        }
    }

    private static PcmAudioFrame Mix(PcmAudioFrame left, PcmAudioFrame right)
    {
        var start = left.Timestamp < right.Timestamp ? left.Timestamp : right.Timestamp;
        var leftEnd = left.Timestamp + left.Duration;
        var rightEnd = right.Timestamp + right.Duration;
        var end = leftEnd > rightEnd ? leftEnd : rightEnd;
        var count = Math.Max(1, (int)Math.Round((end - start).TotalSeconds * 48_000));
        var samples = new byte[count * 4];
        for (var index = 0; index < count; index++)
        {
            var time = start + TimeSpan.FromSeconds(index / 48_000.0);
            for (var channel = 0; channel < 2; channel++)
            {
                var value = Read(left, time, channel) + Read(right, time, channel);
                var pcm = (short)Compat.Clamp(value, short.MinValue, short.MaxValue);
                var offset = index * 4 + channel * 2;
                samples[offset] = (byte)pcm;
                samples[offset + 1] = (byte)(pcm >> 8);
            }
        }
        return new PcmAudioFrame(samples, start, end - start);
    }

    private static int Read(PcmAudioFrame frame, TimeSpan time, int channel)
    {
        var relative = (time - frame.Timestamp).TotalSeconds;
        if (relative < 0 || relative >= frame.Duration.TotalSeconds) return 0;
        var index = Math.Min((int)(relative * 48_000), frame.Samples.Length / 4 - 1);
        var offset = index * 4 + channel * 2;
        return BitConverter.ToInt16(frame.Samples, offset);
    }
}
