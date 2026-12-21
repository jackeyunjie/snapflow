namespace SnapFlow.Windows;

public sealed class RegionSelectionForm : Form
{
    private Point start;
    private Rectangle selected;
    private bool dragging;

    public Rectangle SelectedRegion => selected;

    public RegionSelectionForm()
    {
        Text = "选择截图区域";
        StartPosition = FormStartPosition.Manual;
        Bounds = SystemInformation.VirtualScreen;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        KeyPreview = true;
        BackColor = Color.Black;
        Opacity = 0.35;
        Cursor = Cursors.Cross;
        DoubleBuffered = true;
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button != MouseButtons.Left) return;
        start = PointToScreen(e.Location);
        selected = new Rectangle(start, Size.Empty);
        dragging = true;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        if (!dragging) return;
        var current = PointToScreen(e.Location);
        selected = Rectangle.FromLTRB(
            Math.Min(start.X, current.X), Math.Min(start.Y, current.Y),
            Math.Max(start.X, current.X), Math.Max(start.Y, current.Y));
        Invalidate();
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        if (!dragging) return;
        dragging = false;
        if (selected.Width >= 4 && selected.Height >= 4)
        {
            DialogResult = DialogResult.OK;
            Close();
        }
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.KeyCode == Keys.Escape)
        {
            DialogResult = DialogResult.Cancel;
            Close();
        }
        else if (e.KeyCode == Keys.Enter && selected.Width >= 4 && selected.Height >= 4)
        {
            DialogResult = DialogResult.OK;
            Close();
        }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        var local = new Rectangle(PointToClient(selected.Location), selected.Size);
        if (local.Width >= 1 && local.Height >= 1)
        {
            using var fill = new SolidBrush(Color.FromArgb(70, Color.DeepSkyBlue));
            using var border = new Pen(Color.DeepSkyBlue, 2);
            e.Graphics.FillRectangle(fill, local);
            e.Graphics.DrawRectangle(border, local);
            var size = $"{selected.Width} × {selected.Height}";
            TextRenderer.DrawText(e.Graphics, size, Font, new Point(local.Left + 8, local.Bottom + 8), Color.White, Color.Black);
        }
        TextRenderer.DrawText(e.Graphics, "拖拽框选 · Enter 确认 · Esc 取消", new Font(Font, FontStyle.Bold),
            new Point(Math.Max(20, Width / 2 - 140), 24), Color.White);
    }
}
