namespace SnapFlow.Windows;

public sealed class OcrResultForm : Form
{
    private Button? copyButton;

    private readonly TextBox editor = new()
    {
        Multiline = true,
        AcceptsReturn = true,
        ScrollBars = ScrollBars.Both,
        Dock = DockStyle.Fill,
        Font = new Font("Microsoft YaHei UI", 12),
        MaxLength = 1_000_000
    };

    public OcrResultForm(OcrReport report)
    {
        Text = "提取文字";
        Size = new Size(720, 520);
        KeyPreview = true;
        StartPosition = FormStartPosition.CenterParent;
        editor.Text = report.Text;
        var summary = new Label
        {
            Dock = DockStyle.Top,
            Height = 34,
            Padding = new Padding(8, 8, 8, 0),
            Text = $"{report.OriginalWidth}×{report.OriginalHeight} · {report.SelectedStrategy} · {report.Attempts.Count} 次尝试 · 文本可编辑"
        };
        var buttons = new FlowLayoutPanel
        {
            Dock = DockStyle.Bottom,
            AutoSize = true,
            FlowDirection = FlowDirection.RightToLeft,
            Padding = new Padding(8)
        };
        var close = new Button { Text = "关闭 (Esc)", DialogResult = DialogResult.Cancel, AutoSize = true };
        var copy = new Button { Text = "复制并关闭 (Ctrl+Enter)", AutoSize = true };
        copyButton = copy;
        copy.Click += (_, _) =>
        {
            if (editor.Text.Length > 0) Clipboard.SetText(editor.Text, TextDataFormat.UnicodeText);
            DialogResult = DialogResult.OK;
            Close();
        };
        buttons.Controls.Add(close);
        buttons.Controls.Add(copy);
        Controls.Add(editor);
        Controls.Add(summary);
        Controls.Add(buttons);
        CancelButton = close;
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.Control && e.KeyCode == Keys.Enter)
        {
            copyButton?.PerformClick();
            e.SuppressKeyPress = true;
        }
    }
}
