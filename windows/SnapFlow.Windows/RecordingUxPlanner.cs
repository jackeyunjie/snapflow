using System.Text.RegularExpressions;

namespace SnapFlow.Windows;

public enum CaptureTargetKind
{
    Region,
    Window,
    Display
}

public sealed record RecordingLaunchRequest(
    CaptureTargetKind Kind,
    Rectangle? Region,
    long WindowId,
    int DisplayIndex,
    string SourceLabel,
    RecordingAudioMode AudioMode,
    bool ShowCursor,
    int OutputWidth,
    int OutputHeight);

public sealed record RecommendedTarget(bool IsWindow, long WindowId, int DisplayIndex);

public static class RecordingUxPlanner
{
    public const int ManualStopMp4DurationSeconds = 86400;

    public static string DefaultDirectory()
    {
        var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyVideos), "SnapFlow");
        Directory.CreateDirectory(dir);
        return dir;
    }

    public static string SanitizeLabel(string? label)
    {
        var cleaned = Regex.Replace(label ?? string.Empty, @"[\\/:*?""<>|\x00-\x1F]+", " ");
        cleaned = Regex.Replace(cleaned, @"\s+", " ").Trim().Trim('.');
        if (cleaned.Length > 24) cleaned = cleaned.Substring(0, 24).TrimEnd();
        return string.IsNullOrWhiteSpace(cleaned) ? "录屏" : cleaned;
    }

    public static string CreateDefaultPath(string directory, string sourceLabel, RecordingFormat format, DateTime? now = null)
    {
        Directory.CreateDirectory(directory);
        var ext = RecordingOptionsValidator.Extension(format);
        var stem = $"{SanitizeLabel(sourceLabel)}-{(now ?? DateTime.Now):yyyyMMdd-HHmmss}";
        var candidate = Path.Combine(directory, stem + ext);
        var index = 2;
        while (File.Exists(candidate))
        {
            candidate = Path.Combine(directory, $"{stem}-{index}{ext}");
            index++;
        }
        return candidate;
    }

    public static RecordingOptions BuildMp4Options(RecordingLaunchRequest req, bool useTrueWindowCapture)
    {
        Rectangle? region = req.Region;
        long windowId = 0;
        if (req.Kind == CaptureTargetKind.Window)
        {
            if (useTrueWindowCapture)
            {
                region = null;
                windowId = req.WindowId;
            }
            else
            {
                if (!req.Region.HasValue || req.Region.Value.Width < 4 || req.Region.Value.Height < 4)
                    throw new RecordingException("INVALID_INPUT", "缺少录制区域。", 2);
                region = req.Region;
            }
        }
        else if (!req.Region.HasValue || req.Region.Value.Width < 4 || req.Region.Value.Height < 4)
        {
            throw new RecordingException("INVALID_INPUT", "缺少录制区域。", 2);
        }

        var options = new RecordingOptions(
            RecordingFormat.Mp4, region, req.DisplayIndex, 12, 960, req.ShowCursor,
            ManualStopMp4DurationSeconds, req.AudioMode, windowId, req.OutputWidth, req.OutputHeight);
        RecordingOptionsValidator.Validate(options);
        return options;
    }

    public static RecommendedTarget RecommendInitialTarget(IReadOnlyList<WindowInfo> windows, long foregroundHwnd, int cursorDisplayIndex)
    {
        var hit = windows.FirstOrDefault(w => w.Id == foregroundHwnd);
        if (hit is not null) return new RecommendedTarget(true, hit.Id, hit.DisplayIndex);
        return new RecommendedTarget(false, 0, cursorDisplayIndex);
    }

    public static (Rectangle Toolbar, Rectangle Hint, Rectangle ErrorBubble) ComputeSelectionOverlays(Rectangle workingArea, Rectangle? selection, int toolbarWidth, int toolbarHeight)
    {
        var tw = Math.Min(toolbarWidth, Math.Max(1, workingArea.Width - 16));
        var th = Math.Min(toolbarHeight, Math.Max(1, workingArea.Height - 16));
        var waLeft = workingArea.Left + 8;
        var waRight = workingArea.Right - 8;
        var maxTx = Math.Max(waLeft, waRight - tw);
        var cx = selection.HasValue && selection.Value.Width > 0
            ? selection.Value.Left + selection.Value.Width / 2
            : workingArea.Left + workingArea.Width / 2;
        var tx = Clamp(cx - tw / 2, waLeft, maxTx);

        var waTop = workingArea.Top + 8;
        var waBottom = workingArea.Bottom - 8;
        int ty;
        if (selection.HasValue && selection.Value.Width >= 4)
        {
            var s = selection.Value;
            var below = s.Bottom + 12;
            var above = s.Top - th - 12;
            if (below + th <= waBottom) ty = below;
            else if (above >= waTop) ty = above;
            else ty = Clamp(waBottom - th - 62, waTop, Math.Max(waTop, waBottom - th));
        }
        else
        {
            ty = Clamp(waBottom - th - 64, waTop, Math.Max(waTop, waBottom - th));
        }
        var toolbar = new Rectangle(tx, ty, tw, th);

        const int hintH = 36;
        const int errH = 32;
        var hw = Math.Min(680, Math.Max(1, workingArea.Width - 32));
        var maxHx = Math.Max(workingArea.Left + 8, workingArea.Right - 8 - hw);
        var hx = Clamp(cx - hw / 2, workingArea.Left + 8, maxHx);
        if (hx + hw > workingArea.Right - 8) hx = Math.Max(workingArea.Left + 8, workingArea.Right - 8 - hw);

        var hintY = selection.HasValue ? selection.Value.Top - hintH - 10 : toolbar.Top - hintH - 6;
        if (hintY < workingArea.Top || Overlaps(new Rectangle(hx, hintY, hw, hintH), toolbar))
            hintY = toolbar.Top - hintH - 6;
        if (hintY < workingArea.Top || Overlaps(new Rectangle(hx, hintY, hw, hintH), toolbar))
            hintY = toolbar.Bottom + 6;
        hintY = Clamp(hintY, workingArea.Top, Math.Max(workingArea.Top, workingArea.Bottom - hintH));
        var hint = new Rectangle(hx, hintY, hw, hintH);

        var ew = Math.Min(440, hw);
        var maxEx = Math.Max(workingArea.Left + 8, workingArea.Right - 8 - ew);
        var ex = Clamp(cx - ew / 2, workingArea.Left + 8, maxEx);
        if (ex + ew > workingArea.Right - 8) ex = Math.Max(workingArea.Left + 8, workingArea.Right - 8 - ew);
        var errY = hintY - errH - 4;
        var errCandidate = new Rectangle(ex, errY, ew, errH);
        if (errY < workingArea.Top || Overlaps(errCandidate, toolbar) || Overlaps(errCandidate, hint))
            errY = hintY + hintH + 4;
        errY = Clamp(errY, workingArea.Top, Math.Max(workingArea.Top, workingArea.Bottom - errH));
        var errorBubble = new Rectangle(ex, errY, ew, errH);

        return (toolbar, hint, errorBubble);
    }

    public static Rectangle ComputeControlDockPlacement(Rectangle workingArea, Rectangle? targetRect, int dockWidth, int dockHeight, bool avoidTarget = true)
    {
        var dw = Math.Min(dockWidth, Math.Max(1, workingArea.Width - 16));
        var dh = Math.Min(dockHeight, Math.Max(1, workingArea.Height - 16));
        int y;
        if (avoidTarget && targetRect.HasValue && targetRect.Value.Width >= 4)
        {
            var t = targetRect.Value;
            var below = t.Bottom + 12;
            var above = t.Top - dh - 12;
            if (below + dh <= workingArea.Bottom - 8) y = below;
            else if (above >= workingArea.Top + 8) y = above;
            else y = workingArea.Bottom - dh - 12;
        }
        else
        {
            y = workingArea.Bottom - dh - 12;
        }
        y = Clamp(y, workingArea.Top, Math.Max(workingArea.Top, workingArea.Bottom - dh));
        var cx = targetRect.HasValue ? targetRect.Value.Left + targetRect.Value.Width / 2 : workingArea.Left + workingArea.Width / 2;
        var maxX = Math.Max(workingArea.Left, workingArea.Right - dw);
        var x = Clamp(cx - dw / 2, workingArea.Left, maxX);
        return new Rectangle(x, y, dw, dh);
    }

    private static bool Overlaps(Rectangle a, Rectangle b) => a.IntersectsWith(b);

    private static int Clamp(int value, int min, int max) => value < min ? min : value > max ? max : value;
}
