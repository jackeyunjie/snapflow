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
    private readonly CaptureService capture = new();
    private readonly ScrollStitcher stitcher = new();
    private readonly WindowsInputService input = new();
    private Rectangle region;
    private ScrollControlForm? form;
    private TaskCompletionSource<ScrollCaptureResult?>? completion;
    private DateTime startedAt;
    private bool capturing;
    private bool automatic;
    private bool closed;

    public async Task<ScrollCaptureResult?> CaptureAsync(Rectangle captureRegion, bool automatic, bool interactive)
    {
        region = captureRegion;
        startedAt = DateTime.UtcNow;
        return interactive ? await CaptureInteractive(automatic) : await CaptureAutomatic();
    }

    private async Task<ScrollCaptureResult?> CaptureAutomatic()
    {
        var update = AppendCurrent();
        while (update.Status != ScrollStatus.End && stitcher.FrameCount < 60 && Elapsed < 120)
        {
            await Task.Delay(550);
            input.SendScroll(region);
            await Task.Delay(650);
            update = AppendCurrent();
        }
        return new ScrollCaptureResult(stitcher.Render(), stitcher.FrameCount, Elapsed);
    }

    private async Task<ScrollCaptureResult?> CaptureInteractive(bool startAutomatic)
    {
        completion = new TaskCompletionSource<ScrollCaptureResult?>(TaskCreationOptions.RunContinuationsAsynchronously);
        form = new ScrollControlForm(region);
        form.NextRequested = CaptureNext;
        form.FinishRequested = Finish;
        form.CancelRequested = Cancel;
        form.AutomaticChanged = SetAutomatic;
        input.WheelInsideRegion += WheelInsideRegion;
        if (Application.MessageLoop)
        {
            form.Show();
            await InitializeInteractive(startAutomatic);
            return await completion.Task;
        }
        _ = InitializeInteractive(startAutomatic);
        Application.Run(form);
        return await completion.Task;
    }

    private async Task InitializeInteractive(bool startAutomatic)
    {
        form!.StatusText = "选区仅包含滚动内容；避开滚动条、固定浮层、动画和视频。";
        try { input.Start(region); }
        catch (Exception error) { form.StatusText = error.Message; }
        await CaptureNext();
        if (startAutomatic)
        {
            form.SetAutomatic(true);
            SetAutomatic(true);
        }
    }

    private ScrollUpdate AppendCurrent()
    {
        using var bitmap = capture.CaptureRegion(region);
        return stitcher.Append(bitmap);
    }

    private async Task CaptureNext()
    {
        if (closed || capturing || form is null) return;
        if (stitcher.FrameCount >= 60 || Elapsed >= 120)
        {
            automatic = false;
            form.SetAutomatic(false);
            form.StatusText = "已达到时间或屏数上限，请点击“完成长图”。";
            return;
        }
        capturing = true;
        form.SetBusy(true);
        form.Hide();
        try
        {
            await Task.Delay(180);
            var update = AppendCurrent();
            using var rendered = stitcher.Render();
            var previewScale = Math.Min(220.0 / rendered.Width, 220.0 / rendered.Height);
            var preview = new Bitmap(rendered, new Size(Math.Max(1, (int)(rendered.Width * previewScale)), Math.Max(1, (int)(rendered.Height * previewScale))));
            form.Show();
            form.UpdatePreview(preview, update, stitcher.FrameCount);
            if (update.Status == ScrollStatus.End) automatic = false;
        }
        catch (Exception error)
        {
            automatic = false;
            form.Show();
            form.SetAutomatic(false);
            form.StatusText = $"{error.Message} 已保留 {stitcher.FrameCount} 屏，可重试或完成。";
        }
        finally
        {
            if (!closed) form.Show();
            capturing = false;
            form.SetBusy(false);
        }
    }

    private void WheelInsideRegion(object? sender, EventArgs e)
    {
        if (automatic || capturing || closed || form is null) return;
        form.BeginInvoke(new Action(async () =>
        {
            await Task.Delay(450);
            await CaptureNext();
        }));
    }

    private void SetAutomatic(bool enabled)
    {
        if (enabled == automatic || closed) return;
        automatic = enabled;
        if (enabled) _ = RunAutomaticInteractive();
    }

    private async Task RunAutomaticInteractive()
    {
        while (automatic && !closed && stitcher.FrameCount < 60 && Elapsed < 120)
        {
            await Task.Delay(550);
            if (!automatic || closed) break;
            try
            {
                form?.Hide();
                input.SendScroll(region);
                await Task.Delay(650);
                await CaptureNext();
            }
            catch (Exception error)
            {
                automatic = false;
                if (form is not null)
                {
                    form.Show();
                    form.SetAutomatic(false);
                    form.StatusText = error.Message;
                }
            }
        }
        automatic = false;
        if (!closed && form is not null) form.SetAutomatic(false);
    }

    private void Finish()
    {
        if (closed || capturing || stitcher.FrameCount == 0 || form is null) return;
        try
        {
            var result = new ScrollCaptureResult(stitcher.Render(), stitcher.FrameCount, Elapsed);
            closed = true;
            automatic = false;
            input.Dispose();
            form.AllowClose();
            form.Close();
            completion?.TrySetResult(result);
        }
        catch (Exception error) { form.StatusText = error.Message; }
    }

    private void Cancel()
    {
        if (closed) return;
        closed = true;
        automatic = false;
        input.Dispose();
        if (form is not null)
        {
            form.AllowClose();
            form.Close();
        }
        completion?.TrySetResult(null);
    }

    private double Elapsed => (DateTime.UtcNow - startedAt).TotalSeconds;

    public void Dispose()
    {
        input.Dispose();
        stitcher.Dispose();
        form?.Dispose();
    }
}

internal sealed class ScrollControlForm : Form
{
    private readonly Label status = new() { Dock = DockStyle.Top, Height = 82, Padding = new Padding(10), AutoEllipsis = true };
    private readonly PictureBox preview = new() { Dock = DockStyle.Fill, SizeMode = PictureBoxSizeMode.Zoom, BackColor = Color.FromArgb(24, 27, 34) };
    private readonly Label summary = new() { Dock = DockStyle.Bottom, Height = 38, TextAlign = ContentAlignment.MiddleCenter };
    private readonly Button next = new() { Text = "下一屏", AutoSize = true };
    private readonly Button finish = new() { Text = "完成长图", AutoSize = true };
    private readonly Button cancel = new() { Text = "取消", AutoSize = true };
    private readonly CheckBox automatic = new() { Text = "自动滚动", AutoSize = true };
    private bool allowClose;
    private bool updatingAutomatic;

    public Func<Task>? NextRequested { get; set; }
    public Action? FinishRequested { get; set; }
    public Action? CancelRequested { get; set; }
    public Action<bool>? AutomaticChanged { get; set; }
    public string StatusText { get => status.Text; set => status.Text = value; }

    public ScrollControlForm(Rectangle region)
    {
        Text = "滚动截图";
        Size = new Size(340, 520);
        MinimumSize = new Size(320, 420);
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        var screen = Screen.FromRectangle(region).WorkingArea;
        var x = region.Right + 16 + Width <= screen.Right ? region.Right + 16 : Math.Max(screen.Left, region.Left - Width - 16);
        var y = Math.Clamp(region.Top, screen.Top, Math.Max(screen.Top, screen.Bottom - Height));
        Location = new Point(x, y);
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Bottom, AutoSize = true, WrapContents = true, Padding = new Padding(8) };
        next.Click += async (_, _) => { if (NextRequested is not null) await NextRequested(); };
        finish.Click += (_, _) => FinishRequested?.Invoke();
        cancel.Click += (_, _) => CancelRequested?.Invoke();
        automatic.CheckedChanged += (_, _) => { if (!updatingAutomatic) AutomaticChanged?.Invoke(automatic.Checked); };
        buttons.Controls.Add(next);
        buttons.Controls.Add(finish);
        buttons.Controls.Add(cancel);
        buttons.Controls.Add(automatic);
        Controls.Add(preview);
        Controls.Add(status);
        Controls.Add(summary);
        Controls.Add(buttons);
        summary.Text = "尚未截取";
        finish.Enabled = false;
    }

    public void UpdatePreview(Bitmap image, ScrollUpdate update, int frameCount)
    {
        preview.Image?.Dispose();
        preview.Image = image;
        summary.Text = $"{frameCount} 屏 · {update.OutputHeight} 像素 · 置信度 {(int)(update.Confidence * 100)}%";
        status.Text = update.Status switch
        {
            ScrollStatus.Appended => "已保留当前屏。滚动后继续，或完成长图。",
            ScrollStatus.Duplicate => "画面未变化。请先滚动内容，再点击“下一屏”。",
            ScrollStatus.End => "连续画面重复，可能已到底。可完成长图或手动继续。",
            _ => status.Text
        };
        finish.Enabled = frameCount > 0;
    }

    public void SetBusy(bool busy)
    {
        next.Enabled = !busy;
        finish.Enabled = !busy && preview.Image is not null;
        automatic.Enabled = !busy;
    }

    public void SetAutomatic(bool value)
    {
        updatingAutomatic = true;
        automatic.Checked = value;
        updatingAutomatic = false;
    }

    public void AllowClose() => allowClose = true;

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (!allowClose) CancelRequested?.Invoke();
        base.OnFormClosing(e);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) preview.Image?.Dispose();
        base.Dispose(disposing);
    }
}
