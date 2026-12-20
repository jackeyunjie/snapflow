namespace SnapFlow.Windows;

public sealed class HotkeySettingsForm : Form
{
    private readonly TextBox capture = new() { ReadOnly = true, Dock = DockStyle.Fill };
    private readonly TextBox record = new() { ReadOnly = true, Dock = DockStyle.Fill };
    private uint captureModifiers;
    private uint recordModifiers;
    private int captureKey;
    private int recordKey;

    public HotkeySettings Value { get; private set; }

    public HotkeySettingsForm(HotkeySettings settings)
    {
        Value = settings;
        captureModifiers = settings.CaptureModifiers;
        captureKey = settings.CaptureKey;
        recordModifiers = settings.RecordModifiers;
        recordKey = settings.RecordKey;
        Text = "快捷键设置";
        Size = new Size(480, 230);
        StartPosition = FormStartPosition.CenterParent;
        KeyPreview = true;
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 3, Padding = new Padding(16) };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 130));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        layout.Controls.Add(new Label { Text = "区域截图", Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft }, 0, 0);
        layout.Controls.Add(capture, 1, 0);
        layout.Controls.Add(new Label { Text = "区域录屏", Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft }, 0, 1);
        layout.Controls.Add(record, 1, 1);
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.RightToLeft };
        var ok = new Button { Text = "保存", DialogResult = DialogResult.OK, AutoSize = true };
        var cancel = new Button { Text = "取消", DialogResult = DialogResult.Cancel, AutoSize = true };
        buttons.Controls.Add(ok);
        buttons.Controls.Add(cancel);
        layout.Controls.Add(buttons, 1, 2);
        Controls.Add(layout);
        capture.KeyDown += CaptureKeyDown;
        record.KeyDown += CaptureKeyDown;
        ok.Click += (_, _) => ReadValue();
        UpdateText(capture, captureModifiers, captureKey);
        UpdateText(record, recordModifiers, recordKey);
        AcceptButton = ok;
        CancelButton = cancel;
    }

    private void CaptureKeyDown(object? sender, KeyEventArgs e)
    {
        if (sender is not TextBox box || e.KeyCode is Keys.ControlKey or Keys.ShiftKey or Keys.Menu or Keys.LWin or Keys.RWin) return;
        if (e.KeyCode is Keys.Escape or Keys.Enter) return;
        var modifiers = (e.Control ? 2u : 0u) | (e.Alt ? 1u : 0u) | (e.Shift ? 4u : 0u);
        if (modifiers == 0) return;
        if (box == capture)
        {
            captureModifiers = modifiers;
            captureKey = (int)e.KeyCode;
            UpdateText(capture, captureModifiers, captureKey);
        }
        else
        {
            recordModifiers = modifiers;
            recordKey = (int)e.KeyCode;
            UpdateText(record, recordModifiers, recordKey);
        }
        e.SuppressKeyPress = true;
    }

    private void ReadValue()
    {
        if (captureModifiers == recordModifiers && captureKey == recordKey)
        {
            MessageBox.Show(this, "截图和录屏快捷键不能相同。", "快捷键设置");
            DialogResult = DialogResult.None;
            return;
        }
        Value = new HotkeySettings(captureModifiers, captureKey, recordModifiers, recordKey);
    }

    private static void UpdateText(TextBox box, uint modifiers, int key)
    {
        var parts = new List<string>();
        if ((modifiers & 2) != 0) parts.Add("Ctrl");
        if ((modifiers & 1) != 0) parts.Add("Alt");
        if ((modifiers & 4) != 0) parts.Add("Shift");
        parts.Add(((Keys)key).ToString());
        box.Text = string.Join("+", parts);
    }
}
