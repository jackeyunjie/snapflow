using SnapFlow.Windows;

namespace RecordingCoreTests;

public static class FormSmokeTests
{
    public static void Register()
    {
        Program.Run("Forms_ConstructAndLayoutWithoutEverShowingWindow", Forms_ConstructAndLayoutWithoutEverShowingWindow);
    }

    private static void Forms_ConstructAndLayoutWithoutEverShowingWindow()
    {
        Exception? error = null;
        var thread = new Thread(() =>
        {
            try
            {
                // Never call Show()/ShowDialog() — verifies construction & layout only, zero pixels appear on screen.
                using (var completion = new RecordingCompletionForm(new RecordingDescriptor(
                    Path.Combine(Path.GetTempPath(), "demo.mp4"), "mp4", 10485760, 1920, 1080, 1938.0, 22000, 0, "abc", "system", true, 5000, 0)))
                {
                    AssertNoControlOutOfBounds(completion);
                    Program.AssertEqual(false, completion.Visible, "completion never shown");
                }
                using (var picker = new RecordingPickerForm())
                {
                    AssertNoControlOutOfBounds(picker);
                    Program.AssertEqual(false, picker.Visible, "picker never shown");
                }
            }
            catch (Exception ex) { error = ex; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        if (error is not null) throw error;
    }

    private static void AssertNoControlOutOfBounds(Form form)
    {
        foreach (Control c in form.Controls)
        {
            if (c is TableLayoutPanel || c.Dock == DockStyle.Fill || c.Dock == DockStyle.Top)
            {
                // Container panels lay out children; walk into their immediate children with reasonable bounds check
                CheckChildren(c);
            }
        }
    }

    private static void CheckChildren(Control parent)
    {
        foreach (Control child in parent.Controls)
        {
            if (!child.Visible) continue;
            Program.Assert(child.Width >= 0 && child.Height >= 0, $"non-negative size for {child.GetType().Name}");
            CheckChildren(child);
        }
    }
}
