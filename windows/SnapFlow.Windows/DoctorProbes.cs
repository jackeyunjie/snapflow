using System.Diagnostics;
using System.Drawing.Imaging;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

namespace SnapFlow.Windows;

public static class DoctorProbes
{
    public static readonly string[] CodeCapabilities =
    {
        "fullscreen", "window", "area", "text", "arrow", "png", "jpeg", "history", "ocr", "scroll", "table-shot",
        "record", "mp4", "gif", "clipboard", "gui-ocr", "hotkeys", "media-history", "system-audio", "microphone-audio",
        "audio-mix", "aac", "video-ingest", "standard-extraction", "deep-extraction", "windows-speech-asr",
        "html5-playback", "long-record-30m", "local-api", "knowledge-search"
    };

    public static async Task<Dictionary<string, object?>> RunAsync()
    {
        var totalTimer = Stopwatch.StartNew();

        var screenTask = RunBounded(ProbeScreenGdi, "screenGdi");
        var wgcTask = RunBounded(ProbeWgc, "wgc");
        var drawTask = RunBounded(ProbeGdiDraw, "gdiPlusDraw");
        var pngTask = RunBounded(() => ProbeImageEncode(true), "pngEncode");
        var jpegTask = RunBounded(() => ProbeImageEncode(false), "jpegEncode");
        var ocrTask = RunBoundedAsync(ProbeOcrAsync, "ocr", 8000);
        var toolsTask = RunBoundedAsync(ProbeMediaToolsAsync, "mediaTools", 15000);
        var sysAudioTask = RunBounded(() => ProbeAudioSync(RecordingAudioMode.System), "systemAudio", 6000);
        var micAudioTask = RunBounded(() => ProbeAudioSync(RecordingAudioMode.Microphone), "microphoneAudio", 6000);
        var clipTask = RunBounded(ProbeClipboard, "clipboard");
        var asrTask = RunBoundedAsync(ProbeWindowsSpeechAsrAsync, "windowsSpeechAsr", 16000);
        var loopTask = RunBounded(ProbeLoopback, "loopback");

        await Task.WhenAll(screenTask, wgcTask, drawTask, pngTask, jpegTask, ocrTask, toolsTask, sysAudioTask, micAudioTask, clipTask, asrTask, loopTask)
            .WaitAsync(TimeSpan.FromSeconds(25));

        var screen = await screenTask;
        var wgc = await wgcTask;
        var draw = await drawTask;
        var png = await pngTask;
        var jpeg = await jpegTask;
        var ocr = await ocrTask;
        var tools = await toolsTask;
        var sysAudio = await sysAudioTask;
        var micAudio = await micAudioTask;
        var clip = await clipTask;
        var asr = await asrTask;
        var loop = await loopTask;

        var browserProbe = ProbeBrowserExecutable();
        var historyProbe = ProbeLocalStorage();
        string Text(string? s) => s ?? "";
        var sig = new ProbeSignals
        {
            ScreenGdi = Flag(screen),
            Wgc = Flag(wgc),
            Draw = Flag(draw),
            Png = Flag(png),
            Jpeg = Flag(jpeg),
            Ocr = Flag(ocr),
            OcrLanguage = Text(ocr.GetValueOrDefault("engineLanguage") as string),
            OcrError = Text(ocr.GetValueOrDefault("error") as string),
            Ffmpeg = Flag(tools, "ffmpegOk"),
            Ffprobe = Flag(tools, "ffprobeOk"),
            SysAudio = Flag(sysAudio),
            SysAudioCallbacks = sysAudio.GetValueOrDefault("samplesCallbacks") as int? ?? 0,
            SysAudioError = Text(sysAudio.GetValueOrDefault("error") as string),
            MicAudio = Flag(micAudio),
            MicAudioCallbacks = micAudio.GetValueOrDefault("samplesCallbacks") as int? ?? 0,
            MicAudioError = Text(micAudio.GetValueOrDefault("error") as string),
            Clip = Flag(clip),
            ClipDetail = Text(clip.GetValueOrDefault("detail") as string),
            ClipError = Text(clip.GetValueOrDefault("error") as string),
            AsrLocal = Flag(asr),
            AsrDetail = Text(asr.GetValueOrDefault("detail") as string),
            Loop = Flag(loop),
            UserInteractive = Environment.UserInteractive,
            Browser = Flag(browserProbe),
            UseGdiCapture = OsVersionGate.UseGdiCaptureSource,
            WebSocketOk = OsVersionGate.SupportsWebSocket,
            Mp4EncoderOk = ProbeMp4EncoderSupported(),
            History = Flag(historyProbe),
            HistoryDetail = Text(historyProbe.GetValueOrDefault("detail") as string),
            CloudAsrConfigured = IsCloudAsrConfigured()
        };

        var (availableList, unavailableList, details) = BuildResultLists(BuildCapabilityMap(sig));

        var ffInner = tools.TryGetValue("ffmpeg", out var ffi) && ffi is Dictionary<string, object?> fid ? fid : FailInner("ffmpeg 探测超时");
        var fpInner = tools.TryGetValue("ffprobe", out var fpi) && fpi is Dictionary<string, object?> fpd ? fpd : FailInner("ffprobe 探测超时");

        return new Dictionary<string, object?>
        {
            ["cliVersion"] = BuildInfo.Version,
            ["platform"] = "windows",
            ["operatingSystem"] = Environment.OSVersion.VersionString,
            ["osVersionNumber"] = OsVersionGate.Current.ToString(),
            ["operatingSystemReal"] = OsVersionGate.FriendlyName(OsVersionGate.Current),
            ["runtimeDescription"] = RuntimeInformation.FrameworkDescription,
            ["distribution"] = BuildInfo.Distribution,
            ["videoFrameSource"] = OsVersionGate.UseGdiCaptureSource ? "gdi" : "wgc",
            ["architecture"] = RuntimeInformation.OSArchitecture.ToString(),
            ["displayCount"] = Screen.AllScreens.Length,
            ["networkRequired"] = false,
            ["offlineCapable"] = true,
            ["capabilities"] = CodeCapabilities,
            ["availableCapabilities"] = availableList,
            ["unavailableCapabilities"] = unavailableList,
            ["capabilityDetails"] = details,
            ["probes"] = new Dictionary<string, object?>
            {
                ["screenGdi"] = screen,
                ["wgc"] = wgc,
                ["gdiPlusDraw"] = draw,
                ["pngEncode"] = png,
                ["jpegEncode"] = jpeg,
                ["ocr"] = ocr,
                ["ffmpeg"] = ffInner,
                ["ffprobe"] = fpInner,
                ["systemAudio"] = sysAudio,
                ["microphoneAudio"] = micAudio,
                ["clipboard"] = clip,
                ["windowsSpeechAsr"] = asr,
                ["browser"] = browserProbe,
                ["desktop"] = new Dictionary<string, object?> { ["ok"] = sig.UserInteractive, ["userInteractive"] = sig.UserInteractive, ["displayCount"] = Screen.AllScreens.Length },
                ["loopback"] = loop,
                ["localStorage"] = historyProbe
            },
            ["probeDurationMs"] = (int)totalTimer.ElapsedMilliseconds,
            ["mediaTools"] = new Dictionary<string, object?>
            {
                ["available"] = sig.Ffmpeg && sig.Ffprobe,
                ["ffmpeg"] = Text(tools.GetValueOrDefault("ffmpegPath") as string),
                ["ffprobe"] = Text(tools.GetValueOrDefault("ffprobePath") as string),
                ["version"] = Text(tools.GetValueOrDefault("ffmpegVersion") as string),
                ["ffprobeVersion"] = Text(tools.GetValueOrDefault("ffprobeVersion") as string)
            },
            ["notes"] = new[]
            {
                "本机处理；云端模型仅在显式配置后使用",
                "capabilities 为代码级支持清单（保留向后兼容）；Agent 判断本机此刻可用性请读 availableCapabilities（附 capabilityDetails.reason 与 probes 实测证据）",
                "动态探针不改写剪贴板、不往历史目录写文件；WGC 与 WASAPI 音频做真实可用性/启停探测，30 分钟长录制与完整萃取不在 doctor 内重跑"
            }
        };
    }

    public sealed class ProbeSignals
    {
        public bool ScreenGdi { get; set; }
        public bool Wgc { get; set; }
        public bool Draw { get; set; }
        public bool Png { get; set; }
        public bool Jpeg { get; set; }
        public bool Ocr { get; set; }
        public string OcrLanguage { get; set; } = "";
        public string OcrError { get; set; } = "";
        public bool Ffmpeg { get; set; }
        public bool Ffprobe { get; set; }
        public bool SysAudio { get; set; }
        public int SysAudioCallbacks { get; set; }
        public string SysAudioError { get; set; } = "";
        public bool MicAudio { get; set; }
        public int MicAudioCallbacks { get; set; }
        public string MicAudioError { get; set; } = "";
        public bool Clip { get; set; }
        public string ClipDetail { get; set; } = "";
        public string ClipError { get; set; } = "";
        public bool AsrLocal { get; set; }
        public string AsrDetail { get; set; } = "";
        public bool Loop { get; set; }
        public bool UserInteractive { get; set; } = true;
        public bool Browser { get; set; }
        public bool History { get; set; }
        public string HistoryDetail { get; set; } = "";
        public bool CloudAsrConfigured { get; set; }
        public bool UseGdiCapture { get; set; }
        public bool WebSocketOk { get; set; } = true;
        public bool Mp4EncoderOk { get; set; } = true;

        public static ProbeSignals AllTrue() => new()
        {
            ScreenGdi = true, Wgc = true, Draw = true, Png = true, Jpeg = true, Ocr = true, OcrLanguage = "zh-Hans-CN",
            Ffmpeg = true, Ffprobe = true, SysAudio = true, SysAudioCallbacks = 20, MicAudio = true, MicAudioCallbacks = 20,
            Clip = true, ClipDetail = "ok", AsrLocal = true, AsrDetail = "zh-CN ok", Loop = true, UserInteractive = true,
            Browser = true, History = true, HistoryDetail = "storage ok", CloudAsrConfigured = false
        };
    }

    public static (string[] Available, string[] Unavailable, Dictionary<string, object?> Details) BuildResultLists(
        Dictionary<string, (bool Ok, string Reason, string[] Evidence)> map)
    {
        var available = CodeCapabilities.Where(c => map[c].Ok).ToArray();
        var unavailable = CodeCapabilities.Where(c => !map[c].Ok).ToArray();
        var details = new Dictionary<string, object?>();
        foreach (var cap in CodeCapabilities)
        {
            var (ok, reason, evidence) = map[cap];
            details[cap] = new Dictionary<string, object?> { ["available"] = ok, ["reason"] = reason, ["evidence"] = evidence };
        }
        return (available, unavailable, details);
    }

    public static IReadOnlyList<string> ComputeAvailableForSignals(ProbeSignals s) => BuildCapabilityMap(s)
        .Where(kv => kv.Value.Ok).Select(kv => kv.Key).ToList();

    public static Dictionary<string, (bool Ok, string Reason, string[] Evidence)> BuildCapabilityMap(ProbeSignals s)
    {
        var screenOk = s.ScreenGdi;
        var wgcOk = s.Wgc;
        var gdiRecordMode = s.UseGdiCapture;
        var recordFrameOk = gdiRecordMode ? (s.ScreenGdi && s.UserInteractive) : wgcOk;
        var mp4Ok = gdiRecordMode ? (recordFrameOk && s.Mp4EncoderOk) : wgcOk;
        var gifOk = gdiRecordMode ? (recordFrameOk && s.Draw) : wgcOk;
        var wsOk = s.WebSocketOk;
        var drawOk = s.Draw;
        var pngOk = s.Png;
        var jpegOk = s.Jpeg;
        var ocrOk = s.Ocr;
        var ffmpegOk = s.Ffmpeg;
        var ffprobeOk = s.Ffprobe;
        var sysAudioOk = s.SysAudio;
        var micAudioOk = s.MicAudio;
        var clipOk = s.Clip;
        var asrLocalOk = s.AsrLocal;
        var loopOk = s.Loop;
        var userInteractive = s.UserInteractive;
        var browserOk = s.Browser;
        var historyOk = s.History;
        var ingestAsrOk = s.CloudAsrConfigured || asrLocalOk;
        var ingestAsrReason = s.CloudAsrConfigured
            ? "按环境变量配置了云端 OpenAI 兼容 ASR（未做联网鉴权）；本地 zh-CN System.Speech 状态另见 probes.windowsSpeechAsr"
            : $"使用本地 zh-CN System.Speech 识别器（探测可用={asrLocalOk}）";

        return new Dictionary<string, (bool Ok, string Reason, string[] Evidence)>
        {
            ["fullscreen"] = (screenOk, $"GDI 真实抓取 16×16 屏幕内存图{(screenOk ? "成功" : "失败")}（不写磁盘）", new[] { "probes.screenGdi" }),
            ["window"] = (userInteractive && screenOk, $"桌面交互会话={userInteractive}，GDI 抓屏可用={screenOk}（PrintWindow 对最小化窗口会拒绝）", new[] { "probes.screenGdi", "probes.desktop" }),
            ["area"] = (screenOk, "区域截图底层走 CaptureRegion（GDI），以本轮真实抓屏探针结果为准", new[] { "probes.screenGdi" }),
            ["text"] = (drawOk, "内存位图上真实执行 DrawString 绘制文本探针", new[] { "probes.gdiPlusDraw" }),
            ["arrow"] = (drawOk, "内存位图上真实执行 DrawLine 绘制箭头探针", new[] { "probes.gdiPlusDraw" }),
            ["png"] = (pngOk, "内存 Bitmap 真实编码 PNG 到内存流探针", new[] { "probes.pngEncode" }),
            ["jpeg"] = (jpegOk, "内存 Bitmap 经 JPEG Codec 真实编码到内存流探针", new[] { "probes.jpegEncode" }),
            ["history"] = (historyOk, s.HistoryDetail, new[] { "probes.localStorage" }),
            ["ocr"] = (ocrOk, ocrOk ? $"本机 OCR 引擎真实识别内存测试图成功（语言 {s.OcrLanguage}）" : $"OCR 引擎不可用或识别失败：{s.OcrError}", new[] { "probes.ocr" }),
            ["scroll"] = (screenOk && userInteractive, $"固定选区抓屏可用={screenOk}、交互桌面会话={userInteractive}；双模式 GUI 与自适应步长非交互共用同一抓屏底层", new[] { "probes.screenGdi", "probes.desktop" }),
            ["table-shot"] = (drawOk && pngOk, $"分带渲染底层为纯 GDI+（绘制={drawOk}、PNG 编码={pngOk}）；--input 纯文件输入不依赖剪贴板；--clipboard 当前剪贴板可读探测={clipOk}（{(string.IsNullOrEmpty(s.ClipDetail) ? s.ClipError : s.ClipDetail)}）", new[] { "probes.gdiPlusDraw", "probes.pngEncode", "probes.clipboard" }),
            ["record"] = (recordFrameOk, gdiRecordMode ? $"ScreenRecorder 使用 GDI 定时抓帧兼容模式（非 WGC），GDI 抓屏可用={screenOk}、交互会话={userInteractive}（未在 doctor 中录制完整视频）" : $"ScreenRecorder 使用 Windows.Graphics.Capture，IsSupported() 实测={wgcOk}（未在 doctor 中录制完整视频）", new[] { gdiRecordMode ? "probes.screenGdi" : "probes.wgc" }),
            ["mp4"] = (mp4Ok, gdiRecordMode ? $"MP4 画面源为 GDI 定时抓帧（兼容 Win7/8.1/早期 Win10），抓屏可用={screenOk}、H.264 编码器可用={s.Mp4EncoderOk}；有声 MP4 另看 system-audio / microphone-audio" : $"MP4 画面源为 WGC（IsSupported={wgcOk}），编码用 Windows 内置 Media Foundation H.264；有声 MP4 另看 system-audio / microphone-audio", new[] { gdiRecordMode ? "probes.screenGdi" : "probes.wgc" }),
            ["gif"] = (gifOk, gdiRecordMode ? $"GIF 帧源为 GDI 定时抓帧（可用={recordFrameOk}），编码用内置纯托管 GIF89a/LZW（绘制={drawOk}）" : $"GIF 帧源同为 ScreenRecorder/WGC（IsSupported={wgcOk}），编码用内置 GIF89a/LZW", new[] { gdiRecordMode ? "probes.screenGdi" : "probes.wgc" }),
            ["clipboard"] = (clipOk, clipOk ? "Win32 OpenClipboard/CloseClipboard 开关探测成功（未读写剪贴板内容）" : $"剪贴板暂不可打开：{s.ClipError}", new[] { "probes.clipboard" }),
            ["gui-ocr"] = (ocrOk && drawOk, $"编辑器内嵌 OCR 依赖 OCR 引擎（可用={ocrOk}）与 GDI+ 显示（可用={drawOk}）", new[] { "probes.ocr", "probes.gdiPlusDraw" }),
            ["hotkeys"] = (userInteractive, $"桌面交互会话={userInteractive}；具体组合键是否被其他进程占用需在 RegisterHotKey 时确定", new[] { "probes.desktop" }),
            ["media-history"] = (historyOk, s.HistoryDetail, new[] { "probes.localStorage" }),
            ["system-audio"] = (sysAudioOk, sysAudioOk ? $"WASAPI 系统声回环采集流真实启动运行约 220ms 后停止成功（样本回调 {s.SysAudioCallbacks} 次）" : $"WASAPI 系统声采集启动失败：{s.SysAudioError}", new[] { "probes.systemAudio" }),
            ["microphone-audio"] = (micAudioOk, micAudioOk ? $"WASAPI 麦克风采集流真实启动运行约 220ms 后停止成功（样本回调 {s.MicAudioCallbacks} 次）" : $"WASAPI 麦克风采集启动失败：{s.MicAudioError}", new[] { "probes.microphoneAudio" }),
            ["audio-mix"] = (sysAudioOk && micAudioOk, $"混音需同时开启系统声与麦克风两路 WASAPI（system={sysAudioOk}, mic={micAudioOk}）", new[] { "probes.systemAudio", "probes.microphoneAudio" }),
            ["aac"] = (sysAudioOk || micAudioOk, $"AAC 在 Mp4Sink 录制时编码（需至少一路音频可采集：system={sysAudioOk}, mic={micAudioOk}；doctor 不编码完整 AAC 文件）", new[] { "probes.systemAudio", "probes.microphoneAudio" }),
            ["video-ingest"] = (ffmpegOk && ffprobeOk && ingestAsrOk, $"ffmpeg 与 ffprobe 均实测 -version 通过（{ffmpegOk}/{ffprobeOk}）；转写提供方：{ingestAsrReason}", new[] { "probes.ffmpeg", "probes.ffprobe", "probes.windowsSpeechAsr" }),
            ["standard-extraction"] = (ffmpegOk && ffprobeOk && ingestAsrOk, $"standard 萃取依赖 ffmpeg/ffprobe 与转写（{ingestAsrReason}）；OCR 异常在萃取中降级不阻断；doctor 不做完整萃取", new[] { "probes.ffmpeg", "probes.ffprobe", "probes.windowsSpeechAsr", "probes.ocr" }),
            ["deep-extraction"] = (ffmpegOk && ffprobeOk && ingestAsrOk, $"deep 萃取依赖 ffmpeg/ffprobe、转写（{ingestAsrReason}）及本地图像分析；doctor 不做完整萃取", new[] { "probes.ffmpeg", "probes.ffprobe", "probes.windowsSpeechAsr" }),
            ["windows-speech-asr"] = (asrLocalOk, s.AsrDetail, new[] { "probes.windowsSpeechAsr" }),
            ["html5-playback"] = (browserOk && wgcOk && sysAudioOk && ffmpegOk && wsOk, $"URL 播放源需要 Chrome/Edge（找到={browserOk}）+ WGC 窗口录制（{wgcOk}）+ 系统声音轨（{sysAudioOk}）+ ffmpeg 分段合并/抽音频（{ffmpegOk}）+ .NET WebSocket 支持（{wsOk}，Win7 不支持）", new[] { "probes.browser", "probes.wgc", "probes.systemAudio", "probes.ffmpeg" }),
            ["long-record-30m"] = (wgcOk && sysAudioOk && historyOk, $"30 分钟分段录制底层依赖 WGC（{wgcOk}）、系统声 WASAPI（{sysAudioOk}）与本地存储可写（{historyOk}）；doctor 不真跑 30 分钟，时长实测依据见 README 历史记录", new[] { "probes.wgc", "probes.systemAudio", "probes.localStorage" }),
            ["local-api"] = (loopOk, $"本地回环 TCP 端口绑定/释放实测成功={loopOk}；serve 启动还需设置 SNAPFLOW_API_TOKEN 环境变量", new[] { "probes.loopback" }),
            ["knowledge-search"] = (historyOk, "纯本地文件检索，不依赖网络或外部进程；本地文件系统可读写探测=" + historyOk, new[] { "probes.localStorage" })
        };
    }

    private static bool Flag(Dictionary<string, object?> d, string key = "ok") =>
        d.TryGetValue(key, out var v) && v is bool b && b;

    private static Dictionary<string, object?> FailInner(string msg) =>
        new() { ["ok"] = false, ["error"] = msg };

    private static bool IsCloudAsrConfigured()
    {
        var p = Environment.GetEnvironmentVariable("SNAPFLOW_ASR_PROVIDER");
        return p == "openai" || (p is null && !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("SNAPFLOW_ASR_API_KEY")));
    }

    private static Task<Dictionary<string, object?>> RunBounded(Func<Dictionary<string, object?>> fn, string name, int timeoutMs = 8000) =>
        RunBoundedAsync(() => Task.Run(fn), name, timeoutMs);

    private static async Task<Dictionary<string, object?>> RunBoundedAsync(Func<Task<Dictionary<string, object?>>> fn, string name, int timeoutMs)
    {
        try
        {
            var task = fn();
            var done = await Task.WhenAny(task, Task.Delay(timeoutMs));
            if (done != task)
                return new Dictionary<string, object?> { ["ok"] = false, ["error"] = $"{name} 探测超过 {timeoutMs}ms 超时", ["timedOut"] = true };
            return await task;
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["error"] = $"{name} 探测异常：{ex.GetBaseException().Message}" };
        }
    }

    private static Dictionary<string, object?> ProbeScreenGdi()
    {
        var sw = Stopwatch.StartNew();
        try
        {
            using var bmp = new CaptureService().CaptureRegion(new Rectangle(0, 0, 16, 16));
            return new Dictionary<string, object?> { ["ok"] = bmp.Width == 16 && bmp.Height == 16, ["width"] = bmp.Width, ["height"] = bmp.Height, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["error"] = ex.Message, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
    }

    private static Dictionary<string, object?> ProbeWgc()
    {
        var sw = Stopwatch.StartNew();
#if NETFRAMEWORK
        return new Dictionary<string, object?> { ["ok"] = false, ["isSupported"] = false, ["reason"] = "net48 Legacy 不使用 WGC（Windows.Graphics.Capture 需 Win10 1809+），录屏帧源为 GDI 定时抓帧", ["ms"] = (int)sw.ElapsedMilliseconds };
#else
        try
        {
            var supported = OsVersionGate.SupportsWgc && global::Windows.Graphics.Capture.GraphicsCaptureSession.IsSupported();
            return new Dictionary<string, object?> { ["ok"] = supported, ["isSupported"] = supported, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["error"] = ex.Message, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
#endif
    }

    private static Dictionary<string, object?> ProbeGdiDraw()
    {
        var sw = Stopwatch.StartNew();
        try
        {
            using var bmp = new Bitmap(64, 32, PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(bmp))
            {
                g.Clear(Color.White);
                using var pen = new Pen(Color.Black, 2f);
                g.DrawLine(pen, 2, 2, 60, 28);
                using var font = new Font("Microsoft YaHei UI", 10f, GraphicsUnit.Pixel);
                g.DrawString("12", font, Brushes.Black, 4f, 4f);
            }
            return new Dictionary<string, object?> { ["ok"] = true, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["error"] = ex.Message, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
    }

    private static Dictionary<string, object?> ProbeImageEncode(bool png)
    {
        var sw = Stopwatch.StartNew();
        try
        {
            using var bmp = new Bitmap(32, 16, PixelFormat.Format32bppArgb);
            using (var g = Graphics.FromImage(bmp)) g.Clear(Color.CornflowerBlue);
            using var ms = new MemoryStream();
            if (png)
            {
                bmp.Save(ms, ImageFormat.Png);
            }
            else
            {
                var codec = ImageCodecInfo.GetImageEncoders().First(i => i.FormatID == ImageFormat.Jpeg.Guid);
                using var p = new EncoderParameters(1);
                p.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 90L);
                bmp.Save(ms, codec, p);
            }
            return new Dictionary<string, object?> { ["ok"] = ms.Length > 32, ["bytes"] = ms.Length, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["error"] = ex.Message, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
    }

    private static Task<Dictionary<string, object?>> ProbeOcrAsync() => OcrService.ProbeEngineAsync();

    private static async Task<Dictionary<string, object?>> ProbeMediaToolsAsync()
    {
        async Task<Dictionary<string, object?>> ProbeOne(string label, string? path)
        {
            var sw = Stopwatch.StartNew();
            if (string.IsNullOrWhiteSpace(path))
                return new Dictionary<string, object?> { ["ok"] = false, ["path"] = "", ["error"] = $"未在 SNAPFLOW_FFMPEG_DIR 或 PATH 找到 {label}", ["ms"] = 0 };
            try
            {
                var r = await ExternalProcess.RunAsync(path!, new[] { "-version" }, TimeSpan.FromSeconds(5), CancellationToken.None);
                var firstLine = r.StandardOutput.Split('\n').FirstOrDefault()?.Trim() ?? "";
                return new Dictionary<string, object?> { ["ok"] = r.ExitCode == 0 && firstLine.Length > 0, ["path"] = path, ["versionFirstLine"] = firstLine, ["exitCode"] = r.ExitCode, ["ms"] = (int)sw.ElapsedMilliseconds };
            }
            catch (Exception ex)
            {
                return new Dictionary<string, object?> { ["ok"] = false, ["path"] = path, ["error"] = ex.Message, ["ms"] = (int)sw.ElapsedMilliseconds };
            }
        }

        string? ffmpegPath = null, ffprobePath = null;
        try
        {
            var t = new FfmpegMediaService().Discover();
            ffmpegPath = t.Ffmpeg;
            ffprobePath = t.Ffprobe;
        }
        catch { }

        var ffTask = ProbeOne("ffmpeg.exe", ffmpegPath);
        var fpTask = ProbeOne("ffprobe.exe", ffprobePath);
        await Task.WhenAll(ffTask, fpTask);
        return new Dictionary<string, object?>
        {
            ["ffmpegOk"] = Flag(ffTask.Result),
            ["ffprobeOk"] = Flag(fpTask.Result),
            ["ffmpegPath"] = ffTask.Result.GetValueOrDefault("path") as string,
            ["ffprobePath"] = fpTask.Result.GetValueOrDefault("path") as string,
            ["ffmpegVersion"] = ffTask.Result.GetValueOrDefault("versionFirstLine") as string,
            ["ffprobeVersion"] = fpTask.Result.GetValueOrDefault("versionFirstLine") as string,
            ["ffmpeg"] = ffTask.Result,
            ["ffprobe"] = fpTask.Result
        };
    }

    private static Dictionary<string, object?> ProbeAudioSync(RecordingAudioMode mode)
    {
        var sw = Stopwatch.StartNew();
        var callbacks = 0;
        Exception? failure = null;
        using var src = new WasapiAudioSource(() => TimeSpan.Zero);
        src.SamplesReady += _ => Interlocked.Increment(ref callbacks);
        src.CaptureFailed += ex => failure = ex;
        try
        {
            src.StartAsync(mode).GetAwaiter().GetResult();
            Thread.Sleep(220);
            if (failure is not null) throw failure;
            return new Dictionary<string, object?> { ["ok"] = true, ["samplesCallbacks"] = callbacks, ["ms"] = (int)sw.ElapsedMilliseconds, ["probeKind"] = "wasapi-real-start-run-stop" };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["error"] = ex.GetBaseException().Message, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
        finally
        {
            try { src.StopAsync().GetAwaiter().GetResult(); } catch { }
        }
    }

    private static Dictionary<string, object?> ProbeClipboard()
    {
        var sw = Stopwatch.StartNew();
        var win = new NativeWindow();
        win.CreateHandle(new CreateParams { Caption = "SnapFlowDoctorClipboardProbe" });
        var hwnd = win.Handle;
        try
        {
            for (var i = 0; i < 5; i++)
            {
                if (OpenClipboard(hwnd))
                {
                    try
                    {
                        return new Dictionary<string, object?> { ["ok"] = true, ["ms"] = (int)sw.ElapsedMilliseconds, ["detail"] = "OpenClipboard（独立窗口句柄）成功并已关闭，未读写剪贴板内容" };
                    }
                    finally { CloseClipboard(); }
                }
                Thread.Sleep(30);
            }
            return new Dictionary<string, object?> { ["ok"] = false, ["error"] = "OpenClipboard 在 5 次重试后仍失败（剪贴板被其他进程独占）", ["ms"] = (int)sw.ElapsedMilliseconds };
        }
        finally
        {
            if (win.Handle != IntPtr.Zero) win.DestroyHandle();
        }
    }

    private static async Task<Dictionary<string, object?>> ProbeWindowsSpeechAsrAsync()
    {
        var sw = Stopwatch.StartNew();
#if NETFRAMEWORK
        const string script = "$ErrorActionPreference='Stop'; [Console]::OutputEncoding=[System.Text.Encoding]::UTF8; Add-Type -AssemblyName System.Speech; $list=@([System.Speech.Recognition.SpeechRecognitionEngine]::InstalledRecognizers() | ForEach-Object { $_.Culture.Name }); $list -join '|'";
#else
        const string script = "$ErrorActionPreference='Stop'; [Console]::OutputEncoding=[System.Text.Encoding]::UTF8; Add-Type -AssemblyName System.Speech; $list=@([System.Speech.Recognition.SpeechRecognitionEngine]::InstalledRecognizers() | ForEach-Object { $_.Culture.Name }); ConvertTo-Json -Compress -InputObject $list";
#endif
        var encoded = Convert.ToBase64String(Encoding.Unicode.GetBytes(script));
        try
        {
            var r = await ExternalProcess.RunAsync("powershell.exe", new[] { "-NoProfile", "-NonInteractive", "-EncodedCommand", encoded }, TimeSpan.FromSeconds(12), CancellationToken.None);
            var raw = r.StandardOutput.Trim();
            var installed = new List<string>();
#if NETFRAMEWORK
            if (!string.IsNullOrWhiteSpace(raw))
                installed.AddRange(raw.Split(new[] { '|' }, StringSplitOptions.RemoveEmptyEntries).Select(x => x.Trim()).Where(x => x.Length > 0));
#else
            if (raw.StartsWith('[') || raw.StartsWith('"'))
            {
                using var doc = JsonDocument.Parse(raw);
                var arr = doc.RootElement;
                if (arr.ValueKind == JsonValueKind.Array) foreach (var el in arr.EnumerateArray()) installed.Add(el.GetString() ?? "");
                else if (arr.ValueKind == JsonValueKind.String) installed.Add(arr.GetString() ?? "");
            }
#endif
            var zh = installed.Any(x => x.StartsWith("zh-CN", StringComparison.OrdinalIgnoreCase));
            var ok = r.ExitCode == 0 && zh;
            return new Dictionary<string, object?>
            {
                ["ok"] = ok,
                ["powershellAvailable"] = true,
                ["zhCnInstalled"] = zh,
                ["installedLanguages"] = installed,
                ["exitCode"] = r.ExitCode,
                ["detail"] = zh ? "已安装 zh-CN System.Speech 识别器（PowerShell System.Speech 实测加载成功）" : (r.ExitCode != 0 ? r.StandardError.Trim() : $"已安装识别器为 [{string.Join(",", installed)}]，未找到 zh-CN"),
                ["ms"] = (int)sw.ElapsedMilliseconds
            };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["powershellAvailable"] = false, ["zhCnInstalled"] = false, ["installedLanguages"] = Array.Empty<string>(), ["detail"] = ex.Message, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
    }

    private static Dictionary<string, object?> ProbeBrowserExecutable()
    {
        var candidates = new List<string>
        {
            @"C:\Program Files\Google\Chrome\Application\chrome.exe",
            @"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
            @"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
            @"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Google", "Chrome", "Application", "chrome.exe"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Microsoft", "Edge", "Application", "msedge.exe")
        };
        var found = candidates.FirstOrDefault(File.Exists);
        return new Dictionary<string, object?> { ["ok"] = found is not null, ["path"] = found ?? "", ["name"] = found is null ? "" : Path.GetFileName(found) };
    }

    private static Dictionary<string, object?> ProbeLoopback()
    {
        var sw = Stopwatch.StartNew();
        try
        {
            var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            var port = ((IPEndPoint)listener.LocalEndpoint).Port;
            listener.Stop();
            return new Dictionary<string, object?> { ["ok"] = port > 0, ["testedPort"] = port, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["error"] = ex.Message, ["ms"] = (int)sw.ElapsedMilliseconds };
        }
    }

    private static Dictionary<string, object?> ProbeLocalStorage()
    {
        var tempFile = Path.Combine(Path.GetTempPath(), $".snapflow-doctor-{Guid.NewGuid():N}.tmp");
        try
        {
            var baseDir = Environment.GetEnvironmentVariable("SNAPFLOW_HOME");
            var snapBase = string.IsNullOrWhiteSpace(baseDir)
                ? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SnapFlow")
                : baseDir;
            var existing = snapBase;
            while (!Directory.Exists(existing))
            {
                var parent = Path.GetDirectoryName(existing);
                if (string.IsNullOrWhiteSpace(parent)) break;
                existing = parent;
            }
            Directory.EnumerateFileSystemEntries(existing).Take(1).ToList();
            File.WriteAllBytes(tempFile, new byte[] { 1, 2, 3 });
            var len = new FileInfo(tempFile).Length;
            return new Dictionary<string, object?> { ["ok"] = len == 3, ["snapflowBaseDir"] = snapBase, ["tempDirWritable"] = true, ["detail"] = "临时目录真实写入/读取/删除 3 字节探针通过，本地目录可枚举（未往 SnapFlow 历史目录写文件）" };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["error"] = ex.Message, ["detail"] = $"本地存储读写探测失败：{ex.Message}" };
        }
        finally
        {
            try { if (File.Exists(tempFile)) File.Delete(tempFile); } catch { }
        }
    }

    private static bool ProbeMp4EncoderSupported()
    {
#if NETFRAMEWORK
        try
        {
            var sys = Environment.SystemDirectory;
            return File.Exists(Path.Combine(sys, "mfplat.dll")) &&
                   File.Exists(Path.Combine(sys, "mfreadwrite.dll")) &&
                   File.Exists(Path.Combine(sys, "mfh264enc.dll"));
        }
        catch { return false; }
#else
        return true;
#endif
    }

    [DllImport("user32.dll", SetLastError = true)] private static extern bool OpenClipboard(IntPtr hWndNewOwner);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool CloseClipboard();
    [DllImport("user32.dll")] private static extern IntPtr GetDesktopWindow();
}
