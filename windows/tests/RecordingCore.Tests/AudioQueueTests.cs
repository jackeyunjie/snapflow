using SnapFlow.Windows;

namespace RecordingCoreTests;

public static class AudioQueueTests
{
    public static void Register()
    {
        Program.Run("AudioQueue_ContinuousPtsDespiteArrivalJitter", () => AudioQueue_ContinuousPtsDespiteArrivalJitter().GetAwaiter().GetResult());
        Program.Run("AudioQueue_DrainsAllFramesOnComplete", () => AudioQueue_DrainsAllFramesOnComplete().GetAwaiter().GetResult());
        Program.Run("AudioMixer_MixesUnequalAndInterleavedChunksWithoutSampleLoss", AudioMixer_MixesUnequalAndInterleavedChunksWithoutSampleLoss);
        Program.Run("AudioMixer_SaturatesClipping", AudioMixer_SaturatesClipping);
        Program.Run("AudioMixer_FlushDrainsTailUnpairedFrames", AudioMixer_FlushDrainsTailUnpairedFrames);
        Program.Run("SilenceFill_ThresholdAndCapExact", SilenceFill_ThresholdAndCapExact);
    }

    private static async Task AudioQueue_ContinuousPtsDespiteArrivalJitter()
    {
        var written = new List<PcmAudioFrame>();
        var queue = new AudioFrameQueue(frame =>
        {
            lock (written) { written.Add(frame); return Task.CompletedTask; }
        });
        var jitterMs = new[] { 0.0, 5.0, 9.0, 35.0, 36.0 };
        var inputs = new List<byte[]>();
        for (var i = 0; i < 5; i++)
        {
            var pcm = Program.StereoTone(480, (short)(1000 + i * 100));
            inputs.Add(pcm);
            queue.Enqueue(new PcmAudioFrame(pcm, TimeSpan.FromMilliseconds(jitterMs[i]), TimeSpan.FromMilliseconds(10)));
        }
        await queue.CompleteAsync();
        Program.AssertEqual(5, written.Count, "written frames");
        long samplesWritten = 0;
        for (var i = 0; i < 5; i++)
        {
            Program.AssertEqual(samplesWritten * TimeSpan.TicksPerSecond / 48000, written[i].Timestamp.Ticks, $"pts[{i}]");
            Program.AssertEqual((long)(0.01 * TimeSpan.TicksPerSecond), written[i].Duration.Ticks, $"duration[{i}]");
            Program.Assert(written[i].Samples.SequenceEqual(inputs[i]), $"samples[{i}] must equal input bytes without trim or inserted silence");
            samplesWritten += 480;
        }
        Program.AssertEqual(0, queue.DroppedFrames, "DroppedFrames");
    }

    private static async Task AudioQueue_DrainsAllFramesOnComplete()
    {
        var totalBytes = 0;
        var frames = 0;
        TimeSpan lastEnd = TimeSpan.Zero;
        var queue = new AudioFrameQueue(frame =>
        {
            lock (queueLock) { totalBytes += frame.Samples.Length; frames++; lastEnd = frame.Timestamp + frame.Duration; }
            return Task.CompletedTask;
        });
        for (var i = 0; i < 200; i++)
            queue.Enqueue(new PcmAudioFrame(Program.StereoTone(96, 1234), TimeSpan.FromMilliseconds(i * 7.3), TimeSpan.FromSeconds(0.002)));
        await queue.CompleteAsync();
        Program.AssertEqual(200, frames, "drained frames");
        Program.AssertEqual(200 * 96 * 4, totalBytes, "total bytes");
        Program.Assert(Math.Abs((lastEnd - TimeSpan.FromSeconds(200 * 96 / 48000.0)).TotalMilliseconds) < 1, "continuous end timestamp matches samples");
    }

    private static readonly object queueLock = new();

    private static void AudioMixer_MixesUnequalAndInterleavedChunksWithoutSampleLoss()
    {
        var outputs = new List<PcmAudioFrame>();
        var mixer = new AudioMixer(f => outputs.Add(f));
        mixer.AddSystem(new PcmAudioFrame(Program.StereoTone(4, 100), TimeSpan.Zero, TimeSpan.FromSeconds(4 / 48000.0)));
        mixer.AddMicrophone(new PcmAudioFrame(Program.StereoTone(2, 50), TimeSpan.FromSeconds(0.0005), TimeSpan.FromSeconds(2 / 48000.0)));
        Program.Assert(outputs.Count >= 1, "first mixed chunk produced");
        Program.AssertEqual((short)150, BitConverter.ToInt16(outputs[0].Samples, 0), "first sample mixed value");

        mixer.AddMicrophone(new PcmAudioFrame(Program.StereoTone(2, 50), TimeSpan.FromSeconds(0.002), TimeSpan.FromSeconds(2 / 48000.0)));
        var totalFramesOut = outputs.Sum(f => f.Samples.Length / 4);
        Program.AssertEqual(4, totalFramesOut, "all system+mic samples mixed after interleaved arrival");

        var mixer2 = new AudioMixer(f => { });
        var countOut = 0;
        var mixer3 = new AudioMixer(f => { countOut += f.Samples.Length / 4; });
        mixer3.AddSystem(new PcmAudioFrame(Program.StereoTone(3, 100), TimeSpan.Zero, TimeSpan.FromSeconds(3 / 48000.0)));
        Program.AssertEqual(0, countOut, "no output until mic arrives");
        mixer3.AddMicrophone(new PcmAudioFrame(Program.StereoTone(5, 20), TimeSpan.Zero, TimeSpan.FromSeconds(5 / 48000.0)));
        Program.AssertEqual(3, countOut, "paired min frames mixed when mic catches up");
    }

    private static void SilenceFill_ThresholdAndCapExact()
    {
        Program.AssertEqual(0, AudioFrameQueue.ComputeSilenceFillFrames(1000, 0), "normal jitter below 50ms never filled");
        Program.AssertEqual(0, AudioFrameQueue.ComputeSilenceFillFrames(2400, 0), "exactly 50ms threshold not filled");
        Program.AssertEqual(3000, AudioFrameQueue.ComputeSilenceFillFrames(3000, 0), "62.5ms lag filled fully");
        Program.AssertEqual(4800, AudioFrameQueue.ComputeSilenceFillFrames(20000, 0), "200ms lag capped to 100ms per poll");
        Program.AssertEqual(0, AudioFrameQueue.ComputeSilenceFillFrames(100, 500), "ahead never trimmed or filled");
    }

    private static void AudioMixer_FlushDrainsTailUnpairedFrames()
    {
        var framesOut = 0;
        var mixer = new AudioMixer(f => { framesOut += f.Samples.Length / 4; });
        mixer.AddSystem(new PcmAudioFrame(Program.StereoTone(10, 200), TimeSpan.Zero, TimeSpan.FromSeconds(10 / 48000.0)));
        mixer.AddMicrophone(new PcmAudioFrame(Program.StereoTone(6, 100), TimeSpan.Zero, TimeSpan.FromSeconds(6 / 48000.0)));
        mixer.Flush();
        Program.AssertEqual(10, framesOut, "Flush drains remaining unpaired tail samples");
    }

    private static void AudioMixer_SaturatesClipping()
    {
        var outputs = new List<PcmAudioFrame>();
        var mixer = new AudioMixer(f => outputs.Add(f));
        mixer.AddSystem(new PcmAudioFrame(Program.StereoTone(1, 32000), TimeSpan.Zero, TimeSpan.FromSeconds(1 / 48000.0)));
        mixer.AddMicrophone(new PcmAudioFrame(Program.StereoTone(1, 10000), TimeSpan.Zero, TimeSpan.FromSeconds(1 / 48000.0)));
        Program.AssertEqual(short.MaxValue, BitConverter.ToInt16(outputs[0].Samples, 0), "positive saturation");

        outputs.Clear();
        var mixerNeg = new AudioMixer(f => outputs.Add(f));
        mixerNeg.AddSystem(new PcmAudioFrame(Program.StereoTone(1, -32000), TimeSpan.Zero, TimeSpan.FromSeconds(1 / 48000.0)));
        mixerNeg.AddMicrophone(new PcmAudioFrame(Program.StereoTone(1, -10000), TimeSpan.Zero, TimeSpan.FromSeconds(1 / 48000.0)));
        Program.AssertEqual(short.MinValue, BitConverter.ToInt16(outputs[0].Samples, 0), "negative saturation");
    }
}
