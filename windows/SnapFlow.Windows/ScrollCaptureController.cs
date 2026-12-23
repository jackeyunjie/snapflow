using System.Diagnostics;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public sealed class ScrollCaptureResult : IDisposable
{
    public Bitmap Image { get; }
    public int FrameCount { get; }
    public double Duration { get; }

    public ScrollCaptureResult(Bitmap image, int frameCount, double duration)
    {
        Image = image;
        FrameCount = frameCount;
        Duration = duration;
    }

    public void Dispose() => Image.Dispose();
}

public sealed class ScrollCaptureController : IDisposable
{
    private const string UiPiHintText = "目标窗口可能为管理员权限，可切『手动滚动』或以管理员身份运行 SnapFlow";
    private const int MaxFrames = 60;
    private const int MaxHeight = 32_768;
    private const double MaxSeconds = 120.0;

    private readonly CaptureService capture = new();
    private readonly ScrollStitcher stitcher = new();
    private readonly WindowsInputService input = new();
    private readonly ScrollStepPlanner planner = new();

    private Rectangle region;
    private ScrollCaptureHudForm? hud;
    private TaskCompletionSource<ScrollCaptureResult?>? completion;
    private ApplicationContext? ownedAppContext;
    private KeyboardFinishHook? keyHook;
    private DateTime startedAt;

    private Bitmap? lastAcceptedImage;
    private byte[]? lastAcceptedPixels;
    private string? currentHint;
    private bool closed;
    private bool automatic;
    private bool paused;
    private int lowProgressSteps;
    private int consecutiveManualFailures;
    private int manualReanchorCount;

    public bool EnableKeyboardHook { get; set; } = true;
    public bool KeyboardHookActive => keyHook?.IsInstalled == true;
    public int FrameCount => stitcher.FrameCount;
    public int OutputHeight => stitcher.OutputHeight;
    public bool IsAutomatic => automatic;
    public bool IsPaused => paused;
    public bool IsClosed => closed;
    public int LastAcceptedRevision { get; private set; }
    public int ManualReanchorCount => manualReanchorCount;
    public int ManualOverlapFailureCount => consecutiveManualFailures;
    public ScrollStepPlanner StepPlanner => planner;

    public IntPtr HudHandle => hud is not null && hud.IsHandleCreated ? hud.Handle : IntPtr.Zero;
    public bool IsHudVisible => hud is not null && !hud.IsDisposed && hud.Visible;
    public bool HudDisplayAffinityExcluded => hud?.DisplayAffinityExcluded ?? false;
    public string PrimaryStatusText => hud?.PrimaryStatusText ?? "";
    public string SecondaryStatusText => hud?.SecondaryStatusText ?? "";
    public string? LastHint => hud?.LastHint ?? currentHint;
    public bool HudAutoHighlighted => hud?.IsAutoHighlighted ?? false;
    public bool HudManualHighlighted => hud?.IsManualHighlighted ?? false;
    public bool PauseButtonVisible => hud?.PauseButtonVisible ?? false;
    public string PauseButtonText => hud?.PauseButtonText ?? "";
    public bool HudStatusTextFits => hud?.StatusTextFits() ?? true;

    public Rectangle GetHudPhysicalBounds()
    {
        if (HudHandle == IntPtr.Zero) return Rectangle.Empty;
        return GetWindowRect(HudHandle, out var r)
            ? Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom)
            : Rectangle.Empty;
    }

    public IntPtr FindHudButtonHandle(string text)
    {
        if (hud is null || hud.IsDisposed) return IntPtr.Zero;
        var button = hud.Controls.OfType<Button>().FirstOrDefault(b => b.Text == text);
        return button?.Handle ?? IntPtr.Zero;
    }

    public async Task<ScrollCaptureResult?> CaptureAsync(Rectangle captureRegion, bool automatic, bool interactive)
    {
        region = captureRegion;
        startedAt = DateTime.UtcNow;
        this.automatic = automatic;
        return interactive ? await CaptureInteractiveAsync(automatic) : await CaptureNonInteractiveAsync();
    }

    public void SwitchMode(bool toAutomatic) => InvokeUi(() =>
    {
        if (closed) return;
        automatic = toAutomatic;
        paused = false;
        planner.ResetOverlapFailures();
        consecutiveManualFailures = 0;
        lowProgressSteps = 0;
        currentHint = null;
        UpdateHud();
    });

    public void TogglePause() => InvokeUi(() =>
    {
        if (closed || !automatic) return;
        paused = !paused;
        UpdateHud();
    });

    public void RequestFinish() => InvokeUi(DoFinish);

    public void RequestCancel() => InvokeUi(DoCancel);

    private void InvokeUi(Action action)
    {
        if (hud is not null && !hud.IsDisposed && hud.IsHandleCreated && hud.InvokeRequired)
            hud.Invoke(action);
        else
            action();
    }

    private void SetupInteractiveSession(bool startAutomatic)
    {
        hud = new ScrollCaptureHudForm
        {
            ModeSelected = SwitchMode,
            PauseToggleRequested = TogglePause,
            FinishRequested = RequestFinish,
            CancelRequested = RequestCancel
        };
        completion = new TaskCompletionSource<ScrollCaptureResult?>(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    private async Task<ScrollCaptureResult?> CaptureInteractiveAsync(bool startAutomatic)
    {
        SetupInteractiveSession(startAutomatic);
        var completionTask = completion!.Task;
        if (Application.MessageLoop)
        {
            StartHudAndSession(startAutomatic);
            return await completionTask;
        }

        ownedAppContext = new ApplicationContext();
        hud!.BeginInvoke(new Action(() => StartHudAndSession(startAutomatic)));
        Application.Run(ownedAppContext);
        return await completionTask;
    }

    private void StartHudAndSession(bool startAutomatic)
    {
        if (closed || hud is null) return;
        _ = hud.Handle;
        hud.PlaceOutsideRegion(region, Screen.FromRectangle(region).WorkingArea);
        hud.Show();
        hud.KeepTopmostNoActivate();

        automatic = startAutomatic;
        paused = false;
        planner.Initialize(region.Height);
        input.MoveCursorToRegionCenter(region);
        AppendFirstFrame();
        UpdateHud();

        if (EnableKeyboardHook && Environment.GetEnvironmentVariable("SNAPFLOW_DISABLE_KEY_HOOK") != "1")
        {
            try
            {
                keyHook = new KeyboardFinishHook(() =>
                {
                    if (hud is not null && !hud.IsDisposed && hud.IsHandleCreated)
                        hud.BeginInvoke(new Action(RequestFinish));
                });
            }
            catch
            {
                keyHook = null;
            }
        }

        _ = RunInteractiveSessionLoopAsync();
    }

    private void AppendFirstFrame()
    {
        using var bitmap = capture.CaptureRegion(region);
        stitcher.Append(bitmap);
        SetLastAccepted(bitmap);
    }

    private void SetLastAccepted(Bitmap frame)
    {
        lastAcceptedImage?.Dispose();
        lastAcceptedImage = new Bitmap(frame);
        lastAcceptedPixels = ExtractPixels(frame);
        LastAcceptedRevision++;
    }

    private void UpdateHud()
    {
        if (closed || hud is null || hud.IsDisposed) return;
        hud.UpdateState(automatic, paused, stitcher.FrameCount, stitcher.OutputHeight, currentHint);
    }

    private async Task RunInteractiveSessionLoopAsync()
    {
        while (!closed)
        {
            try
            {
                if (automatic) await RunAutoIterationAsync();
                else await RunManualIterationAsync();
            }
            catch (Exception error) when (!closed)
            {
                if (error is OperationCanceledException) continue;
                if (automatic)
                {
                    paused = true;
                    currentHint = $"自动暂停：{Shorten(error.Message)}";
                    UpdateHud();
                    await Task.Delay(300);
                }
                else
                {
                    currentHint = $"捕获重试中：{Shorten(error.Message)}";
                    UpdateHud();
                    await Task.Delay(200);
                }
            }
        }
    }

    private static string Shorten(string text) => text.Length <= 24 ? text : text[..24];

    private async Task RunAutoIterationAsync()
    {
        if (closed || !automatic) return;
        if (paused)
        {
            await Task.Delay(100);
            return;
        }
        if (stitcher.FrameCount >= MaxFrames || stitcher.OutputHeight >= MaxHeight || Elapsed >= MaxSeconds)
        {
            DoFinish();
            return;
        }

        await Task.Delay(40);
        if (closed || !automatic || paused) return;

        var planDetents = Math.Max(1, planner.CurrentDetents);
        var sent = await input.SendWheelDetentsAsync(region, planDetents, () => automatic && !closed && !paused, repositionCursor: true);
        planner.RecordSent(sent);

        var stable = await CaptureStableFrameAsync(600, 65, () => automatic && !closed);
        if (closed || !automatic)
        {
            stable.Dispose();
            return;
        }

        var outcome = await AppendAutoWithRecoveryAsync(stable, sent, nonInteractive: false);
        if (closed || !automatic) return;
        if (outcome is AutoAppendOutcome.End or AutoAppendOutcome.LimitReached)
            DoFinish();
    }

    private async Task RunManualIterationAsync()
    {
        await Task.Delay(100);
        if (closed || automatic) return;

        using var frame = capture.CaptureRegion(region);
        var bytes = ExtractPixels(frame);
        if (lastAcceptedPixels is not null && bytes.AsSpan().SequenceEqual(lastAcceptedPixels))
        {
            if (consecutiveManualFailures > 0 || currentHint is not null)
            {
                consecutiveManualFailures = 0;
                currentHint = null;
                UpdateHud();
            }
            return;
        }

        if (stitcher.FrameCount >= MaxFrames)
        {
            currentHint = "已达 60 屏上限 · 点 ✓ 结束";
            UpdateHud();
            return;
        }

        try
        {
            var update = stitcher.Append(frame);
            switch (update.Status)
            {
                case ScrollStatus.Appended:
                    SetLastAccepted(frame);
                    consecutiveManualFailures = 0;
                    currentHint = stitcher.FrameCount >= MaxFrames ? "已达 60 屏上限 · 点 ✓ 结束" : null;
                    UpdateHud();
                    break;
                case ScrollStatus.Duplicate:
                    currentHint = "画面未推进 · 点 ✓ 结束";
                    UpdateHud();
                    break;
                case ScrollStatus.End:
                    currentHint = "已到边界 · 点 ✓ 结束";
                    UpdateHud();
                    break;
            }
        }
        catch (ScrollException error) when (error.Code is "HEIGHT_LIMIT" or "FRAME_LIMIT")
        {
            currentHint = "已达高度/屏数上限 · 点 ✓ 结束";
            UpdateHud();
        }
        catch (ScrollException error) when (error.Code == "OVERLAP_UNRELIABLE")
        {
            consecutiveManualFailures++;
            if (consecutiveManualFailures >= 15)
            {
                stitcher.Reanchor(frame);
                manualReanchorCount++;
                SetLastAccepted(frame);
                consecutiveManualFailures = 0;
                currentHint = "已按当前帧对齐 · 保留已拼内容";
            }
            else
            {
                currentHint = "滚慢半屏更稳";
            }
            UpdateHud();
        }
    }

    private enum AutoAppendOutcome
    {
        Appended,
        Duplicate,
        End,
        LimitReached,
        SwitchedToManual
    }

    private async Task<AutoAppendOutcome> AppendAutoWithRecoveryAsync(Bitmap frame, int sentThisStep, bool nonInteractive)
    {
        Bitmap current = frame;
        try
        {
            while (true)
            {
                var prevHeight = stitcher.OutputHeight;
                try
                {
                    var update = stitcher.Append(current);
                    switch (update.Status)
                    {
                        case ScrollStatus.Appended:
                        {
                            var added = stitcher.OutputHeight - prevHeight;
                            var calibrationSent = sentThisStep > 0
                                ? sentThisStep
                                : Math.Max(1, (int)Math.Round(added / planner.PixelsPerDetentEstimate));
                            planner.OnAppendResult(added, region.Height, calibrationSent);
                            SetLastAccepted(current);
                            lowProgressSteps = added < Math.Max(8, (int)(region.Height * 0.04)) ? lowProgressSteps + 1 : 0;
                            currentHint = lowProgressSteps >= 2 ? "接近底部 · 确认中" : null;
                            UpdateHud();
                            return lowProgressSteps >= 3 ? AutoAppendOutcome.End : AutoAppendOutcome.Appended;
                        }
                        case ScrollStatus.Duplicate:
                            lowProgressSteps++;
                            if (!nonInteractive) currentHint = UiPiHintText;
                            UpdateHud();
                            return AutoAppendOutcome.Duplicate;
                        case ScrollStatus.End:
                            UpdateHud();
                            return AutoAppendOutcome.End;
                    }
                }
                catch (ScrollException error) when (error.Code is "HEIGHT_LIMIT" or "FRAME_LIMIT")
                {
                    return AutoAppendOutcome.LimitReached;
                }
                catch (ScrollException error) when (error.Code == "OVERLAP_UNRELIABLE")
                {
                    var rollbackDetents = planner.OnOverlapFailure(region.Height);
                    if (planner.ConsecutiveOverlapFailures >= 4)
                    {
                        if (nonInteractive) throw;
                        SwitchMode(false);
                        return AutoAppendOutcome.SwitchedToManual;
                    }

                    currentHint = "重叠未匹配 · 回滚找回中";
                    UpdateHud();
                    await input.SendWheelDetentsAsync(region, -rollbackDetents, () => automatic && !closed && !paused, repositionCursor: false);
                    await Task.Delay(40);
                    var nextFrame = await CaptureStableFrameAsync(500, 65, () => automatic && !closed && (nonInteractive || !paused));
                    if (!nonInteractive && (!automatic || closed))
                    {
                        nextFrame.Dispose();
                        return AutoAppendOutcome.SwitchedToManual;
                    }
                    current.Dispose();
                    current = nextFrame;
                    sentThisStep = 0;
                }
            }
        }
        finally
        {
            current.Dispose();
        }
    }

    private async Task<ScrollCaptureResult?> CaptureNonInteractiveAsync()
    {
        await Task.Delay(200);
        AppendFirstFrame();
        planner.Initialize(region.Height);

        while (stitcher.FrameCount < MaxFrames && stitcher.OutputHeight < MaxHeight && Elapsed < MaxSeconds)
        {
            if (stitcher.FrameCount >= MaxFrames || stitcher.OutputHeight >= MaxHeight) break;
            await Task.Delay(60);
            var planDetents = Math.Max(1, planner.CurrentDetents);
            var sent = await input.SendWheelDetentsAsync(region, planDetents, null, repositionCursor: true);
            planner.RecordSent(sent);
            var stable = await CaptureStableFrameAsync(600, 65, () => true);
            var outcome = await AppendAutoWithRecoveryAsync(stable, sent, nonInteractive: true);
            if (outcome is AutoAppendOutcome.End or AutoAppendOutcome.LimitReached) break;
        }

        return new ScrollCaptureResult(stitcher.Render(), stitcher.FrameCount, Elapsed);
    }

    private async Task<Bitmap> CaptureStableFrameAsync(int timeoutMs, int intervalMs, Func<bool> keepWaiting)
    {
        var timer = Stopwatch.StartNew();
        var current = capture.CaptureRegion(region);
        var currentBytes = ExtractPixels(current);
        try
        {
            while (timer.ElapsedMilliseconds < timeoutMs && keepWaiting())
            {
                await Task.Delay(intervalMs);
                if (!keepWaiting()) break;
                var next = capture.CaptureRegion(region);
                var nextBytes = ExtractPixels(next);
                if (nextBytes.AsSpan().SequenceEqual(currentBytes))
                {
                    current.Dispose();
                    return next;
                }
                current.Dispose();
                current = next;
                currentBytes = nextBytes;
            }
            return current;
        }
        catch
        {
            current.Dispose();
            throw;
        }
    }

    private void DoFinish()
    {
        if (closed) return;
        if (stitcher.FrameCount == 0)
        {
            DoCancel();
            return;
        }
        closed = true;
        automatic = false;
        paused = false;
        StopKeyboardHook();
        var result = new ScrollCaptureResult(stitcher.Render(), stitcher.FrameCount, Elapsed);
        CloseHudOnce();
        completion?.TrySetResult(result);
        ownedAppContext?.ExitThread();
    }

    private void DoCancel()
    {
        if (closed) return;
        closed = true;
        automatic = false;
        paused = false;
        StopKeyboardHook();
        CloseHudOnce();
        completion?.TrySetResult(null);
        ownedAppContext?.ExitThread();
    }

    private void CloseHudOnce()
    {
        if (hud is null || hud.IsDisposed) return;
        hud.AllowClose();
        hud.Close();
    }

    private void StopKeyboardHook()
    {
        keyHook?.Dispose();
        keyHook = null;
    }

    private double Elapsed => (DateTime.UtcNow - startedAt).TotalSeconds;

    private static byte[] ExtractPixels(Bitmap bitmap)
    {
        BitmapData? data = null;
        try
        {
            data = bitmap.LockBits(new Rectangle(0, 0, bitmap.Width, bitmap.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            var bytes = new byte[data.Stride * data.Height];
            Marshal.Copy(data.Scan0, bytes, 0, bytes.Length);
            return bytes;
        }
        finally
        {
            if (data is not null) bitmap.UnlockBits(data);
        }
    }

    public void Dispose()
    {
        closed = true;
        automatic = false;
        StopKeyboardHook();
        input.Dispose();
        stitcher.Dispose();
        lastAcceptedImage?.Dispose();
        lastAcceptedImage = null;
        if (hud is not null && !hud.IsDisposed) hud.Dispose();
        GC.SuppressFinalize(this);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left, Top, Right, Bottom;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool GetWindowRect(IntPtr hWnd, out NativeRect lpRect);
}
