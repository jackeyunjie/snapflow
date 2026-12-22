using System.Globalization;

namespace SnapFlow.Windows;

public sealed class ScrollStepPlanner
{
    public const double TargetBandMinRatio = 0.25;
    public const double TargetBandMaxRatio = 0.60;
    public const double TargetCenterRatio = 0.42;

    public double PixelsPerDetentEstimate { get; private set; }
    public int CurrentDetents { get; private set; }
    public int LastSentDetents { get; private set; }
    public int ConsecutiveOverlapFailures { get; private set; }
    public int LastRollbackDetents { get; private set; }

    public ScrollStepPlanner(double initialPixelsPerDetent = 50.0)
    {
        if (double.IsNaN(initialPixelsPerDetent) || double.IsInfinity(initialPixelsPerDetent) || initialPixelsPerDetent <= 0)
            throw new ArgumentOutOfRangeException(nameof(initialPixelsPerDetent), "每格滚轮像素估计必须为正数。");
        PixelsPerDetentEstimate = Math.Clamp(initialPixelsPerDetent, 5.0, 400.0);
        CurrentDetents = 1;
    }

    public void Initialize(int frameHeight)
    {
        if (frameHeight <= 0) throw new ArgumentOutOfRangeException(nameof(frameHeight), "选区高度必须为正数。");
        ConsecutiveOverlapFailures = 0;
        LastRollbackDetents = 0;
        LastSentDetents = 0;
        CurrentDetents = ClampDetents((int)Math.Round(frameHeight * TargetCenterRatio / PixelsPerDetentEstimate), frameHeight);
    }

    public void RecordSent(int sentDetents)
    {
        if (sentDetents < 0) throw new ArgumentOutOfRangeException(nameof(sentDetents));
        LastSentDetents = sentDetents;
    }

    public int OnAppendResult(int addedPixels, int frameHeight, int sentDetents)
    {
        if (frameHeight <= 0) throw new ArgumentOutOfRangeException(nameof(frameHeight), "选区高度必须为正数。");
        if (sentDetents > 0 && addedPixels > 0 && addedPixels < frameHeight * 0.85)
        {
            var measured = (double)addedPixels / sentDetents;
            if (measured is >= 5.0 and <= 400.0)
                PixelsPerDetentEstimate = PixelsPerDetentEstimate * 0.5 + measured * 0.5;
        }

        var ratio = (double)addedPixels / frameHeight;
        double next;
        if (ratio < 0.12)
            next = Math.Ceiling(CurrentDetents * 1.4);
        else if (ratio > 0.80)
            next = Math.Floor(CurrentDetents * 0.72);
        else if (ratio < TargetBandMinRatio)
            next = Math.Ceiling(CurrentDetents * 1.2);
        else if (ratio > TargetBandMaxRatio)
            next = Math.Floor(CurrentDetents * 0.85);
        else
        {
            var idealDetents = frameHeight * TargetCenterRatio / PixelsPerDetentEstimate;
            next = Math.Round(CurrentDetents * 0.7 + idealDetents * 0.3);
        }

        ConsecutiveOverlapFailures = 0;
        LastRollbackDetents = 0;
        CurrentDetents = ClampDetents((int)next, frameHeight);
        return CurrentDetents;
    }

    public int OnOverlapFailure(int frameHeight)
    {
        if (frameHeight <= 0) throw new ArgumentOutOfRangeException(nameof(frameHeight), "选区高度必须为正数。");
        LastRollbackDetents = Math.Max(1, (int)Math.Round(Math.Max(1, LastSentDetents) * 0.55));
        CurrentDetents = ClampDetents((int)Math.Round(CurrentDetents * 0.55), frameHeight);
        ConsecutiveOverlapFailures++;
        return LastRollbackDetents;
    }

    public void ResetOverlapFailures() => ConsecutiveOverlapFailures = 0;

    private int ClampDetents(int value, int frameHeight)
    {
        var maxDetents = Math.Clamp((int)Math.Ceiling(frameHeight * 0.65 / Math.Max(5.0, PixelsPerDetentEstimate)), 2, 40);
        return Math.Clamp(value, 1, maxDetents);
    }

    public override string ToString() => string.Create(CultureInfo.InvariantCulture,
        $"ScrollStepPlanner(detents={CurrentDetents}, pxPerDetent={PixelsPerDetentEstimate:F1}, overlapFails={ConsecutiveOverlapFailures})");
}
