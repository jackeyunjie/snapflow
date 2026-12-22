namespace SnapFlow.Windows;

public sealed class HotkeySettingsForm : Form
{
    private readonly TextBox capture = new() { ReadOnly = true, Dock = DockStyle.Fill };
    private readonly TextBox record = new() { ReadOnly = true, Dock = DockStyle.Fill };
    private readonly TextBox table = new() { ReadOnly = true, Dock = DockStyle.Fill };
    private uint captureModifiers;
    private uint recordModifiers;
    private uint tableModifiers;
    private int captureKey;
    private int recordKey;
    private int tableKey;

    public HotkeySettings Value { get; private set; }

    public HotkeySettingsForm(HotkeySettings settings)
    {
        Value = settings;
        captureModifiers = settings.CaptureModifiers;
        captureKey = settings.CaptureKey;
        recordModifiers = settings.RecordModifiers;
        recordKey = settings.RecordKey;
        tableModifiers = settings.TableModifiers == 0 ? 0x0002u | 0x0001u : settings.TableModifiers;
        tableKey = settings.TableKey == 0 ? (int)Keys.T : settings.TableKey;
        Text = "快捷键设置";
        Size = new Size(480, 275);
        StartPosition = FormStartPosition.CenterParent;
        KeyPreview = true;
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 4, Padding = new Padding(16) };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 150));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        layout.Controls.Add(new Label { Text = "区域截图", Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft }, 0, 0);
        layout.Controls.Add(capture, 1, 0);
        layout.Controls.Add(new Label { Text = "区域录屏", Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft }, 0, 1);
        layout.Controls.Add(record, 1, 1);
        layout.Controls.Add(new Label { Text = "剪贴板表格分带图", Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft }, 0, 2);
        layout.Controls.Add(table, 1, 2);
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.RightToLeft };
        var ok = new Button { Text = "保存", DialogResult = DialogResult.OK, AutoSize = true };
        var cancel = new Button { Text = "取消", DialogResult = DialogResult.Cancel, AutoSize = true };
        buttons.Controls.Add(ok);
        buttons.Controls.Add(cancel);
        layout.Controls.Add(buttons, 1, 3);
        Controls.Add(layout);
        capture.KeyDown += CaptureKeyDown;
        record.KeyDown += CaptureKeyDown;
        table.KeyDown += CaptureKeyDown;
        ok.Click += (_, _) => ReadValue();
        UpdateText(capture, captureModifiers, captureKey);
        UpdateText(record, recordModifiers, recordKey);
        UpdateText(table, tableModifiers, tableKey);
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
        else if (box == record)
        {
            recordModifiers = modifiers;
            recordKey = (int)e.KeyCode;
            UpdateText(record, recordModifiers, recordKey);
        }
        else
        {
            tableModifiers = modifiers;
            tableKey = (int)e.KeyCode;
            UpdateText(table, tableModifiers, tableKey);
        }
        e.SuppressKeyPress = true;
    }

    private void ReadValue()
    {
        if ((captureModifiers == recordModifiers && captureKey == recordKey) ||
            (captureModifiers == tableModifiers && captureKey == tableKey) ||
            (recordModifiers == tableModifiers && recordKey == tableKey))
        {
            MessageBox.Show(this, "截图、录屏和剪贴板表格快捷键两两不能相同。", "快捷键设置");
            DialogResult = DialogResult.None;
            return;
        }
        Value = new HotkeySettings(captureModifiers, captureKey, recordModifiers, recordKey, tableModifiers, tableKey);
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
