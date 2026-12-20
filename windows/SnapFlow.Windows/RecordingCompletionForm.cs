namespace SnapFlow.Windows;

public sealed class RecordingCompletionForm : Form
{
    private readonly RecordingDescriptor descriptor;
    private readonly Label status = new() { Dock = DockStyle.Bottom, Height = 34, Padding = new Padding(8, 8, 0, 0) };

    public RecordingCompletionForm(RecordingDescriptor descriptor)
    {
        this.descriptor = descriptor;
        Text = "录制完成";
        Size = new Size(720, 300);
        MinimumSize = new Size(640, 280);
        StartPosition = FormStartPosition.CenterParent;
        var path = new TextBox
        {
            Text = descriptor.Path,
            ReadOnly = true,
            Dock = DockStyle.Top,
            Margin = new Padding(8)
        };
        var summary = new Label
        {
            Dock = DockStyle.Top,
            Height = 76,
            Padding = new Padding(12),
            Text = $"{descriptor.Format.ToUpperInvariant()} · {descriptor.PixelWidth}×{descriptor.PixelHeight} · {descriptor.Duration:F2} 秒\n{descriptor.FrameCount} 帧 · {descriptor.Bytes} 字节 · 掉帧 {descriptor.DroppedFrames}"
        };
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Top, AutoSize = true, Padding = new Padding(8), WrapContents = true };
        buttons.Controls.Add(Button("复制文件", CopyFile));
        buttons.Controls.Add(Button("另存为", SaveAs));
        buttons.Controls.Add(Button("打开所在目录", OpenDirectory));
        buttons.Controls.Add(Button("关闭", Close));
        Controls.Add(buttons);
        Controls.Add(summary);
        Controls.Add(path);
        Controls.Add(status);
    }

    private Button Button(string title, Action action)
    {
        var button = new Button { Text = title, AutoSize = true, Margin = new Padding(5), Padding = new Padding(5) };
        button.Click += (_, _) => action();
        return button;
    }

    private void CopyFile()
    {
        try
        {
            new MediaHistory().CopyFile(descriptor.Path);
            status.Text = "已复制文件，可粘贴到资源管理器或支持的会话。";
        }
        catch (Exception error) { MessageBox.Show(this, error.Message, "复制文件失败"); }
    }

    private void SaveAs()
    {
        var extension = Path.GetExtension(descriptor.Path);
        using var dialog = new SaveFileDialog
        {
            Filter = $"{descriptor.Format.ToUpperInvariant()}|*{extension}",
            FileName = Path.GetFileName(descriptor.Path),
            AddExtension = true,
            OverwritePrompt = false
        };
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        try
        {
            var path = MediaHistory.SaveMediaAs(descriptor.Path, dialog.FileName);
            status.Text = $"已另存：{path}";
        }
        catch (Exception error) { MessageBox.Show(this, error.Message, "另存失败"); }
    }

    private void OpenDirectory()
    {
        try { new MediaHistory().OpenContainingDirectory(descriptor.Path); }
        catch (Exception error) { MessageBox.Show(this, error.Message, "打开目录失败"); }
    }
}
