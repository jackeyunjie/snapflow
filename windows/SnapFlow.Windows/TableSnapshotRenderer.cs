using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;

namespace SnapFlow.Windows;

public sealed class TableBandLayoutPlan
{
    public required string LayoutName { get; init; }
    public required int BandWidth { get; init; }
    public required int BandCount { get; init; }
    public required int NaturalWidth { get; init; }
    public required List<List<int>> Groups { get; init; }
    public required List<string> Titles { get; init; }
    public required List<double> ColumnWidths { get; init; }
}

public static class TableSnapshotRenderer
{
    public const int DefaultBandWidth = 1160;
    public const int MinBandWidth = 560;
    public const int MaxBandWidth = 2400;

    private static readonly Color PageBg = Color.FromArgb(244, 247, 251);
    private static readonly Color CardBg = Color.FromArgb(255, 255, 255);
    private static readonly Color CardBorder = Color.FromArgb(219, 228, 240);
    private static readonly Color GridBorder = Color.FromArgb(226, 232, 240);
    private static readonly Color HeaderBg = Color.FromArgb(238, 244, 252);
    private static readonly Color HeaderFg = Color.FromArgb(15, 23, 42);
    private static readonly Color AnchorBg = Color.FromArgb(248, 251, 255);
    private static readonly Color AnchorFg = Color.FromArgb(29, 78, 216);
    private static readonly Color CellFg = Color.FromArgb(30, 41, 59);
    private static readonly Color BandBlue = Color.FromArgb(29, 78, 216);
    private static readonly Color BandTeal = Color.FromArgb(13, 148, 136);
    private static readonly Color BandSlate = Color.FromArgb(51, 65, 85);

    private const double PadX = 28.0;
    private const double PadY = 26.0;
    private const double BandGap = 20.0;
    private const double TitleHeight = 40.0;
    private const double CellPad = 10.0;
    private const double LineHeight = 20.25;

    private sealed record RenderCell(List<string> Lines);
    private sealed record RenderRow(List<RenderCell> Cells, double Height);
    private sealed class RenderBand
    {
        public required string Title { get; init; }
        public required Color TitleColor { get; init; }
        public required double Width { get; init; }
        public required double Height { get; init; }
        public required List<double> ColWidths { get; init; }
        public required RenderRow Header { get; init; }
        public required List<RenderRow> Rows { get; init; }
    }

    public static TableBandLayoutPlan MakePlan(TableGridModel model, string layoutName, int bandWidth = DefaultBandWidth)
    {
        if (layoutName is not ("banded" or "full")) throw new ArgumentException("layout 只支持 banded 或 full", nameof(layoutName));
        var limit = Math.Clamp(bandWidth, MinBandWidth, MaxBandWidth);
        var widths = ComputeColumnWidths(model);
        var groups = new List<List<int>>();
        var naturalWidth = Math.Max(200, (int)Math.Round(widths.Sum(), MidpointRounding.AwayFromZero));

        if (layoutName == "full")
        {
            groups.Add(Enumerable.Range(0, model.ColumnCount).ToList());
        }
        else
        {
            var anchorW = Math.Min(widths[0], 200.0);
            var current = new List<int> { 0 };
            var currentWidth = anchorW;
            for (var i = 1; i < model.ColumnCount; i++)
            {
                var w = Math.Min(widths[i], 260.0);
                if (current.Count > 1 && currentWidth + w > limit)
                {
                    groups.Add(current);
                    current = new List<int> { 0 };
                    currentWidth = anchorW;
                }
                current.Add(i);
                currentWidth += w;
            }
            if (current.Count > 0) groups.Add(current);
        }

        var titles = new List<string>();
        if (layoutName == "full")
        {
            titles.Add($"完整整宽表（{model.ColumnCount} 列全展开 · 逻辑宽 {naturalWidth}px）");
        }
        else
        {
            var anchorTitle = model.Headers.Count > 0 ? model.Headers[0] : "";
            for (var index = 0; index < groups.Count; index++)
            {
                var group = groups[index];
                titles.Add(groups.Count == 1
                    ? $"表格（共 {group.Count} 列）"
                    : $"分带 {index + 1}/{groups.Count}（含锚点列「{anchorTitle}」，共 {group.Count} 列）");
            }
        }

        return new TableBandLayoutPlan
        {
            LayoutName = layoutName,
            BandWidth = limit,
            BandCount = groups.Count,
            NaturalWidth = naturalWidth,
            Groups = groups,
            Titles = titles,
            ColumnWidths = widths
        };
    }

    public static Bitmap RenderTable(
        TableGridModel model,
        string layoutName,
        int bandWidth,
        out int bandCount,
        out int logicalWidth,
        out int logicalHeight)
    {
        var plan = MakePlan(model, layoutName, bandWidth);
        bandCount = plan.BandCount;

        using var measureBmp = new Bitmap(1, 1, PixelFormat.Format32bppArgb);
        using var measureG = Graphics.FromImage(measureBmp);
        measureG.PageUnit = GraphicsUnit.Pixel;
        using var titleFont = new Font("Microsoft YaHei UI", 14f, FontStyle.Bold, GraphicsUnit.Pixel);
        using var headerFont = new Font("Microsoft YaHei UI", 13.5f, FontStyle.Bold, GraphicsUnit.Pixel);
        using var cellFont = new Font("Microsoft YaHei UI", 13.5f, FontStyle.Regular, GraphicsUnit.Pixel);
        using var anchorFont = new Font("Microsoft YaHei UI", 13.5f, FontStyle.Bold, GraphicsUnit.Pixel);

        var bands = new List<RenderBand>();
        for (var bi = 0; bi < plan.Groups.Count; bi++)
        {
            var group = plan.Groups[bi];
            var targetTableW = plan.LayoutName == "banded" ? plan.BandWidth : plan.NaturalWidth;
            var sumW = group.Sum(idx => plan.ColumnWidths[idx]);
            var colW = new List<double>();
            double acc = 0;
            for (var k = 0; k < group.Count; k++)
            {
                var wk = k == group.Count - 1
                    ? targetTableW - acc
                    : Math.Round(plan.ColumnWidths[group[k]] / Math.Max(1.0, sumW) * targetTableW, MidpointRounding.AwayFromZero);
                wk = Math.Max(20, wk);
                colW.Add(wk);
                acc += wk;
            }
            if (colW.Count > 0) colW[^1] += targetTableW - colW.Sum();

            var headerCells = new List<RenderCell>();
            var headerMaxLines = 1;
            for (var k = 0; k < group.Count; k++)
            {
                var lines = WrapLines(model.Headers[group[k]], headerFont, colW[k] - 2 * CellPad, measureG);
                headerCells.Add(new RenderCell(lines));
                headerMaxLines = Math.Max(headerMaxLines, lines.Count);
            }
            var headerRow = new RenderRow(headerCells, Math.Ceiling(headerMaxLines * LineHeight + 2 * CellPad));

            var dataRows = new List<RenderRow>();
            foreach (var row in model.Rows)
            {
                var cells = new List<RenderCell>();
                var maxLines = 1;
                for (var k = 0; k < group.Count; k++)
                {
                    var val = group[k] < row.Count ? row[group[k]] : "";
                    var font = k == 0 ? anchorFont : cellFont;
                    var lines = WrapLines(val, font, colW[k] - 2 * CellPad, measureG);
                    cells.Add(new RenderCell(lines));
                    maxLines = Math.Max(maxLines, lines.Count);
                }
                dataRows.Add(new RenderRow(cells, Math.Ceiling(maxLines * LineHeight + 2 * CellPad)));
            }

            var bandH = TitleHeight + headerRow.Height + dataRows.Sum(r => r.Height) + 2.0;
            var titleColor = plan.LayoutName == "full" ? BandSlate : bi == 0 ? BandBlue : BandTeal;
            bands.Add(new RenderBand
            {
                Title = plan.Titles[bi],
                TitleColor = titleColor,
                Width = targetTableW + 2.0,
                Height = bandH,
                ColWidths = colW,
                Header = headerRow,
                Rows = dataRows
            });
        }

        var totalLogicalW = bands.Max(b => b.Width) + 2 * PadX;
        var totalLogicalH = bands.Sum(b => b.Height) + Math.Max(0, bands.Count - 1) * BandGap + 2 * PadY;
        logicalWidth = (int)Math.Round(totalLogicalW, MidpointRounding.AwayFromZero);
        logicalHeight = (int)Math.Round(totalLogicalH, MidpointRounding.AwayFromZero);

        var (pixelW, pixelH, scaleX, scaleY) = ComputeRenderDimensions(totalLogicalW, totalLogicalH);
        var bmp = new Bitmap(pixelW, pixelH, PixelFormat.Format32bppArgb);
        try
        {
            using var g = Graphics.FromImage(bmp);
            g.PageUnit = GraphicsUnit.Pixel;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = TextRenderingHint.AntiAlias;
            g.ScaleTransform((float)scaleX, (float)scaleY);
            g.Clear(PageBg);

            using var whiteBrush = new SolidBrush(Color.White);
            using var titleBrush = new SolidBrush(Color.White);
            using var headerBgBrush = new SolidBrush(HeaderBg);
            using var headerFgBrush = new SolidBrush(HeaderFg);
            using var anchorBgBrush = new SolidBrush(AnchorBg);
            using var anchorFgBrush = new SolidBrush(AnchorFg);
            using var cellFgBrush = new SolidBrush(CellFg);
            using var blueBandBrush = new SolidBrush(BandBlue);
            using var tealBandBrush = new SolidBrush(BandTeal);
            using var slateBandBrush = new SolidBrush(BandSlate);
            using var gridPen = new Pen(GridBorder, 1f);
            using var cardPen = new Pen(CardBorder, 1f);

            var bandY = PadY;
            foreach (var band in bands)
            {
                var bandX = PadX;
                var bandRect = new RectangleF((float)bandX, (float)bandY, (float)band.Width, (float)band.Height);
                using var roundPath = RoundedRect(bandRect, 12f);

                g.SetClip(roundPath);
                g.FillPath(whiteBrush, roundPath);
                var titleBg = plan.LayoutName == "full" ? slateBandBrush : band.TitleColor == BandBlue ? blueBandBrush : tealBandBrush;
                g.FillRectangle(titleBg, (float)bandX, (float)bandY, (float)band.Width, (float)TitleHeight);
                var titleY = bandY + (TitleHeight - titleFont.GetHeight(g)) / 2.0;
                g.DrawString(band.Title, titleFont, titleBrush, (float)(bandX + 14), (float)titleY);

                var tableX = bandX + 1;
                var tableW = band.ColWidths.Sum();
                var tableTop = bandY + TitleHeight;
                var y = tableTop;

                // Header background and text
                g.FillRectangle(headerBgBrush, (float)tableX, (float)y, (float)tableW, (float)band.Header.Height);
                DrawRowText(g, band.Header, headerFont, headerFont, headerFgBrush, headerFgBrush, tableX, y, band.ColWidths);
                y += band.Header.Height;

                // Data rows
                foreach (var row in band.Rows)
                {
                    g.FillRectangle(anchorBgBrush, (float)tableX, (float)y, (float)band.ColWidths[0], (float)row.Height);
                    DrawRowText(g, row, anchorFont, cellFont, anchorFgBrush, cellFgBrush, tableX, y, band.ColWidths);
                    y += row.Height;
                }
                var tableBottom = y;

                // Grid lines on exact precomputed boundaries
                var horizontalYs = new List<double> { tableTop, tableTop + band.Header.Height };
                var hy = tableTop + band.Header.Height;
                foreach (var row in band.Rows)
                {
                    hy += row.Height;
                    horizontalYs.Add(hy);
                }
                horizontalYs[^1] = Math.Min(horizontalYs[^1], bandY + band.Height - 1);
                foreach (var yy in horizontalYs.Distinct())
                    g.DrawLine(gridPen, (float)tableX, (float)Math.Round(yy), (float)(tableX + tableW), (float)Math.Round(yy));

                var vx = tableX;
                for (var k = 0; k <= band.ColWidths.Count; k++)
                {
                    g.DrawLine(gridPen, (float)vx, (float)tableTop, (float)vx, (float)Math.Min(tableBottom, bandY + band.Height - 1));
                    if (k < band.ColWidths.Count) vx += band.ColWidths[k];
                }

                g.ResetClip();
                g.DrawPath(cardPen, roundPath);
                bandY += band.Height + BandGap;
            }
            return bmp;
        }
        catch
        {
            bmp.Dispose();
            throw;
        }
    }

    private static void DrawRowText(
        Graphics g,
        RenderRow row,
        Font firstFont,
        Font otherFont,
        Brush firstBrush,
        Brush otherBrush,
        double tableX,
        double rowY,
        List<double> colWidths)
    {
        var x = tableX;
        for (var k = 0; k < row.Cells.Count; k++)
        {
            var font = k == 0 ? firstFont : otherFont;
            var brush = k == 0 ? firstBrush : otherBrush;
            var lines = row.Cells[k].Lines;
            for (var i = 0; i < lines.Count; i++)
            {
                if (lines[i].Length > 0)
                    g.DrawString(lines[i], font, brush, (float)(x + CellPad), (float)(rowY + CellPad + i * LineHeight));
            }
            x += colWidths[k];
        }
    }

    private static List<string> WrapLines(string? text, Font font, double maxWidth, Graphics g)
    {
        var result = new List<string>();
        var rawLines = (text ?? "").Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
        using var format = new StringFormat(StringFormatFlags.NoWrap);
        foreach (var raw in rawLines)
        {
            if (raw.Length == 0)
            {
                result.Add("");
                continue;
            }
            var size = g.MeasureString(raw, font, new SizeF(1_000_000, 10_000), format);
            if (size.Width <= maxWidth)
            {
                result.Add(raw);
                continue;
            }
            var current = new System.Text.StringBuilder();
            foreach (var ch in raw)
            {
                current.Append(ch);
                var w = g.MeasureString(current.ToString(), font, new SizeF(1_000_000, 10_000), format).Width;
                if (w > maxWidth && current.Length > 1)
                {
                    current.Length--;
                    result.Add(current.ToString());
                    current.Clear();
                    current.Append(ch);
                }
            }
            if (current.Length > 0) result.Add(current.ToString());
        }
        return result.Count == 0 ? new List<string> { "" } : result;
    }

    private static List<double> ComputeColumnWidths(TableGridModel model)
    {
        var widths = new List<double>();
        for (var col = 0; col < model.ColumnCount; col++)
        {
            var samples = new List<string> { model.Headers[col] };
            foreach (var r in model.Rows) samples.Add(col < r.Count ? r[col] : "");
            var maxVisual = 0.0;
            foreach (var s in samples)
            {
                foreach (var line in s.Split('\n').Take(6))
                {
                    var visual = 0.0;
                    var count = 0;
                    foreach (var rune in line.EnumerateRunes())
                    {
                        if (count++ >= 60) break;
                        visual += rune.Value > 255 ? 1.75 : 1.0;
                    }
                    if (visual > maxVisual) maxVisual = visual;
                }
            }
            var px = Math.Round(maxVisual * 8.5 + 34, MidpointRounding.AwayFromZero);
            widths.Add(Math.Clamp(px, 96.0, 320.0));
        }
        return widths;
    }

    private static (int PixelW, int PixelH, double ScaleX, double ScaleY) ComputeRenderDimensions(double logicalW, double logicalH)
    {
        const double maxPixelsBudget = 45_000_000.0;
        const double maxDimension = 32_000.0;
        var scale = Math.Min(2.0, Math.Min(maxDimension / logicalW, Math.Min(maxDimension / logicalH, Math.Sqrt(maxPixelsBudget / (logicalW * logicalH)))));
        scale = Math.Max(0.0001, scale);

        var pixelW = Math.Clamp((int)Math.Round(logicalW * scale, MidpointRounding.AwayFromZero), 1, 32768);
        var pixelH = Math.Clamp((int)Math.Round(logicalH * scale, MidpointRounding.AwayFromZero), 1, 32768);
        while ((double)pixelW * pixelH > 50_000_000.0)
        {
            scale *= 0.95;
            pixelW = Math.Max(1, (int)Math.Round(logicalW * scale, MidpointRounding.AwayFromZero));
            pixelH = Math.Max(1, (int)Math.Round(logicalH * scale, MidpointRounding.AwayFromZero));
        }
        return (pixelW, pixelH, pixelW / logicalW, pixelH / logicalH);
    }

    private static GraphicsPath RoundedRect(RectangleF rect, float radius)
    {
        var path = new GraphicsPath();
        var d = Math.Min(radius * 2, Math.Min(rect.Width, rect.Height));
        path.AddArc(rect.Left, rect.Top, d, d, 180, 90);
        path.AddArc(rect.Right - d, rect.Top, d, d, 270, 90);
        path.AddArc(rect.Right - d, rect.Bottom - d, d, d, 0, 90);
        path.AddArc(rect.Left, rect.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }
}
