namespace SnapFlow.Windows;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
#if NETFRAMEWORK
        LegacyStartup.InitializeForNetFramework();
#else
        ApplicationConfiguration.Initialize();
#endif
        Application.Run(new MainForm());
        return 0;
    }
}

public sealed class MainForm : Form
{
    private readonly CaptureService capture = new();
    private readonly CaptureHistory history = new();
    private readonly MediaHistory mediaHistory = new();
    private readonly HotkeyService hotkeys = new();
    private IRecordingSession? activeRecorder;
    private RecordingControlForm? recordingControl;

    public MainForm()
    {
        Text = "SnapFlow Windows";
        MinimumSize = new Size(680, 420);
        Size = new Size(820, 540);
        var toolbar = new FlowLayoutPanel { Dock = DockStyle.Top, AutoSize = true, Padding = new Padding(10), WrapContents = true };
        toolbar.Controls.Add(Button("全屏截图", async (_, _) => await CaptureImage(() => capture.CaptureFullscreen())));
        toolbar.Controls.Add(Button("窗口截图", CaptureWindow));
        toolbar.Controls.Add(Button("区域截图", CaptureArea));
        toolbar.Controls.Add(Button("长截图", (_, _) => StartAreaCapture(CaptureMode.Scroll)));
        toolbar.Controls.Add(Button("剪贴板表格出分带图", async (_, _) => await RunTableShot(false)));
        toolbar.Controls.Add(Button("剪贴板表格出整宽图", async (_, _) => await RunTableShot(true)));
        toolbar.Controls.Add(Button("截图历史", OpenHistory));
        toolbar.Controls.Add(Button("快捷键设置", OpenHotkeySettings));
        var explanation = new Label
        {
            Dock = DockStyle.Fill,
            Padding = new Padding(24),
            Font = new Font("Microsoft YaHei UI", 13),
            Text = "全屏、窗口和区域截图，支持文字、箭头、复制、PNG / JPEG 和本机 OCR。\n\n长截图支持自动滚动与手动滚轮双模式实时切换；剪贴板表格一键出分带图 / 整宽图（默认快捷键 Ctrl+Alt+T）；区域或全屏可录制 MP4 / GIF。\n\n全部保存在本机历史，不上传。"
        };
        Controls.Add(explanation);
        Controls.Add(toolbar);
        hotkeys.CaptureRequested += (_, eventArgs) => StartAreaCapture(eventArgs.Mode);
        hotkeys.TableShotRequested += async (_, _) => await RunTableShot(false);
        try { hotkeys.Start(this); }
        catch (Exception error) { MessageBox.Show(this, error.Message, "快捷键不可用", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
    }

    private static Button Button(string title, EventHandler handler)
    {
        var button = new Button { Text = title, AutoSize = true, Margin = new Padding(5), Padding = new Padding(6) };
        button.Click += handler;
        return button;
    }

    private async void CaptureWindow(object? sender, EventArgs e)
    {
        using var picker = new WindowPickerForm(capture.ListWindows());
        if (picker.ShowDialog(this) != DialogResult.OK || picker.SelectedWindow is null) return;
        var id = picker.SelectedWindow.Id;
        await CaptureImage(() => capture.CaptureWindow(id));
    }

    private void CaptureArea(object? sender, EventArgs e) => StartAreaCapture(CaptureMode.Screenshot);

    private async void StartAreaCapture(CaptureMode initialMode)
    {
        Hide();
        Rectangle region;
        CaptureMode mode;
        RecordingAudioMode pickerAudioMode;
        int pickerDuration;
        using (var picker = new RegionSelectionForm(initialMode))
        {
            if (picker.ShowDialog() != DialogResult.OK)
            {
                Show();
                return;
            }
            region = picker.SelectedRegion;
            mode = picker.SelectedMode;
            pickerAudioMode = picker.SelectedAudioMode;
            pickerDuration = picker.SelectedDurationSeconds;
        }
        if (mode == CaptureMode.Screenshot)
        {
            await CaptureImage(() => capture.CaptureRegion(region), hideWindow: false);
            return;
        }
        if (mode == CaptureMode.Scroll)
        {
            await CaptureScroll(region);
            return;
        }
        await StartRecording(region, mode, pickerAudioMode, pickerDuration);
    }

    private async Task CaptureScroll(Rectangle region)
    {
        try
        {
            using var controller = new ScrollCaptureController();
            using var result = await controller.CaptureAsync(region, automatic: true, interactive: true);
            if (result is null) return;
            var descriptor = history.Save(result.Image);
            new ScrollResultForm(descriptor, result.FrameCount, result.Duration).Show(this);
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "长截图失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            Show();
        }
    }

    private Task RunTableShot(bool full)
    {
        try
        {
            var snapshot = ClipboardTableReader.ReadSnapshotSta();
            TableGridModel? model = null;
            if (!string.IsNullOrWhiteSpace(snapshot.Html) && snapshot.Html.Contains("<table", StringComparison.OrdinalIgnoreCase))
                model = TableGridParser.ParseHtmlTables(TableGridParser.ExtractHtmlFragment(snapshot.Html!));
            model ??= TableGridParser.ParseText(snapshot.UnicodeText);

            if (model is null)
            {
                var message = snapshot.HasImage
                    ? "剪贴板里当前是图片而非表格。本功能只处理表格且未改动剪贴板；如需处理图片可在截图后使用编辑器或粘贴到支持图片的应用。"
                    : "剪贴板里没有识别到表格（支持网页 HTML 表格、Markdown、TSV、CSV 文本），未改动剪贴板。";
                MessageBox.Show(this, message, "剪贴板表格出图", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return Task.CompletedTask;
            }

            using var bitmap = TableSnapshotRenderer.RenderTable(model, full ? "full" : "banded", TableSnapshotRenderer.DefaultBandWidth, out var bandCount, out _, out _);
            var descriptor = history.Save(bitmap);
            new TableResultForm(descriptor, full ? "整宽表" : $"分带图（{bandCount} 带）").Show(this);
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "剪贴板表格出图失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        return Task.CompletedTask;
    }

    private async Task StartRecording(Rectangle region, CaptureMode mode, RecordingAudioMode audioMode, int durationSeconds)
    {
        if (activeRecorder is not null)
        {
            Show();
            MessageBox.Show(this, "已有录制任务，请先停止或取消。", "录制");
            return;
        }
        IRecordingSession recorder = durationSeconds > 120 && mode == CaptureMode.Mp4 ? new SegmentedRecordingService() : new ScreenRecorder();
        activeRecorder = recorder;
        var format = mode == CaptureMode.Mp4 ? RecordingFormat.Mp4 : RecordingFormat.Gif;
        var options = new RecordingOptions(format, region, 0, 12, 960, true, mode == CaptureMode.Mp4 ? durationSeconds : 120, mode == CaptureMode.Mp4 ? audioMode : RecordingAudioMode.None);
        var control = new RecordingControlForm(recorder, TimeSpan.FromSeconds(options.DurationSeconds));
        recordingControl = control;
        control.Show();
        try
        {
            await recorder.StartAsync(options, RecordingOptionsValidator.NewOutputPath(format), overwrite: false);
            _ = ObserveRecording(recorder);
        }
        catch (Exception error)
        {
            control.CloseFromRecorder();
            control.Dispose();
            recordingControl = null;
            activeRecorder = null;
            recorder.Dispose();
            Show();
            MessageBox.Show(this, error.Message, "录制失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private async Task ObserveRecording(IRecordingSession recorder)
    {
        try
        {
            var descriptor = await recorder.Completion;
            Show();
            new RecordingCompletionForm(descriptor).Show(this);
        }
        catch (TaskCanceledException) { }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "录制失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            if (activeRecorder == recorder)
            {
                recordingControl?.CloseFromRecorder();
                recordingControl?.Dispose();
                recordingControl = null;
                activeRecorder = null;
                recorder.Dispose();
                Show();
            }
        }
    }

    private void OpenHotkeySettings(object? sender, EventArgs e)
    {
        using var dialog = new HotkeySettingsForm(hotkeys.Settings);
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        try { hotkeys.Update(dialog.Value); }
        catch (Exception error) { MessageBox.Show(this, error.Message, "快捷键设置", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
    }

    private async Task CaptureImage(Func<Bitmap> action, bool hideWindow = true)
    {
        try
        {
            if (hideWindow)
            {
                Hide();
                await Task.Delay(250);
            }
            using var bitmap = action();
            var descriptor = history.Save(bitmap);
            var editor = new AnnotationEditorForm(new Bitmap(bitmap), descriptor.Path);
            editor.Show(this);
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "截图失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            Show();
        }
    }

    private void OpenHistory(object? sender, EventArgs e)
    {
        using var picker = new HistoryForm(mediaHistory.List());
        if (picker.ShowDialog(this) != DialogResult.OK || picker.SelectedPath is null) return;
        try
        {
            if (picker.CopyRequested)
            {
                mediaHistory.CopyFile(picker.SelectedPath);
                return;
            }
            if (picker.SelectedKind == "image")
            {
                using var bitmap = mediaHistory.OpenImage(picker.SelectedPath);
                new AnnotationEditorForm(new Bitmap(bitmap), picker.SelectedPath).Show(this);
            }
            else mediaHistory.OpenContainingDirectory(picker.SelectedPath);
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "无法打开历史记录", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }
    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        hotkeys.Dispose();
        base.OnFormClosed(e);
    }
}

public sealed class ScrollResultForm : Form
{
    private readonly Bitmap ownedBitmap;
    private readonly ImageDescriptor descriptor;
    private readonly Label status = new() { Dock = DockStyle.Bottom, Height = 34, Padding = new Padding(10, 8, 0, 0), Text = "长图已保存到本机截图历史。" };

    public ScrollResultForm(ImageDescriptor descriptor, int frameCount, double duration)
    {
        this.descriptor = descriptor;
        using (var source = Image.FromFile(descriptor.Path))
            ownedBitmap = new Bitmap(source);

        Text = "长截图完成";
        StartPosition = FormStartPosition.CenterScreen;
        Size = new Size(680, 260);
        MinimumSize = new Size(640, 240);
        TopMost = true;

        var summary = new Label
        {
            Dock = DockStyle.Top,
            Height = 68,
            Padding = new Padding(14, 12, 10, 4),
            Text = $"长截图完成 · {descriptor.PixelWidth}×{descriptor.PixelHeight} 像素 · 拼接 {frameCount} 屏 · 用时 {duration:F1} 秒\n已保存：{descriptor.Path}"
        };
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Top, AutoSize = true, Padding = new Padding(10, 4, 10, 8), WrapContents = true };
        buttons.Controls.Add(MakeButton("复制图片", CopyImage));
        buttons.Controls.Add(MakeButton("另存为", SaveAs));
        buttons.Controls.Add(MakeButton("打开所在目录", OpenDirectory));
        buttons.Controls.Add(MakeButton("关闭", (_, _) => Close()));

        Controls.Add(status);
        Controls.Add(buttons);
        Controls.Add(summary);
    }

    private static Button MakeButton(string title, EventHandler onClick)
    {
        var b = new Button { Text = title, AutoSize = true, Margin = new Padding(6), Padding = new Padding(10, 4, 10, 4) };
        b.Click += onClick;
        return b;
    }

    private void CopyImage(object? sender, EventArgs e)
    {
        try
        {
            ClipboardService.CopyImage(ownedBitmap);
            status.Text = "已复制长图到剪贴板，可直接粘贴。";
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "复制图片失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private void SaveAs(object? sender, EventArgs e)
    {
        using var dialog = new SaveFileDialog
        {
            Filter = "PNG 图片|*.png",
            FileName = Path.GetFileName(descriptor.Path),
            AddExtension = true,
            OverwritePrompt = true
        };
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        try
        {
            ImageOutput.Save(ownedBitmap, dialog.FileName, overwrite: true);
            status.Text = $"已另存到：{dialog.FileName}";
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "另存失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private void OpenDirectory(object? sender, EventArgs e)
    {
        try
        {
            new MediaHistory().OpenContainingDirectory(descriptor.Path);
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "打开目录失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) ownedBitmap.Dispose();
        base.Dispose(disposing);
    }
}

public sealed class TableResultForm : Form
{
    private readonly Bitmap ownedBitmap;
    private readonly ImageDescriptor descriptor;
    private readonly Label status = new() { Dock = DockStyle.Bottom, Height = 34, Padding = new Padding(10, 8, 0, 0), Text = "表格图片已保存到本机截图历史，剪贴板内容未改动。" };

    public TableResultForm(ImageDescriptor descriptor, string layoutLabel)
    {
        this.descriptor = descriptor;
        using (var source = Image.FromFile(descriptor.Path))
            ownedBitmap = new Bitmap(source);

        Text = "剪贴板表格出图完成";
        StartPosition = FormStartPosition.CenterScreen;
        Size = new Size(680, 260);
        MinimumSize = new Size(640, 240);
        TopMost = true;

        var summary = new Label
        {
            Dock = DockStyle.Top,
            Height = 68,
            Padding = new Padding(14, 12, 10, 4),
            Text = $"{layoutLabel} · {descriptor.PixelWidth}×{descriptor.PixelHeight} 像素\n已保存：{descriptor.Path}"
        };
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Top, AutoSize = true, Padding = new Padding(10, 4, 10, 8), WrapContents = true };
        buttons.Controls.Add(MakeButton("复制图片", (_, _) =>
        {
            try { ClipboardService.CopyImage(ownedBitmap); status.Text = "已复制图片到剪贴板（原表格剪贴板仅在主动点击复制后才会替换）。"; }
            catch (Exception error) { MessageBox.Show(this, error.Message, "复制失败"); }
        }));
        buttons.Controls.Add(MakeButton("另存为", (_, _) =>
        {
            using var dialog = new SaveFileDialog { Filter = "PNG 图片|*.png", FileName = Path.GetFileName(descriptor.Path), AddExtension = true, OverwritePrompt = true };
            if (dialog.ShowDialog(this) != DialogResult.OK) return;
            try { ImageOutput.Save(ownedBitmap, dialog.FileName, overwrite: true); status.Text = $"已另存到：{dialog.FileName}"; }
            catch (Exception error) { MessageBox.Show(this, error.Message, "另存失败"); }
        }));
        buttons.Controls.Add(MakeButton("打开所在目录", (_, _) =>
        {
            try { new MediaHistory().OpenContainingDirectory(descriptor.Path); }
            catch (Exception error) { MessageBox.Show(this, error.Message, "打开目录失败"); }
        }));
        buttons.Controls.Add(MakeButton("关闭", (_, _) => Close()));

        Controls.Add(status);
        Controls.Add(buttons);
        Controls.Add(summary);
    }

    private static Button MakeButton(string title, EventHandler onClick)
    {
        var b = new Button { Text = title, AutoSize = true, Margin = new Padding(6), Padding = new Padding(10, 4, 10, 4) };
        b.Click += onClick;
        return b;
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) ownedBitmap.Dispose();
        base.Dispose(disposing);
    }
}

public sealed class WindowPickerForm : Form
{
    private readonly ListBox list = new() { Dock = DockStyle.Fill };
    private readonly IReadOnlyList<WindowInfo> windows;
    public WindowInfo? SelectedWindow { get; private set; }

    public WindowPickerForm(IReadOnlyList<WindowInfo> windows)
    {
        this.windows = windows;
        Text = "选择窗口";
        Size = new Size(640, 440);
        foreach (var window in windows) list.Items.Add($"{window.Title} — {window.Application} · {window.Id}");
        var ok = new Button { Text = "截图", DialogResult = DialogResult.OK, Dock = DockStyle.Bottom, Height = 36 };
        Controls.Add(list);
        Controls.Add(ok);
        AcceptButton = ok;
        list.DoubleClick += (_, _) => Choose();
        ok.Click += (_, _) => Choose();
    }

    private void Choose()
    {
        if (list.SelectedIndex >= 0) SelectedWindow = windows[list.SelectedIndex];
    }
}

public sealed class HistoryForm : Form
{
    private readonly ListBox list = new() { Dock = DockStyle.Fill };
    private readonly IReadOnlyList<MediaHistoryEntry> entries;
    private readonly Button open = new() { Text = "打开", Dock = DockStyle.Bottom, Height = 36 };
    private readonly Button copy = new() { Text = "复制文件", Dock = DockStyle.Bottom, Height = 36 };
    public string? SelectedPath { get; private set; }
    public string? SelectedKind { get; private set; }
    public bool CopyRequested { get; private set; }

    public HistoryForm(IReadOnlyList<MediaHistoryEntry> entries)
    {
        this.entries = entries;
        Text = "本地截图与录制历史";
        Size = new Size(820, 520);
        foreach (var entry in entries)
        {
            var media = entry.Duration is double duration ? $" · {duration:F1}s" : entry.FrameCount is int frames ? $" · {frames}帧" : "";
            list.Items.Add($"{entry.CreatedAt} · {entry.Kind} · {entry.PixelWidth}×{entry.PixelHeight}{media} · {entry.Id}");
        }
        Controls.Add(list);
        Controls.Add(open);
        Controls.Add(copy);
        AcceptButton = open;
        list.DoubleClick += (_, _) => Choose(false);
        list.SelectedIndexChanged += (_, _) => UpdateOpenText();
        open.Click += (_, _) => Choose(false);
        copy.Click += (_, _) => Choose(true);
        UpdateOpenText();
    }

    private void UpdateOpenText()
    {
        if (list.SelectedIndex < 0) return;
        open.Text = entries[list.SelectedIndex].Kind == "image" ? "打开" : "打开所在目录";
    }

    private void Choose(bool copyFile)
    {
        if (list.SelectedIndex < 0) return;
        SelectedPath = entries[list.SelectedIndex].Path;
        SelectedKind = entries[list.SelectedIndex].Kind;
        CopyRequested = copyFile;
        DialogResult = DialogResult.OK;
        Close();
    }
}
