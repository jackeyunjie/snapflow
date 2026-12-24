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
        maximumHeight = Compat.Clamp(maxHeight, 1, 32_768);
    }

    public ScrollUpdate Append(Bitmap image)
    {
        Compat.ThrowIfObjectDisposed(disposed, this);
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
        Compat.ThrowIfObjectDisposed(disposed, this);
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
        Compat.ThrowIfObjectDisposed(disposed, this);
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
        var minimumOverlap = Compat.Clamp((int)Math.Round(previous.Height * 0.35), Math.Min(32, Math.Max(8, previous.Height / 4)), Math.Max(1, previous.Height - 8));
        var columnStep = Math.Max(1, previous.Width / 128);
        var sampledCols = new List<int>(previous.Width / columnStep + 1);
        var colTiles = new List<int>(previous.Width / columnStep + 1);
        for (var col = 0; col < previous.Width; col += columnStep)
        {
            sampledCols.Add(col);
            colTiles.Add(Math.Min(3, col * 4 / previous.Width));
        }
        var cols = sampledCols.ToArray();
        var cTiles = colTiles.ToArray();
        var prevContrast = previous.GetContrastMap();
        var nextContrast = next.GetContrastMap();

        var bestScore = double.MaxValue;
        var secondScore = double.MaxValue;
        var bestOverlap = -1;
        var hasSecond = false;
        for (var overlap = previous.Height - 1; overlap >= minimumOverlap; overlap--)
        {
            var score = Difference(previous, next, overlap, cols, cTiles, prevContrast, nextContrast);
            if (bestOverlap < 0 || score < bestScore)
            {
                if (bestOverlap >= 0) { secondScore = bestScore; hasSecond = true; }
                else { hasSecond = false; }
                bestScore = score;
                bestOverlap = overlap;
            }
            else if (!hasSecond || score < secondScore)
            {
                secondScore = score;
                hasSecond = true;
            }
        }
        if (bestOverlap < 0 || bestScore > 0.24 || hasSecond && secondScore < bestScore * 1.8 + 0.015)
            throw new ScrollException("OVERLAP_UNRELIABLE", $"未找到可靠重叠（置信度 {Math.Max(0, (int)((1 - (bestOverlap < 0 ? 1 : bestScore) * 2) * 100))}%）。请向上滚回约半屏再试；已有内容仍保留。", 5);
        return new Candidate(bestOverlap, bestScore);
    }

    private static double Difference(Raster previous, Raster next, int overlap, int[] cols, int[] colTiles, double[] prevContrast, double[] nextContrast)
    {
        var rowStep = Math.Max(1, overlap / 64);
        Span<double> tileDiff = stackalloc double[16];
        Span<double> tileWeight = stackalloc double[16];
        Span<int> tileSamples = stackalloc int[16];
        tileDiff.Clear();
        tileWeight.Clear();
        tileSamples.Clear();
        var nCols = cols.Length;
        var prevStride = previous.Stride;
        var nextStride = next.Stride;
        for (var row = 0; row < overlap; row += rowStep)
        {
            var previousRow = (previous.Height - overlap + row) * prevStride;
            var nextRow = row * nextStride;
            var prevRowBase = (previous.Height - overlap + row) * previous.Width;
            var nextRowBase = row * next.Width;
            var tileRow = Math.Min(3, row * 4 / overlap) * 4;
            for (var ci = 0; ci < nCols; ci++)
            {
                var column = cols[ci];
                var a = previousRow + column * 4;
                var b = nextRow + column * 4;
                var ar = previous.Pixels[a];
                var ag = previous.Pixels[a + 1];
                var ab = previous.Pixels[a + 2];
                var br = next.Pixels[b];
                var bg = next.Pixels[b + 1];
                var bb = next.Pixels[b + 2];
                var cp = prevContrast[prevRowBase + column];
                var cn = nextContrast[nextRowBase + column];
                var contrast = cp > cn ? cp : cn;
                var weight = contrast * contrast / 255.0;
                var index = tileRow + colTiles[ci];
                tileDiff[index] += weight * (Math.Abs(ar - br) + Math.Abs(ag - bg) + Math.Abs(ab - bb)) / 3;
                tileWeight[index] += weight;
                tileSamples[index]++;
            }
        }
        Span<double> scores = stackalloc double[16];
        var count = 0;
        for (var i = 0; i < 16; i++)
        {
            if (tileSamples[i] > 0 && tileWeight[i] / tileSamples[i] >= 4)
                scores[count++] = tileDiff[i] / tileWeight[i] / 255;
        }
        if (count == 0) return 1;
        Compat.SortSpanPrefix(scores, count);
        return scores[Math.Min(count - 1, (int)((count - 1) * 0.75))];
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

    private readonly record struct Candidate(int Overlap, double Score);
    private readonly record struct Rgb(double Red, double Green, double Blue);
    private readonly record struct Bin(int Count, int Red, int Green, int Blue);
    private sealed class Raster : IDisposable
    {
        private double[]? contrastMap;

        public Bitmap Image { get; }
        public int Width => Image.Width;
        public int Height => Image.Height;
        public int Stride { get; }
        public byte[] Pixels { get; }
        public Rgb Background { get; }
        public Raster(Bitmap image, int stride, byte[] pixels, Rgb background) { Image = image; Stride = stride; Pixels = pixels; Background = background; }

        public double[] GetContrastMap()
        {
            if (contrastMap is not null) return contrastMap;
            var arr = new double[Width * Height];
            var p = Pixels;
            var bgR = Background.Red;
            var bgG = Background.Green;
            var bgB = Background.Blue;
            var st = Stride;
            for (int y = 0, baseIdx = 0; y < Height; y++, baseIdx += Width)
            {
                var rowOff = y * st;
                for (var x = 0; x < Width; x++)
                {
                    var off = rowOff + x * 4;
                    var c1 = Math.Abs(p[off] - bgR);
                    var c2 = Math.Abs(p[off + 1] - bgG);
                    var c3 = Math.Abs(p[off + 2] - bgB);
                    arr[baseIdx + x] = Math.Max(Math.Max(c1, c2), c3);
                }
            }
            contrastMap = arr;
            return arr;
        }

        public void Dispose() => Image.Dispose();
    }
}
