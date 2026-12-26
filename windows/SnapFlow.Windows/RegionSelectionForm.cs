using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public sealed class RegionSelectionForm : Form
{
    private Point start;
    private Rectangle selected;
    private bool dragging;
    private bool moving;
    private bool closing;
    private int resizeEdges;
    private Point moveOffset;

    private readonly Panel toolPanel = new() { BackColor = Color.FromArgb(0x22, 0x25, 0x2B), ForeColor = Color.White };
    private readonly Panel hintPanel = new() { BackColor = Color.White };
    private readonly Label hintLabel = new() { Dock = DockStyle.Fill, ForeColor = Color.FromArgb(0x1F, 0x23, 0x29), Font = new Font("Microsoft YaHei UI", 9f), TextAlign = ContentAlignment.MiddleLeft, Padding = new Padding(12, 0, 8, 0), AutoEllipsis = true };
    private readonly Label errorLabel = new() { BackColor = Color.FromArgb(0xE5, 0x48, 0x4D), ForeColor = Color.White, Text = "请先拖出一块区域，或点工具条上的「全屏」", TextAlign = ContentAlignment.MiddleCenter, Visible = false, Font = new Font("Microsoft YaHei UI", 9f, FontStyle.Bold) };
    private readonly ComboBox audioSelector = new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 168, BackColor = Color.FromArgb(0x2F, 0x34, 0x3E), ForeColor = Color.White };
    private readonly Label noLimitLabel = new() { TextAlign = ContentAlignment.MiddleCenter, ForeColor = Color.FromArgb(0x7E, 0xE2, 0xA8), BackColor = Color.FromArgb(0x1E, 0x3B, 0x2C), Font = new Font("Microsoft YaHei UI", 8.5f, FontStyle.Bold), Height = 28 };
    private readonly Button confirm = new() { FlatStyle = FlatStyle.Flat, ForeColor = Color.White, Font = new Font("Microsoft YaHei UI", 9.5f, FontStyle.Bold), Size = new Size(128, 38) };
    private readonly Button btnOcr = new() { Text = "提取文字", FlatStyle = FlatStyle.Flat, Size = new Size(96, 34), BackColor = Color.FromArgb(0x2B, 0x2F, 0x38), ForeColor = Color.White };
    private readonly Button btnAnnotate = new() { Text = "标注", FlatStyle = FlatStyle.Flat, Size = new Size(68, 34), BackColor = Color.FromArgb(0x2B, 0x2F, 0x38), ForeColor = Color.White };
    private readonly Button btnFullscreen = new() { Text = "全屏", FlatStyle = FlatStyle.Flat, Size = new Size(62, 34), BackColor = Color.FromArgb(0x2B, 0x2F, 0x38), ForeColor = Color.White };
    private readonly Button btnCancel = new() { Text = "取消", FlatStyle = FlatStyle.Flat, Size = new Size(54, 34), BackColor = Color.FromArgb(0x2B, 0x2F, 0x38), ForeColor = Color.White };
    private readonly Button[] modeButtons = new Button[4];

    private Bitmap? backgroundImage;
    private readonly bool preferOcr;

    public Rectangle SelectedRegion => selected;
    public CaptureMode SelectedMode { get; private set; }
    public bool AnnotateRequested { get; private set; }
    public bool OcrRequested { get; private set; }
    public int SelectedDurationSeconds => SelectedMode == CaptureMode.Mp4 ? RecordingUxPlanner.ManualStopMp4DurationSeconds : 120;
    public RecordingAudioMode SelectedAudioMode => SelectedMode == CaptureMode.Mp4 && audioSelector.SelectedItem is AudioChoice choice
        ? choice.Mode
        : RecordingAudioMode.None;

    public RegionSelectionForm(CaptureMode initialMode = CaptureMode.Screenshot, bool preferOcr = false)
    {
        SelectedMode = initialMode;
        this.preferOcr = preferOcr;
        Text = "选择捕获区域";
        StartPosition = FormStartPosition.Manual;
        Bounds = SystemInformation.VirtualScreen;
        FormBorderStyle = FormBorderStyle.None;
        Opacity = 1.0;
        ShowInTaskbar = false;
        TopMost = true;
        KeyPreview = true;
        BackColor = Color.Black;
        Cursor = Cursors.Cross;
        DoubleBuffered = true;

        try { backgroundImage = new CaptureService().CaptureRegion(SystemInformation.VirtualScreen); }
        catch { backgroundImage = null; }

        for (var i = 0; i < modeButtons.Length; i++)
        {
            var b = new Button { FlatStyle = FlatStyle.Flat, Size = new Size(62, 34), ForeColor = Color.White };
            b.FlatAppearance.BorderSize = 0;
            modeButtons[i] = b;
            toolPanel.Controls.Add(b);
        }
        modeButtons[0].Text = "截图"; modeButtons[0].Click += (_, _) => SetMode(CaptureMode.Screenshot);
        modeButtons[1].Text = "长截图"; modeButtons[1].Click += (_, _) => SetMode(CaptureMode.Scroll);
        modeButtons[2].Text = "录屏"; modeButtons[2].Click += (_, _) => SetMode(CaptureMode.Mp4);
        modeButtons[3].Text = "GIF"; modeButtons[3].Click += (_, _) => SetMode(CaptureMode.Gif);

        audioSelector.Items.AddRange(new object[]
        {
            new AudioChoice("系统声音", RecordingAudioMode.System),
            new AudioChoice("麦克风", RecordingAudioMode.Microphone),
            new AudioChoice("系统+麦克风", RecordingAudioMode.Mix),
            new AudioChoice("静音", RecordingAudioMode.None)
        });
        audioSelector.SelectedIndex = 0;

        confirm.FlatAppearance.BorderSize = 0;
        confirm.Click += (_, _) => Confirm();
        btnFullscreen.FlatAppearance.BorderColor = Color.FromArgb(0x4C, 0x52, 0x60);
        btnFullscreen.Click += (_, _) =>
        {
            selected = Screen.FromPoint(Cursor.Position).Bounds;
            errorLabel.Visible = false;
            LayoutOverlays();
            Invalidate();
        };
        btnOcr.FlatAppearance.BorderColor = Color.FromArgb(0x4C, 0x52, 0x60);
        btnOcr.Click += (_, _) => ConfirmCore(ocr: true, annotate: false);
        btnAnnotate.FlatAppearance.BorderColor = Color.FromArgb(0x4C, 0x52, 0x60);
        btnAnnotate.Click += (_, _) => ConfirmCore(ocr: false, annotate: true);
        btnCancel.Click += (_, _) => { if (!closing) { closing = true; DialogResult = DialogResult.Cancel; Close(); } };

        toolPanel.Controls.AddRange(new Control[] { audioSelector, noLimitLabel, btnOcr, btnAnnotate, btnFullscreen, confirm, btnCancel });
        hintPanel.Controls.Add(hintLabel);
        Controls.Add(toolPanel);
        Controls.Add(hintPanel);
        Controls.Add(errorLabel);
        hintPanel.BringToFront();
        toolPanel.BringToFront();
        errorLabel.BringToFront();

        UpdateMode();
    }

    private void SetMode(CaptureMode mode)
    {
        SelectedMode = mode;
        errorLabel.Visible = false;
        UpdateMode();
        Invalidate();
    }

    private void UpdateMode()
    {
        var modes = new[] { CaptureMode.Screenshot, CaptureMode.Scroll, CaptureMode.Mp4, CaptureMode.Gif };
        for (var i = 0; i < modes.Length; i++)
        {
            modeButtons[i].BackColor = modes[i] == SelectedMode ? Color.FromArgb(0x33, 0x70, 0xFF) : Color.FromArgb(0x16, 0x18, 0x1D);
            modeButtons[i].ForeColor = Color.White;
        }

        audioSelector.Visible = SelectedMode == CaptureMode.Mp4;
        noLimitLabel.Visible = SelectedMode is CaptureMode.Mp4 or CaptureMode.Gif;
        noLimitLabel.Text = SelectedMode == CaptureMode.Gif ? "GIF 最长 2 分钟" : "不限时长 · 手动停";
        noLimitLabel.ForeColor = SelectedMode == CaptureMode.Gif ? Color.FromArgb(0xFF, 0xD6, 0x66) : Color.FromArgb(0x7E, 0xE2, 0xA8);
        noLimitLabel.BackColor = SelectedMode == CaptureMode.Gif ? Color.FromArgb(0x3B, 0x2E, 0x1A) : Color.FromArgb(0x1E, 0x3B, 0x2C);

        var isShot = SelectedMode == CaptureMode.Screenshot;
        var isMp4 = SelectedMode == CaptureMode.Mp4;
        var showNoLimit = SelectedMode is CaptureMode.Mp4 or CaptureMode.Gif;
        btnOcr.Visible = isShot;
        btnAnnotate.Visible = isShot;
        confirm.Text = SelectedMode switch
        {
            CaptureMode.Screenshot => preferOcr ? "✓ 提取文字" : "✓ 完成复制",
            CaptureMode.Scroll => "✓ 开始长截图",
            CaptureMode.Mp4 => "● 开始录制",
            CaptureMode.Gif => "✓ 开始 GIF",
            _ => "开始"
        };
        confirm.BackColor = isMp4 ? Color.FromArgb(0xF5, 0x4A, 0x45) : Color.FromArgb(0x33, 0x70, 0xFF);

        hintLabel.Text = SelectedMode switch
        {
            CaptureMode.Mp4 => "提示：松手不会开录 · 拖边角可微调 · 点「开始录制」或按 Enter",
            CaptureMode.Gif => "提示：松手不会自动开始 · 调好选框后点开始（最长 2 分钟）",
            CaptureMode.Scroll => "提示：拖拽框选 · 拖动边角或框内移动调整 · Enter 开始 · Esc 取消",
            _ => preferOcr ? "Enter 提取文字 · 双击复制图片 · Esc 取消" : "双击/Enter 复制图 · T 提文字 · 空格标注 · Esc 取消"
        };

        foreach (var b in modeButtons) FitButton(b, 62);
        FitButton(btnOcr, 96);
        FitButton(btnAnnotate, 68);
        FitButton(btnFullscreen, 62);
        FitButton(btnCancel, 54);
        confirm.Width = Math.Max(128, MeasureTextWidth(confirm.Text, confirm.Font) + 26);

        var x = 10;
        foreach (var b in modeButtons) { b.Location = new Point(x, 12); x += b.Width + 6; }
        if (isMp4) { audioSelector.Location = new Point(x + 4, 14); x += 180; }
        if (showNoLimit)
        {
            var lw = SelectedMode == CaptureMode.Gif ? 126 : 118;
            noLimitLabel.Size = new Size(lw, 28);
            noLimitLabel.Location = new Point(x, 15);
            x += lw + 8;
        }
        var ocrX = x;
        if (isShot) x += btnOcr.Width + 8;
        var annotateX = x;
        if (isShot) x += btnAnnotate.Width + 8;
        btnFullscreen.Location = new Point(x + 2, 12); x += btnFullscreen.Width + 10;
        confirm.Location = new Point(x, 10); x += confirm.Width + 8;
        btnOcr.Location = isShot ? new Point(ocrX, 12) : new Point(confirm.Location.X, 12);
        btnAnnotate.Location = isShot ? new Point(annotateX, 12) : new Point(confirm.Location.X, 12);
        btnCancel.Location = new Point(x, 12); x += btnCancel.Width + 10;
        toolPanel.Width = x;
        toolPanel.Height = 58;
        LayoutOverlays();
    }

    private static int MeasureTextWidth(string text, Font font) =>
        TextRenderer.MeasureText(text, font, Size.Empty, TextFormatFlags.SingleLine).Width;

    private static void FitButton(Button button, int minWidth) =>
        button.Width = Math.Max(minWidth, MeasureTextWidth(button.Text, button.Font) + 20);

    private void LayoutOverlays()
    {
        var hasBox = selected.Width >= 4 && selected.Height >= 4;
        var wa = Screen.FromRectangle(hasBox ? selected : new Rectangle(Cursor.Position, Size.Empty)).WorkingArea;
        var (tbS, hintS, errS) = RecordingUxPlanner.ComputeSelectionOverlays(wa, hasBox ? selected : (Rectangle?)null, toolPanel.Width, toolPanel.Height);
        toolPanel.Location = PointToClient(tbS.Location);

        hintPanel.Width = Math.Max(1, Math.Min(hintS.Width, MeasureTextWidth(hintLabel.Text, hintLabel.Font) + 32));
        hintPanel.Height = Math.Min(42, Math.Max(30, hintS.Height > 0 ? hintS.Height : 36));
        var hintPt = PointToClient(hintS.Location);
        var centeredX = toolPanel.Left + (toolPanel.Width - hintPanel.Width) / 2;
        hintPt.X = Math.Max(8, Math.Min(Math.Max(8, ClientSize.Width - hintPanel.Width - 8), centeredX));
        if (hintPt.Y + hintPanel.Height > toolPanel.Top && hintPt.Y < toolPanel.Bottom)
            hintPt.Y = Math.Max(8, toolPanel.Top - hintPanel.Height - 6);
        hintPanel.Location = hintPt;

        errorLabel.Size = new Size(errS.Width, 32);
        errorLabel.Location = PointToClient(errS.Location);
    }

    private sealed record AudioChoice(string Label, RecordingAudioMode Mode)
    {
        public override string ToString() => Label;
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button != MouseButtons.Left) return;
        var current = PointToScreen(e.Location);
        var handleEdges = HitHandle(current);
        errorLabel.Visible = false;
        Capture = true;
        if (handleEdges != 0)
        {
            resizeEdges = handleEdges;
            dragging = false;
            moving = false;
        }
        else if (selected.Width >= 4 && selected.Height >= 4 && selected.Contains(current))
        {
            moving = true;
            dragStartOffset(current);
            resizeEdges = 0;
        }
        else
        {
            start = current;
            selected = new Rectangle(start, Size.Empty);
            dragging = true;
            moving = false;
            resizeEdges = 0;
        }
        Invalidate();
        LayoutOverlays();
    }

    private void dragStartOffset(Point current) => moveOffset = new Point(current.X - selected.Left, current.Y - selected.Top);

    private int HitHandle(Point screenPoint)
    {
        if (selected.Width < 4 || selected.Height < 4) return 0;
        var pts = new (Point P, int Edges)[]
        {
            (new Point(selected.Left, selected.Top), 1 | 4),
            (new Point(selected.Left + selected.Width / 2, selected.Top), 4),
            (new Point(selected.Right, selected.Top), 2 | 4),
            (new Point(selected.Right, selected.Top + selected.Height / 2), 2),
            (new Point(selected.Right, selected.Bottom), 2 | 8),
            (new Point(selected.Left + selected.Width / 2, selected.Bottom), 8),
            (new Point(selected.Left, selected.Bottom), 1 | 8),
            (new Point(selected.Left, selected.Top + selected.Height / 2), 1),
        };
        foreach (var item in pts)
            if (Math.Abs(screenPoint.X - item.P.X) <= 9 && Math.Abs(screenPoint.Y - item.P.Y) <= 9) return item.Edges;
        return 0;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        var current = PointToScreen(e.Location);
        if (!dragging && !moving && resizeEdges == 0)
        {
            var h = HitHandle(current);
            Cursor = h switch
            {
                1 or 2 => Cursors.SizeWE,
                4 or 8 => Cursors.SizeNS,
                1 | 4 or 2 | 8 => Cursors.SizeNWSE,
                2 | 4 or 1 | 8 => Cursors.SizeNESW,
                _ => selected.Width >= 4 && selected.Contains(current) ? Cursors.SizeAll : Cursors.Cross
            };
            return;
        }

        if (moving)
        {
            var vs = SystemInformation.VirtualScreen;
            var nx = Math.Max(vs.Left, Math.Min(vs.Right - selected.Width, current.X - moveOffset.X));
            var ny = Math.Max(vs.Top, Math.Min(vs.Bottom - selected.Height, current.Y - moveOffset.Y));
            selected.Location = new Point(nx, ny);
        }
        else if (resizeEdges != 0)
        {
            int l = selected.Left, r = selected.Right, t = selected.Top, b = selected.Bottom;
            if ((resizeEdges & 1) != 0) l = current.X;
            if ((resizeEdges & 2) != 0) r = current.X;
            if ((resizeEdges & 4) != 0) t = current.Y;
            if ((resizeEdges & 8) != 0) b = current.Y;
            selected = Rectangle.FromLTRB(Math.Min(l, r), Math.Min(t, b), Math.Max(l, r), Math.Max(t, b));
        }
        else if (dragging)
        {
            selected = Rectangle.FromLTRB(Math.Min(start.X, current.X), Math.Min(start.Y, current.Y), Math.Max(start.X, current.X), Math.Max(start.Y, current.Y));
        }
        LayoutOverlays();
        Invalidate();
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        if (e.Button != MouseButtons.Left) return;
        dragging = false;
        moving = false;
        resizeEdges = 0;
        Capture = false;
        LayoutOverlays();
        Invalidate();
    }

    protected override void OnMouseDoubleClick(MouseEventArgs e)
    {
        base.OnMouseDoubleClick(e);
        if (e.Button != MouseButtons.Left || SelectedMode != CaptureMode.Screenshot) return;
        var current = PointToScreen(e.Location);
        if (selected.Width >= 4 && selected.Height >= 4 && selected.Contains(current))
        {
            ConfirmCore(ocr: false, annotate: false);
        }
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.KeyCode == Keys.Escape)
        {
            e.SuppressKeyPress = true;
            if (!closing) { closing = true; DialogResult = DialogResult.Cancel; Close(); }
            return;
        }
        if (e.KeyCode == Keys.T && !e.Control && !e.Alt && !e.Shift && SelectedMode == CaptureMode.Screenshot)
        {
            ConfirmCore(ocr: true, annotate: false);
            e.SuppressKeyPress = true;
            return;
        }
        if (e.KeyCode == Keys.Space && !e.Control && !e.Alt && !e.Shift && SelectedMode == CaptureMode.Screenshot)
        {
            ConfirmCore(ocr: false, annotate: true);
            e.SuppressKeyPress = true;
            return;
        }
        if (e.KeyCode == Keys.Enter)
        {
            Confirm();
            e.SuppressKeyPress = true;
            return;
        }
        if (selected.Width >= 4 && selected.Height >= 4)
        {
            var step = e.Control ? 10 : 1;
            var dx = e.KeyCode == Keys.Left ? -step : e.KeyCode == Keys.Right ? step : 0;
            var dy = e.KeyCode == Keys.Up ? -step : e.KeyCode == Keys.Down ? step : 0;
            if (dx != 0 || dy != 0)
            {
                var vs = SystemInformation.VirtualScreen;
                var nx = Math.Max(vs.Left, Math.Min(vs.Right - selected.Width, selected.Left + dx));
                var ny = Math.Max(vs.Top, Math.Min(vs.Bottom - selected.Height, selected.Top + dy));
                selected.Location = new Point(nx, ny);
                e.Handled = true;
                LayoutOverlays();
                Invalidate();
            }
        }
    }

    private void Confirm() => ConfirmCore(preferOcr, annotate: false);

    private void ConfirmCore(bool ocr, bool annotate)
    {
        if (closing) return;
        if (selected.Width < 4 || selected.Height < 4)
        {
            errorLabel.Visible = true;
            errorLabel.BringToFront();
            LayoutOverlays();
            Invalidate();
            return;
        }
        OcrRequested = ocr && SelectedMode == CaptureMode.Screenshot;
        AnnotateRequested = annotate && SelectedMode == CaptureMode.Screenshot;
        closing = true;
        DialogResult = DialogResult.OK;
        Close();
    }

    protected override bool ProcessDialogKey(Keys keyData)
    {
        if ((keyData & Keys.KeyCode) == Keys.Enter)
        {
            Confirm();
            return true;
        }
        if ((keyData & Keys.KeyCode) == Keys.Escape)
        {
            if (!closing) { closing = true; DialogResult = DialogResult.Cancel; Close(); }
            return true;
        }
        return base.ProcessDialogKey(keyData);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        var g = e.Graphics;
        g.Clear(Color.Black);
        var vs = SystemInformation.VirtualScreen;
        var destBg = new Rectangle(PointToClient(vs.Location), vs.Size);
        if (backgroundImage is not null) g.DrawImage(backgroundImage, destBg);

        using var dimBrush = new SolidBrush(Color.FromArgb(122, 0, 0, 0));
        g.FillRectangle(dimBrush, ClientRectangle);

        var local = new Rectangle(PointToClient(selected.Location), selected.Size);
        if (local.Width >= 1 && local.Height >= 1)
        {
            g.SetClip(local);
            if (backgroundImage is not null) g.DrawImage(backgroundImage, destBg);
            g.ResetClip();

            using var border = new Pen(Color.FromArgb(0x33, 0x70, 0xFF), 3);
            using var handleFill = new SolidBrush(Color.White);
            g.DrawRectangle(border, local);
            foreach (var hp in HandleCenters(local))
            {
                g.FillRectangle(handleFill, hp.X - 6, hp.Y - 6, 12, 12);
                using var hpPen = new Pen(Color.FromArgb(0x33, 0x70, 0xFF), 2);
                g.DrawRectangle(hpPen, hp.X - 6, hp.Y - 6, 12, 12);
            }

            var text = $"{selected.Width} × {selected.Height} 像素";
            var sz = TextRenderer.MeasureText(text, Font);
            using var badgeBg = new SolidBrush(Color.FromArgb(0x1F, 0x23, 0x29));
            var bx = Math.Max(local.Left + 8, ClientRectangle.Left + 4);
            var by = Math.Min(Math.Max(local.Top + 8, ClientRectangle.Top + 4), Math.Max(ClientRectangle.Top + 4, local.Bottom - 34));
            g.FillRectangle(badgeBg, bx, by, sz.Width + 14, 26);
            TextRenderer.DrawText(g, text, Font, new Point(bx + 7, by + 5), Color.White);
        }
    }

    private static IEnumerable<Point> HandleCenters(Rectangle r) => new[]
    {
        new Point(r.Left, r.Top), new Point(r.Left + r.Width / 2, r.Top), new Point(r.Right, r.Top),
        new Point(r.Right, r.Top + r.Height / 2), new Point(r.Right, r.Bottom), new Point(r.Left + r.Width / 2, r.Bottom),
        new Point(r.Left, r.Bottom), new Point(r.Left, r.Top + r.Height / 2)
    };

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        ForceKeyboardFocus();
    }

    private void ForceKeyboardFocus()
    {
        var foreground = GetForegroundWindow();
        uint fgPid;
        var fgThread = GetWindowThreadProcessId(foreground, out fgPid);
        var currentThread = GetCurrentThreadId();
        if (fgThread != currentThread && fgThread != 0) AttachThreadInput(currentThread, fgThread, true);
        SetForegroundWindow(Handle);
        SetActiveWindow(Handle);
        Activate();
        if (fgThread != currentThread && fgThread != 0) AttachThreadInput(currentThread, fgThread, false);
    }

    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern IntPtr SetActiveWindow(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
    [DllImport("user32.dll")] private static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
    [DllImport("kernel32.dll")] private static extern uint GetCurrentThreadId();

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        backgroundImage?.Dispose();
        backgroundImage = null;
        base.OnFormClosing(e);
    }
}
