using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public sealed class RecordingPickerForm : Form
{
    private sealed class CardHolder
    {
        public Panel Panel = null!;
        public string Key = "";
        public bool IsWindow;
        public WindowInfo? Win;
        public int DisplayIndex;
        public Rectangle Bounds;
        public string DisplayName = "";
        public string ShortLabel = "";
        public Label? CheckLabel;
        public PictureBox? Thumb;
    }

    private readonly CaptureService capture = new();
    private readonly List<CardHolder> cards = new();
    private readonly List<CardHolder> windowCards = new();
    private readonly FlowLayoutPanel screenRow = new() { WrapContents = true, Height = 168, AutoSize = false };
    private readonly FlowLayoutPanel windowFlow = new() { Dock = DockStyle.Top, AutoSize = true, WrapContents = true };
    private readonly Label lblRecommend = new() { Font = new Font("Microsoft YaHei UI", 9f), ForeColor = Color.FromArgb(0x1F, 0x23, 0x29), Location = new Point(14, 11), AutoSize = true };
    private readonly Button btnRestoreRecommend = new() { Text = "恢复智能推荐", FlatStyle = FlatStyle.Flat, Size = new Size(110, 28), Location = new Point(860, 7), Visible = false };
    private readonly TextBox txtSearch = new() { Width = 240, Font = new Font("Microsoft YaHei UI", 9f) };
    private readonly ComboBox cboAudio = new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 146, Font = new Font("Microsoft YaHei UI", 8.5f) };
    private readonly Button btnSizeNative = new() { FlatStyle = FlatStyle.Flat, Height = 28 };
    private readonly Button btnSize1080 = new() { Text = "1080P", FlatStyle = FlatStyle.Flat, Size = new Size(56, 28) };
    private readonly Button btnSize720 = new() { Text = "720P", FlatStyle = FlatStyle.Flat, Size = new Size(52, 28) };
    private readonly CheckBox chkCursor = new() { Text = "鼠标指针", Checked = true, AutoSize = true, Font = new Font("Microsoft YaHei UI", 8.5f) };
    private readonly Label lblSummary = new() { Font = new Font("Microsoft YaHei UI", 8.5f), AutoEllipsis = true };
    private readonly Label lblSavePath = new() { Font = new Font("Microsoft YaHei UI", 8f), ForeColor = Color.FromArgb(0x8A, 0x91, 0x9E), AutoEllipsis = true };

    private CardHolder? selectedCard;
    private RecommendedTarget recommended = new(false, 0, 0);
    private string sizePreset = "native";
    private CancellationTokenSource? thumbCts;
    private bool closed;

    public CaptureMode SelectedMode { get; private set; } = CaptureMode.Mp4;
    public CaptureTargetKind TargetKind { get; private set; } = CaptureTargetKind.Window;
    public Rectangle? SelectedRegion { get; private set; }
    public long WindowId { get; private set; }
    public int DisplayIndex { get; private set; }
    public string SourceLabel { get; private set; } = "录屏";
    public RecordingAudioMode AudioMode { get; private set; } = RecordingAudioMode.System;
    public bool ShowCursor { get; private set; } = true;
    public int OutputWidth { get; private set; }
    public int OutputHeight { get; private set; }

    public RecordingPickerForm()
    {
        Text = "选择录制内容";
        BackColor = Color.White;
        Font = new Font("Microsoft YaHei UI", 9f);
        StartPosition = FormStartPosition.Manual;
        AutoScaleMode = AutoScaleMode.Dpi;
        FormBorderStyle = FormBorderStyle.Sizable;
        MinimizeBox = false;

        var wa = Screen.FromPoint(Cursor.Position).WorkingArea;
        var w = Math.Min(1080, Math.Max(760, wa.Width - 32));
        var h = Math.Min(700, Math.Max(540, wa.Height - 24));
        Size = new Size(w, h);
        MinimumSize = new Size(Math.Min(920, w), Math.Min(580, h));
        Location = new Point(wa.Left + Math.Max(0, (wa.Width - w) / 2), wa.Top + Math.Max(0, (wa.Height - h) / 2));

        var root = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 3, BackColor = Color.White, Margin = new Padding(0), Padding = new Padding(0) };
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 58));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 124));

        // Header
        var header = new Panel { Dock = DockStyle.Fill, BackColor = Color.White };
        var lblTitle = new Label { Text = "选择录制内容  和飞书会议「共享」一样：点卡片选屏幕或窗口", Font = new Font("Microsoft YaHei UI", 12f, FontStyle.Bold), Location = new Point(18, 17), AutoSize = true };
        txtSearch.Anchor = AnchorStyles.Top | AnchorStyles.Right;
        txtSearch.Location = new Point(w - txtSearch.Width - 60, 16);
        txtSearch.TextChanged += (_, _) => ApplyFilter(txtSearch.Text);
        header.Controls.Add(lblTitle);
        header.Controls.Add(txtSearch);
        header.Paint += (_, e) => { using var p = new Pen(Color.FromArgb(0xEC, 0xEE, 0xF2)); e.Graphics.DrawLine(p, 0, header.Height - 1, header.Width, header.Height - 1); };

        // Middle scrollable content
        var scrollPanel = new Panel { Dock = DockStyle.Fill, AutoScroll = true, BackColor = Color.White, Padding = new Padding(18, 8, 18, 10) };
        var banner = new Panel { BackColor = Color.FromArgb(0xEE, 0xF4, 0xFF), Height = 42, Width = Math.Max(300, w - 80), Margin = new Padding(0, 0, 0, 10) };
        banner.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
        lblRecommend.Location = new Point(12, 11);
        btnRestoreRecommend.Anchor = AnchorStyles.Top | AnchorStyles.Right;
        btnRestoreRecommend.Click += (_, _) => RestoreRecommendedSelection();
        banner.Controls.Add(lblRecommend);
        banner.Controls.Add(btnRestoreRecommend);

        var lblScreens = new Label { Text = "屏幕（录整个显示器：上面显示什么录什么）", Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold), Height = 28, Width = Math.Max(400, w - 80), Margin = new Padding(0, 8, 0, 4) };
        lblScreens.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;

        screenRow.Margin = new Padding(0, 0, 0, 8);
        screenRow.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
        screenRow.Width = Math.Max(400, w - 80);

        var isTrueWgc = IsTrueWindowCaptureAvailable();
        var winTitleText = isTrueWgc
            ? "窗口（只录选中的窗口：被盖住也干净，别最小化）"
            : "窗口（兼容模式：勿遮挡、移动或最小化窗口）";
        var lblWindows = new Label { Text = winTitleText, Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold), Height = 28, Width = Math.Max(400, w - 80), Margin = new Padding(0, 10, 0, 4) };
        lblWindows.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
        windowFlow.Width = Math.Max(400, w - 80);

        var stack = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, WrapContents = false, Dock = DockStyle.Top, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Width = Math.Max(400, w - 80), Margin = new Padding(0), BackColor = Color.White };
        stack.Controls.Add(banner);
        stack.Controls.Add(lblScreens);
        stack.Controls.Add(screenRow);
        stack.Controls.Add(lblWindows);
        stack.Controls.Add(windowFlow);
        scrollPanel.Controls.Add(stack);

        void SyncWidths()
        {
            var sw = Math.Max(320, scrollPanel.ClientSize.Width - 14);
            stack.Width = sw;
            banner.Width = sw - 2;
            lblScreens.Width = sw - 2;
            screenRow.Width = sw - 2;
            screenRow.Height = 168;
            lblWindows.Width = sw - 2;
            windowFlow.Width = sw - 2;
            btnRestoreRecommend.Location = new Point(Math.Max(200, banner.Width - btnRestoreRecommend.Width - 10), 7);
        }
        scrollPanel.Resize += (_, _) => SyncWidths();
        SyncWidths();

        // Bottom fixed bar
        var bottom = BuildBottomBar(w);
        root.Controls.Add(header, 0, 0);
        root.Controls.Add(scrollPanel, 0, 1);
        root.Controls.Add(bottom, 0, 2);
        Controls.Add(root);

        BuildScreenCards();
        BuildWindowCards();
        thumbCts = new CancellationTokenSource();
        StartWindowThumbnailLoading(thumbCts.Token);
        ApplySmartRecommendationInitial();
    }

    private bool IsTrueWindowCaptureAvailable()
    {
#if NETFRAMEWORK
        return false;
#else
        return !OsVersionGate.UseGdiCaptureSource;
#endif
    }

    private Panel BuildBottomBar(int initialWidth)
    {
        var bottom = new Panel { Dock = DockStyle.Fill, BackColor = Color.FromArgb(0xF8, 0xF9, 0xFB) };
        bottom.Paint += (_, e) => { using var p = new Pen(Color.FromArgb(0xE5, 0xE6, 0xEB)); e.Graphics.DrawLine(p, 0, 0, bottom.Width, 0); };

        var rightBox = new Panel { Dock = DockStyle.Right, Width = 240, BackColor = Color.FromArgb(0xF8, 0xF9, 0xFB) };
        var btnCancel = new Button { Text = "取消", FlatStyle = FlatStyle.Flat, Size = new Size(88, 42), Font = new Font("Microsoft YaHei UI", 9.5f), BackColor = Color.White };
        var btnStart = new Button { Text = "● 开始录制", FlatStyle = FlatStyle.Flat, Size = new Size(136, 42), Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold), BackColor = Color.FromArgb(0x33, 0x70, 0xFF), ForeColor = Color.White };
        btnStart.FlatAppearance.BorderSize = 0;
        btnCancel.Location = new Point(4, 40);
        btnStart.Location = new Point(100, 40);
        btnCancel.Click += (_, _) => { DialogResult = DialogResult.Cancel; Close(); };
        btnStart.Click += (_, _) => ConfirmSelection();
        rightBox.Controls.Add(btnCancel);
        rightBox.Controls.Add(btnStart);

        var leftBox = new Panel { Dock = DockStyle.Fill, BackColor = Color.FromArgb(0xF8, 0xF9, 0xFB) };
        var lblSound = new Label { Text = "声音", Location = new Point(18, 16), Size = new Size(40, 24), TextAlign = ContentAlignment.MiddleLeft };
        cboAudio.Items.AddRange(new object[] { "系统声音", "麦克风", "系统+麦克风", "静音" });
        cboAudio.SelectedIndex = 0;
        cboAudio.Location = new Point(62, 12);
        cboAudio.Size = new Size(136, 28);
        cboAudio.SelectedIndexChanged += (_, _) => AudioMode = SelectedAudioFromCombo();

        var lblSize = new Label { Text = "录制大小", Location = new Point(206, 16), Size = new Size(70, 24), TextAlign = ContentAlignment.MiddleLeft };
        btnSizeNative.Location = new Point(280, 10);
        btnSizeNative.Size = new Size(148, 28);
        btnSize1080.Location = new Point(434, 10);
        btnSize1080.Size = new Size(62, 28);
        btnSize720.Location = new Point(502, 10);
        btnSize720.Size = new Size(60, 28);
        btnSizeNative.Click += (_, _) => SetSizePreset("native");
        btnSize1080.Click += (_, _) => SetSizePreset("1080p");
        btnSize720.Click += (_, _) => SetSizePreset("720p");
        chkCursor.Location = new Point(570, 15);
        chkCursor.Size = new Size(88, 26);

        lblSummary.Location = new Point(18, 50);
        lblSummary.Size = new Size(680, 28);
        lblSummary.Anchor = AnchorStyles.Top | AnchorStyles.Left;
        lblSavePath.Location = new Point(18, 86);
        lblSavePath.Text = "📁 保存位置：此电脑 → 视频 (Videos) → SnapFlow 文件夹（纯本地保存，不上传）";
        lblSavePath.Size = new Size(680, 24);

        leftBox.Resize += (_, _) =>
        {
            var lw = Math.Max(200, leftBox.ClientSize.Width - 32);
            lblSummary.Width = lw;
            lblSavePath.Width = lw;
        };
        leftBox.Controls.AddRange(new Control[] { lblSound, cboAudio, lblSize, btnSizeNative, btnSize1080, btnSize720, chkCursor, lblSummary, lblSavePath });

        bottom.Controls.Add(leftBox);
        bottom.Controls.Add(rightBox);
        SetSizePreset("native");
        return bottom;
    }

    private RecordingAudioMode SelectedAudioFromCombo() => cboAudio.SelectedIndex switch
    {
        0 => RecordingAudioMode.System,
        1 => RecordingAudioMode.Microphone,
        2 => RecordingAudioMode.Mix,
        _ => RecordingAudioMode.None
    };

    private Control CreateManualCard()
    {
        var p = new Panel { Width = 216, Height = 152, BackColor = Color.FromArgb(0xFA, 0xFB, 0xFC), Margin = new Padding(4, 4, 8, 4), Cursor = Cursors.Hand };
        var icon = new Label { Text = "✂️", Font = new Font("Segoe UI Emoji", 20f), TextAlign = ContentAlignment.MiddleCenter, Location = new Point(10, 24), Size = new Size(196, 40), BackColor = Color.Transparent };
        var t = new Label { Text = "手动框选区域", Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold), TextAlign = ContentAlignment.MiddleCenter, Location = new Point(10, 72), Size = new Size(196, 26), ForeColor = Color.FromArgb(0x1F, 0x23, 0x29), BackColor = Color.Transparent };
        var d = new Label { Text = "前台录局部，自己拖框", TextAlign = ContentAlignment.MiddleCenter, Location = new Point(10, 102), Size = new Size(196, 22), ForeColor = Color.FromArgb(0x64, 0x6A, 0x73), BackColor = Color.Transparent };
        p.Controls.AddRange(new Control[] { icon, t, d });
        p.Paint += (_, e) => { using var pen = new Pen(Color.FromArgb(0xC9, 0xCD, 0xD4)) { DashStyle = System.Drawing.Drawing2D.DashStyle.Dash, Width = 2 }; e.Graphics.DrawRectangle(pen, 1, 1, p.Width - 2, p.Height - 2); };
        EventHandler click = (_, _) => OpenManualSelection();
        p.Click += click; icon.Click += click; t.Click += click; d.Click += click;
        return p;
    }

    private void BuildScreenCards()
    {
        var screens = Screen.AllScreens;
        for (var i = 0; i < screens.Length; i++)
        {
            var s = screens[i];
            var name = $"屏幕 {i + 1}" + (s.Primary ? "（主屏）" : "");
            var holder = new CardHolder
            {
                IsWindow = false, DisplayIndex = i, Bounds = s.Bounds, DisplayName = name, ShortLabel = i == 0 ? "屏幕录制" : $"屏幕{i + 1}录制", Key = "s:" + i
            };
            var card = CreateCardShell(270, 152, holder);
            var pic = new PictureBox { Location = new Point(4, 4), Size = new Size(258, 88), SizeMode = PictureBoxSizeMode.Zoom, BackColor = Color.FromArgb(0x23, 0x27, 0x30) };
            holder.Thumb = pic;
            try
            {
                using var shot = capture.CaptureFullscreen(i);
                pic.Image = new Bitmap(shot, new Size(258, 88));
            }
            catch { }
            var title = new Label { Text = name, Font = new Font("Microsoft YaHei UI", 9f, FontStyle.Bold), Location = new Point(10, 96), Size = new Size(220, 24) };
            var sub = new Label { Text = $"分辨率 {s.Bounds.Width} × {s.Bounds.Height} 像素", Font = new Font("Microsoft YaHei UI", 8f), ForeColor = Color.FromArgb(0x64, 0x6A, 0x73), Location = new Point(10, 121), Size = new Size(230, 20) };
            card.Controls.Add(pic);
            card.Controls.Add(title);
            card.Controls.Add(sub);
            holder.Panel = card;
            AttachCardClick(card, holder);
            cards.Add(holder);
            screenRow.Controls.Add(card);
        }
        screenRow.Controls.Add(CreateManualCard());
    }

    private Panel CreateCardShell(int width, int height, CardHolder holder)
    {
        var p = new Panel { Width = width, Height = height, BackColor = Color.White, Margin = new Padding(4, 4, 8, 4), Padding = new Padding(4), Cursor = Cursors.Hand, Tag = holder };
        p.Paint += (_, e) =>
        {
            using var pen = new Pen(IsSelected(holder) ? Color.FromArgb(0x33, 0x70, 0xFF) : Color.FromArgb(0xE5, 0xE6, 0xEB), IsSelected(holder) ? 2.5f : 1.5f);
            e.Graphics.DrawRectangle(pen, 1, 1, p.Width - 2, p.Height - 2);
        };
        return p;
    }

    private void BuildWindowCards()
    {
        var foreground = GetForegroundWindow().ToInt64();
        var list = capture.ListWindows().Where(w => !IsIconic(new IntPtr(w.Id))).ToList();
        var ordered = list.OrderByDescending(w => w.Id == foreground).ThenBy(w => w.Application, StringComparer.OrdinalIgnoreCase).Take(24).ToList();
        foreach (var w in ordered)
        {
            var shortTitle = w.Title.Trim();
            if (shortTitle.Length > 14) shortTitle = shortTitle.Substring(0, 14) + "…";
            var holder = new CardHolder
            {
                IsWindow = true, Win = w, DisplayIndex = w.DisplayIndex, Bounds = w.Frame,
                DisplayName = shortTitle, ShortLabel = w.Title.Trim().Length <= 20 ? w.Title.Trim() : w.Application, Key = "w:" + w.Id
            };
            var card = CreateCardShell(318, 106, holder);
            var pic = new PictureBox { Location = new Point(8, 9), Size = new Size(126, 84), SizeMode = PictureBoxSizeMode.Zoom, BackColor = Color.FromArgb(0xEF, 0xF1, 0xF6) };
            holder.Thumb = pic;
            var lblApp = new Label { Text = w.Application, Font = new Font("Microsoft YaHei UI", 8f), ForeColor = Color.FromArgb(0x64, 0x6A, 0x73), Location = new Point(142, 10), Size = new Size(150, 20), AutoEllipsis = true };
            var lblTitle = new Label { Text = holder.DisplayName, Font = new Font("Microsoft YaHei UI", 9.5f, FontStyle.Bold), ForeColor = Color.FromArgb(0x1F, 0x23, 0x29), Location = new Point(142, 32), Size = new Size(150, 26), AutoEllipsis = true };
            var lblSize = new Label { Text = $"{w.Frame.Width} × {w.Frame.Height}", Font = new Font("Consolas", 8.5f, FontStyle.Bold), ForeColor = Color.FromArgb(0x33, 0x70, 0xFF), Location = new Point(142, 62), Size = new Size(150, 24) };
            holder.CheckLabel = new Label { Text = "✓", TextAlign = ContentAlignment.MiddleCenter, Font = new Font("Microsoft YaHei UI", 9f, FontStyle.Bold), Location = new Point(card.Width - 28, 6), Size = new Size(20, 20), BackColor = Color.White, ForeColor = Color.White };
            card.Controls.AddRange(new Control[] { pic, lblApp, lblTitle, lblSize, holder.CheckLabel });
            holder.Panel = card;
            AttachCardClick(card, holder);
            cards.Add(holder);
            windowCards.Add(holder);
            windowFlow.Controls.Add(card);
        }
    }

    private void AttachCardClick(Control root, CardHolder holder)
    {
        void Handler(object? s, EventArgs e)
        {
            SelectCard(holder);
        }
        root.Click += Handler;
        foreach (Control child in root.Controls)
        {
            if (child != holder.CheckLabel) child.Click += Handler;
        }
    }

    private bool IsSelected(CardHolder holder) => ReferenceEquals(selectedCard, holder);

    private void SelectCard(CardHolder holder)
    {
        selectedCard = holder;
        SelectedMode = CaptureMode.Mp4;
        foreach (var c in cards)
        {
            var sel = ReferenceEquals(c, holder);
            if (c.CheckLabel is not null) c.CheckLabel.BackColor = sel ? Color.FromArgb(0x33, 0x70, 0xFF) : Color.White;
            c.Panel.Invalidate();
        }
        WindowId = holder.IsWindow ? holder.Win!.Id : 0;
        SelectedRegion = holder.IsWindow ? null : holder.Bounds;
        DisplayIndex = holder.DisplayIndex;
        TargetKind = holder.IsWindow ? CaptureTargetKind.Window : CaptureTargetKind.Display;
        SourceLabel = holder.ShortLabel;
        btnSizeNative.Text = $"原始 {holder.Bounds.Width}×{holder.Bounds.Height}";
        btnRestoreRecommend.Visible = !IsRecommendedSelected();
        lblSummary.ForeColor = Color.FromArgb(0x1F, 0x23, 0x29);
        UpdateSummary();
    }

    private bool IsRecommendedSelected()
    {
        if (selectedCard is null) return false;
        if (recommended.IsWindow) return selectedCard.IsWindow && selectedCard.Win!.Id == recommended.WindowId;
        return !selectedCard.IsWindow && selectedCard.DisplayIndex == recommended.DisplayIndex;
    }

    private void ApplySmartRecommendationInitial()
    {
        var windows = windowCards.Where(c => c.Win is not null).Select(c => c.Win!).ToList();
        var cursorScreen = Screen.FromPoint(Cursor.Position);
        var cursorIdx = Math.Max(0, Array.FindIndex(Screen.AllScreens, s => s.DeviceName == cursorScreen.DeviceName));
        recommended = RecordingUxPlanner.RecommendInitialTarget(windows, GetForegroundWindow().ToInt64(), cursorIdx);
        RestoreRecommendedSelection(force: true);
    }

    private void RestoreRecommendedSelection(bool force = false)
    {
        var target = cards.FirstOrDefault(c => recommended.IsWindow
            ? c.IsWindow && c.Win!.Id == recommended.WindowId
            : !c.IsWindow && c.DisplayIndex == recommended.DisplayIndex);
        target ??= cards.FirstOrDefault(c => !c.IsWindow) ?? cards.FirstOrDefault();
        if (target is not null) SelectCard(target);
        lblRecommend.Text = recommended.IsWindow && target is { IsWindow: true }
            ? (IsRecommendedSelected() ? $"✨ 智能推荐：已自动选中当前活动窗口「{target.DisplayName}」，你可以直接点开始" : "✨ 智能推荐原选已恢复")
            : $"✨ 智能推荐：已为你选中「{(target?.DisplayName ?? "屏幕")}」，你可以直接点开始";
        btnRestoreRecommend.Visible = !IsRecommendedSelected();
    }

    private void ApplyFilter(string query)
    {
        var q = query.Trim();
        foreach (var holder in windowCards)
        {
            var visible = q.Length == 0 || holder.Win!.Title.IndexOf(q, StringComparison.OrdinalIgnoreCase) >= 0 || holder.Win.Application.IndexOf(q, StringComparison.OrdinalIgnoreCase) >= 0;
            holder.Panel.Visible = visible;
        }
    }

    private void SetSizePreset(string preset)
    {
        sizePreset = preset;
        OutputWidth = preset == "1080p" ? 1920 : preset == "720p" ? 1280 : 0;
        OutputHeight = preset == "1080p" ? 1080 : preset == "720p" ? 720 : 0;
        StyleSizeButton(btnSizeNative, preset == "native");
        StyleSizeButton(btnSize1080, preset == "1080p");
        StyleSizeButton(btnSize720, preset == "720p");
        UpdateSummary();
    }

    private static void StyleSizeButton(Button b, bool active)
    {
        b.BackColor = active ? Color.FromArgb(0xEE, 0xF4, 0xFF) : Color.White;
        b.ForeColor = active ? Color.FromArgb(0x33, 0x70, 0xFF) : Color.FromArgb(0x1F, 0x23, 0x29);
        b.FlatAppearance.BorderColor = active ? Color.FromArgb(0x33, 0x70, 0xFF) : Color.FromArgb(0xD0, 0xD3, 0xD9);
    }

    private void UpdateSummary()
    {
        if (selectedCard is null) return;
        var outW = OutputWidth > 0 ? OutputWidth : selectedCard.Bounds.Width;
        var outH = OutputHeight > 0 ? OutputHeight : selectedCard.Bounds.Height;
        var presetNote = sizePreset == "1080p" ? "1080P" : sizePreset == "720p" ? "720P" : "原始尺寸";
        var modeName = TargetKind == CaptureTargetKind.Window ? "单窗口后台录" : "前台整屏录";
        lblSummary.Text = $"已选：{selectedCard.DisplayName}（{selectedCard.Bounds.Width}×{selectedCard.Bounds.Height}）→ {outW}×{outH}（{presetNote}）· {modeName} · 不限时长";
        if (lblSummary.Parent is not null) lblSummary.Width = Math.Max(200, lblSummary.Parent.ClientSize.Width - 32);
        lblSummary.ForeColor = Color.FromArgb(0x1F, 0x23, 0x29);
    }

    private void ConfirmSelection()
    {
        if (selectedCard is null)
        {
            lblSummary.ForeColor = Color.FromArgb(0xE5, 0x48, 0x4D);
            lblSummary.Text = "⚠️ 请先点选一个屏幕或窗口卡片，或点「手动框选区域」";
            return;
        }
        if (selectedCard.IsWindow && !IsWindow(new IntPtr(selectedCard.Win!.Id)))
        {
            lblSummary.ForeColor = Color.FromArgb(0xE5, 0x48, 0x4D);
            lblSummary.Text = "⚠️ 该窗口已关闭，请重新选择其他窗口卡片";
            selectedCard.Panel.Visible = false;
            return;
        }
        ShowCursor = chkCursor.Checked;
        AudioMode = SelectedAudioFromCombo();
        DialogResult = DialogResult.OK;
        Close();
    }

    private void OpenManualSelection()
    {
        Hide();
        try
        {
            using var rp = new RegionSelectionForm(CaptureMode.Mp4);
            if (rp.ShowDialog() == DialogResult.OK)
            {
                SelectedMode = rp.SelectedMode;
                SelectedRegion = rp.SelectedRegion;
                WindowId = 0;
                var scr = Screen.FromRectangle(rp.SelectedRegion);
                DisplayIndex = Math.Max(0, Array.FindIndex(Screen.AllScreens, s => s.DeviceName == scr.DeviceName));
                AudioMode = rp.SelectedAudioMode;
                ShowCursor = chkCursor.Checked;
                TargetKind = CaptureTargetKind.Region;
                SourceLabel = SelectedMode == CaptureMode.Mp4 ? "区域录制" : SelectedMode == CaptureMode.Gif ? "动图" : "区域";
                OutputWidth = 0;
                OutputHeight = 0;
                DialogResult = DialogResult.OK;
                Close();
                return;
            }
        }
        catch { }
        Show();
    }

    private void StartWindowThumbnailLoading(CancellationToken ct)
    {
        var snapshot = windowCards.ToList();
        _ = Task.Run(() =>
        {
            foreach (var holder in snapshot)
            {
                if (ct.IsCancellationRequested || closed) return;
                try
                {
                    using var full = capture.CaptureWindow(holder.Win!.Id);
                    var thumb = new Bitmap(full, new Size(126, 84));
                    if (ct.IsCancellationRequested || closed || IsDisposed || !IsHandleCreated)
                    {
                        thumb.Dispose();
                        continue;
                    }
                    try
                    {
                        BeginInvoke(() =>
                        {
                            if (IsDisposed || holder.Thumb is null || holder.Thumb.IsDisposed) { thumb.Dispose(); return; }
                            var old = holder.Thumb.Image;
                            holder.Thumb.Image = thumb;
                            old?.Dispose();
                        });
                    }
                    catch { thumb.Dispose(); }
                }
                catch { }
            }
        }, ct);
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        closed = true;
        thumbCts?.Cancel();
        foreach (var c in cards)
        {
            if (c.Thumb?.Image is { } img) { c.Thumb.Image = null; img.Dispose(); }
        }
        thumbCts?.Dispose();
        base.OnFormClosing(e);
    }

    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hWnd);
}
