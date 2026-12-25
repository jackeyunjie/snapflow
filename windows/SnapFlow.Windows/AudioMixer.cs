namespace SnapFlow.Windows;

public sealed class AudioMixer
{
    private const int MaxQueuedFrames = 64;
    private readonly object sync = new();
    private readonly Queue<PcmAudioFrame> system = new();
    private readonly Queue<PcmAudioFrame> microphone = new();
    private readonly Action<PcmAudioFrame> output;
    private int systemOffsetFrames;
    private int microphoneOffsetFrames;

    public AudioMixer(Action<PcmAudioFrame> output) => this.output = output;

    public void AddSystem(PcmAudioFrame frame) => Add(system, isSystem: true, frame);
    public void AddMicrophone(PcmAudioFrame frame) => Add(microphone, isSystem: false, frame);

    public void Flush()
    {
        lock (sync)
        {
            DrainPairs();
            DrainSingle(system, true);
            DrainSingle(microphone, false);
        }
    }

    private void DrainSingle(Queue<PcmAudioFrame> q, bool isSystem)
    {
        while (q.Count > 0)
        {
            var frame = q.Dequeue();
            var frames = SampleFrameCount(frame);
            var start = isSystem ? systemOffsetFrames : microphoneOffsetFrames;
            var remaining = frames - start;
            if (remaining <= 0)
            {
                if (isSystem) systemOffsetFrames = 0; else microphoneOffsetFrames = 0;
                continue;
            }
            var outBytes = new byte[remaining * 4];
            for (var i = 0; i < remaining; i++)
            {
                var chValL = ReadSample(frame, start + i, 0);
                var chValR = ReadSample(frame, start + i, 1);
                var lb = BitConverter.GetBytes((short)chValL);
                var rb = BitConverter.GetBytes((short)chValR);
                outBytes[i * 4] = lb[0];
                outBytes[i * 4 + 1] = lb[1];
                outBytes[i * 4 + 2] = rb[0];
                outBytes[i * 4 + 3] = rb[1];
            }
            if (isSystem) systemOffsetFrames = 0; else microphoneOffsetFrames = 0;
            output(new PcmAudioFrame(outBytes, TimeSpan.Zero, TimeSpan.FromSeconds((double)remaining / 48000.0)));
        }
    }

    private void Add(Queue<PcmAudioFrame> own, bool isSystem, PcmAudioFrame frame)
    {
        lock (sync)
        {
            own.Enqueue(frame);
            while (own.Count > MaxQueuedFrames)
            {
                own.Dequeue();
                if (isSystem) systemOffsetFrames = 0; else microphoneOffsetFrames = 0;
            }
            DrainPairs();
        }
    }

    private void DrainPairs()
    {
        while (system.Count > 0 && microphone.Count > 0)
        {
            var left = system.Peek();
            var right = microphone.Peek();
            var leftAvail = RemainingFrames(left, systemOffsetFrames);
            var rightAvail = RemainingFrames(right, microphoneOffsetFrames);
            if (leftAvail <= 0) { system.Dequeue(); systemOffsetFrames = 0; continue; }
            if (rightAvail <= 0) { microphone.Dequeue(); microphoneOffsetFrames = 0; continue; }

            var take = Math.Min(leftAvail, rightAvail);
            var outBytes = new byte[take * 4];
            for (var i = 0; i < take; i++)
            {
                var lFrameIndex = systemOffsetFrames + i;
                var rFrameIndex = microphoneOffsetFrames + i;
                var lValue = ReadSample(left, lFrameIndex, 0);
                var rValue = ReadSample(right, rFrameIndex, 0);
                var leftOut = (short)Compat.Clamp(lValue + rValue, short.MinValue, short.MaxValue);
                var rightSampleL = ReadSample(left, lFrameIndex, 1);
                var rightSampleR = ReadSample(right, rFrameIndex, 1);
                var rightOut = (short)Compat.Clamp(rightSampleL + rightSampleR, short.MinValue, short.MaxValue);
                var offset = i * 4;
                var lb = BitConverter.GetBytes(leftOut);
                var rb = BitConverter.GetBytes(rightOut);
                outBytes[offset] = lb[0];
                outBytes[offset + 1] = lb[1];
                outBytes[offset + 2] = rb[0];
                outBytes[offset + 3] = rb[1];
            }

            systemOffsetFrames += take;
            microphoneOffsetFrames += take;
            if (systemOffsetFrames >= SampleFrameCount(left)) { system.Dequeue(); systemOffsetFrames = 0; }
            if (microphoneOffsetFrames >= SampleFrameCount(right)) { microphone.Dequeue(); microphoneOffsetFrames = 0; }

            output(new PcmAudioFrame(outBytes, TimeSpan.Zero, TimeSpan.FromSeconds((double)take / 48000.0)));
        }
    }

    private static int RemainingFrames(PcmAudioFrame frame, int offsetFrames) => SampleFrameCount(frame) - offsetFrames;

    private static int SampleFrameCount(PcmAudioFrame frame) => frame.Samples.Length / (Math.Max(1, frame.Channels) * 2);

    private static int ReadSample(PcmAudioFrame frame, int sampleFrameIndex, int channel)
    {
        var ch = Math.Max(1, frame.Channels);
        var effectiveChannel = Math.Min(channel, ch - 1);
        var byteOffset = (sampleFrameIndex * ch + effectiveChannel) * 2;
        if (byteOffset < 0 || byteOffset + 1 >= frame.Samples.Length) return 0;
        return BitConverter.ToInt16(frame.Samples, byteOffset);
    }
}
