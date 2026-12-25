namespace SnapFlow.Windows;

public static class VideoFrameMath
{
    public static Rectangle ComputeFitRectangle(int srcW, int srcH, int dstW, int dstH)
    {
        if (srcW <= 0 || srcH <= 0 || dstW <= 0 || dstH <= 0) return Rectangle.Empty;
        var maxW = Math.Max(2, dstW - (dstW % 2));
        var maxH = Math.Max(2, dstH - (dstH % 2));
        var scale = Math.Min((double)maxW / srcW, (double)maxH / srcH);
        var w = Math.Max(2, (int)Math.Round(srcW * scale)) & ~1;
        var h = Math.Max(2, (int)Math.Round(srcH * scale)) & ~1;
        if (w > maxW) w = maxW;
        if (h > maxH) h = maxH;
        var x = (dstW - w) / 2;
        var y = (dstH - h) / 2;
        return new Rectangle(x, y, w, h);
    }
}
