using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public sealed class RecordingControlForm : Form
{
    private readonly IRecordingSession recorder;
    private readonly TimeSpan duration;
    private readonly Label elapsed = new() { Text = "准备录制…", AutoSize = true, Margin = new Padding(8, 12, 8, 8) };
    private readonly Button stop = new() { Text = "停止", AutoSize = true, Margin = new Padding(5) };
    private readonly Button cancel = new() { Text = "取消", AutoSize = true, Margin = new Padding(5) };
    private readonly System.Windows.Forms.Timer timer = new() { Interval = 200 };
    private bool closing;

    public RecordingControlForm(IRecordingSession recorder, TimeSpan recordingDuration)
    {
        this.recorder = recorder;
        duration = recordingDuration;
        Text = "SnapFlow 录制";
        FormBorderStyle = FormBorderStyle.FixedToolWindow;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        var panel = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Padding = new Padding(8) };
        stop.Click += async (_, _) => await Finish(false);
        cancel.Click += async (_, _) => await Finish(true);
        panel.Controls.Add(elapsed);
        panel.Controls.Add(stop);
        panel.Controls.Add(cancel);
        Controls.Add(panel);
        var screen = Screen.PrimaryScreen!.WorkingArea;
        Location = new Point(Math.Max(screen.Left, screen.Right - 320), Math.Max(screen.Top, screen.Bottom - 100));
        timer.Tick += (_, _) =>
        {
            elapsed.Text = $"{recorder.Elapsed:hh\\:mm\\:ss} / {duration:hh\\:mm\\:ss}";
            if (recorder.State is RecordingState.Finished or RecordingState.Failed or RecordingState.Cancelled) CloseFromRecorder();
        };
        timer.Start();
    }

    public async Task Finish(bool cancelling)
    {
        if (closing) return;
        stop.Enabled = false;
        cancel.Enabled = false;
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
        if (IsDisposed || closing) return;
        closing = true;
        timer.Stop();
        Close();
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
            _ = recorder.CancelAsync();
        }
        base.OnFormClosing(e);
    }

    [DllImport("user32.dll", SetLastError = true)] private static extern bool SetWindowDisplayAffinity(IntPtr window, uint affinity);
}
