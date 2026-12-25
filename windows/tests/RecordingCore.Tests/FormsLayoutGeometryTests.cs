using System.Drawing;
using System.Text;
using SnapFlow.Windows;

namespace RecordingCoreTests;

public static class FormsLayoutGeometryTests
{
    public static void Register()
    {
        Program.Run("FormsLayout_Completion_NoClippedTextOrOverlapOrOutOfParent", () => OnSta(() => CheckForm(new RecordingCompletionForm(SampleDescriptor()))));
        Program.Run("FormsLayout_Settings_NoClippedTextOrOverlapOrOutOfParent", () => OnSta(() => CheckForm(new DeepSeekAsrSettingsForm())));
        Program.Run("FormsLayout_Picker_NoClippedTextOrOverlapOrOutOfParent", () => OnSta(() => CheckForm(new RecordingPickerForm())));
        Program.Run("FormsLayout_Feedback_NoClippedTextOrOverlapOrOutOfParent", () => OnSta(() => CheckForm(new FeedbackForm("0.3.2-preview.3", "测试报错 sk-1234567890abcdef"))));
        Program.Run("FormsLayout_RegionSelection_ToolbarFitsAndOverlaysInsideScreen", () => OnSta(() =>
        {
            using var f = new RegionSelectionForm(CaptureMode.Mp4);
            _ = f.Handle;
            ForceHandles(f);
            LayoutDeep(f);
            Program.Assert(!f.Visible, "region selection never shown");
            foreach (Control c in f.Controls)
            {
                var b = c.Bounds;
                var pc = f.ClientRectangle;
                Program.Assert(b.Left >= pc.Left && b.Top >= pc.Top && b.Right <= pc.Right && b.Bottom <= pc.Bottom,
                    $"region overlay {c.GetType().Name} {b} inside client {pc}");
                if (c is Panel p && p.BackColor == Color.FromArgb(0x22, 0x25, 0x2B))
                {
                    foreach (Control item in p.Controls)
                    {
                        Program.Assert(item.Right <= p.ClientSize.Width + 1 && item.Bottom <= p.ClientSize.Height + 1,
                            $"tool item '{item.Text}' ({item.Bounds}) fits toolPanel {p.ClientSize}");
                    }
                }
            }
        }));
        Program.Run("FormsLayout_Dock_NoClippedTextOrOverlapOrOutOfParent", () => OnSta(() =>
        {
            using var dummy = new FakeSession();
            CheckForm(new RecordingControlForm(dummy, TimeSpan.FromSeconds(86400), "腾讯会议", new Rectangle(110, 66, 1000, 646)));
        }));
    }

    private static RecordingDescriptor SampleDescriptor() =>
        new(Path.Combine(Path.GetTempPath(), "腾讯会议-20261225-213000.mp4"), "mp4", 42_949_673, 2000, 1292, 1938.0, 22000, 0, "abc", "system", true, 90000, 0);

    private static void OnSta(Action action)
    {
        Exception? error = null;
        var t = new Thread(() => { try { action(); } catch (Exception ex) { error = ex; } });
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        t.Join();
        if (error is not null) throw error;
    }

    private static void CheckForm(Form form)
    {
        using (form)
        {
            Program.Assert(!form.Visible, "form must never be shown");
            _ = form.Handle;
            ForceHandles(form);
            LayoutDeep(form);
            LayoutDeep(form);
            Program.Assert(!form.Visible, "form still hidden after layout");

            var problems = new List<string>();
            Walk(form, form, problems);
            if (problems.Count > 0)
                throw new InvalidOperationException(string.Join(" | ", problems.Take(12)));
        }
    }

    private static void ForceHandles(Control c)
    {
        _ = c.Handle;
        foreach (Control child in c.Controls) ForceHandles(child);
    }

    private static void LayoutDeep(Control c)
    {
        c.PerformLayout();
        foreach (Control child in c.Controls) LayoutDeep(child);
    }

    private static void Walk(Control root, Control parent, List<string> problems)
    {
        var visibleSiblings = new List<Control>();
        foreach (Control child in parent.Controls)
        {
            if (!child.Visible) continue;
            visibleSiblings.Add(child);

            // Child within parent visible client rect (for non-dock-fill panels/containers allow small rounding tolerance 2px)
            var cb = child.Bounds;
            var pc = parent.ClientRectangle;
            if (child != root && child.Dock != DockStyle.Fill && child.Dock != DockStyle.Top && child.Dock != DockStyle.Bottom && child.Dock != DockStyle.Left && child.Dock != DockStyle.Right)
            {
                if (cb.Left < pc.Left - 2 || cb.Top < pc.Top - 2 || cb.Right > pc.Right + 2 || cb.Bottom > pc.Bottom + 2)
                    problems.Add($"OutOfParent: {child.GetType().Name}('{ShortText(child)}') bounds={cb} not inside parent {parent.GetType().Name} client={pc}");
            }

            // Button text fit
            if (child is Button btn && btn.Text.Length > 0 && btn.FlatStyle != FlatStyle.System)
            {
                var tw = TextRenderer.MeasureText(btn.Text, btn.Font, Size.Empty, TextFormatFlags.SingleLine).Width;
                if (tw + 10 > btn.ClientSize.Width)
                    problems.Add($"ButtonTextClipped: '{btn.Text}' needW={tw + 10} actualW={btn.ClientSize.Width}");
            }

            // Label vertical fit for wrapping labels (height > single-line)
            if (child is Label lbl && lbl.Text.Length > 0 && !lbl.AutoEllipsis && !lbl.AutoSize && lbl.Height > 30)
            {
                var sz = TextRenderer.MeasureText(lbl.Text, lbl.Font, new Size(Math.Max(10, lbl.ClientSize.Width), 10000), TextFormatFlags.WordBreak);
                if (sz.Height > lbl.ClientSize.Height + 6)
                    problems.Add($"LabelVertClipped: '{ShortText(lbl)}' needH={sz.Height} actualH={lbl.ClientSize.Height}");
            }
            // Short single-line label width fit (height <= 32 and TextAlign left/center)
            if (child is Label lbl2 && lbl2.Text.Length > 0 && !lbl2.AutoEllipsis && lbl2.Height <= 32 && lbl2.Height >= 18 && !lbl2.Text.Contains('\n'))
            {
                var tw = TextRenderer.MeasureText(lbl2.Text, lbl2.Font, Size.Empty, TextFormatFlags.SingleLine).Width;
                if (tw > lbl2.ClientSize.Width + 2)
                    problems.Add($"LabelHorizClipped: '{ShortText(lbl2)}' needW={tw} actualW={lbl2.ClientSize.Width}");
            }

            Walk(root, child, problems);
        }

        // Sibling non-docked overlap check
        for (var i = 0; i < visibleSiblings.Count; i++)
        for (var j = i + 1; j < visibleSiblings.Count; j++)
        {
            var a = visibleSiblings[i];
            var b = visibleSiblings[j];
            if (a.Dock != DockStyle.None || b.Dock != DockStyle.None) continue;
            if (a is FlowLayoutPanel || b is FlowLayoutPanel) continue;
            // Within FlowLayoutPanel children are positioned by layout engine
            if (parent is FlowLayoutPanel || parent is TableLayoutPanel) continue;
            if (a.Bounds.IntersectsWith(b.Bounds))
                problems.Add($"SiblingOverlap: {a.GetType().Name}('{ShortText(a)}'){a.Bounds} overlaps {b.GetType().Name}('{ShortText(b)}'){b.Bounds}");
        }
    }

    private static string ShortText(Control c) => c.Text.Length <= 20 ? c.Text : c.Text.Substring(0, 20);

    private sealed class FakeSession : IRecordingSession, IDisposable
    {
        public RecordingState State => RecordingState.Recording;
        public TimeSpan Elapsed => TimeSpan.FromSeconds(12);
        public Task<RecordingDescriptor> Completion => Task.FromResult(SampleDescriptor());
        public Task StartAsync(RecordingOptions options, string outputPath, bool overwrite) => Task.CompletedTask;
        public Task<RecordingDescriptor> StopAsync() => Task.FromResult(SampleDescriptor());
        public Task CancelAsync() => Task.CompletedTask;
        public void Dispose() { }
    }
}
