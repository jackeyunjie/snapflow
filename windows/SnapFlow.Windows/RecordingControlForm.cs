using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public sealed class RecordingControlForm : Form
{
    private readonly IRecordingSession recorder;
    private readonly Label lblTitle = new() { BackColor = Color.Transparent, ForeColor = Color.White, Font = new Font("Microsoft YaHei UI", 10.5f, FontStyle.Bold), Text = "正在录制", Location = new Point(40, 14), Size = new Size(170, 24) };
    private readonly Label lblSub = new() { BackColor = Color.Transparent, ForeColor = Color.FromArgb(0xB5, 0xBA, 0xC4), Font = new Font("Microsoft YaHei UI", 8f), Location = new Point(40, 40), Size = new Size(300, 20), AutoEllipsis = true };
    private readonly Label lblTime = new() { BackColor = Color.Transparent, ForeColor = Color.White, Font = new Font("Consolas", 17f, FontStyle.Bold), Location = new Point(344, 15), Size = new Size(126, 42), TextAlign = ContentAlignment.MiddleLeft };
    private readonly Button btnStop = new() { Text = "■ 停止并保存", FlatStyle = FlatStyle.Flat, BackColor = Color.FromArgb(0xF5, 0x4A, 0x45), ForeColor = Color.White, Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold), Location = new Point(480, 16), Size = new Size(150, 42) };
    private readonly Button btnCancel = new() { Text = "放弃", FlatStyle = FlatStyle.Flat, BackColor = Color.FromArgb(0x2A, 0x2E, 0x37), ForeColor = Color.FromArgb(0xC9, 0xCD, 0xD4), Font = new Font("Microsoft YaHei UI", 9f), Location = new Point(640, 22), Size = new Size(50, 30) };
    private readonly System.Windows.Forms.Timer timer = new() { Interval = 200 };
    private readonly string defaultSub;
    private string? noticeText;
    private DateTime noticeUntil;
    private bool dotOn = true;
    private bool closing;
    private bool dragMoving;
    private Point dragStartScreen;
    private Point formStartLocation;

    public RecordingControlForm(IRecordingSession recorder, TimeSpan recordingDuration, string targetLabel = "屏幕", Rectangle? targetRect = null)
    {
        this.recorder = recorder;
        defaultSub = $"{targetLabel} · 不限时长";
        lblSub.Text = defaultSub;

        Text = "SnapFlow 录制";
        FormBorderStyle = FormBorderStyle.None;
        BackColor = Color.FromArgb(0x1F, 0x23, 0x29);
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        Size = new Size(700, 74);
        DoubleBuffered = true;

        btnStop.FlatAppearance.BorderSize = 0;
        btnCancel.FlatAppearance.BorderSize = 0;
        btnStop.Click += async (_, _) => await Finish(false);
        btnCancel.Click += async (_, _) =>
        {
            var ans = MessageBox.Show(this, $"确定要丢弃已录的 {recorder.Elapsed:hh\\:mm\\:ss} 吗？丢弃后无法恢复。", "放弃录屏",
                MessageBoxButtons.YesNo, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2);
            if (ans == DialogResult.Yes) await Finish(true);
        };

        Controls.AddRange(new Control[] { lblTitle, lblSub, lblTime, btnStop, btnCancel });
        AttachDrag(lblTitle);
        AttachDrag(lblSub);
        MouseDown += OnDragMouseDown;
        MouseMove += OnDragMouseMove;
        MouseUp += OnDragMouseUp;

        var screen = targetRect.HasValue ? Screen.FromRectangle(targetRect.Value) : Screen.PrimaryScreen!;
        var wa = screen.WorkingArea;
        var placement = RecordingUxPlanner.ComputeControlDockPlacement(wa, targetRect, Width, Height);
        Location = placement.Location;
        if (!OsVersionGate.SupportsExcludeFromCapture && targetRect.HasValue && placement.IntersectsWith(targetRect.Value))
            lblSub.Text = defaultSub + " · 按 Ctrl+Alt+R 停";

        timer.Tick += (_, _) =>
        {
            lblTime.Text = recorder.Elapsed.ToString(@"hh\:mm\:ss");
            if (noticeText is not null && DateTime.Now >= noticeUntil)
            {
                noticeText = null;
                lblSub.Text = lblSub.Tag as string ?? defaultSub;
            }
            dotOn = !dotOn;
            Invalidate(new Rectangle(10, 14, 24, 24));
            if (recorder.State is RecordingState.Finished or RecordingState.Failed or RecordingState.Cancelled) CloseFromRecorder();
        };
        timer.Start();
    }

    protected override bool ShowWithoutActivation => true;

    private void AttachDrag(Control control)
    {
        control.MouseDown += OnDragMouseDown;
        control.MouseMove += OnDragMouseMove;
        control.MouseUp += OnDragMouseUp;
    }

    private void OnDragMouseDown(object? sender, MouseEventArgs e)
    {
        if (e.Button != MouseButtons.Left) return;
        dragMoving = true;
        dragStartScreen = Control.MousePosition;
        formStartLocation = Location;
    }

    private void OnDragMouseMove(object? sender, MouseEventArgs e)
    {
        if (!dragMoving) return;
        var cur = Control.MousePosition;
        Location = new Point(formStartLocation.X + (cur.X - dragStartScreen.X), formStartLocation.Y + (cur.Y - dragStartScreen.Y));
    }

    private void OnDragMouseUp(object? sender, MouseEventArgs e) => dragMoving = false;

    public void ShowNotice(string message)
    {
        if (IsDisposed) return;
        noticeText = message;
        noticeUntil = DateTime.Now.AddSeconds(5);
        lblSub.Text = message;
    }

    public async Task Finish(bool cancelling)
    {
        if (closing) return;
        closing = true;
        btnStop.Enabled = false;
        btnCancel.Enabled = false;
        try
        {
            if (cancelling) await recorder.CancelAsync();
            else await recorder.StopAsync();
        }
        catch { }
        CloseFromRecorder();
    }

    public void CloseFromRecorder()
    {
        timer.Stop();
        closing = true;
        if (IsDisposed) return;
        if (IsHandleCreated)
        {
            try { BeginInvoke(() => { if (!IsDisposed) Close(); }); } catch { }
        }
        else Close();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        e.Graphics.Clear(BackColor);
        using var border = new Pen(Color.FromArgb(0x3D, 0x42, 0x4D), 1);
        e.Graphics.DrawRectangle(border, 0, 0, Width - 1, Height - 1);
        using var dot = new SolidBrush(dotOn ? Color.FromArgb(0xF5, 0x4A, 0x45) : Color.FromArgb(0x9A, 0x32, 0x2E));
        e.Graphics.FillEllipse(dot, 16, 20, 12, 12);
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        if (OsVersionGate.SupportsExcludeFromCapture)
            SetWindowDisplayAffinity(Handle, 0x00000011);
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (!closing && recorder.State is RecordingState.Preparing or RecordingState.Recording)
        {
            closing = true;
            _ = recorder.StopAsync();
        }
        base.OnFormClosing(e);
    }

    [DllImport("user32.dll", SetLastError = true)] private static extern bool SetWindowDisplayAffinity(IntPtr window, uint affinity);
}
