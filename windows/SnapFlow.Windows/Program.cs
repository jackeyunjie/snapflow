namespace SnapFlow.Windows;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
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
        toolbar.Controls.Add(Button("截图历史", OpenHistory));
        toolbar.Controls.Add(Button("快捷键设置", OpenHotkeySettings));
        var explanation = new Label
        {
            Dock = DockStyle.Fill,
            Padding = new Padding(24),
            Font = new Font("Microsoft YaHei UI", 13),
            Text = "全屏、窗口和区域截图，支持文字、箭头、复制、PNG / JPEG 和本机 OCR。\n\n滚动截图支持实时预览；区域或全屏可录制 MP4 / GIF，MP4 默认 2 分钟，可配置分钟上限。\n\n全部保存在本机历史，不上传。"
        };
        Controls.Add(explanation);
        Controls.Add(toolbar);
        hotkeys.CaptureRequested += (_, eventArgs) => StartAreaCapture(eventArgs.Mode);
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
            using var result = await controller.CaptureAsync(region, automatic: false, interactive: true);
            if (result is null) return;
            var descriptor = history.Save(result.Image);
            new AnnotationEditorForm(new Bitmap(result.Image), descriptor.Path).Show(this);
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "滚动截图失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            Show();
        }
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
