using System.Runtime.InteropServices;

namespace SnapFlow.Windows;

public sealed class CopyToastForm : Form
{
    private const int WsExNoActivate = 0x08000000;
    private const int WsExToolWindow = 0x00000080;
    private const int WmNcHitTest = 0x0084;
    private const int HtTransparent = -1;
    private const int SwShowNoActivate = 4;

    private readonly System.Windows.Forms.Timer dismissTimer = new() { Interval = 1500 };

    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    private CopyToastForm(string message)
    {
        Text = "SnapFlow 提示";
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        TopMost = true;
        BackColor = Color.FromArgb(0x1F, 0x23, 0x29);
        DoubleBuffered = true;

        var label = new Label
        {
            Text = message,
            ForeColor = Color.White,
            Font = new Font("Microsoft YaHei UI", 9.5f),
            AutoSize = true,
            BackColor = Color.Transparent,
            Padding = new Padding(14, 10, 14, 10)
        };
        Controls.Add(label);
        var preferred = label.GetPreferredSize(Size.Empty);
        Size = new Size(preferred.Width + 16, Math.Max(40, preferred.Height));

        var area = Screen.FromPoint(Cursor.Position).WorkingArea;
        Location = new Point(Math.Max(area.Left + 12, area.Right - Width - 24), Math.Max(area.Top + 12, area.Bottom - Height - 24));

        dismissTimer.Tick += (_, _) =>
        {
            dismissTimer.Stop();
            Close();
        };
    }

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= WsExNoActivate | WsExToolWindow;
            return cp;
        }
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == WmNcHitTest)
        {
            m.Result = (IntPtr)HtTransparent;
            return;
        }
        base.WndProc(ref m);
    }

    public static void ShowBriefly(string? message = null)
    {
        var toast = new CopyToastForm(string.IsNullOrWhiteSpace(message) ? "已复制到剪贴板，可直接 Ctrl+V 粘贴" : message);
        toast.dismissTimer.Start();
        ShowWindow(toast.Handle, SwShowNoActivate);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) dismissTimer.Dispose();
        base.Dispose(disposing);
    }
}
