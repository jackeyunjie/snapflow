using SnapFlow.Windows;

namespace RecordingCoreTests;

public static class Mp4SinkTests
{
    public static void Register()
    {
        Program.Run("FitRectangle_PreservesAspectWithBlackBars", FitRectangle_PreservesAspectWithBlackBars);
        Program.Run("RecordingOptions_OutputSizeValidationAndDefaults", RecordingOptions_OutputSizeValidationAndDefaults);
    }

    private static void FitRectangle_PreservesAspectWithBlackBars()
    {
        var a = VideoFrameMath.ComputeFitRectangle(2000, 1292, 1920, 1080);
        Program.AssertEqual(1080, a.Height, "a.Height");
        Program.AssertEqual(0, a.Height % 2, "a.Height even");
        Program.AssertEqual(0, a.Width % 2, "a.Width even");
        Program.Assert(a.X > 0 && a.X + a.Width < 1920, "a horizontal black bars");
        Program.AssertEqual(0, a.Y, "a.Y");

        var b = VideoFrameMath.ComputeFitRectangle(1000, 500, 1280, 720);
        Program.AssertEqual(1280, b.Width, "b.Width");
        Program.AssertEqual(640, b.Height, "b.Height");
        Program.AssertEqual(0, b.X, "b.X");
        Program.AssertEqual(40, b.Y, "b.Y");

        Program.AssertEqual(Rectangle.Empty, VideoFrameMath.ComputeFitRectangle(0, 100, 1920, 1080), "zero src");
        Program.AssertEqual(Rectangle.Empty, VideoFrameMath.ComputeFitRectangle(100, 100, 0, 1080), "zero dst");
    }

    private static void RecordingOptions_OutputSizeValidationAndDefaults()
    {
        var legacy = new RecordingOptions(RecordingFormat.Mp4, null, 0, 12, 960, true, 60, RecordingAudioMode.System);
        Program.AssertEqual(0, legacy.OutputWidth, "default OutputWidth");
        Program.AssertEqual(0, legacy.OutputHeight, "default OutputHeight");
        RecordingOptionsValidator.Validate(legacy);

        var sized = legacy with { OutputWidth = 1920, OutputHeight = 1080 };
        RecordingOptionsValidator.Validate(sized);

        foreach (var bad in new[] { (100, 1080), (0, 1080), (1920, 0), (5000, 1000) })
        {
            var badOpt = legacy with { OutputWidth = bad.Item1, OutputHeight = bad.Item2 };
            var threw = false;
            try { RecordingOptionsValidator.Validate(badOpt); }
            catch (RecordingException ex) { threw = ex.Code == "INVALID_INPUT"; }
            Program.Assert(threw, $"expected INVALID_INPUT for {bad}");
        }
    }
}
