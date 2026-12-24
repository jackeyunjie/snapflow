using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

internal sealed class ScrollCaptureHudForm : Form
{
    private const uint WsExNoActivate = 0x08000000;
    private const int WmMouseActivate = 0x0021;
    private const int MaNoActivate = 3;
    private const uint SwpNoActivate = 0x0010;
    private const uint SwpNoMove = 0x0002;
    private const uint SwpNoSize = 0x0001;
    private const uint SwpNoZOrder = 0x0004;
    private static readonly IntPtr HwndTopmost = new(-1);
    private const uint WdaNone = 0x00;
    private const uint WdaExcludeFromCapture = 0x11;

    private readonly Label line1;
    private readonly Label line2;
    private readonly Button autoButton;
    private readonly Button manualButton;
    private readonly Button pauseButton;
    private readonly Button finishButton;
    private readonly Button cancelButton;
    private readonly Font line1Font = new("Microsoft YaHei UI", 9.5f, FontStyle.Bold);
    private readonly Font line2Font = new("Microsoft YaHei UI", 8f, FontStyle.Regular);
    private readonly Font buttonFont = new("Microsoft YaHei UI", 8.5f, FontStyle.Regular);
    private readonly Font buttonActiveFont = new("Microsoft YaHei UI", 8.5f, FontStyle.Bold);
    private bool allowClose;
    private bool automatic = true;
    private bool paused;
    private int currentLogicalWidth = 640;
    private string? lastHint;

    public Action<bool>? ModeSelected { get; set; }
    public Action? PauseToggleRequested { get; set; }
    public Action? FinishRequested { get; set; }
    public Action? CancelRequested { get; set; }

    protected override bool ShowWithoutActivation => true;

    public string PrimaryStatusText => line1.Text;
    public string SecondaryStatusText => line2.Text;
    public string? LastHint => lastHint;
    public bool PauseButtonVisible => pauseButton.Visible;
    public string PauseButtonText => pauseButton.Text;
    public bool IsAutomaticMode => automatic;
    public bool IsAutoHighlighted => autoButton.BackColor == Color.FromArgb(37, 99, 235) && autoButton.Font.Bold;
    public bool IsManualHighlighted => manualButton.BackColor == Color.FromArgb(37, 99, 235) && manualButton.Font.Bold;
    public Button AutoButton => autoButton;
    public Button ManualButton => manualButton;
    public Button PauseButton => pauseButton;
    public Button FinishButton => finishButton;
    public Button CancelActionButton => cancelButton;
    public bool DisplayAffinityExcluded { get; private set; }

    public ScrollCaptureHudForm()
    {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        TopMost = true;
        AutoScaleMode = AutoScaleMode.None;
        BackColor = Color.FromArgb(36, 38, 41);
        ForeColor = Color.White;
        DoubleBuffered = true;
        KeyPreview = false;
        Text = "SnapFlow 长截图控制";

        line1 = new Label
        {
            Font = line1Font,
            ForeColor = Color.White,
            BackColor = Color.Transparent,
            AutoSize = false,
            AutoEllipsis = false,
            TextAlign = ContentAlignment.MiddleLeft,
            Text = "自动滚动 · 已拼 1 屏"
        };
        line2 = new Label
        {
            Font = line2Font,
            ForeColor = Color.FromArgb(203, 213, 225),
            BackColor = Color.Transparent,
            AutoSize = false,
            AutoEllipsis = false,
            TextAlign = ContentAlignment.MiddleLeft,
            Text = "高 1 px · 到底自动完成"
        };

        autoButton = MakeButton("自动滚动", true);
        manualButton = MakeButton("手动滚动", true);
        pauseButton = MakeButton("暂停", false);
        finishButton = MakeButton("✓ 完成", false);
        cancelButton = MakeButton("取消", false);

        autoButton.BackColor = Color.FromArgb(37, 99, 235);
        finishButton.BackColor = Color.FromArgb(37, 99, 235);
        finishButton.ForeColor = Color.White;
        cancelButton.BackColor = Color.FromArgb(59, 130, 246);
        cancelButton.ForeColor = Color.White;

        autoButton.Click += (_, _) => ModeSelected?.Invoke(true);
        manualButton.Click += (_, _) => ModeSelected?.Invoke(false);
        pauseButton.Click += (_, _) => PauseToggleRequested?.Invoke();
        finishButton.Click += (_, _) => FinishRequested?.Invoke();
        cancelButton.Click += (_, _) => CancelRequested?.Invoke();

        Controls.Add(line1);
        Controls.Add(line2);
        Controls.Add(autoButton);
        Controls.Add(manualButton);
        Controls.Add(pauseButton);
        Controls.Add(finishButton);
        Controls.Add(cancelButton);
        ApplyModeVisuals();
    }

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= (int)WsExNoActivate;
            return cp;
        }
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == WmMouseActivate)
        {
            m.Result = (IntPtr)MaNoActivate;
            return;
        }
        base.WndProc(ref m);
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        LayoutHud();
    }

    protected override void OnDpiChanged(DpiChangedEventArgs e)
    {
        base.OnDpiChanged(e);
        LayoutHud();
    }

    private Button MakeButton(string text, bool flatBorderless)
    {
        var b = new Button
        {
            Text = text,
            Font = buttonFont,
            FlatStyle = FlatStyle.Flat,
            TabStop = false,
            UseVisualStyleBackColor = false,
            BackColor = Color.FromArgb(58, 60, 64),
            ForeColor = Color.FromArgb(226, 232, 240),
            Cursor = Cursors.Hand
        };
        b.FlatAppearance.BorderSize = flatBorderless ? 0 : 1;
        b.FlatAppearance.BorderColor = Color.FromArgb(85, 90, 98);
        return b;
    }

    private double ScaleFactor =>
#if NETFRAMEWORK
        Compat.GetWindowDpiForScale(IsHandleCreated ? Handle : IntPtr.Zero) / 96.0;
#else
        DeviceDpi / 96.0;
#endif
    private int S(double logical) => (int)Math.Round(logical * ScaleFactor, MidpointRounding.AwayFromZero);

    private void ApplyModeVisuals()
    {
        foreach (var b in new[] { autoButton, manualButton })
        {
            var active = (ReferenceEquals(b, autoButton) && automatic) || (ReferenceEquals(b, manualButton) && !automatic);
            b.Font = active ? buttonActiveFont : buttonFont;
            b.BackColor = active ? Color.FromArgb(37, 99, 235) : Color.FromArgb(58, 60, 64);
            b.ForeColor = active ? Color.White : Color.FromArgb(203, 213, 225);
            b.FlatAppearance.BorderSize = active ? 1 : 1;
            b.FlatAppearance.BorderColor = active ? Color.FromArgb(96, 165, 250) : Color.FromArgb(80, 85, 92);
        }
        pauseButton.Visible = automatic;
        pauseButton.Text = paused ? "继续" : "暂停";
    }

    public void UpdateState(bool isAutomatic, bool isPaused, int frameCount, int outputHeight, string? hint)
    {
        automatic = isAutomatic;
        paused = isPaused;
        lastHint = string.IsNullOrWhiteSpace(hint) ? null : hint;
        line1.Text = $"{(automatic ? "自动滚动" : "手动滚动")} · 已拼 {frameCount} 屏";
        line2.Text = lastHint ?? (automatic
            ? $"高 {outputHeight} px · 到底自动完成"
            : $"滚轮即拼 · 高 {outputHeight} px · 点 ✓ 结束");
        ApplyModeVisuals();
        LayoutHud();
    }

    private int MeasureWidth(string text, Font font) => TextRenderer.MeasureText(text, font).Width;

    public bool StatusTextFits()
    {
        return MeasureWidth(line1.Text, line1.Font) <= line1.Width
            && MeasureWidth(line2.Text, line2.Font) <= line2.Width;
    }

    public void LayoutHud()
    {
        if (!IsHandleCreated && DeviceDpi == 0) return;
        var statusW = Math.Max(
            Math.Max(MeasureWidth("手动滚动 · 已拼 60 屏", line1Font), MeasureWidth(line1.Text, line1Font)),
            Math.Max(
                MeasureWidth("高 32768 px · 到底自动完成", line2Font),
                Math.Max(MeasureWidth("滚轮即拼 · 高 32768 px · 点 ✓ 结束", line2Font), MeasureWidth(line2.Text, line2Font)))) + S(6);

        int BtnW(Button b) => Math.Max(S(52), MeasureWidth(b.Text, b.Font) + S(22));
        var autoW = BtnW(autoButton);
        var manualW = BtnW(manualButton);
        var pauseW = BtnW(pauseButton);
        var finishW = Math.Max(S(70), MeasureWidth(finishButton.Text, buttonFont) + S(24));
        var cancelW = BtnW(cancelButton);
        var gap = S(8);
        var segGap = S(2);
        var marginX = S(12);
        var pausePart = automatic ? pauseW + gap : 0;
        var buttonsW = autoW + segGap + manualW + gap + pausePart + finishW + gap + cancelW;

        var desiredLogical = (int)Math.Ceiling((statusW + gap + buttonsW + 2 * marginX) / ScaleFactor);
        var maxLogical = lastHint is { Length: > 16 } ? 820 : 660;
        currentLogicalWidth = Compat.Clamp(Math.Max(desiredLogical, 600), 600, maxLogical);
        var widthPhys = S(currentLogicalWidth);
        var heightPhys = S(60);

        var contentW = widthPhys - 2 * marginX;
        var extra = Math.Max(0, (statusW + gap + buttonsW) - contentW);
        var effectiveStatusW = Math.Max(S(120), statusW - extra);

        var btnH = S(34);
        var topBtn = (heightPhys - btnH) / 2;
        var statusH = S(26);
        var statusLeft = marginX;
        line1.Bounds = new Rectangle(statusLeft, S(5), effectiveStatusW, statusH);
        line2.Bounds = new Rectangle(statusLeft, S(30), effectiveStatusW, S(23));

        var x = statusLeft + effectiveStatusW + gap;
        autoButton.Bounds = new Rectangle(x, topBtn, autoW, btnH);
        x += autoW + segGap;
        manualButton.Bounds = new Rectangle(x, topBtn, manualW, btnH);
        x += manualW + gap;
        if (automatic)
        {
            pauseButton.Bounds = new Rectangle(x, topBtn, pauseW, btnH);
            x += pauseW + gap;
        }
        else
        {
            pauseButton.Bounds = new Rectangle(0, 0, 1, 1);
        }
        finishButton.Bounds = new Rectangle(x, topBtn, finishW, btnH);
        x += finishW + gap;
        cancelButton.Bounds = new Rectangle(x, topBtn, cancelW, btnH);

        if (IsHandleCreated)
        {
            if (placementInitialized)
            {
                var pos = ComputeOutsidePosition(lastRegion, lastWorkArea, widthPhys, heightPhys);
                SetWindowPos(Handle, HwndTopmost, pos.X, pos.Y, widthPhys, heightPhys, SwpNoActivate);
            }
            else
            {
                SetWindowPos(Handle, IntPtr.Zero, 0, 0, widthPhys, heightPhys, SwpNoMove | SwpNoZOrder | SwpNoActivate);
            }
            UpdateRoundedRegion(widthPhys, heightPhys);
        }
        else
        {
            Size = new Size(widthPhys, heightPhys);
        }
        Invalidate();
    }

    private void UpdateRoundedRegion(int w, int h)
    {
        using var path = RoundedPath(new Rectangle(0, 0, w, h), S(12));
        var next = new Region(path);
        var old = Region;
        Region = next;
        old?.Dispose();
    }

    private static GraphicsPath RoundedPath(Rectangle rect, int radius)
    {
        var path = new GraphicsPath();
        var d = radius * 2;
        if (d > rect.Width || d > rect.Height) d = Math.Max(2, Math.Min(rect.Width, rect.Height));
        path.AddArc(rect.Left, rect.Top, d, d, 180, 90);
        path.AddArc(rect.Right - d, rect.Top, d, d, 270, 90);
        path.AddArc(rect.Right - d, rect.Bottom - d, d, d, 0, 90);
        path.AddArc(rect.Left, rect.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        using var path = RoundedPath(new Rectangle(0, 0, Width - 1, Height - 1), S(12));
        using var bg = new SolidBrush(Color.FromArgb(36, 38, 41));
        using var border = new Pen(Color.FromArgb(140, 150, 165), 1.2f);
        e.Graphics.FillPath(bg, path);
        e.Graphics.DrawPath(border, path);
        base.OnPaint(e);
    }

    private bool placementInitialized;
    private Rectangle lastRegion;
    private Rectangle lastWorkArea;

    public void PlaceOutsideRegion(Rectangle region, Rectangle workArea)
    {
        lastRegion = region;
        lastWorkArea = workArea;
        placementInitialized = true;
        LayoutHud();
        var w = S(currentLogicalWidth);
        var h = S(60);
        var pos = ComputeOutsidePosition(region, workArea, w, h);
        var target = new Rectangle(pos.X, pos.Y, w, h);
        DisplayAffinityExcluded = false;
        if (IsHandleCreated)
        {
            SetWindowPos(Handle, HwndTopmost, target.X, target.Y, target.Width, target.Height, SwpNoActivate);
            if (target.IntersectsWith(region) && OsVersionGate.SupportsExcludeFromCapture)
                DisplayAffinityExcluded = SetWindowDisplayAffinity(Handle, WdaExcludeFromCapture);
            else
            {
                DisplayAffinityExcluded = false;
                SetWindowDisplayAffinity(Handle, WdaNone);
            }
        }
        else
        {
            Location = target.Location;
        }
    }

    private static Rectangle ComputeOutsidePosition(Rectangle region, Rectangle workArea, int w, int h)
    {
        if (region.Right + 16 + w <= workArea.Right)
            return new Rectangle(region.Right + 16, Compat.Clamp(region.Top, workArea.Top, Math.Max(workArea.Top, workArea.Bottom - h)), w, h);
        if (region.Left - w - 16 >= workArea.Left)
            return new Rectangle(region.Left - w - 16, Compat.Clamp(region.Top, workArea.Top, Math.Max(workArea.Top, workArea.Bottom - h)), w, h);
        if (region.Top - h - 16 >= workArea.Top)
            return new Rectangle(Compat.Clamp(region.Left, workArea.Left, Math.Max(workArea.Left, workArea.Right - w)), region.Top - h - 16, w, h);
        if (region.Bottom + 16 + h <= workArea.Bottom)
            return new Rectangle(Compat.Clamp(region.Left, workArea.Left, Math.Max(workArea.Left, workArea.Right - w)), region.Bottom + 16, w, h);
        return new Rectangle(Compat.Clamp(workArea.Right - w - 8, workArea.Left, Math.Max(workArea.Left, workArea.Right - w)), workArea.Top + 8, w, h);
    }

    public void KeepTopmostNoActivate()
    {
        if (IsHandleCreated)
            SetWindowPos(Handle, HwndTopmost, 0, 0, 0, 0, SwpNoMove | SwpNoSize | SwpNoActivate);
    }

    public void AllowClose() => allowClose = true;

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (!allowClose)
        {
            e.Cancel = true;
            CancelRequested?.Invoke();
            return;
        }
        base.OnFormClosing(e);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            line1Font.Dispose();
            line2Font.Dispose();
            buttonFont.Dispose();
            buttonActiveFont.Dispose();
        }
        base.Dispose(disposing);
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowDisplayAffinity(IntPtr hWnd, uint dwAffinity);
}

internal sealed class KeyboardFinishHook : IDisposable
{
    private const int WhKeyboardLl = 13;
    private const int WmKeyDown = 0x0100;
    private const int WmSysKeyDown = 0x0104;
    private const int VkReturn = 0x0d;
    private const int VkEscape = 0x1b;

    private readonly HookProc callback;
    private readonly Action onFinishOrCancel;
    private IntPtr hook;

    public KeyboardFinishHook(Action finishAction)
    {
        onFinishOrCancel = finishAction;
        callback = Hook;
        hook = SetWindowsHookEx(WhKeyboardLl, callback, GetModuleHandle(null), 0);
        if (hook == IntPtr.Zero)
            throw new InvalidOperationException("无法安装会话结束键监听；仍可直接点击悬浮条按钮结束。");
    }

    public bool IsInstalled => hook != IntPtr.Zero;

    private IntPtr Hook(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0)
        {
            var msg = wParam.ToInt32();
            if (msg == WmKeyDown || msg == WmSysKeyDown)
            {
                var data = Marshal.PtrToStructure<KbdLlHookStruct>(lParam);
                if (data.VkCode is VkReturn or VkEscape)
                {
                    try { onFinishOrCancel(); } catch { }
                    return new IntPtr(1);
                }
            }
        }
        return CallNextHookEx(hook, nCode, wParam, lParam);
    }

    public void Dispose()
    {
        if (hook != IntPtr.Zero) UnhookWindowsHookEx(hook);
        hook = IntPtr.Zero;
        GC.SuppressFinalize(this);
    }

    private delegate IntPtr HookProc(int nCode, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct KbdLlHookStruct
    {
        public uint VkCode;
        public uint ScanCode;
        public uint Flags;
        public uint Time;
        public IntPtr DwExtraInfo;
    }

    [DllImport("user32.dll", SetLastError = true)] private static extern IntPtr SetWindowsHookEx(int idHook, HookProc lpfn, IntPtr hMod, uint dwThreadId);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool UnhookWindowsHookEx(IntPtr hhk);
    [DllImport("user32.dll")] private static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern IntPtr GetModuleHandle(string? lpModuleName);
}
