using SnapFlow.Windows;

namespace RecordingCoreTests;

public static class UxPlannerTests
{
    public static void Register()
    {
        Program.Run("BuildMp4Options_ManualStopAndWindowMapping", BuildMp4Options_ManualStopAndWindowMapping);
        Program.Run("SanitizeAndDefaultPath_ReadableAndNeverOverwrite", SanitizeAndDefaultPath_ReadableAndNeverOverwrite);
        Program.Run("RecommendInitialTarget_ForegroundFirst", RecommendInitialTarget_ForegroundFirst);
        Program.Run("OverlayAndDockPlacement_InsideWorkingAreaAndAvoidOverlap", OverlayAndDockPlacement_InsideWorkingAreaAndAvoidOverlap);
        Program.Run("ResolveToolPath_PrefersBundledOverPath", ResolveToolPath_PrefersBundledOverPath);
        Program.Run("MediaHistory_WhitelistIncludesNewDir", MediaHistory_WhitelistIncludesNewDir);
    }

    private static void BuildMp4Options_ManualStopAndWindowMapping()
    {
        var reqWin = new RecordingLaunchRequest(CaptureTargetKind.Window, null, 12345L, 0, "腾讯会议", RecordingAudioMode.Mix, false, 1920, 1080);
        var wgc = RecordingUxPlanner.BuildMp4Options(reqWin, true);
        Program.AssertEqual(RecordingFormat.Mp4, wgc.Format, "format");
        Program.AssertEqual(RecordingUxPlanner.ManualStopMp4DurationSeconds, wgc.DurationSeconds, "manual stop duration");
        Program.AssertEqual(12345L, wgc.WindowId, "WGC WindowId");
        Program.AssertEqual(null, wgc.Region, "WGC Region null");
        Program.AssertEqual(RecordingAudioMode.Mix, wgc.AudioMode, "audio mode");
        Program.AssertEqual(false, wgc.ShowCursor, "ShowCursor");
        Program.AssertEqual(1920, wgc.OutputWidth, "OutputWidth");
        Program.AssertEqual(1080, wgc.OutputHeight, "OutputHeight");

        var gdi = RecordingUxPlanner.BuildMp4Options(reqWin with { Region = new Rectangle(10, 20, 800, 600) }, false);
        Program.AssertEqual(0L, gdi.WindowId, "GDI WindowId zero");
        Program.Assert(gdi.Region.HasValue && gdi.Region.Value.X == 10 && gdi.Region.Value.Width == 800, "GDI Region window rect");
        Program.AssertEqual(86400, gdi.DurationSeconds, "GDI manual duration");
    }

    private static void SanitizeAndDefaultPath_ReadableAndNeverOverwrite()
    {
        var label = RecordingUxPlanner.SanitizeLabel("腾讯会议: Q4/评审?*<>|测试标题超长一二三四五六七八九十十一二三四五");
        Program.Assert(label.Length > 0 && label.Length <= 24, "label length capped");
        Program.Assert(!label.Any(c => @"\/:*?""<>|".Contains(c)), "no illegal filename chars");
        Program.Assert(RecordingUxPlanner.SanitizeLabel("///").Length > 0, "fallback label non-empty");

        var dir = Path.Combine(Path.GetTempPath(), "snapflow-test-" + Guid.NewGuid().ToString("N"));
        try
        {
            var now = new DateTime(2026, 12, 25, 9, 30, 0);
            var p1 = RecordingUxPlanner.CreateDefaultPath(dir, "腾讯会议", RecordingFormat.Mp4, now);
            Program.Assert(p1.Contains("20261225-093000") && p1.EndsWith(".mp4"), "timestamped name");
            Directory.CreateDirectory(dir);
            File.WriteAllText(p1, "existing");
            var p2 = RecordingUxPlanner.CreateDefaultPath(dir, "腾讯会议", RecordingFormat.Mp4, now);
            Program.Assert(p2 != p1 && p2.EndsWith("-2.mp4"), "never overwrites, adds -2");
        }
        finally
        {
            if (Directory.Exists(dir)) Directory.Delete(dir, true);
        }
    }

    private static void RecommendInitialTarget_ForegroundFirst()
    {
        var windows = new List<WindowInfo>
        {
            new(11, "AppA", "窗口A", new Rectangle(0, 0, 400, 300), 0),
            new(22, "AppB", "窗口B", new Rectangle(100, 100, 800, 600), 0)
        };
        var hit = RecordingUxPlanner.RecommendInitialTarget(windows, 22, 0);
        Program.Assert(hit.IsWindow && hit.WindowId == 22, "picks foreground window");
        var miss = RecordingUxPlanner.RecommendInitialTarget(windows, 999, 1);
        Program.Assert(!miss.IsWindow && miss.DisplayIndex == 1, "falls back to cursor display");
    }

    private static void OverlayAndDockPlacement_InsideWorkingAreaAndAvoidOverlap()
    {
        var cases = new (Rectangle Wa, Rectangle Sel)[]
        {
            (new Rectangle(0, 0, 1920, 1040), new Rectangle(200, 150, 1000, 600)),
            (new Rectangle(0, 0, 1366, 728), new Rectangle(50, 500, 900, 220)),
            (new Rectangle(0, 0, 1366, 728), new Rectangle(100, 0, 800, 300)),
            (new Rectangle(0, 0, 1280, 752), new Rectangle(0, 0, 1280, 752)),
        };
        foreach (var (wa, sel) in cases)
        {
            var isFull = sel.Width == wa.Width && sel.Height == wa.Height;
            var (tb, hint, err) = RecordingUxPlanner.ComputeSelectionOverlays(wa, sel, 860, 58);
            AssertInside(wa, tb, "toolbar");
            AssertInside(wa, hint, "hint");
            AssertInside(wa, err, "error");
            Program.Assert(!tb.IntersectsWith(hint), "toolbar and hint do not overlap");
            Program.Assert(!tb.IntersectsWith(err), "toolbar and error do not overlap");
            if (!isFull) Program.Assert(!tb.IntersectsWith(sel), "toolbar does not overlap non-fullscreen selection");

            var dock = RecordingUxPlanner.ComputeControlDockPlacement(wa, sel, 700, 74);
            AssertInside(wa, dock, "dock");
            if (!isFull) Program.Assert(!dock.IntersectsWith(sel), "dock does not overlap non-fullscreen target");
        }
    }

    private static void AssertInside(Rectangle outer, Rectangle inner, string label)
    {
        Program.Assert(inner.Width >= 1 && inner.Height >= 1 &&
                       inner.Left >= outer.Left && inner.Top >= outer.Top &&
                       inner.Right <= outer.Right && inner.Bottom <= outer.Bottom,
            $"{label} inside workingArea: outer={outer}, inner={inner}");
    }

    private static void ResolveToolPath_PrefersBundledOverPath()
    {
        var root = Path.Combine(Path.GetTempPath(), "snapflow-finder-" + Guid.NewGuid().ToString("N"));
        var baseDir = Path.Combine(root, "app");
        var otherBin = Path.Combine(root, "other", "bin");
        var envDir = Path.Combine(root, "envdir");
        try
        {
            Directory.CreateDirectory(Path.Combine(baseDir, "tools", "ffmpeg"));
            Directory.CreateDirectory(otherBin);
            Directory.CreateDirectory(envDir);
            var bundled = Path.Combine(baseDir, "tools", "ffmpeg", "ffmpeg.exe");
            var other = Path.Combine(otherBin, "ffmpeg.exe");
            var envTool = Path.Combine(envDir, "ffmpeg.exe");
            File.WriteAllText(other, "x");
            File.WriteAllText(envTool, "x");

            File.WriteAllText(bundled, "x");
            Program.AssertEqual(bundled, FfmpegMediaService.ResolveToolPath("ffmpeg.exe", baseDir, envDir, otherBin), "bundled wins over env and PATH");

            File.Delete(bundled);
            Program.AssertEqual(envTool, FfmpegMediaService.ResolveToolPath("ffmpeg.exe", baseDir, envDir, otherBin), "envDir wins over PATH");

            File.Delete(envTool);
            Program.AssertEqual(other, FfmpegMediaService.ResolveToolPath("ffmpeg.exe", baseDir, envDir, otherBin), "PATH fallback works");

            Program.AssertEqual(null, FfmpegMediaService.ResolveToolPath("ffprobe.exe", baseDir, null, null), "missing returns null");
        }
        finally
        {
            if (Directory.Exists(root)) Directory.Delete(root, true);
        }
    }

    private static void MediaHistory_WhitelistIncludesNewDir()
    {
        var captureRoot = @"C:\Users\test\AppData\Local\SnapFlow\Captures";
        var legacyRoot = @"C:\Users\test\AppData\Local\SnapFlow\Recordings";
        var userRoot = @"C:\Users\test\Videos\SnapFlow";
        Program.Assert(MediaHistory.IsAllowedHistoryPath(Path.Combine(userRoot, "a.mp4"), captureRoot, legacyRoot, userRoot), "new video dir allowed");
        Program.Assert(MediaHistory.IsAllowedHistoryPath(Path.Combine(legacyRoot, "b.mp4"), captureRoot, legacyRoot, userRoot), "legacy dir still allowed");
        Program.Assert(!MediaHistory.IsAllowedHistoryPath(@"D:\other\secret.mp4", captureRoot, legacyRoot, userRoot), "outside roots rejected");
    }
}
