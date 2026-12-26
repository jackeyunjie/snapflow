using System.Runtime.InteropServices;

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
    private RegionSelectionForm? activeRegionPicker;
    private RecordingControlForm? recordingControl;
    private long activeRecordingHwnd;
    private System.Windows.Forms.Timer? windowGuardTimer;
    private bool windowCloseHandled;
    private bool minimizeNoticeShown;
    private string lastErrorText = "";

    public MainForm()
    {
        Text = "SnapFlow 截图与录屏";
        MinimumSize = new Size(680, 440);
        Size = new Size(840, 560);
        BackColor = Color.White;
        Font = new Font("Microsoft YaHei UI", 9.5f);
        AutoScroll = true;

        var root = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 5, Padding = new Padding(20), BackColor = Color.White };
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 158));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 58));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 64));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 46));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));

        var cards = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1 };
        cards.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
        cards.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
        cards.Controls.Add(CreateMainCard("📷 截图", "Ctrl + Alt + S", "双击/Enter 即复制粘贴\n按 T 提取文字 · 空格标注", Color.FromArgb(0xF0, 0xF5, 0xFF), Color.FromArgb(0x33, 0x70, 0xFF), (_, _) => StartAreaCapture(CaptureMode.Screenshot)), 0, 0);
        cards.Controls.Add(CreateMainCard("🎥 录制视频 MP4", "Ctrl + Alt + R", "不限时长，手动停止\n可单窗口后台录，弹窗不干扰", Color.FromArgb(0xFF, 0xF2, 0xF0), Color.FromArgb(0xF5, 0x4A, 0x45), async (_, _) => await StartVideoPickerAsync()), 1, 0);

        var row2 = new FlowLayoutPanel { Dock = DockStyle.Fill, WrapContents = true, Margin = new Padding(0), Padding = new Padding(0) };
        row2.Controls.Add(Button("提取文字 (截图后按T)", (_, _) => StartAreaCapture(CaptureMode.Screenshot, preferOcr: true)));
        row2.Controls.Add(Button("长截图", (_, _) => StartAreaCapture(CaptureMode.Scroll)));
        row2.Controls.Add(Button("窗口截图", CaptureWindow));
        row2.Controls.Add(Button("全屏截图", async (_, _) => await CaptureQuickScreenshotAsync(() => capture.CaptureFullscreen(), false, IntPtr.Zero, true)));
        row2.Controls.Add(Button("区域截图", CaptureArea));
        row2.Controls.Add(Button("GIF 动图", (_, _) => StartAreaCapture(CaptureMode.Gif)));
        row2.Controls.Add(Button("表格出图 Ctrl+Alt+T", async (_, _) => await RunTableShot(false)));
        row2.Controls.Add(Button("整宽表图", async (_, _) => await RunTableShot(true)));

        var folderCard = new Panel { Dock = DockStyle.Fill, BackColor = Color.FromArgb(0xF7, 0xF8, 0xFA), Margin = new Padding(0, 4, 0, 4) };
        var lblFolder = new Label { Text = "📁 录制视频保存位置：此电脑 → 视频 (Videos) → SnapFlow", Location = new Point(14, 18), AutoSize = true, Font = new Font("Microsoft YaHei UI", 9f, FontStyle.Bold) };
        var btnOpenFolder = new Button { Text = "打开文件夹", FlatStyle = FlatStyle.Flat, Size = new Size(104, 32), BackColor = Color.White, Location = new Point(430, 14), Anchor = AnchorStyles.Top | AnchorStyles.Right };
        btnOpenFolder.Click += (_, _) =>
        {
            try { var d = RecordingUxPlanner.DefaultDirectory(); System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"\"{d}\"") { UseShellExecute = true }); }
            catch (Exception ex) { MessageBox.Show(this, ex.Message, "打开文件夹", MessageBoxButtons.OK, MessageBoxIcon.Information); }
        };
        folderCard.Resize += (_, _) => btnOpenFolder.Location = new Point(Math.Max(220, folderCard.Width - 120), 14);
        btnOpenFolder.Location = new Point(Math.Max(220, folderCard.Width - 120), 14);
        folderCard.Controls.Add(lblFolder);
        folderCard.Controls.Add(btnOpenFolder);

        var row4 = new FlowLayoutPanel { Dock = DockStyle.Fill, WrapContents = false, Margin = new Padding(0) };
        row4.Controls.Add(Button("截图与录制历史", OpenHistory));
        row4.Controls.Add(Button("快捷键设置", OpenHotkeySettings));
        row4.Controls.Add(Button("语音转写设置", (_, _) => OpenAsrSettings()));
        row4.Controls.Add(Button("已有视频转文字稿", async (_, _) => await OpenExistingVideoToolAsync()));
        row4.Controls.Add(Button("问题反馈", (_, _) => OpenFeedbackDialog()));

        var tip = new Label
        {
            Dock = DockStyle.Fill,
            Font = new Font("Microsoft YaHei UI", 9.5f),
            ForeColor = Color.FromArgb(0x1F, 0x23, 0x29),
            Padding = new Padding(14, 12, 14, 10),
            BackColor = Color.FromArgb(0xEE, 0xF5, 0xFF),
            Text = "录腾讯会议只要 3 步：点红色「录制视频 MP4」→ 点选「腾讯会议」卡片点「开始录制」→ 开完点「停止并保存」。\n没有 2 分钟限制；想直接拖框录局部可在选择面板点「手动框选区域」或按 Ctrl+Alt+S 后切「录屏」。\n录完可在保存卡片单独「导出声音」，或用你自己的 DeepSeek Key 点「导出文字稿」（点确认才上传音频）。"
        };

        root.Controls.Add(cards, 0, 0);
        root.Controls.Add(row2, 0, 1);
        root.Controls.Add(folderCard, 0, 2);
        root.Controls.Add(row4, 0, 3);
        root.Controls.Add(tip, 0, 4);
        Controls.Add(root);

        hotkeys.CaptureRequested += (_, eventArgs) => _ = OnCaptureHotkeyAsync(eventArgs.Mode);
        hotkeys.TableShotRequested += async (_, _) => await RunTableShot(false);
        try { hotkeys.Start(this); }
        catch (Exception error) { lastErrorText = FeedbackInfoBuilder.Sanitize(error.Message); MessageBox.Show(this, error.Message, "快捷键不可用", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
    }

    private static Panel CreateMainCard(string title, string hotkey, string desc, Color bg, Color accent, EventHandler onClick)
    {
        var card = new Panel { Dock = DockStyle.Fill, BackColor = bg, Margin = new Padding(0, 4, 10, 6), Cursor = Cursors.Hand };
        var bar = new Panel { Dock = DockStyle.Left, Width = 5, BackColor = accent };
        var lblTitle = new Label { Text = title, Font = new Font("Microsoft YaHei UI", 16f, FontStyle.Bold), ForeColor = accent, Location = new Point(20, 16), AutoSize = true, BackColor = Color.Transparent };
        var lblKey = new Label { Text = "快捷键 " + hotkey, Font = new Font("Consolas", 9.5f, FontStyle.Bold), ForeColor = Color.White, BackColor = accent, Location = new Point(20, 60), AutoSize = true, Padding = new Padding(8, 4, 8, 4), TextAlign = ContentAlignment.MiddleCenter };
        var lblDesc = new Label { Text = desc, Font = new Font("Microsoft YaHei UI", 9f), ForeColor = Color.FromArgb(0x3B, 0x41, 0x49), Location = new Point(20, 98), Size = new Size(330, 48), BackColor = Color.Transparent };
        card.Paint += (_, e) => { using var p = new Pen(accent, 2); e.Graphics.DrawRectangle(p, 1, 1, card.Width - 2, card.Height - 2); };
        card.Controls.AddRange(new Control[] { lblTitle, lblKey, lblDesc, bar });
        card.Click += onClick; lblTitle.Click += onClick; lblKey.Click += onClick; lblDesc.Click += onClick;
        return card;
    }

    private static Button Button(string title, EventHandler handler)
    {
        var button = new Button { Text = title, AutoSize = true, FlatStyle = FlatStyle.Flat, BackColor = Color.FromArgb(0xF5, 0xF6, 0xF8), Margin = new Padding(0, 4, 8, 4), Padding = new Padding(8, 6, 8, 6) };
        button.Click += handler;
        return button;
    }

    private void OpenAsrSettings()
    {
        using var f = new DeepSeekAsrSettingsForm();
        f.ShowDialog(this);
    }

    private void OpenFeedbackDialog()
    {
        using var f = new FeedbackForm(Application.ProductVersion, lastErrorText);
        f.ShowDialog(this);
    }

    private async Task OpenExistingVideoToolAsync()
    {
        string? selectedPath = null;
        using (var dlg = new OpenFileDialog
        {
            Title = "选择要导出声音或转文字稿的视频",
            InitialDirectory = RecordingUxPlanner.DefaultDirectory(),
            Filter = "MP4 视频 (*.mp4)|*.mp4|所有文件 (*.*)|*.*"
        })
        {
            if (dlg.ShowDialog(this) != DialogResult.OK) return;
            selectedPath = dlg.FileName;
        }
        if (string.IsNullOrWhiteSpace(selectedPath) || !File.Exists(selectedPath)) return;
        try
        {
            var ffmpeg = new FfmpegMediaService();
            MediaManifest? media = null;
            try { media = await ffmpeg.ProbeAsync(selectedPath, CancellationToken.None); } catch { }
            var fi = new FileInfo(selectedPath);
            var desc = new RecordingDescriptor(
                fi.FullName, Path.GetExtension(fi.Name).TrimStart('.').ToLowerInvariant(), fi.Length,
                Math.Max(1, media?.Width ?? 0), Math.Max(1, media?.Height ?? 0),
                media?.DurationSeconds ?? 0, 0, 0, "", "system", media?.HasAudio ?? true, 0, 0);
            var f = new RecordingCompletionForm(desc) { VideoToolMode = true };
            f.Show(this);
        }
        catch (Exception ex)
        {
            MessageBox.Show(this, ex.Message, "打开视频工具", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
    }

    private async void CaptureWindow(object? sender, EventArgs e)
    {
        using var picker = new WindowPickerForm(capture.ListWindows());
        if (picker.ShowDialog(this) != DialogResult.OK || picker.SelectedWindow is null) return;
        var id = picker.SelectedWindow.Id;
        Hide();
        await Task.Delay(150);
        await CaptureQuickScreenshotAsync(() => capture.CaptureWindow(id), false, IntPtr.Zero, true);
    }

    private void CaptureArea(object? sender, EventArgs e) => StartAreaCapture(CaptureMode.Screenshot);

    private async Task OnCaptureHotkeyAsync(CaptureMode mode)
    {
        if (mode == CaptureMode.Mp4)
        {
            if (activeRecorder is not null && activeRecorder.State is RecordingState.Preparing or RecordingState.Recording)
            {
                if (recordingControl is not null) await recordingControl.Finish(false);
                else await activeRecorder.StopAsync();
                return;
            }
            await StartVideoPickerAsync();
            return;
        }
        StartAreaCapture(mode);
    }

    private void StartAreaCapture(CaptureMode initialMode, bool preferOcr = false)
    {
        _ = StartAreaCaptureAsync(initialMode, preferOcr);
    }

    private async Task StartAreaCaptureAsync(CaptureMode initialMode, bool preferOcr = false)
    {
        if (activeRecorder is not null && activeRecorder.State is RecordingState.Preparing or RecordingState.Recording)
        {
            MessageBox.Show(this, "当前正在录制中，请先停止并保存当前录屏。", "录制中", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        if (activeRegionPicker is { IsDisposed: false })
        {
            RestorePreviousForeground(activeRegionPicker.Handle);
            return;
        }
        var wasVisible = Visible && WindowState != FormWindowState.Minimized;
        var previousForeground = GetForegroundWindow();
        Hide();
        Rectangle region;
        CaptureMode mode;
        RecordingAudioMode audio;
        bool annotate;
        bool ocr;
        using (var picker = new RegionSelectionForm(initialMode, preferOcr))
        {
            activeRegionPicker = picker;
            try
            {
                if (picker.ShowDialog() != DialogResult.OK)
                {
                    RestoreAfterCapture(previousForeground, wasVisible);
                    return;
                }
            }
            finally
            {
                activeRegionPicker = null;
            }
            region = picker.SelectedRegion;
            mode = picker.SelectedMode;
            audio = picker.SelectedAudioMode;
            annotate = picker.AnnotateRequested;
            ocr = picker.OcrRequested;
        }
        await DispatchManualSelectionAsync(region, mode, audio, annotate, previousForeground, wasVisible, ocr);
    }

    private async Task DispatchManualSelectionAsync(Rectangle region, CaptureMode mode, RecordingAudioMode audio, bool annotate = false, IntPtr previousForeground = default, bool restoreMainWindow = true, bool ocr = false)
    {
        var displayIndex = DisplayIndexForRectangle(region);
        if (mode == CaptureMode.Screenshot)
        {
            if (ocr)
            {
                await CaptureOcrFromRegionAsync(region, previousForeground, restoreMainWindow);
            }
            else
            {
                await CaptureQuickScreenshotAsync(() => capture.CaptureRegion(region), annotate, previousForeground, restoreMainWindow);
            }
            return;
        }
        if (mode == CaptureMode.Scroll)
        {
            await CaptureScroll(region);
            return;
        }
        if (mode == CaptureMode.Gif)
        {
            await StartGifRecordingAsync(region, displayIndex);
            return;
        }
        await StartMp4RecordingAsync(new RecordingLaunchRequest(CaptureTargetKind.Region, region, 0, displayIndex, "区域录制", audio, true, 0, 0));
    }

    private async Task StartVideoPickerAsync()
    {
        if (activeRecorder is not null && activeRecorder.State is RecordingState.Preparing or RecordingState.Recording)
        {
            MessageBox.Show(this, "当前正在录制中，按 Ctrl+Alt+R 或点控制舱「停止并保存」结束本次录制。", "录制中", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }
        Hide();
        using (var picker = new RecordingPickerForm())
        {
            if (picker.ShowDialog() != DialogResult.OK) { Show(); return; }
            if (picker.TargetKind == CaptureTargetKind.Region && picker.SelectedMode != CaptureMode.Mp4 && picker.SelectedRegion.HasValue)
            {
                await DispatchManualSelectionAsync(picker.SelectedRegion.Value, picker.SelectedMode, picker.AudioMode);
                return;
            }
            var req = new RecordingLaunchRequest(picker.TargetKind, picker.SelectedRegion, picker.WindowId, picker.DisplayIndex, picker.SourceLabel, picker.AudioMode, picker.ShowCursor, picker.OutputWidth, picker.OutputHeight);
            await StartMp4RecordingAsync(req);
        }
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
            lastErrorText = FeedbackInfoBuilder.Sanitize(error.Message);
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
            lastErrorText = FeedbackInfoBuilder.Sanitize(error.Message);
            MessageBox.Show(this, error.Message, "剪贴板表格出图失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        return Task.CompletedTask;
    }

    private static int DisplayIndexForRectangle(Rectangle region)
    {
        var scr = Screen.FromRectangle(region);
        return Math.Max(0, Array.FindIndex(Screen.AllScreens, s => s.DeviceName == scr.DeviceName));
    }

    private async Task StartMp4RecordingAsync(RecordingLaunchRequest req)
    {
        try
        {
            if (activeRecorder is not null) { Show(); MessageBox.Show(this, "已有录制任务，请先停止并保存当前录制。", "录制"); return; }
            var useTrueWindow = false;
#if !NETFRAMEWORK
            useTrueWindow = req.Kind == CaptureTargetKind.Window && !OsVersionGate.UseGdiCaptureSource;
#endif
            Rectangle? region = req.Region;
            long guardHwnd = 0;
            if (req.Kind == CaptureTargetKind.Window)
            {
                if (!IsWindow(new IntPtr(req.WindowId)))
                {
                    Show();
                    MessageBox.Show(this, "目标窗口已经关闭，请重新选择录制内容。", "窗口已关闭", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return;
                }
                if (useTrueWindow)
                {
                    guardHwnd = req.WindowId;
                    region = null;
                }
                else
                {
                    if (!GetWindowRect(new IntPtr(req.WindowId), out var nr))
                        throw new InvalidOperationException("无法读取目标窗口当前位置。");
                    region = Rectangle.FromLTRB(nr.Left, nr.Top, nr.Right, nr.Bottom);
                }
            }
            var effective = req with { Region = region };
            var options = RecordingUxPlanner.BuildMp4Options(effective, useTrueWindow);
#if NETFRAMEWORK
            IRecordingSession recorder = new ScreenRecorder();
#else
            IRecordingSession recorder = new SegmentedRecordingService();
#endif
            var outputPath = RecordingUxPlanner.CreateDefaultPath(RecordingUxPlanner.DefaultDirectory(), req.SourceLabel, RecordingFormat.Mp4);
            var dockTarget = region ?? Screen.AllScreens[Math.Max(0, Math.Min(Screen.AllScreens.Length - 1, options.DisplayIndex))].Bounds;
            await StartRecorderCoreAsync(recorder, options, outputPath, req.SourceLabel, dockTarget, guardHwnd);
        }
        catch (Exception error)
        {
            Show();
            lastErrorText = FeedbackInfoBuilder.Sanitize(error.Message);
            MessageBox.Show(this, error.Message + "\n\n可重新选择声音模式（例如改为静音）后重试。", "录制失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private async Task StartGifRecordingAsync(Rectangle region, int displayIndex)
    {
        try
        {
            if (activeRecorder is not null) { Show(); MessageBox.Show(this, "已有录制任务，请先停止或保存当前录制。", "录制"); return; }
            var options = new RecordingOptions(RecordingFormat.Gif, region, displayIndex, 12, 960, true, 120, RecordingAudioMode.None);
            var outputPath = RecordingUxPlanner.CreateDefaultPath(RecordingUxPlanner.DefaultDirectory(), "GIF动图", RecordingFormat.Gif);
            await StartRecorderCoreAsync(new ScreenRecorder(), options, outputPath, "GIF 动图", region, 0L);
        }
        catch (Exception error)
        {
            Show();
            lastErrorText = FeedbackInfoBuilder.Sanitize(error.Message);
            MessageBox.Show(this, error.Message, "录制失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private async Task StartRecorderCoreAsync(IRecordingSession recorder, RecordingOptions options, string outputPath, string targetLabel, Rectangle? targetRect, long guardHwnd)
    {
        activeRecorder = recorder;
        var control = new RecordingControlForm(recorder, TimeSpan.FromSeconds(options.DurationSeconds), targetLabel, targetRect);
        recordingControl = control;
        control.Show();
        try
        {
            await recorder.StartAsync(options, outputPath, overwrite: false);
            StartWindowGuardIfNeeded(guardHwnd);
            _ = ObserveRecording(recorder);
        }
        catch
        {
            StopWindowGuard();
            control.CloseFromRecorder();
            control.Dispose();
            if (ReferenceEquals(recordingControl, control)) recordingControl = null;
            activeRecorder = null;
            activeRecordingHwnd = 0;
            recorder.Dispose();
            throw;
        }
    }

    private void StartWindowGuardIfNeeded(long hwnd)
    {
        StopWindowGuard();
        if (hwnd == 0) return;
        activeRecordingHwnd = hwnd;
        windowCloseHandled = false;
        minimizeNoticeShown = false;
        windowGuardTimer = new System.Windows.Forms.Timer { Interval = 2000 };
        windowGuardTimer.Tick += async (_, _) => await CheckWindowGuardTickAsync();
        windowGuardTimer.Start();
    }

    private void StopWindowGuard()
    {
        windowGuardTimer?.Stop();
        windowGuardTimer?.Dispose();
        windowGuardTimer = null;
        activeRecordingHwnd = 0;
    }

    private async Task CheckWindowGuardTickAsync()
    {
        if (activeRecordingHwnd == 0 || activeRecorder is null || activeRecorder.State != RecordingState.Recording) return;
        var h = new IntPtr(activeRecordingHwnd);
        if (!IsWindow(h))
        {
            if (!windowCloseHandled)
            {
                windowCloseHandled = true;
                var rec = activeRecorder;
                StopWindowGuard();
                try { await rec.StopAsync(); } catch { }
            }
            return;
        }
        if (IsIconic(h))
        {
            var prevForeground = GetForegroundWindow();
            ShowWindow(h, 4);
            if (!minimizeNoticeShown)
            {
                minimizeNoticeShown = true;
                recordingControl?.ShowNotice("已恢复被最小化的窗口（窗口最小化会停画面）");
            }
            _ = EnsureWindowRestoredLaterAsync(h, prevForeground);
        }
    }

    private async Task EnsureWindowRestoredLaterAsync(IntPtr hwnd, IntPtr previousForeground)
    {
        await Task.Delay(600);
        if (!IsWindow(hwnd) || !IsIconic(hwnd)) return;
        ShowWindow(hwnd, 9);
        if (previousForeground != IntPtr.Zero) SetForegroundWindow(previousForeground);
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
            lastErrorText = FeedbackInfoBuilder.Sanitize(error.Message);
            MessageBox.Show(this, error.Message, "录制失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            if (activeRecorder == recorder)
            {
                StopWindowGuard();
                recordingControl?.CloseFromRecorder();
                recordingControl?.Dispose();
                recordingControl = null;
                activeRecorder = null;
                recorder.Dispose();
                Show();
            }
        }
    }

    [StructLayout(LayoutKind.Sequential)] private struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern void SwitchToThisWindow(IntPtr hWnd, bool fAltTab);
    [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

    private void OpenHotkeySettings(object? sender, EventArgs e)
    {
        using var dialog = new HotkeySettingsForm(hotkeys.Settings);
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        try { hotkeys.Update(dialog.Value); }
        catch (Exception error) { MessageBox.Show(this, error.Message, "快捷键设置", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
    }

    private Task CaptureQuickScreenshotAsync(Func<Bitmap> action, bool annotate, IntPtr previousForeground, bool restoreMainWindow)
    {
        try
        {
            using var bitmap = action();
            string? savedPath = null;
            try { savedPath = history.Save(bitmap).Path; } catch { }
            ClipboardService.CopyImage(bitmap);
            if (annotate)
            {
                using var editor = new AnnotationEditorForm(new Bitmap(bitmap), savedPath);
                editor.ShowDialog();
            }
            RestoreAfterCapture(previousForeground, restoreMainWindow);
            CopyToastForm.ShowBriefly();
        }
        catch (Exception error)
        {
            lastErrorText = FeedbackInfoBuilder.Sanitize(error.Message);
            Show();
            MessageBox.Show(this, error.Message, "截图失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        return Task.CompletedTask;
    }

    private async Task CaptureOcrFromRegionAsync(Rectangle region, IntPtr previousForeground, bool restoreMainWindow)
    {
        string toastText;
        try
        {
            using var bitmap = capture.CaptureRegion(region);
            var descriptor = history.Save(bitmap);
            try
            {
                var report = await OcrService.RecognizeAsync(descriptor.Path);
                ClipboardService.CopyText(report.Text);
                toastText = $"已提取并复制 {report.Text.Length} 个字，可直接 Ctrl+V";
            }
            catch
            {
                ClipboardService.CopyImage(bitmap);
                toastText = "未识别到清晰文字，已改为复制图片（可直接粘贴）";
            }
        }
        catch (Exception error)
        {
            lastErrorText = FeedbackInfoBuilder.Sanitize(error.Message);
            Show();
            MessageBox.Show(this, error.Message, "截图失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            return;
        }
        RestoreAfterCapture(previousForeground, restoreMainWindow);
        CopyToastForm.ShowBriefly(toastText);
    }

    private void RestoreAfterCapture(IntPtr previousForeground, bool wasMainVisible)
    {
        if (previousForeground != IntPtr.Zero && previousForeground != Handle && IsWindow(previousForeground))
        {
            RestorePreviousForeground(previousForeground);
            return;
        }
        if (wasMainVisible)
        {
            Show();
            Activate();
        }
        else
        {
            Hide();
        }
    }

    private void RestorePreviousForeground(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero || hwnd == Handle || !IsWindow(hwnd)) return;
        TryFocusWindow(hwnd);
        if (GetForegroundWindow() != hwnd)
        {
            SwitchToThisWindow(hwnd, true);
            TryFocusWindow(hwnd);
        }
    }

    private void TryFocusWindow(IntPtr hwnd)
    {
        uint fgPid;
        var fgThread = GetWindowThreadProcessId(GetForegroundWindow(), out fgPid);
        uint targetPid;
        var targetThread = GetWindowThreadProcessId(hwnd, out targetPid);
        var currentThread = GetCurrentThreadId();
        if (fgThread != currentThread && fgThread != 0) AttachThreadInput(currentThread, fgThread, true);
        if (targetThread != currentThread && targetThread != 0) AttachThreadInput(currentThread, targetThread, true);
        BringWindowToTop(hwnd);
        SetForegroundWindow(hwnd);
        if (fgThread != currentThread && fgThread != 0) AttachThreadInput(currentThread, fgThread, false);
        if (targetThread != currentThread && targetThread != 0) AttachThreadInput(currentThread, targetThread, false);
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
        StopWindowGuard();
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
