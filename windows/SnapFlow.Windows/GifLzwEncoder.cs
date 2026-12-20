namespace SnapFlow.Windows;

internal static class GifLzwEncoder
{
    public static void Encode(byte[] indices, Stream output)
    {
        if (indices.Length == 0) throw new ArgumentException("GIF 帧没有像素。", nameof(indices));
        output.WriteByte(8);
        var compressed = new List<byte>(indices.Length / 2);
        var bitBuffer = 0;
        var bitCount = 0;
        var codeSize = 9;
        var nextCode = 258;
        var dictionary = new Dictionary<(int Prefix, byte Suffix), int>();
        var clearCode = 256;
        var endCode = 257;

        void WriteCode(int code)
        {
            bitBuffer |= code << bitCount;
            bitCount += codeSize;
            while (bitCount >= 8)
            {
                compressed.Add((byte)bitBuffer);
                bitBuffer >>= 8;
                bitCount -= 8;
            }
        }

        void Reset()
        {
            WriteCode(clearCode);
            dictionary.Clear();
            codeSize = 9;
            nextCode = 258;
        }

        Reset();
        var prefix = (int)indices[0];
        for (var index = 1; index < indices.Length; index++)
        {
            var suffix = indices[index];
            if (dictionary.TryGetValue((prefix, suffix), out var existing))
            {
                prefix = existing;
                continue;
            }
            WriteCode(prefix);
            if (nextCode < 4096)
            {
                dictionary[(prefix, suffix)] = nextCode++;
                if (nextCode > 1 << codeSize && codeSize < 12) codeSize++;
            }
            else Reset();
            prefix = suffix;
        }
        WriteCode(prefix);
        WriteCode(endCode);
        if (bitCount > 0) compressed.Add((byte)bitBuffer);
        for (var offset = 0; offset < compressed.Count; offset += 255)
        {
            var count = Math.Min(255, compressed.Count - offset);
            output.WriteByte((byte)count);
            output.Write(compressed.GetRange(offset, count).ToArray(), 0, count);
        }
        output.WriteByte(0);
    }
}
