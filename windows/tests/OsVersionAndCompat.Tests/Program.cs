using SnapFlow.Windows;

internal static class Program
{
    private static int passed, failed;

    private static int Main()
    {
        Console.OutputEncoding = new System.Text.UTF8Encoding(false);
        Run("Win7_6_1_DisablesWgcWdaAndWebSocket", TestWin7);
        Run("Win8_1_6_3_EnablesWebSocketOnly", TestWin81);
        Run("Win10_1809_AllowsWgcButBlocksCursorAndWdaProps", TestWin101809);
        Run("Win10_2004_ExactBoundary", TestWin102004Boundary);
        Run("VersionWithoutBuild_NormalizesSafely", TestMissingBuild);
        Run("FriendlyName_MapsKnownWindowsFamilies", TestFriendlyNames);
        Run("DoctorMap_GdiMode_WorksWithoutWgc", TestDoctorGdiMode);
        Run("DoctorMap_GdiModeMp4EncoderMissing_OnlyBlocksMp4", TestGdiMp4EncoderMissing);
        Run("DoctorMap_WebSocketMissing_OnlyBlocksHtml5Playback", TestWebSocketMissing);
        Run("CompatQuoteArgument_EscapesCorrectly", TestQuoteArgument);
        Run("CompatMeasureVisualWidth_HandlesSurrogatePairsAndLimit", TestVisualWidth);
        Run("CompatSortSpanPrefix_SortsOnlyPrefix", TestSortSpanPrefix);
        Console.WriteLine($"OS_GATE_COMPAT_UNIT_SUMMARY passed={passed} failed={failed} total={passed + failed}");
        return failed == 0 ? 0 : 1;
    }

    private static void Run(string name, Action test)
    {
        try { test(); passed++; Console.WriteLine($"PASS {name}"); }
        catch (Exception ex) { failed++; Console.WriteLine($"FAIL {name}: {ex.Message}"); }
    }

    private static void Assert(bool cond, string msg)
    {
        if (!cond) throw new InvalidOperationException(msg);
    }

    private static void TestWin7()
    {
        var v = new Version(6, 1, 7601, 0);
        Assert(!OsVersionGate.CanExcludeFromCapture(v), "Win7 不应启用 WDA_EXCLUDEFROMCAPTURE");
        Assert(!OsVersionGate.CanSetWgcCursorProperty(v), "Win7 不应设置 WGC 光标属性");
        Assert(!OsVersionGate.SupportsWgcCapture(v), "Win7 不支持 WGC");
        Assert(!OsVersionGate.SupportsClientWebSocket(v), "Win7 不支持 .NET ClientWebSocket（WinHTTP WebSocket）");
    }

    private static void TestWin81()
    {
        var v = new Version(6, 3, 9600, 0);
        Assert(!OsVersionGate.CanExcludeFromCapture(v) && !OsVersionGate.SupportsWgcCapture(v), "Win8.1 不支持 WDA 0x11 或 WGC");
        Assert(OsVersionGate.SupportsClientWebSocket(v), "Win8.1 支持 .NET ClientWebSocket");
    }

    private static void TestWin101809()
    {
        var v = new Version(10, 0, 17763, 0);
        Assert(OsVersionGate.SupportsWgcCapture(v), "1809 支持 WGC CreateFreeThreaded");
        Assert(!OsVersionGate.CanSetWgcCursorProperty(v), "1809 不支持 2004 才引入的 IsCursorCaptureEnabled，必须跳过");
        Assert(!OsVersionGate.CanExcludeFromCapture(v), "1809 不支持 WDA_EXCLUDEFROMCAPTURE");
    }

    private static void TestWin102004Boundary()
    {
        Assert(!OsVersionGate.CanExcludeFromCapture(new Version(10, 0, 19040)), "19040 不应开启 0x11");
        Assert(OsVersionGate.CanExcludeFromCapture(new Version(10, 0, 19041)), "19041 应开启 0x11");
        Assert(OsVersionGate.CanSetWgcCursorProperty(new Version(10, 0, 19041)), "19041 应允许设置光标属性");
    }

    private static void TestMissingBuild()
    {
        Assert(!OsVersionGate.CanExcludeFromCapture(new Version(10, 0)), "缺 build 的 Version(10,0) 不应误判为 2004");
        Assert(OsVersionGate.SupportsClientWebSocket(new Version(6, 3)), "Version(6,3) 缺 build 不应抛异常");
    }

    private static void TestFriendlyNames()
    {
        Assert(OsVersionGate.FriendlyName(new Version(6, 1, 7601)).Contains("Windows 7"), "6.1 应识别为 Windows 7");
        Assert(OsVersionGate.FriendlyName(new Version(6, 3, 9600)).Contains("Windows 8.1"), "6.3 应识别为 Windows 8.1");
        Assert(OsVersionGate.FriendlyName(new Version(10, 0, 17763)).Contains("Windows 10"), "17763 应识别为 Windows 10");
        Assert(OsVersionGate.FriendlyName(new Version(10, 0, 22631)).Contains("Windows 11"), "22631 应识别为 Windows 11");
        Assert(OsVersionGate.Current.Build > 0, $"本机 RtlGetVersion 应返回真实 build，实际 {OsVersionGate.Current}");
    }

    private static void TestDoctorGdiMode()
    {
        var s = DoctorProbes.ProbeSignals.AllTrue();
        s.Wgc = false;
        s.UseGdiCapture = true;
        var (avail, unavail, details) = DoctorProbes.BuildResultLists(DoctorProbes.BuildCapabilityMap(s));
        foreach (var cap in new[] { "record", "mp4", "gif", "fullscreen", "scroll", "table-shot", "ocr" })
            Assert(avail.Contains(cap), $"GDI 模式 WGC=false 时 {cap} 应可用");
        Assert(unavail.Contains("html5-playback") && unavail.Contains("long-record-30m"), "GDI 模式保守保持 URL WGC 播放与 30 分钟长录不可用");
        var recordDetail = (Dictionary<string, object?>)details["record"]!;
        var reason = recordDetail["reason"] as string ?? "";
        Assert(reason.Contains("GDI"), $"GDI 模式 record 原因应说明 GDI 抓帧，实际：{reason}");
    }

    private static void TestGdiMp4EncoderMissing()
    {
        var s = DoctorProbes.ProbeSignals.AllTrue();
        s.Wgc = false;
        s.UseGdiCapture = true;
        s.Mp4EncoderOk = false;
        var a = DoctorProbes.ComputeAvailableForSignals(s);
        Assert(!a.Contains("mp4"), "编码器不可用时 mp4 应不可用");
        Assert(a.Contains("record") && a.Contains("gif") && a.Contains("fullscreen"), "编码器缺失不影响 GIF/基础录制与截图");
    }

    private static void TestWebSocketMissing()
    {
        var s = DoctorProbes.ProbeSignals.AllTrue();
        s.WebSocketOk = false;
        var (avail, unavail, details) = DoctorProbes.BuildResultLists(DoctorProbes.BuildCapabilityMap(s));
        Assert(unavail.Length == 1 && unavail[0] == "html5-playback", $"WebSocket 不可用只应屏蔽 html5-playback，实际不可用：{string.Join(",", unavail)}");
        Assert(avail.Length == 29 && avail.Concat(unavail).OrderBy(x => x).SequenceEqual(DoctorProbes.CodeCapabilities.OrderBy(x => x)), "30 项划分应精确");
        Assert(details.Count == 30, "details 应完整 30 项");
    }

    private static void TestQuoteArgument()
    {
        Assert(Compat.QuoteArgument("simple") == "simple", "无空格无引号参数应原样输出");
        Assert(Compat.QuoteArgument("") == "\"\"", "空串应输出双引号");
        Assert(Compat.QuoteArgument("C:\\Program Files\\Tesseract-OCR") == "\"C:\\Program Files\\Tesseract-OCR\"", "带空格路径应整体加引号");
        Assert(Compat.QuoteArgument("C:\\Program Files\\foo\\") == "\"C:\\Program Files\\foo\\\\\"", "带空格路径结尾反斜杠应翻倍并包在引号内");
        Assert(Compat.QuoteArgument("a\"b") == "\"a\\\"b\"", "内部双引号应转义");
    }

    private static void TestVisualWidth()
    {
        Assert(Math.Abs(Compat.MeasureVisualWidth("ab中文", 60) - 5.5) < 0.001, "ab中文 视觉宽应为 2 + 3.5 = 5.5");
        Assert(Math.Abs(Compat.MeasureVisualWidth("a😀b", 60) - 3.75) < 0.001, "a😀b（代理对 codePoint>255 按 1.75 算一次）应为 3.75");
        Assert(Math.Abs(Compat.MeasureVisualWidth("😀ab", 1) - 1.75) < 0.001, "maxChars=1 时 emoji 代理对只算 1 个字符而非把低代理算进去");
    }

    private static void TestSortSpanPrefix()
    {
        var arr = new double[] { 5, 3, 4, 1, 9, 2 };
        Span<double> sp = arr.AsSpan();
        Compat.SortSpanPrefix(sp, 4);
        Assert(arr[0] == 1 && arr[1] == 3 && arr[2] == 4 && arr[3] == 5, "前缀 4 个 {5,3,4,1} 应排为 {1,3,4,5}");
        Assert(arr[4] == 9 && arr[5] == 2, "非前缀尾部元素不应被改动");
    }
}
