using System.Drawing.Drawing2D;

namespace SnapFlow.Windows;

public interface IAnnotation
{
    void Draw(Graphics graphics);
}

public sealed class TextAnnotation : IAnnotation
{
    public required PointF Start { get; init; }
    public required string Text { get; init; }
    public float FontSize { get; init; } = 30;
    public float Width { get; init; } = 420;

    public void Draw(Graphics graphics)
    {
        using var font = new Font("Microsoft YaHei UI", FontSize, FontStyle.Regular, GraphicsUnit.Pixel);
        using var brush = new SolidBrush(Color.FromArgb(245, 55, 70));
        using var format = new StringFormat(StringFormat.GenericTypographic);
        format.Trimming = StringTrimming.EllipsisWord;
        graphics.DrawString(Text, font, brush, new RectangleF(Start, new SizeF(Math.Max(40, Width), 4096)), format);
    }
}

public sealed class ArrowAnnotation : IAnnotation
{
    public required PointF Start { get; init; }
    public required PointF End { get; init; }

    public void Draw(Graphics graphics)
    {
        using var pen = new Pen(Color.FromArgb(245, 55, 70), 5);
        pen.StartCap = LineCap.Round;
        pen.EndCap = LineCap.Custom;
        using var cap = new AdjustableArrowCap(5, 6, true);
        pen.CustomEndCap = cap;
        graphics.DrawLine(pen, Start, End);
    }
}

public sealed class AnnotationEditorForm : Form
{
    private readonly Bitmap image;
    private readonly List<IAnnotation> annotations = new();
    private readonly PictureBox canvas = new() { Dock = DockStyle.Fill, BackColor = Color.FromArgb(24, 27, 34) };
    private readonly ToolStripStatusLabel status = new("原图已在剪贴板可直接粘贴；画完按 Enter 复制标注图并关闭，Esc 关闭。");
    private string tool = "Arrow";
    private string? historyPath;
    private bool dirty;
    private bool ocrRunning;
    private PointF dragStart;
    private PointF dragEnd;
    private bool dragging;

    public AnnotationEditorForm(Bitmap source, string? historyPath = null)
    {
        CaptureService.ValidateDimensions(source.Width, source.Height);
        image = source;
        this.historyPath = historyPath;
        Text = "SnapFlow Windows · 标注";
        MinimumSize = new Size(800, 600);
        Size = new Size(1100, 800);
        KeyPreview = true;
        var toolbar = new FlowLayoutPanel { Dock = DockStyle.Top, AutoSize = true, Padding = new Padding(8), WrapContents = true };
        toolbar.Controls.Add(MakeButton("完成并复制 (Enter)", CompleteAndCopy));
        toolbar.Controls.Add(MakeButton("文字", () => { tool = "Text"; status.Text = "在图片上点击，输入多行文字。"; }));
        toolbar.Controls.Add(MakeButton("箭头", () => { tool = "Arrow"; status.Text = "拖拽绘制箭头。"; }));
        toolbar.Controls.Add(MakeButton("撤销", Undo));
        toolbar.Controls.Add(MakeButton("复制文件", CopyFile));
        toolbar.Controls.Add(MakeButton("提取文字", () => _ = RunOcrAsync()));
        toolbar.Controls.Add(MakeButton("保存 PNG", () => Save("png")));
        toolbar.Controls.Add(MakeButton("保存 JPEG", () => Save("jpg")));
        var statusStrip = new StatusStrip();
        statusStrip.Items.Add(status);
        Controls.Add(canvas);
        Controls.Add(statusStrip);
        Controls.Add(toolbar);
        canvas.Paint += CanvasPaint;
        canvas.MouseDown += CanvasMouseDown;
        canvas.MouseMove += CanvasMouseMove;
        canvas.MouseUp += CanvasMouseUp;
    }

    private static Button MakeButton(string title, Action action)
    {
        var button = new Button { Text = title, AutoSize = true, Margin = new Padding(4) };
        button.Click += (_, _) => action();
        return button;
    }

    private RectangleF ImageRectangle
    {
        get
        {
            var scale = Math.Min((canvas.ClientSize.Width - 32f) / image.Width, (canvas.ClientSize.Height - 32f) / image.Height);
            scale = Math.Max(0.01f, scale);
            var width = image.Width * scale;
            var height = image.Height * scale;
            return new RectangleF((canvas.ClientSize.Width - width) / 2, (canvas.ClientSize.Height - height) / 2, width, height);
        }
    }

    private PointF ImagePoint(Point point)
    {
        var rect = ImageRectangle;
        var scale = rect.Width / image.Width;
        return new PointF(
            Compat.Clamp((point.X - rect.X) / scale, 0, image.Width),
            Compat.Clamp((point.Y - rect.Y) / scale, 0, image.Height));
    }

    private void CanvasMouseDown(object? sender, MouseEventArgs e)
    {
        if (e.Button != MouseButtons.Left || !ImageRectangle.Contains(e.Location)) return;
        var point = ImagePoint(e.Location);
        if (tool == "Text")
        {
            var text = TextInputForm.Prompt(this);
            if (!string.IsNullOrWhiteSpace(text))
            {
                annotations.Add(new TextAnnotation { Start = point, Text = text!, Width = Math.Min(600, image.Width - point.X) });
                dirty = true;
                canvas.Invalidate();
            }
            return;
        }
        dragStart = point;
        dragEnd = point;
        dragging = true;
    }

    private void CanvasMouseMove(object? sender, MouseEventArgs e)
    {
        if (!dragging) return;
        dragEnd = ImagePoint(e.Location);
        canvas.Invalidate();
    }

    private void CanvasMouseUp(object? sender, MouseEventArgs e)
    {
        if (!dragging) return;
        dragging = false;
        dragEnd = ImagePoint(e.Location);
        if (Math.Abs(dragEnd.X - dragStart.X) + Math.Abs(dragEnd.Y - dragStart.Y) >= 4)
        {
            annotations.Add(new ArrowAnnotation { Start = dragStart, End = dragEnd });
            dirty = true;
        }
        canvas.Invalidate();
    }

    private void CanvasPaint(object? sender, PaintEventArgs e)
    {
        e.Graphics.Clear(canvas.BackColor);
        e.Graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
        e.Graphics.DrawImage(image, ImageRectangle);
        var state = e.Graphics.Save();
        e.Graphics.TranslateTransform(ImageRectangle.X, ImageRectangle.Y);
        var scale = ImageRectangle.Width / image.Width;
        e.Graphics.ScaleTransform(scale, scale);
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        foreach (var annotation in annotations) annotation.Draw(e.Graphics);
        if (dragging) new ArrowAnnotation { Start = dragStart, End = dragEnd }.Draw(e.Graphics);
        e.Graphics.Restore(state);
    }

    private Bitmap Render()
    {
        var output = new Bitmap(image.Width, image.Height, System.Drawing.Imaging.PixelFormat.Format32bppArgb);
        using var graphics = Graphics.FromImage(output);
        graphics.SmoothingMode = SmoothingMode.AntiAlias;
        graphics.DrawImageUnscaled(image, Point.Empty);
        foreach (var annotation in annotations) annotation.Draw(graphics);
        return output;
    }

    private void Undo()
    {
        if (annotations.Count > 0)
        {
            annotations.RemoveAt(annotations.Count - 1);
            dirty = true;
        }
        canvas.Invalidate();
    }

    private void Save(string extension)
    {
        using var dialog = new SaveFileDialog
        {
            Filter = extension == "png" ? "PNG 图片|*.png" : "JPEG 图片|*.jpg",
            FileName = $"SnapFlow-{DateTime.Now:yyyyMMdd-HHmmss}.{extension}",
            OverwritePrompt = true,
            AddExtension = true
        };
        if (dialog.ShowDialog(this) != DialogResult.OK) return;
        try
        {
            using var output = Render();
            var descriptor = ImageOutput.Save(output, dialog.FileName, overwrite: true);
            historyPath = descriptor.Path;
            dirty = false;
            status.Text = $"已保存 {descriptor.Path} · {descriptor.Bytes} 字节";
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "保存失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private string EnsureSavedRenderedCopy()
    {
        if (historyPath is not null && !dirty) return historyPath;
        using var output = Render();
        var descriptor = new CaptureHistory().Save(output);
        historyPath = descriptor.Path;
        dirty = false;
        return descriptor.Path;
    }

    private void CompleteAndCopy()
    {
        try
        {
            EnsureSavedRenderedCopy();
            using var output = Render();
            ClipboardService.CopyImage(output);
            Close();
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "复制失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private void CopyFile()
    {
        try
        {
            var path = EnsureSavedRenderedCopy();
            ClipboardService.CopyFiles(new[] { path });
            status.Text = $"已复制文件：{path}";
        }
        catch (Exception error)
        {
            MessageBox.Show(this, error.Message, "复制文件失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private async Task RunOcrAsync()
    {
        if (ocrRunning) return;
        ocrRunning = true;
        status.Text = "正在本机识别文字…";
        var directory = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "SnapFlow", "Temp", Guid.NewGuid().ToString("N"));
        var path = Path.Combine(directory, "ocr.png");
        try
        {
            Directory.CreateDirectory(directory);
            using (var output = Render()) ImageOutput.Save(output, path);
            var report = await OcrService.RecognizeAsync(path);
            status.Text = $"识别完成：{report.Text.Length} 个字符";
            using var result = new OcrResultForm(report);
            result.ShowDialog(this);
        }
        catch (Exception error)
        {
            status.Text = "文字识别失败";
            MessageBox.Show(this, error.Message, "提取文字", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
        finally
        {
            try
            {
                if (File.Exists(path)) File.Delete(path);
                if (Directory.Exists(directory)) Directory.Delete(directory);
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            ocrRunning = false;
        }
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        try { ClipboardService.CopyImage(image); }
        catch { }
        status.Text = "原图已在剪贴板可直接粘贴；画完按 Enter 复制标注图并关闭，Esc 关闭。";
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if ((e.KeyCode == Keys.Enter && !e.Control && !e.Alt && !e.Shift) || (e.Control && e.KeyCode == Keys.C))
        {
            CompleteAndCopy();
            e.SuppressKeyPress = true;
            return;
        }
        if (e.KeyCode == Keys.Escape)
        {
            Close();
            e.SuppressKeyPress = true;
            return;
        }
        if (e.Control && e.KeyCode == Keys.S) { Save("png"); e.SuppressKeyPress = true; }
        if (e.Control && e.KeyCode == Keys.Z) { Undo(); e.SuppressKeyPress = true; }
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        image.Dispose();
        base.OnFormClosed(e);
    }
}

internal sealed class TextInputForm : Form
{
    private readonly TextBox editor = new()
    {
        Multiline = true, AcceptsReturn = true, ScrollBars = ScrollBars.Vertical,
        Dock = DockStyle.Fill, MaxLength = 100_000, Font = new Font("Microsoft YaHei UI", 14)
    };
    public string Value => editor.Text;

    private TextInputForm()
    {
        Text = "标注文字";
        Size = new Size(560, 340);
        StartPosition = FormStartPosition.CenterParent;
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Bottom, AutoSize = true, FlowDirection = FlowDirection.RightToLeft };
        var ok = new Button { Text = "完成", DialogResult = DialogResult.OK, AutoSize = true };
        var cancel = new Button { Text = "取消", DialogResult = DialogResult.Cancel, AutoSize = true };
        buttons.Controls.Add(ok);
        buttons.Controls.Add(cancel);
        Controls.Add(editor);
        Controls.Add(buttons);
        AcceptButton = ok;
        CancelButton = cancel;
    }

    public static string? Prompt(IWin32Window owner)
    {
        using var form = new TextInputForm();
        return form.ShowDialog(owner) == DialogResult.OK ? form.Value : null;
    }
}
