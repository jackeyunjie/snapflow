namespace SnapFlow.Windows;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
        Application.Run(new MainForm());
        return 0;
    }
}

public sealed class MainForm : Form
{
    private readonly CaptureService capture = new();
    private readonly CaptureHistory history = new();

    public MainForm()
    {
        Text = "SnapFlow Windows";
        MinimumSize = new Size(680, 420);
        Size = new Size(820, 540);
        var toolbar = new FlowLayoutPanel { Dock = DockStyle.Top, AutoSize = true, Padding = new Padding(10), WrapContents = true };
        toolbar.Controls.Add(Button("全屏截图", async (_, _) => await CaptureImage(() => capture.CaptureFullscreen())));
        toolbar.Controls.Add(Button("窗口截图", CaptureWindow));
        toolbar.Controls.Add(Button("区域截图", CaptureArea));
        toolbar.Controls.Add(Button("截图历史", OpenHistory));
        var explanation = new Label
        {
            Dock = DockStyle.Fill,
            Padding = new Padding(24),
            Font = new Font("Microsoft YaHei UI", 13),
            Text = "选择截图方式，随后可添加多行文字和箭头，并导出 PNG / JPEG。\n\n截图自动保存在本机历史，不上传。\n\n支持本机 OCR（CLI）；当前里程碑不包含录屏、GIF、滚动截图或云同步。"
        };
        Controls.Add(explanation);
        Controls.Add(toolbar);
    }

    private static Button Button(string title, EventHandler handler)
    {
        var button = new Button { Text = title, AutoSize = true, Margin = new Padding(5), Padding = new Padding(6) };
        button.Click += handler;
        return button;
    }

    private async void CaptureWindow(object? sender, EventArgs e)
    {
        using var picker = new WindowPickerForm(capture.ListWindows());
        if (picker.ShowDialog(this) != DialogResult.OK || picker.SelectedWindow is null) return;
        var id = picker.SelectedWindow.Id;
        await CaptureImage(() => capture.CaptureWindow(id));
    }

    private async void CaptureArea(object? sender, EventArgs e)
    {
        Hide();
        Rectangle region;
        using (var picker = new RegionSelectionForm())
        {
            if (picker.ShowDialog() != DialogResult.OK)
            {
                Show();
                return;
            }
            region = picker.SelectedRegion;
        }
        await CaptureImage(() => capture.CaptureRegion(region), hideWindow: false);
    }

    private async Task CaptureImage(Func<Bitmap> action, bool hideWindow = true)
    {
        try
        {
            if (hideWindow)
            {
                Hide();
                await Task.Delay(250);
            }
            using var bitmap = action();
            history.Save(bitmap);
            var editor = new AnnotationEditorForm(new Bitmap(bitmap));
            editor.Show(this);
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "截图失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            Show();
        }
    }

    private void OpenHistory(object? sender, EventArgs e)
    {
        using var picker = new HistoryForm(history.List());
        if (picker.ShowDialog(this) != DialogResult.OK || picker.SelectedPath is null) return;
        try
        {
            using var bitmap = history.Open(picker.SelectedPath);
            new AnnotationEditorForm(new Bitmap(bitmap)).Show(this);
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "无法打开历史截图", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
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
    private readonly IReadOnlyList<HistoryEntry> entries;
    public string? SelectedPath { get; private set; }

    public HistoryForm(IReadOnlyList<HistoryEntry> entries)
    {
        this.entries = entries;
        Text = "本地截图历史";
        Size = new Size(720, 480);
        foreach (var entry in entries) list.Items.Add($"{entry.CreatedAt} · {entry.PixelWidth}×{entry.PixelHeight} · {entry.Id}");
        var ok = new Button { Text = "打开", DialogResult = DialogResult.OK, Dock = DockStyle.Bottom, Height = 36 };
        Controls.Add(list);
        Controls.Add(ok);
        AcceptButton = ok;
        list.DoubleClick += (_, _) => Choose();
        ok.Click += (_, _) => Choose();
    }

    private void Choose()
    {
        if (list.SelectedIndex >= 0) SelectedPath = entries[list.SelectedIndex].Path;
    }
}
