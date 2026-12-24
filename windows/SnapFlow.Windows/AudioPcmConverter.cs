namespace SnapFlow.Windows;

internal sealed record WaveFormatInfo(int FormatTag, int Channels, int SampleRate, int BitsPerSample, int BlockAlign, Guid SubFormat)
{
    public bool IsFloat => FormatTag == 3 || SubFormat == new Guid("00000003-0000-0010-8000-00aa00389b71");
}

internal static class AudioPcmConverter
{
    public static PcmAudioFrame Convert(IntPtr data, uint frameCount, bool silent, WaveFormatInfo format, TimeSpan timestamp)
    {
        var outputCount = Math.Max(1, (int)Math.Round(frameCount * 48_000.0 / format.SampleRate));
        var output = new byte[outputCount * 4];
        if (silent || frameCount == 0)
            return new PcmAudioFrame(output, timestamp, TimeSpan.FromSeconds(outputCount / 48_000.0));
        var input = new byte[checked((int)frameCount * format.BlockAlign)];
        System.Runtime.InteropServices.Marshal.Copy(data, input, 0, input.Length);
        for (var index = 0; index < outputCount; index++)
        {
            var position = index * (double)format.SampleRate / 48_000;
            var first = Math.Min((int)position, (int)frameCount - 1);
            var second = Math.Min(first + 1, (int)frameCount - 1);
            var fraction = position - first;
            for (var channel = 0; channel < 2; channel++)
            {
                var sourceChannel = Math.Min(channel, format.Channels - 1);
                var left = ReadSample(input, first, sourceChannel, format);
                var right = ReadSample(input, second, sourceChannel, format);
                var sample = left + (right - left) * fraction;
                var pcm = (short)Compat.Clamp((int)Math.Round(sample * short.MaxValue), short.MinValue, short.MaxValue);
                var offset = index * 4 + channel * 2;
                output[offset] = (byte)pcm;
                output[offset + 1] = (byte)(pcm >> 8);
            }
        }
        return new PcmAudioFrame(output, timestamp, TimeSpan.FromSeconds(outputCount / 48_000.0));
    }

    private static double ReadSample(byte[] input, int frame, int channel, WaveFormatInfo format)
    {
        var offset = frame * format.BlockAlign + channel * (format.BitsPerSample / 8);
        if (format.IsFloat && format.BitsPerSample == 32) return BitConverter.ToSingle(input, offset);
        if (format.BitsPerSample == 16) return BitConverter.ToInt16(input, offset) / 32768.0;
        if (format.BitsPerSample == 32) return BitConverter.ToInt32(input, offset) / 2147483648.0;
        if (format.BitsPerSample == 24)
            return (input[offset] | input[offset + 1] << 8 | (sbyte)input[offset + 2] << 16) / 8388608.0;
        if (format.BitsPerSample == 8) return (input[offset] - 128) / 128.0;
        throw new RecordingException("AUDIO_CAPTURE_FAILED", $"暂不支持的音频格式：{format.BitsPerSample} 位。");
    }
}
