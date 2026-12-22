using SnapFlow.Windows;

internal static class Program
{
    private static int passed;
    private static int failed;

    private static int Main()
    {
        Console.OutputEncoding = new System.Text.UTF8Encoding(false);
        Run("InitialDetents_TargetBand", TestInitialDetents);
        Run("LowRatio_LessThan012_MultipliesBy14", TestLowRatioMultiplier);
        Run("HighRatio_GreaterThan080_MultipliesBy072", TestHighRatioMultiplier);
        Run("BandSteering_KeepsRatioIn25To60Band", TestBandSteering);
        Run("OverlapFailure_ShrinksStepAndComputesRollback55Pct", TestOverlapFailure);
        Run("OverlapFailure_ConsecutiveCounterAndReset", TestOverlapCounterReset);
        Run("ClosedLoopSimulation_ConvergesAcrossPixelScales", TestClosedLoopSimulation);
        Run("InvalidArguments_Throw", TestInvalidArguments);
        Console.WriteLine($"UNIT_TEST_SUMMARY passed={passed} failed={failed} total={passed + failed}");
        return failed == 0 ? 0 : 1;
    }

    private static void Run(string name, Action test)
    {
        try
        {
            test();
            passed++;
            Console.WriteLine($"PASS {name}");
        }
        catch (Exception ex)
        {
            failed++;
            Console.WriteLine($"FAIL {name}: {ex.Message}");
        }
    }

    private static void AssertTrue(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private static void TestInitialDetents()
    {
        foreach (var h in new[] { 400, 800, 1240, 2000 })
        {
            var p = new ScrollStepPlanner(50.0);
            p.Initialize(h);
            var expected = h * ScrollStepPlanner.TargetCenterRatio / 50.0;
            AssertTrue(Math.Abs(p.CurrentDetents - expected) <= 2.0, $"初始格数偏离目标：h={h}, detents={p.CurrentDetents}, expected≈{expected:F1}");
            AssertTrue(p.CurrentDetents >= 1, "初始格数必须 >=1");
        }
    }

    private static void TestLowRatioMultiplier()
    {
        var p = new ScrollStepPlanner(50.0);
        p.Initialize(1000);
        var before = p.CurrentDetents; // 8 (1000*0.42/50=8.4 -> 8)
        p.OnAppendResult(addedPixels: 100, frameHeight: 1000, sentDetents: before); // ratio = 0.10 < 0.12
        var expected = Math.Max(1, (int)Math.Ceiling(before * 1.4));
        AssertTrue(p.CurrentDetents == expected, $"<0.12 应乘 1.4：期望 {expected}，实际 {p.CurrentDetents}");
    }

    private static void TestHighRatioMultiplier()
    {
        var p = new ScrollStepPlanner(50.0);
        p.Initialize(1000);
        p.RecordSent(p.CurrentDetents);
        // Force high detents via repeated low added ratio
        for (var i = 0; i < 6; i++) p.OnAppendResult(50, 1000, p.CurrentDetents);
        var before = p.CurrentDetents;
        p.OnAppendResult(addedPixels: 850, frameHeight: 1000, sentDetents: before); // ratio = 0.85 > 0.80
        var expected = Math.Max(1, (int)Math.Floor(before * 0.72));
        AssertTrue(p.CurrentDetents == expected, $">0.80 应乘 0.72：期望 {expected}，实际 {p.CurrentDetents}（之前 {before}）");
    }

    private static void TestBandSteering()
    {
        var p = new ScrollStepPlanner(50.0);
        p.Initialize(1200);
        // Low band (0.12..0.25) should not shrink
        var beforeLow = p.CurrentDetents;
        p.OnAppendResult(200, 1200, beforeLow); // ratio 0.167
        AssertTrue(p.CurrentDetents >= beforeLow, "0.12~0.25 区间不应缩小步长");

        // High band (0.60..0.80) should shrink or stay bounded toward band
        var beforeHigh = p.CurrentDetents;
        p.OnAppendResult(800, 1200, beforeHigh); // ratio 0.667
        AssertTrue(p.CurrentDetents <= beforeHigh, "0.60~0.80 区间不应加大步长");
    }

    private static void TestOverlapFailure()
    {
        var p = new ScrollStepPlanner(50.0);
        p.Initialize(1200);
        p.RecordSent(10);
        var before = p.CurrentDetents;
        var rollback = p.OnOverlapFailure(1200);
        AssertTrue(rollback == 6, $"10 格的 55% 回滚应为 6 格，实际 {rollback}");
        AssertTrue(p.CurrentDetents == Math.Max(1, (int)Math.Round(before * 0.55)), $"步长应乘 0.55：之前 {before}，现在 {p.CurrentDetents}");
        AssertTrue(p.ConsecutiveOverlapFailures == 1, "连续失败计数应为 1");
    }

    private static void TestOverlapCounterReset()
    {
        var p = new ScrollStepPlanner(50.0);
        p.Initialize(1200);
        p.RecordSent(8);
        p.OnOverlapFailure(1200);
        p.OnOverlapFailure(1200);
        AssertTrue(p.ConsecutiveOverlapFailures == 2, "连续两次失败计数应为 2");
        p.OnAppendResult(420, 1200, 8);
        AssertTrue(p.ConsecutiveOverlapFailures == 0, "成功后连续失败计数应清零");
        p.OnOverlapFailure(1200);
        AssertTrue(p.ConsecutiveOverlapFailures == 1, "清零后再次失败应重新计为 1");
    }

    private static void TestClosedLoopSimulation()
    {
        foreach (var pxPerDetent in new[] { 25.0, 50.0, 85.0, 130.0 })
        {
            foreach (var frameHeight in new[] { 600, 1240, 2000 })
            {
                var p = new ScrollStepPlanner(50.0);
                p.Initialize(frameHeight);
                var rng = new Random((int)(pxPerDetent * 10) + frameHeight);
                var inBand = 0;
                var total = 40;
                for (var i = 0; i < total; i++)
                {
                    var detents = p.CurrentDetents;
                    // Simulate a page that scrolls linearly with slight jitter, never exceeding 85% frame per detent wildly
                    var actualPxPerDetent = pxPerDetent * (0.94 + rng.NextDouble() * 0.12);
                    var added = (int)Math.Round(detents * actualPxPerDetent);
                    added = Math.Min(added, (int)(frameHeight * 0.95));
                    p.OnAppendResult(added, frameHeight, detents);
                    var ratio = added / (double)frameHeight;
                    if (i >= 8 && ratio >= 0.20 && ratio <= 0.65) inBand++;
                }
                AssertTrue(inBand >= total - 8 - 3, $"闭环仿真应收敛到合理区间：px/detent={pxPerDetent}, H={frameHeight}, inBand={inBand}");
            }
        }
        AssertTrue(true, "闭环仿真完成");
    }

    private static void TestInvalidArguments()
    {
        var threw = false;
        try { _ = new ScrollStepPlanner(0); } catch (ArgumentOutOfRangeException) { threw = true; }
        AssertTrue(threw, "构造参数 <=0 应抛异常");

        var p = new ScrollStepPlanner();
        threw = false;
        try { p.Initialize(0); } catch (ArgumentOutOfRangeException) { threw = true; }
        AssertTrue(threw, "Initialize(0) 应抛异常");
    }
}
