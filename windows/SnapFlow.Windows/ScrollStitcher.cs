using System.Drawing.Imaging;

namespace SnapFlow.Windows;

public enum ScrollStatus
{
    Appended,
    Duplicate,
    End
}

public sealed record ScrollUpdate(ScrollStatus Status, int Overlap, double Confidence, int OutputHeight);

public sealed class ScrollException : Exception
{
    public string Code { get; }
    public int ExitCode { get; }

    public ScrollException(string code, string message, int exitCode = 4) : base(message)
    {
        Code = code;
        ExitCode = exitCode;
    }
}

public sealed class ScrollStitcher : IDisposable
{
    private const int MaximumPixels = 50_000_000;
    private readonly int maximumHeight;
    private readonly List<Bitmap> segments = new();
    private Raster? last;
    private int duplicateCount;
    private bool disposed;

    public int FrameCount { get; private set; }
    public int OutputHeight { get; private set; }
    public bool ReachedEnd { get; private set; }

    public ScrollStitcher(int maxHeight = 32_768)
    {
        maximumHeight = Math.Clamp(maxHeight, 1, 32_768);
    }

    public ScrollUpdate Append(Bitmap image)
    {
        ObjectDisposedException.ThrowIf(disposed, this);
        if (FrameCount >= 60) throw new ScrollException("FRAME_LIMIT", "已达到 60 屏上限，请完成长图或取消。");
        var next = Rasterize(image);
        if (last is null)
        {
            ValidateSize(next.Width, next.Height);
            segments.Add(new Bitmap(image));
            last = next;
            FrameCount = 1;
            OutputHeight = next.Height;
            duplicateCount = 0;
            return new ScrollUpdate(ScrollStatus.Appended, 0, 1, OutputHeight);
        }
        if (next.Width != last.Width)
        {
            next.Dispose();
            throw new ScrollException("WIDTH_MISMATCH", "这一屏与固定选区的宽度不同，请保持窗口缩放和显示器不变。已有内容仍保留。");
        }
        if (next.Pixels.AsSpan().SequenceEqual(last.Pixels))
        {
            var duplicateHeight = next.Height;
            next.Dispose();
            duplicateCount++;
            if (duplicateCount >= 2) ReachedEnd = true;
            return new ScrollUpdate(ReachedEnd ? ScrollStatus.End : ScrollStatus.Duplicate, duplicateHeight, 1, OutputHeight);
        }
        Candidate match;
        try
        {
            match = BestOverlap(last, next);
        }
        catch
        {
            next.Dispose();
            throw;
        }
        var addedHeight = next.Height - match.Overlap;
        if (addedHeight <= 0)
        {
            next.Dispose();
            throw new ScrollException("HEIGHT_LIMIT", "长图没有可追加内容，请完成保存或重新滚动。");
        }
        try { ValidateSize(next.Width, OutputHeight + addedHeight); }
        catch { next.Dispose(); throw; }
        Bitmap segment;
        try { segment = next.Image.Clone(new Rectangle(0, match.Overlap, next.Width, addedHeight), PixelFormat.Format32bppArgb); }
        catch (Exception error)
        {
            next.Dispose();
            throw new ScrollException("INVALID_IMAGE", $"无法保留这一屏：{error.Message}");
        }
        segments.Add(segment);
        last.Dispose();
        last = next;
        OutputHeight += addedHeight;
        FrameCount++;
        duplicateCount = 0;
        ReachedEnd = false;
        return new ScrollUpdate(ScrollStatus.Appended, match.Overlap, Math.Max(0, 1 - match.Score * 2), OutputHeight);
    }

    internal void Reanchor(Bitmap image)
    {
        ObjectDisposedException.ThrowIf(disposed, this);
        var next = Rasterize(image);
        try
        {
            if (segments.Count == 0)
            {
                ValidateSize(next.Width, next.Height);
                segments.Add(new Bitmap(image));
                last?.Dispose();
                last = next;
                next = null!;
                FrameCount = 1;
                OutputHeight = segments[0].Height;
            }
            else
            {
                if (next.Width != segments[0].Width)
                    throw new ScrollException("WIDTH_MISMATCH", "重新对齐的选区宽度与已有内容不同。");
                last?.Dispose();
                last = next;
                next = null!;
            }
            duplicateCount = 0;
            ReachedEnd = false;
        }
        finally
        {
            next?.Dispose();
        }
    }

    public Bitmap Render()
    {
        ObjectDisposedException.ThrowIf(disposed, this);
        if (segments.Count == 0) throw new ScrollException("NO_FRAMES", "尚未截取任何画面。");
        ValidateSize(segments[0].Width, OutputHeight);
        var output = new Bitmap(segments[0].Width, OutputHeight, PixelFormat.Format32bppArgb);
        using var graphics = Graphics.FromImage(output);
        var top = 0;
        foreach (var segment in segments)
        {
            graphics.DrawImageUnscaled(segment, 0, top);
            top += segment.Height;
        }
        return output;
    }

    private void ValidateSize(int width, int height)
    {
        if (width < 1 || height < 1 || width > 32_768 || height > maximumHeight || (long)width * height > MaximumPixels)
            throw new ScrollException("HEIGHT_LIMIT", "长图已达到高度或像素上限，请完成保存。已有内容仍保留。");
    }

    private static Candidate BestOverlap(Raster previous, Raster next)
    {
        var minimumOverlap = Math.Clamp((int)Math.Round(previous.Height * 0.35), Math.Min(32, Math.Max(8, previous.Height / 4)), Math.Max(1, previous.Height - 8));
        Candidate? best = null;
        Candidate? second = null;
        for (var overlap = previous.Height - 1; overlap >= minimumOverlap; overlap--)
        {
            var candidate = new Candidate(overlap, Difference(previous, next, overlap));
            if (best is null || candidate.Score < best.Score)
            {
                second = best;
                best = candidate;
            }
            else if (second is null || candidate.Score < second.Score) second = candidate;
        }
        if (best is null || best.Score > 0.24 || second is not null && second.Score < best.Score * 1.8 + 0.015)
            throw new ScrollException("OVERLAP_UNRELIABLE", $"未找到可靠重叠（置信度 {Math.Max(0, (int)((1 - (best?.Score ?? 1) * 2) * 100))}%）。请向上滚回约半屏再试；已有内容仍保留。", 5);
        return best;
    }

    private static double Difference(Raster previous, Raster next, int overlap)
    {
        var rowStep = Math.Max(1, overlap / 64);
        var columnStep = Math.Max(1, previous.Width / 128);
        var tiles = Enumerable.Range(0, 16).Select(_ => new Tile()).ToArray();
        for (var row = 0; row < overlap; row += rowStep)
        {
            var previousRow = (previous.Height - overlap + row) * previous.Stride;
            var nextRow = row * next.Stride;
            for (var column = 0; column < previous.Width; column += columnStep)
            {
                var a = previousRow + column * 4;
                var b = nextRow + column * 4;
                var ar = previous.Pixels[a];
                var ag = previous.Pixels[a + 1];
                var ab = previous.Pixels[a + 2];
                var br = next.Pixels[b];
                var bg = next.Pixels[b + 1];
                var bb = next.Pixels[b + 2];
                var contrast = Math.Max(
                    Math.Max(Math.Abs(ar - previous.Background.Red), Math.Abs(ag - previous.Background.Green)),
                    Math.Max(Math.Abs(ab - previous.Background.Blue), Math.Max(
                        Math.Abs(br - next.Background.Red), Math.Max(Math.Abs(bg - next.Background.Green), Math.Abs(bb - next.Background.Blue)))));
                var weight = contrast * contrast / 255.0;
                var tileRow = Math.Min(3, row * 4 / overlap);
                var tileColumn = Math.Min(3, column * 4 / previous.Width);
                var index = tileRow * 4 + tileColumn;
                tiles[index].Difference += weight * (Math.Abs(ar - br) + Math.Abs(ag - bg) + Math.Abs(ab - bb)) / 3;
                tiles[index].Weight += weight;
                tiles[index].Samples++;
            }
        }
        var scores = tiles.Where(tile => tile.Samples > 0 && tile.Weight / tile.Samples >= 4)
            .Select(tile => tile.Difference / tile.Weight / 255).OrderBy(score => score).ToArray();
        if (scores.Length == 0) return 1;
        return scores[Math.Min(scores.Length - 1, (int)((scores.Length - 1) * 0.75))];
    }

    private static Raster Rasterize(Bitmap image)
    {
        CaptureService.ValidateDimensions(image.Width, image.Height);
        var converted = image.PixelFormat == PixelFormat.Format32bppArgb ? new Bitmap(image) : new Bitmap(image.Width, image.Height, PixelFormat.Format32bppArgb);
        if (converted.PixelFormat != image.PixelFormat)
            using (var graphics = Graphics.FromImage(converted)) graphics.DrawImageUnscaled(image, Point.Empty);
        BitmapData? data = null;
        try
        {
            data = converted.LockBits(new Rectangle(0, 0, converted.Width, converted.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            var bytes = new byte[data.Stride * data.Height];
            System.Runtime.InteropServices.Marshal.Copy(data.Scan0, bytes, 0, bytes.Length);
            return new Raster(converted, data.Stride, bytes, DominantBackground(bytes, converted.Width, converted.Height, data.Stride));
        }
        catch
        {
            converted.Dispose();
            throw;
        }
        finally
        {
            if (data is not null) converted.UnlockBits(data);
        }
    }

    private static Rgb DominantBackground(byte[] pixels, int width, int height, int stride)
    {
        var bins = new Dictionary<int, Bin>();
        var rowStep = Math.Max(1, height / 32);
        var columnStep = Math.Max(1, width / 32);
        for (var row = 0; row < height; row += rowStep)
        for (var column = 0; column < width; column += columnStep)
        {
            var offset = row * stride + column * 4;
            var red = pixels[offset];
            var green = pixels[offset + 1];
            var blue = pixels[offset + 2];
            var key = (red / 16) << 8 | (green / 16) << 4 | blue / 16;
            bins.TryGetValue(key, out var bin);
            bins[key] = new Bin(bin.Count + 1, bin.Red + red, bin.Green + green, bin.Blue + blue);
        }
        var dominant = bins.OrderByDescending(item => item.Value.Count).ThenBy(item => item.Key).FirstOrDefault();
        return dominant.Value.Count == 0 ? new Rgb(255, 255, 255) : new Rgb(
            dominant.Value.Red / (double)dominant.Value.Count,
            dominant.Value.Green / (double)dominant.Value.Count,
            dominant.Value.Blue / (double)dominant.Value.Count);
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        foreach (var segment in segments) segment.Dispose();
        last?.Dispose();
    }

    private sealed record Candidate(int Overlap, double Score);
    private readonly record struct Rgb(double Red, double Green, double Blue);
    private readonly record struct Bin(int Count, int Red, int Green, int Blue);
    private sealed class Tile { public double Difference; public double Weight; public int Samples; }
    private sealed class Raster : IDisposable
    {
        public Bitmap Image { get; }
        public int Width => Image.Width;
        public int Height => Image.Height;
        public int Stride { get; }
        public byte[] Pixels { get; }
        public Rgb Background { get; }
        public Raster(Bitmap image, int stride, byte[] pixels, Rgb background) { Image = image; Stride = stride; Pixels = pixels; Background = background; }
        public void Dispose() => Image.Dispose();
    }
}
