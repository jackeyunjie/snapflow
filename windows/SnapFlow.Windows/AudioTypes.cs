namespace SnapFlow.Windows;

public sealed class PcmAudioFrame
{
    public byte[] Samples { get; }
    public TimeSpan Timestamp { get; }
    public TimeSpan Duration { get; }
    public int SampleRate { get; }
    public int Channels { get; }

    public PcmAudioFrame(byte[] samples, TimeSpan timestamp, TimeSpan duration, int sampleRate = 48_000, int channels = 2)
    {
        Samples = samples;
        Timestamp = timestamp;
        Duration = duration;
        SampleRate = sampleRate;
        Channels = channels;
    }
}
