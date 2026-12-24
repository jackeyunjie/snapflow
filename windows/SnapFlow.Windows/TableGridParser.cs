using System.Globalization;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;

namespace SnapFlow.Windows;

public sealed class TableGridModel
{
    public List<string> Headers { get; }
    public List<List<string>> Rows { get; }

    public int ColumnCount => Headers.Count;
    public int RowCount => Rows.Count;

    public TableGridModel(List<string> headers, List<List<string>> rows)
    {
        Headers = headers;
        Rows = rows;
    }
}

public static class TableGridParser
{
    public const int MaxColumns = 100;
    public const int MaxRows = 5000;

    public static TableGridModel? ParseText(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        var text = raw![0] == '\uFEFF' ? raw[1..] : raw;
        return ParseMarkdown(text) ?? ParseTsv(text) ?? ParseCsv(text);
    }

    public static TableGridModel? MakeModel(IEnumerable<string> headers, IEnumerable<IEnumerable<string>> rows)
    {
        var cleanHeaders = headers.Select(CleanCell).ToList();
        if (cleanHeaders.Count < 2 || cleanHeaders.Count > MaxColumns) return null;
        if (cleanHeaders.All(string.IsNullOrEmpty)) return null;

        var cleanRows = rows.Select(row =>
        {
            var mapped = row.Select(CleanCell).ToList();
            if (mapped.Count >= cleanHeaders.Count) return mapped.Take(cleanHeaders.Count).ToList();
            while (mapped.Count < cleanHeaders.Count) mapped.Add("");
            return mapped;
        }).Where(row => row.Any(cell => cell.Length > 0)).ToList();

        if (cleanRows.Count > MaxRows) cleanRows = cleanRows.Take(MaxRows).ToList();
        if (cleanRows.Count == 0) return null;
        return new TableGridModel(cleanHeaders, cleanRows);
    }

    private static string CleanCell(string? s)
    {
        if (string.IsNullOrEmpty(s)) return "";
        var t = s!.Replace("\r\n", "\n").Replace('\r', '\n').Trim();
        if (t.Length > 0 && t[0] == '\uFEFF') t = t[1..].Trim();
        return t;
    }

    private static List<string> SplitPipeLine(string line)
    {
        var s = line.Trim();
        if (s.StartsWith('|')) s = s[1..];
        if (s.EndsWith('|') && s.Length > 0) s = s[..^1];
        var cells = new List<string>();
        var current = new StringBuilder();
        var escaped = false;
        foreach (var ch in s)
        {
            if (escaped)
            {
                if (ch != '|') current.Append('\\');
                current.Append(ch);
                escaped = false;
            }
            else if (ch == '\\')
            {
                escaped = true;
            }
            else if (ch == '|')
            {
                cells.Add(current.ToString());
                current.Clear();
            }
            else
            {
                current.Append(ch);
            }
        }
        if (escaped) current.Append('\\');
        cells.Add(current.ToString());
        return cells;
    }

    private static bool IsMarkdownSeparator(string line)
    {
        var t = line.Trim();
        if (!t.Contains('-')) return false;
        foreach (var ch in t)
            if (ch != '|' && ch != '-' && ch != ':' && !char.IsWhiteSpace(ch)) return false;
        return true;
    }

    private static TableGridModel? ParseMarkdown(string raw)
    {
        var lines = raw.Replace("\r\n", "\n").Split('\n');
        var i = 0;
        while (i < lines.Length)
        {
            if (lines[i].Contains('|'))
            {
                if (i + 1 < lines.Length && IsMarkdownSeparator(lines[i + 1]))
                {
                    var headers = SplitPipeLine(lines[i]);
                    var rows = new List<List<string>>();
                    var j = i + 2;
                    while (j < lines.Length)
                    {
                        var rowLine = lines[j].Trim();
                        if (string.IsNullOrEmpty(rowLine) || !rowLine.Contains('|')) break;
                        rows.Add(SplitPipeLine(rowLine));
                        j++;
                    }
                    if (MakeModel(headers, rows) is { } m1) return m1;
                }

                var block = new List<List<string>>();
                var j2 = i;
                while (j2 < lines.Length)
                {
                    var rowLine = lines[j2].Trim();
                    if (string.IsNullOrEmpty(rowLine) || !rowLine.Contains('|') || IsMarkdownSeparator(lines[j2])) break;
                    block.Add(SplitPipeLine(rowLine));
                    j2++;
                }
                if (block.Count >= 2 && MakeModel(block[0], block.Skip(1)) is { } m2) return m2;
                i = Math.Max(j2, i + 1);
            }
            else
            {
                i++;
            }
        }
        return null;
    }

    private static TableGridModel? ParseTsv(string raw)
    {
        var lines = raw.Replace("\r\n", "\n").Replace('\r', '\n')
            .Split('\n')
            .Where(line => line.Trim(' ', '\t', '\u00A0').Length > 0)
            .ToList();
        if (lines.Count < 2) return null;
        var grid = lines.Select(l => l.Split('\t').ToList()).ToList();
        var firstCount = grid[0].Count;
        if (firstCount < 2 || firstCount > MaxColumns) return null;
        var matching = grid.Where(r => r.Count == firstCount).ToList();
        if (matching.Count < 2 || matching.Count < grid.Count * 0.8) return null;
        return MakeModel(matching[0], matching.Skip(1));
    }

    private static TableGridModel? ParseCsv(string raw)
    {
        if (!raw.Contains(',')) return null;
        var rows = new List<List<string>>();
        var row = new List<string>();
        var field = new StringBuilder();
        var inQuotes = false;
        var index = 0;
        while (index < raw.Length)
        {
            var ch = raw[index];
            if (inQuotes)
            {
                if (ch == '"')
                {
                    if (index + 1 < raw.Length && raw[index + 1] == '"')
                    {
                        field.Append('"');
                        index++;
                    }
                    else
                    {
                        inQuotes = false;
                    }
                }
                else
                {
                    field.Append(ch);
                }
            }
            else
            {
                if (ch == '"') inQuotes = true;
                else if (ch == ',')
                {
                    row.Add(field.ToString());
                    field.Clear();
                }
                else if (ch is '\n' or '\r')
                {
                    if (ch == '\r' && index + 1 < raw.Length && raw[index + 1] == '\n') index++;
                    row.Add(field.ToString());
                    field.Clear();
                    if (row.Any(f => f.Trim(' ').Length > 0)) rows.Add(row);
                    row = new List<string>();
                }
                else
                {
                    field.Append(ch);
                }
            }
            index++;
        }
        if (field.Length > 0 || row.Count > 0)
        {
            row.Add(field.ToString());
            if (row.Any(f => f.Trim(' ').Length > 0)) rows.Add(row);
        }
        if (rows.Count < 2 || rows[0].Count < 2) return null;
        return MakeModel(rows[0], rows.Skip(1));
    }

    public static TableGridModel? ParseHtmlTables(string? html)
    {
        if (string.IsNullOrWhiteSpace(html)) return null;
        var root = ParseHtmlFragmentTree(html!);
        var hiddenSet = new HashSet<HtmlNode>();
        var allTables = new List<HtmlNode>();
        var topTables = new List<HtmlNode>();
        CollectTablesAndHidden(root, hiddenSet, allTables, topTables, false, false);

        var sourceTables = topTables.Count > 0 ? topTables : allTables;
        var candidates = new List<(TableGridModel Model, int Area, int Order)>();
        var order = 0;
        foreach (var table in sourceTables)
        {
            order++;
            if (hiddenSet.Contains(table)) continue;
            var grid = BuildHtmlGrid(table, hiddenSet);
            if (grid.Count < 2) continue;
            var minCols = grid.Min(r => r.Count);
            if (minCols < 2) continue;
            var area = grid.Count * minCols;
            if (MakeModel(grid[0], grid.Skip(1)) is { } model)
                candidates.Add((model, area, order));
        }
        if (candidates.Count == 0) return null;
        return candidates.OrderByDescending(c => c.Area).ThenBy(c => c.Order).First().Model;
    }

    public static string ExtractHtmlFragment(string rawHtml)
    {
        if (string.IsNullOrWhiteSpace(rawHtml)) return "";
        const string startMarker = "<!--StartFragment-->";
        const string endMarker = "<!--EndFragment-->";
        var sIdx = rawHtml.IndexOf(startMarker, StringComparison.OrdinalIgnoreCase);
        var eIdx = rawHtml.LastIndexOf(endMarker, StringComparison.OrdinalIgnoreCase);
        if (sIdx >= 0 && eIdx > sIdx + startMarker.Length)
            return rawHtml.Substring(sIdx + startMarker.Length, eIdx - (sIdx + startMarker.Length));

        var ms = Regex.Match(rawHtml, @"StartFragment:\s*(\d+)", RegexOptions.IgnoreCase);
        var me = Regex.Match(rawHtml, @"EndFragment:\s*(\d+)", RegexOptions.IgnoreCase);
        if (ms.Success && me.Success && int.TryParse(ms.Groups[1].Value, NumberStyles.Integer, CultureInfo.InvariantCulture, out var startByte)
            && int.TryParse(me.Groups[1].Value, NumberStyles.Integer, CultureInfo.InvariantCulture, out var endByte))
        {
            var bytes = Encoding.UTF8.GetBytes(rawHtml);
            if (startByte >= 0 && endByte > startByte && endByte <= bytes.Length)
                return Encoding.UTF8.GetString(bytes, startByte, endByte - startByte);
        }
        return rawHtml;
    }

    private static List<List<string>> BuildHtmlGrid(HtmlNode table, HashSet<HtmlNode> hiddenSet)
    {
        var trNodes = new List<HtmlNode>();
        CollectRowsForTable(table, table, hiddenSet, trNodes);

        var grid = new List<List<string>>();
        var blocked = new HashSet<(int R, int C)>();
        for (var r = 0; r < trNodes.Count; r++)
        {
            grid.Add(new List<string>());
            var cells = new List<HtmlNode>();
            CollectCellsForRow(trNodes[r], trNodes[r], hiddenSet, cells);
            var colCursor = 0;
            foreach (var cell in cells)
            {
                while (blocked.Contains((r, colCursor))) colCursor++;
                var colSpan = GetSpan(cell, "colspan", 1, MaxColumns);
                var rowSpan = GetSpan(cell, "rowspan", 1, MaxRows);
                var text = ExtractCellText(cell, hiddenSet);
                EnsureGridSize(grid, r + rowSpan - 1, colCursor + colSpan - 1);
                grid[r][colCursor] = text;
                for (var dr = 0; dr < rowSpan; dr++)
                for (var dc = 0; dc < colSpan; dc++)
                {
                    if (dr == 0 && dc == 0) continue;
                    var rr = r + dr;
                    var cc = colCursor + dc;
                    if (rr < MaxRows && cc < MaxColumns * 2)
                    {
                        blocked.Add((rr, cc));
                        EnsureGridSize(grid, rr, cc);
                        grid[rr][cc] = "";
                    }
                }
                colCursor += colSpan;
            }
        }

        return grid.Where(row => row.Any(v => v.Length > 0)).ToList();
    }

    private static void EnsureGridSize(List<List<string>> grid, int rowIndex, int colIndex)
    {
        var maxRow = Math.Min(rowIndex, MaxRows - 1);
        while (grid.Count <= maxRow) grid.Add(new List<string>());
        for (var r = 0; r <= maxRow; r++)
            while (grid[r].Count <= colIndex) grid[r].Add("");
    }

    private static int GetSpan(HtmlNode cell, string attr, int min, int max)
    {
        if (cell.Attrs.TryGetValue(attr, out var raw) && int.TryParse(raw, NumberStyles.Integer, CultureInfo.InvariantCulture, out var v))
            return Compat.Clamp(v, min, max);
        return min;
    }

    private static void CollectRowsForTable(HtmlNode node, HtmlNode rootTable, HashSet<HtmlNode> hiddenSet, List<HtmlNode> output)
    {
        foreach (var child in node.Content.OfType<HtmlNode>())
        {
            if (hiddenSet.Contains(child)) continue;
            if (child.Tag == "table" && !ReferenceEquals(child, rootTable)) continue;
            if (child.Tag == "tr") output.Add(child);
            CollectRowsForTable(child, rootTable, hiddenSet, output);
        }
    }

    private static void CollectCellsForRow(HtmlNode node, HtmlNode currentRow, HashSet<HtmlNode> hiddenSet, List<HtmlNode> output)
    {
        foreach (var child in node.Content.OfType<HtmlNode>())
        {
            if (hiddenSet.Contains(child)) continue;
            if (child.Tag == "table") continue;
            if (child.Tag == "tr" && !ReferenceEquals(child, currentRow)) continue;
            if (child.Tag is "td" or "th") output.Add(child);
            else CollectCellsForRow(child, currentRow, hiddenSet, output);
        }
    }

    private static string ExtractCellText(HtmlNode cell, HashSet<HtmlNode> hiddenSet)
    {
        var sb = new StringBuilder();
        AppendNodeText(cell, hiddenSet, sb);
        var normalized = sb.ToString().Replace("\u00A0", " ").Replace("\r\n", "\n").Replace('\r', '\n');
        var lines = normalized.Split('\n').Select(l => Regex.Replace(l.Replace('\t', ' '), @" {2,}", " ").Trim()).ToList();
        while (lines.Count > 1 && lines[0].Length == 0) lines.RemoveAt(0);
        while (lines.Count > 1 && lines[^1].Length == 0) lines.RemoveAt(lines.Count - 1);
        return string.Join("\n", lines).Trim();
    }

    private static void AppendNodeText(HtmlNode node, HashSet<HtmlNode> hiddenSet, StringBuilder sb)
    {
        foreach (var part in node.Content)
        {
            if (part is string s)
            {
                sb.Append(WebUtility.HtmlDecode(s));
                continue;
            }
            if (part is not HtmlNode el) continue;
            if (hiddenSet.Contains(el) || el.Tag is "script" or "style" or "table") continue;
            if (el.Tag == "br")
            {
                sb.Append('\n');
                continue;
            }
            var isBlock = el.Tag is "p" or "div" or "li";
            AppendNodeText(el, hiddenSet, sb);
            if (isBlock) sb.Append('\n');
        }
    }

    private static bool IsHiddenNode(HtmlNode node)
    {
        if (node.Attrs.ContainsKey("hidden")) return true;
        if (node.Attrs.TryGetValue("aria-hidden", out var ah) && string.Equals(ah.Trim(), "true", StringComparison.OrdinalIgnoreCase)) return true;
        if (node.Attrs.TryGetValue("style", out var style))
        {
            var compact = Regex.Replace(style, @"\s+", "").ToLowerInvariant();
            if (compact.Contains("display:none") || compact.Contains("visibility:hidden")) return true;
        }
        return false;
    }

    private static void CollectTablesAndHidden(HtmlNode node, HashSet<HtmlNode> hiddenSet, List<HtmlNode> allTables, List<HtmlNode> topTables, bool parentHidden, bool insideTable)
    {
        foreach (var child in node.Content.OfType<HtmlNode>())
        {
            var isHidden = parentHidden || IsHiddenNode(child);
            if (isHidden) hiddenSet.Add(child);
            var isTable = child.Tag == "table";
            if (isTable)
            {
                allTables.Add(child);
                if (!insideTable) topTables.Add(child);
            }
            CollectTablesAndHidden(child, hiddenSet, allTables, topTables, isHidden, insideTable || isTable);
        }
    }

    private sealed class HtmlNode
    {
        public string Tag { get; }
        public Dictionary<string, string> Attrs { get; } = new(StringComparer.OrdinalIgnoreCase);
        public List<object> Content { get; } = new();

        public HtmlNode(string tag) => Tag = tag;
    }

    private static readonly HashSet<string> VoidTags = new(StringComparer.OrdinalIgnoreCase)
    {
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"
    };

    private static HtmlNode ParseHtmlFragmentTree(string html)
    {
        var root = new HtmlNode("#document");
        var stack = new Stack<HtmlNode>();
        stack.Push(root);
        var i = 0;
        while (i < html.Length)
        {
            if (html[i] != '<')
            {
                var nextLt = html.IndexOf('<', i);
                if (nextLt < 0) nextLt = html.Length;
                stack.Peek().Content.Add(html[i..nextLt]);
                i = nextLt;
                continue;
            }

            if (i + 3 < html.Length && html[i + 1] == '!' && html[i + 2] == '-' && html[i + 3] == '-')
            {
                var endComment = html.IndexOf("-->", i + 4, StringComparison.Ordinal);
                i = endComment < 0 ? html.Length : endComment + 3;
                continue;
            }
            if (i + 1 < html.Length && (html[i + 1] == '!' || html[i + 1] == '?'))
            {
                var endDecl = html.IndexOf('>', i + 2);
                i = endDecl < 0 ? html.Length : endDecl + 1;
                continue;
            }
            if (i + 1 < html.Length && html[i + 1] == '/')
            {
                var endClose = html.IndexOf('>', i + 2);
                if (endClose < 0) break;
                var nameSpan = html[(i + 2)..endClose].Trim();
                var spaceIdx = nameSpan.IndexOfAny(new[] { ' ', '\t', '\n', '\r' });
                var closeName = (spaceIdx >= 0 ? nameSpan[..spaceIdx] : nameSpan).ToLowerInvariant();
                PopStackToTag(stack, closeName);
                i = endClose + 1;
                continue;
            }

            var parsed = TryParseOpenTag(html, i, out var node, out var selfClosing, out var nextIndex);
            if (!parsed || node is null)
            {
                stack.Peek().Content.Add("<");
                i++;
                continue;
            }

            if (stack.Count > 1)
            {
                var topTag = stack.Peek().Tag;
                if (node.Tag == "tr" && topTag == "tr") stack.Pop();
                else if (node.Tag is "td" or "th" && topTag is "td" or "th") stack.Pop();
            }

            stack.Peek().Content.Add(node);
            i = nextIndex;
            if (node.Tag is "script" or "style")
            {
                var closeTag = html.IndexOf("</" + node.Tag, i, StringComparison.OrdinalIgnoreCase);
                i = closeTag < 0 ? html.Length : closeTag;
                continue;
            }
            if (!selfClosing && !VoidTags.Contains(node.Tag)) stack.Push(node);
        }
        return root;
    }

    private static void PopStackToTag(Stack<HtmlNode> stack, string closeTag)
    {
        var nodes = stack.ToArray();
        for (var k = 0; k < nodes.Length; k++)
        {
            if (nodes[k].Tag == closeTag && nodes[k].Tag != "#document")
            {
                while (stack.Count > 0)
                {
                    var popped = stack.Pop();
                    if (ReferenceEquals(popped, nodes[k])) break;
                }
                return;
            }
        }
    }

    private static bool TryParseOpenTag(string html, int start, out HtmlNode? node, out bool selfClosing, out int nextIndex)
    {
        node = null;
        selfClosing = false;
        nextIndex = start + 1;
        var i = start + 1;
        if (i >= html.Length || !char.IsLetter(html[i])) return false;
        var nameStart = i;
        while (i < html.Length && (char.IsLetterOrDigit(html[i]) || html[i] is '-' or ':' or '_')) i++;
        var tagName = html[nameStart..i].ToLowerInvariant();
        node = new HtmlNode(tagName);

        while (i < html.Length)
        {
            while (i < html.Length && char.IsWhiteSpace(html[i])) i++;
            if (i >= html.Length) break;
            if (html[i] == '>')
            {
                nextIndex = i + 1;
                return true;
            }
            if (html[i] == '/' && i + 1 < html.Length && html[i + 1] == '>')
            {
                selfClosing = true;
                nextIndex = i + 2;
                return true;
            }
            if (html[i] == '/') { i++; continue; }

            var attrStart = i;
            while (i < html.Length && !char.IsWhiteSpace(html[i]) && html[i] is not ('=' or '>' or '/')) i++;
            if (i == attrStart) { i++; continue; }
            var attrName = html[attrStart..i];
            while (i < html.Length && char.IsWhiteSpace(html[i])) i++;
            var attrValue = "";
            if (i < html.Length && html[i] == '=')
            {
                i++;
                while (i < html.Length && char.IsWhiteSpace(html[i])) i++;
                if (i < html.Length && (html[i] == '"' || html[i] == '\''))
                {
                    var quote = html[i];
                    i++;
                    var valStart = i;
                    while (i < html.Length && html[i] != quote) i++;
                    attrValue = html[valStart..Math.Min(i, html.Length)];
                    if (i < html.Length && html[i] == quote) i++;
                }
                else
                {
                    var valStart = i;
                    while (i < html.Length && !char.IsWhiteSpace(html[i]) && html[i] != '>') i++;
                    attrValue = html[valStart..i];
                }
            }
            node.Attrs[attrName] = WebUtility.HtmlDecode(attrValue);
        }
        nextIndex = html.Length;
        return true;
    }
}

public static class ClipboardTableReader
{
    public static (string? Html, string? UnicodeText, bool HasImage) ReadSnapshotSta()
    {
        if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA)
            return ReadSnapshotInternal();

        (string? Html, string? UnicodeText, bool HasImage) snapshot = default;
        Exception? error = null;
        var thread = new Thread(() =>
        {
            try { snapshot = ReadSnapshotInternal(); }
            catch (Exception ex) { error = ex; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.IsBackground = true;
        thread.Start();
        thread.Join();
        if (error is not null) throw error;
        return snapshot;
    }

    private static (string? Html, string? UnicodeText, bool HasImage) ReadSnapshotInternal()
    {
        string? html = null;
        string? text = null;
        var gotWin32 = false;

        for (var attempt = 1; attempt <= 12; attempt++)
        {
            if (!OpenClipboard(IntPtr.Zero))
            {
                Thread.Sleep(40);
                continue;
            }
            try
            {
                html = ReadHtmlBytesFromOpenClipboard();
                text = ReadFormatBytesFromOpenClipboard(13) is { } tb ? DecodeUnicodeTextBytes(tb) : null;
                gotWin32 = true;
            }
            finally
            {
                CloseClipboard();
            }
            break;
        }

        if (!gotWin32 || text is null)
        {
            for (var attempt = 1; attempt <= 6; attempt++)
            {
                try
                {
                    text ??= Clipboard.GetData(DataFormats.UnicodeText) as string;
                    if (html is null)
                    {
                        var htmlObj = Clipboard.GetData(DataFormats.Html);
                        if (htmlObj is string hs) html = hs;
                        else if (htmlObj is MemoryStream ms)
                        {
                            using var msCopy = new MemoryStream();
                            ms.Position = 0;
                            ms.CopyTo(msCopy);
                            html = Encoding.UTF8.GetString(msCopy.ToArray());
                        }
                    }
                    break;
                }
                catch (ExternalException) when (attempt < 6)
                {
                    Thread.Sleep(50);
                }
            }
        }

        bool hasImage;
        try { hasImage = Clipboard.ContainsImage(); } catch { hasImage = false; }
        return (html, text, hasImage);
    }

    private static byte[]? ReadFormatBytesFromOpenClipboard(uint format)
    {
        var handle = GetClipboardData(format);
        if (handle == IntPtr.Zero) return null;
        var size = (int)GlobalSize(handle).ToUInt64();
        if (size <= 0 || size > 64 * 1024 * 1024) return null;
        var ptr = GlobalLock(handle);
        if (ptr == IntPtr.Zero) return null;
        try
        {
            var b = new byte[size];
            Marshal.Copy(ptr, b, 0, size);
            return b;
        }
        finally { GlobalUnlock(handle); }
    }

    private static string? DecodeUnicodeTextBytes(byte[] bytes)
    {
        var len = bytes.Length;
        while (len >= 2 && bytes[len - 1] == 0 && bytes[len - 2] == 0) len -= 2;
        if (len <= 0) return null;
        return Encoding.Unicode.GetString(bytes, 0, len);
    }

    private static string? ReadHtmlBytesFromOpenClipboard()
    {
        var fmt = RegisterClipboardFormatW("HTML Format");
        var bytes = ReadFormatBytesFromOpenClipboard(fmt);
        if (bytes is null) return null;

        var len = bytes.Length;
        while (len > 0 && bytes[len - 1] == 0) len--;
        if (len == 0) return null;
        if (len >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE)
            return Encoding.Unicode.GetString(bytes, 2, len - 2);
        try { return new UTF8Encoding(false, true).GetString(bytes, 0, len); }
        catch (DecoderFallbackException) { return Encoding.GetEncoding(CultureInfo.CurrentCulture.TextInfo.ANSICodePage).GetString(bytes, 0, len); }
    }

    [DllImport("user32.dll", SetLastError = true)] private static extern bool OpenClipboard(IntPtr hWndNewOwner);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool CloseClipboard();
    [DllImport("user32.dll", SetLastError = true)] private static extern IntPtr GetClipboardData(uint uFormat);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern uint RegisterClipboardFormatW(string lpszFormat);
    [DllImport("kernel32.dll")] private static extern UIntPtr GlobalSize(IntPtr hMem);
    [DllImport("kernel32.dll")] private static extern IntPtr GlobalLock(IntPtr hMem);
    [DllImport("kernel32.dll")] private static extern bool GlobalUnlock(IntPtr hMem);
}
