namespace SnapFlow.Windows;

public sealed class RegionSelectionForm : Form
{
    private Point start;
    private Point anchor;
    private Rectangle selected;
    private bool dragging;
    private bool resizing;
    private readonly Button confirm = new() { AutoSize = true, Margin = new Padding(5) };

    public Rectangle SelectedRegion => selected;
    public CaptureMode SelectedMode { get; private set; }

    public RegionSelectionForm(CaptureMode initialMode = CaptureMode.Screenshot)
    {
        SelectedMode = initialMode;
        Text = "选择捕获区域";
        StartPosition = FormStartPosition.Manual;
        Bounds = SystemInformation.VirtualScreen;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        KeyPreview = true;
        BackColor = Color.Black;
        Opacity = 0.42;
        Cursor = Cursors.Cross;
        DoubleBuffered = true;
        var toolbar = new FlowLayoutPanel
        {
            Dock = DockStyle.Top,
            AutoSize = true,
            Padding = new Padding(10),
            BackColor = Color.FromArgb(235, 24, 27, 34),
            WrapContents = true
        };
        toolbar.Controls.Add(ModeButton("截图", CaptureMode.Screenshot));
        toolbar.Controls.Add(ModeButton("滚动截图", CaptureMode.Scroll));
        toolbar.Controls.Add(ModeButton("MP4", CaptureMode.Mp4));
        toolbar.Controls.Add(ModeButton("GIF", CaptureMode.Gif));
        var currentScreen = new Button { Text = "当前屏幕", AutoSize = true, Margin = new Padding(5), Padding = new Padding(5) };
        currentScreen.Click += (_, _) =>
        {
            selected = Screen.FromPoint(Cursor.Position).Bounds;
            Invalidate();
        };
        toolbar.Controls.Add(currentScreen);
        confirm.Click += (_, _) => Confirm();
        toolbar.Controls.Add(confirm);
        toolbar.Controls.Add(new Label
        {
            Text = "拖拽框选 · 拖动边角调整 · Enter 开始 · Esc 取消",
            AutoSize = true,
            ForeColor = Color.White,
            Margin = new Padding(12, 13, 5, 5)
        });
        Controls.Add(toolbar);
        UpdateMode();
    }

    private Button ModeButton(string title, CaptureMode mode)
    {
        var button = new Button { Text = title, AutoSize = true, Margin = new Padding(5), Padding = new Padding(5) };
        button.Click += (_, _) => { SelectedMode = mode; UpdateMode(); };
        return button;
    }

    private void UpdateMode()
    {
        confirm.Text = SelectedMode switch
        {
            CaptureMode.Screenshot => "开始截图",
            CaptureMode.Scroll => "开始滚动截图",
            CaptureMode.Mp4 => "开始 MP4",
            CaptureMode.Gif => "开始 GIF",
            _ => "开始"
        };
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button != MouseButtons.Left) return;
        var current = PointToScreen(e.Location);
        if (BeginResize(current)) return;
        start = current;
        selected = new Rectangle(start, Size.Empty);
        dragging = true;
    }

    private bool BeginResize(Point current)
    {
        if (selected.Width < 4 || selected.Height < 4) return false;
        var corners = new[]
        {
            (Corner: new Point(selected.Left, selected.Top), Opposite: new Point(selected.Right, selected.Bottom)),
            (Corner: new Point(selected.Right, selected.Top), Opposite: new Point(selected.Left, selected.Bottom)),
            (Corner: new Point(selected.Left, selected.Bottom), Opposite: new Point(selected.Right, selected.Top)),
            (Corner: new Point(selected.Right, selected.Bottom), Opposite: new Point(selected.Left, selected.Top))
        };
        foreach (var item in corners)
        {
            if (Math.Abs(current.X - item.Corner.X) > 14 || Math.Abs(current.Y - item.Corner.Y) > 14) continue;
            anchor = item.Opposite;
            resizing = true;
            return true;
        }
        return false;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        if (!dragging && !resizing) return;
        var current = PointToScreen(e.Location);
        if (resizing) selected = Normalize(anchor, current);
        else selected = Normalize(start, current);
        Invalidate();
    }

    private static Rectangle Normalize(Point first, Point second) => Rectangle.FromLTRB(
        Math.Min(first.X, second.X), Math.Min(first.Y, second.Y),
        Math.Max(first.X, second.X), Math.Max(first.Y, second.Y));

    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        if (e.Button != MouseButtons.Left) return;
        dragging = false;
        resizing = false;
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.KeyCode == Keys.Escape)
        {
            DialogResult = DialogResult.Cancel;
            Close();
        }
        else if (e.KeyCode == Keys.Enter)
        {
            Confirm();
        }
    }

    private void Confirm()
    {
        if (selected.Width < 4 || selected.Height < 4) return;
        DialogResult = DialogResult.OK;
        Close();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        var local = new Rectangle(PointToClient(selected.Location), selected.Size);
        if (local.Width >= 1 && local.Height >= 1)
        {
            using var fill = new SolidBrush(Color.FromArgb(65, Color.DeepSkyBlue));
            using var border = new Pen(Color.DeepSkyBlue, 2);
            using var handle = new SolidBrush(Color.White);
            e.Graphics.FillRectangle(fill, local);
            e.Graphics.DrawRectangle(border, local);
            foreach (var point in new[] { new Point(local.Left, local.Top), new Point(local.Right, local.Top), new Point(local.Left, local.Bottom), new Point(local.Right, local.Bottom) })
                e.Graphics.FillRectangle(handle, point.X - 5, point.Y - 5, 10, 10);
            var size = $"{selected.Width} × {selected.Height} · {SelectedMode}";
            TextRenderer.DrawText(e.Graphics, size, Font, new Point(local.Left + 8, Math.Max(80, local.Top - 26)), Color.White, Color.Black);
        }
    }
}
