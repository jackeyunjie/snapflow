using SnapFlow.Windows;

namespace RecordingCoreTests;

public static class Program
{
    internal static int Passed;
    internal static int Failed;
    internal static readonly List<string> Failures = new();

    private static int Main()
    {
        Console.OutputEncoding = new System.Text.UTF8Encoding(false);
        AudioQueueTests.Register();
        Mp4SinkTests.Register();
        UxPlannerTests.Register();
        DeepSeekTests.Register();
        FormSmokeTests.Register();
        FormsLayoutGeometryTests.Register();
        FeedbackTests.Register();
        Console.WriteLine($"RECORDING_CORE_SUMMARY passed={Passed} failed={Failed} total={Passed + Failed}");
        foreach (var failure in Failures) Console.WriteLine(failure);
        return Failed == 0 ? 0 : 1;
    }

    internal static void Run(string name, Action test)
    {
        try
        {
            test();
            Passed++;
            Console.WriteLine($"PASS {name}");
        }
        catch (Exception ex)
        {
            Failed++;
            Console.WriteLine($"FAIL {name}: {ex.Message}");
            Failures.Add($"FAIL {name}: {ex.Message}");
        }
    }

    internal static void Assert(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    internal static void AssertEqual<T>(T expected, T actual, string label)
    {
        if (!EqualityComparer<T>.Default.Equals(expected, actual))
            throw new InvalidOperationException($"{label}: expected={expected}, actual={actual}");
    }

    internal static byte[] StereoTone(int sampleFrames, short value)
    {
        var bytes = new byte[sampleFrames * 4];
        for (var i = 0; i < sampleFrames; i++)
        {
            BitConverter.GetBytes(value).CopyTo(bytes, i * 4);
            BitConverter.GetBytes(value).CopyTo(bytes, i * 4 + 2);
        }
        return bytes;
    }
}
