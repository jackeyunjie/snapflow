using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace SnapFlow.Windows;

public static class AgentCLI
{
    private const string Version = "0.3.0-preview.1";
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DictionaryKeyPolicy = JsonNamingPolicy.CamelCase
    };

    public static async Task<int> Run(string[] args)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        try
        {
            var options = Parse(args);
            if (options.Flags.Contains("--version") || options.Command == "version")
                return Success("version", new { cliVersion = Version, appVersion = Version, platform = "windows" });
            if (options.Flags.Contains("--help") || options.Command is "help" or "")
                return Success("help", new { help = Help });
            switch (options.Command)
            {
                case "doctor":
                    RequirePositionals(options, 1);
                    return Success("doctor", new
                    {
                        cliVersion = Version,
                        platform = "windows",
                        operatingSystem = Environment.OSVersion.VersionString,
                        architecture = RuntimeInformation.OSArchitecture.ToString(),
                        displayCount = Screen.AllScreens.Length,
                        networkRequired = false,
                        offlineCapable = true,
                        capabilities = new[] { "fullscreen", "window", "area", "text", "arrow", "png", "jpeg", "history", "ocr", "scroll", "table-shot", "record", "mp4", "gif", "clipboard", "gui-ocr", "hotkeys", "media-history", "system-audio", "microphone-audio", "audio-mix", "aac", "video-ingest", "standard-extraction", "deep-extraction", "windows-speech-asr", "html5-playback", "long-record-30m", "local-api", "knowledge-search" },
                        mediaTools = MediaToolsStatus(),
                        notes = new[] { "本机处理；云端模型仅在显式配置后使用", "长录制已实测 30 分钟；60/120 分钟、真实内容平台和 2× 本地 ASR 质量仍待验收" }
                    });
                case "windows":
                    if (options.Positionals.Count > 2 || options.Positionals.Count == 2 && options.Positionals[1] != "list")
                        throw new CommandException("USAGE_ERROR", "用法：windows list --json", 2);
                    var windows = new CaptureService().ListWindows().Select(window => new
                    {
                        windowID = window.Id,
                        application = window.Application,
                        title = window.Title,
                        displayIndex = window.DisplayIndex,
                        frame = new { x = window.Frame.X, y = window.Frame.Y, width = window.Frame.Width, height = window.Frame.Height }
                    });
                    return Success("windows list", new { coordinateSpace = "pixels-top-left-global", items = windows });
                case "capture":
                    return Capture(options);
                case "ocr":
                    return await Ocr(options);
                case "table-shot":
                    return TableShot(options);
                case "scroll":
                    return await Scroll(options);
                case "record":
                    return await Record(options);
                case "ingest":
                    return await Ingest(options);
                case "jobs":
                    return await Jobs(options);
                case "kb":
                    return Knowledge(options);
                case "serve":
                    return await Serve(options);
                case "history":
                    RequirePositionals(options, 1);
                    return Success("history", new { items = new MediaHistory().List() });
                default:
                    throw new CommandException("USAGE_ERROR", $"未知命令：{options.Command}", 2);
            }
        }
        catch (IngestException error)
        {
            return Failure(error.Code, error.Message, error.ExitCode);
        }
        catch (RecordingException error)
        {
            return Failure(error.Code, error.Message, error.ExitCode);
        }
        catch (ScrollException error)
        {
            return Failure(error.Code, error.Message, error.ExitCode);
        }
        catch (OcrNoTextException error)
        {
            return Failure("NO_TEXT", error.Message, 7, error.OriginalWidth, error.OriginalHeight, error.Attempts);
        }
        catch (OcrException error)
        {
            return Failure(error.Code, error.Message, error.ExitCode);
        }
        catch (CommandException error)
        {
            return Failure(error.Code, error.Message, error.ExitCode);
        }
        catch (OutputExistsException error)
        {
            return Failure("OUTPUT_EXISTS", error.Message, 6);
        }
        catch (Exception error)
        {
            return Failure("CAPTURE_FAILED", error.Message, 3);
        }
    }

    private static int Knowledge(Options options)
    {
        if (options.Positionals.Count != 3 || options.Positionals[1] != "search")
            throw new CommandException("USAGE_ERROR", "用法：kb search <query> --root <知识包根目录> --json", 2);
        var root = Path.GetFullPath(Required(options, "--root"));
        return Success("kb search", new { items = new KnowledgeSearchService().Search(root, options.Positionals[2]) });
    }

    private static async Task<int> Serve(Options options)
    {
        RequirePositionals(options, 1);
        var token = Environment.GetEnvironmentVariable("SNAPFLOW_API_TOKEN");
        if (string.IsNullOrWhiteSpace(token)) throw new CommandException("INVALID_INPUT", "启动本地 API 前必须设置 SNAPFLOW_API_TOKEN。", 2);
        var port = OptionalInt(options, "--port", 8787, 1024, 65535);
        Console.WriteLine(JsonSerializer.Serialize(new { ok = true, command = "serve", result = new { url = $"http://127.0.0.1:{port}", status = "running" } }, JsonOptions));
        await new LocalApiServer(new IngestJobStore(), token, port).RunAsync(CancellationToken.None);
        return 0;
    }

    private static async Task<int> Ingest(Options options)
    {
        RequirePositionals(options, 1);
        var inputText = options.Values.GetValueOrDefault("--input");
        var url = options.Values.GetValueOrDefault("--url");
        if (string.IsNullOrWhiteSpace(inputText) == string.IsNullOrWhiteSpace(url))
            throw new CommandException("INVALID_INPUT", "--input 与 --url 必须且只能提供一个。", 2);
        if (url is not null && (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || uri.Scheme is not ("http" or "https")))
            throw new CommandException("INVALID_INPUT", "--url 必须是 http 或 https 链接。", 2);
        var depth = options.Values.GetValueOrDefault("--depth", "standard") switch
        {
            "standard" => ExtractionDepth.Standard,
            "deep" => ExtractionDepth.Deep,
            _ => throw new CommandException("INVALID_INPUT", "--depth 只支持 standard 或 deep。", 2)
        };
        var transcript = options.Values.GetValueOrDefault("--transcript", "none") switch
        {
            "none" => TranscriptMode.None,
            "full" => TranscriptMode.Full,
            _ => throw new CommandException("INVALID_INPUT", "--transcript 只支持 none 或 full。", 2)
        };
        var output = Path.GetFullPath(Required(options, "--output"));
        var input = inputText is null ? null : Path.GetFullPath(inputText);
        var acquisition = options.Values.GetValueOrDefault("--acquire", url is null ? "local" : "playback");
        if (acquisition != (url is null ? "local" : "playback"))
            throw new CommandException("INVALID_INPUT", "本地文件只支持 --acquire local；链接首版只支持 --acquire playback。", 2);
        if (!double.TryParse(options.Values.GetValueOrDefault("--playback-speed", "1"), NumberStyles.Float, CultureInfo.InvariantCulture, out var playbackSpeed) || playbackSpeed is not (1 or 1.5 or 2))
            throw new CommandException("INVALID_INPUT", "--playback-speed 只支持 1、1.5、2。", 2);
        var maxSourceMinutes = OptionalInt(options, "--max-source-minutes", 120, 1, 1440);
        var ingest = new IngestOptions(input, url, depth, transcript, output, options.Flags.Contains("--wait"), acquisition, playbackSpeed, maxSourceMinutes);
        if (options.Flags.Contains("--dry-run"))
            return Success("ingest", new { dryRun = true, input, url, outputPath = output, depth = depth.ToString().ToLowerInvariant(), transcript = transcript.ToString().ToLowerInvariant(), acquisition, playbackSpeed, maxSourceMinutes });
        if (input is not null && !File.Exists(input)) throw new IngestException("SOURCE_UNAVAILABLE", $"输入视频不存在：{input}", 4);
        var store = new IngestJobStore();
        if (!ingest.Wait)
        {
            var detachedJob = await store.CreateAsync(ingest, CancellationToken.None);
            StartDetachedIngest(ingest);
            return Success("ingest", detachedJob);
        }
        var job = await new IngestExecutionService(store).RunAsync(ingest, CancellationToken.None);
        return Success("ingest", job);
    }

    private static void StartDetachedIngest(IngestOptions ingest)
    {
        var start = new System.Diagnostics.ProcessStartInfo
        {
            FileName = Environment.ProcessPath ?? "dotnet",
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true
        };
        if (string.Equals(Path.GetFileNameWithoutExtension(start.FileName), "dotnet", StringComparison.OrdinalIgnoreCase))
            start.ArgumentList.Add(System.Reflection.Assembly.GetEntryAssembly()!.Location);
        start.ArgumentList.Add("ingest");
        start.ArgumentList.Add(ingest.Input is null ? "--url" : "--input");
        start.ArgumentList.Add(ingest.Input ?? ingest.Url!);
        start.ArgumentList.Add("--depth"); start.ArgumentList.Add(ingest.Depth.ToString().ToLowerInvariant());
        start.ArgumentList.Add("--transcript"); start.ArgumentList.Add(ingest.Transcript.ToString().ToLowerInvariant());
        start.ArgumentList.Add("--acquire"); start.ArgumentList.Add(ingest.Acquisition);
        start.ArgumentList.Add("--playback-speed"); start.ArgumentList.Add(ingest.PlaybackSpeed.ToString(CultureInfo.InvariantCulture));
        start.ArgumentList.Add("--max-source-minutes"); start.ArgumentList.Add(ingest.MaxSourceMinutes.ToString(CultureInfo.InvariantCulture));
        start.ArgumentList.Add("--output"); start.ArgumentList.Add(ingest.OutputPath);
        start.ArgumentList.Add("--wait"); start.ArgumentList.Add("--json");
        var process = System.Diagnostics.Process.Start(start) ?? throw new IngestException("EXTRACTION_FAILED", "无法启动后台萃取进程。", 5);
        _ = process.StandardOutput.ReadToEndAsync();
        _ = process.StandardError.ReadToEndAsync();
    }

    private static async Task<int> Jobs(Options options)
    {
        if (options.Positionals.Count != 3 || options.Positionals[1] is not ("status" or "result" or "cancel"))
            throw new CommandException("USAGE_ERROR", "用法：jobs status|result|cancel <job-id> --json", 2);
        var action = options.Positionals[1];
        var store = new IngestJobStore();
        var job = await store.GetAsync(options.Positionals[2]) ?? throw new IngestException("JOB_NOT_FOUND", "任务不存在。", 4);
        if (action == "cancel")
        {
            if (job.Status is IngestJobStatus.Completed or IngestJobStatus.Failed or IngestJobStatus.Cancelled)
                throw new IngestException("INVALID_INPUT", "任务已经结束，不能取消。", 2);
            job.Status = IngestJobStatus.Cancelled;
            job.ErrorCode = "CANCELLED";
            job.ErrorMessage = "用户取消任务。";
            await store.UpdateAsync(job, CancellationToken.None);
        }
        return Success($"jobs {action}", job);
    }

    private static async Task<int> Record(Options options)
    {
        RequirePositionals(options, 1);
        var formatText = Required(options, "--format");
        var format = formatText switch
        {
            "mp4" => RecordingFormat.Mp4,
            "gif" => RecordingFormat.Gif,
            _ => throw new CommandException("INVALID_INPUT", "--format 只支持 mp4 或 gif", 2)
        };
        var output = Path.GetFullPath(Required(options, "--output"));
        var region = ParseRectangle(options.Values.GetValueOrDefault("--rect"));
        if (region is not null && options.Values.ContainsKey("--display"))
            throw new CommandException("INVALID_INPUT", "--rect 与 --display 只能二选一", 2);
        var display = OptionalInt(options, "--display", 0, 0, Screen.AllScreens.Length - 1);
        var fps = OptionalInt(options, "--fps", 12, 1, 30);
        var maxWidth = OptionalInt(options, "--max-width", 960, 160, 1920);
        var audioMode = options.Values.GetValueOrDefault("--audio", "none") switch
        {
            "none" => RecordingAudioMode.None,
            "system" => RecordingAudioMode.System,
            "microphone" => RecordingAudioMode.Microphone,
            "mix" => RecordingAudioMode.Mix,
            _ => throw new CommandException("INVALID_INPUT", "--audio 只支持 none、system、microphone、mix", 2)
        };
        var durationMinutesText = options.Values.GetValueOrDefault("--duration-minutes");
        if (durationMinutesText is not null && options.Values.ContainsKey("--duration"))
            throw new CommandException("INVALID_INPUT", "--duration 与 --duration-minutes 只能二选一", 2);
        var configuredMaximum = int.TryParse(Environment.GetEnvironmentVariable("SNAPFLOW_MAX_RECORD_MINUTES"), out var maximumMinutes)
            ? Math.Clamp(maximumMinutes, 1, 1440) : 120;
        var longRecording = durationMinutesText is not null;
        int duration;
        if (longRecording)
        {
            if (!int.TryParse(durationMinutesText, NumberStyles.Integer, CultureInfo.InvariantCulture, out var minutes) || minutes < 1 || minutes > configuredMaximum)
                throw new CommandException("INVALID_INPUT", $"--duration-minutes 必须为 1–{configuredMaximum} 分钟", 2);
            if (format != RecordingFormat.Mp4) throw new CommandException("INVALID_INPUT", "分钟级长录制只支持 MP4。", 2);
            duration = minutes * 60;
        }
        else if (!int.TryParse(Required(options, "--duration"), NumberStyles.Integer, CultureInfo.InvariantCulture, out duration) || duration is < 1 or > 120)
            throw new CommandException("INVALID_INPUT", "--duration 必须为 1–120 秒", 2);
        var recordingOptions = new RecordingOptions(format, region, display, fps, maxWidth, !options.Flags.Contains("--hide-cursor"), duration, audioMode);
        RecordingOptionsValidator.Validate(recordingOptions);
        var mediaOutput = new MediaOutput(output, RecordingOptionsValidator.Extension(format), options.Flags.Contains("--overwrite"));
        if (options.Flags.Contains("--dry-run"))
            return Success("record", new { dryRun = true, format = formatText, outputPath = output, duration, durationMinutes = longRecording ? duration / 60 : (int?)null, fps, maxWidth, audio = audioMode.ToString().ToLowerInvariant() });
        if (longRecording)
        {
            using var segmented = new SegmentedRecordingService();
            await segmented.StartAsync(recordingOptions, output, options.Flags.Contains("--overwrite"));
            return Success("record", await segmented.Completion);
        }
        using var recorder = new ScreenRecorder();
        await recorder.StartAsync(recordingOptions, output, options.Flags.Contains("--overwrite"));
        var descriptor = await recorder.Completion;
        return Success("record", descriptor);
    }

    private static async Task<int> Scroll(Options options)
    {
        RequirePositionals(options, 1);
        var output = Path.GetFullPath(Required(options, "--output"));
        ValidateOutput(output, options.Flags.Contains("--overwrite"));
        var region = ParseRectangle(options.Values.GetValueOrDefault("--rect"));
        if (region is null) throw new CommandException("INVALID_INPUT", "滚动截图必须提供 --rect x,y,width,height", 2);
        var nonInteractive = options.Flags.Contains("--non-interactive");
        var automatic = options.Flags.Contains("--automatic");
        if (nonInteractive && !automatic) throw new CommandException("USAGE_ERROR", "非交互滚动截图必须同时提供 --automatic", 2);
        if (options.Flags.Contains("--dry-run"))
            return Success("scroll", new { dryRun = true, outputPath = output, automatic, nonInteractive });
        using var controller = new ScrollCaptureController { EnableKeyboardHook = false };
        using var result = await controller.CaptureAsync(region.Value, automatic, !nonInteractive);
        if (result is null) throw new CommandException("CANCELLED", "滚动截图已取消", 4);
        var descriptor = ImageOutput.Save(result.Image, output, options.Flags.Contains("--overwrite"));
        return Success("scroll", new
        {
            path = descriptor.Path,
            bytes = descriptor.Bytes,
            pixelWidth = descriptor.PixelWidth,
            pixelHeight = descriptor.PixelHeight,
            frameCount = result.FrameCount,
            duration = result.Duration,
            sha256 = descriptor.Sha256
        });
    }

    private static async Task<int> Ocr(Options options)
    {
        RequirePositionals(options, 2);
        var input = Path.GetFullPath(options.Positionals[1]);
        var report = await OcrService.RecognizeAsync(input);
        return Success("ocr", new
        {
            path = input,
            text = report.Text,
            characters = report.Text.Length,
            originalWidth = report.OriginalWidth,
            originalHeight = report.OriginalHeight,
            selectedStrategy = report.SelectedStrategy,
            attempts = report.Attempts
        });
    }

    private static int Capture(Options options)
    {
        RequirePositionals(options, 1);
        var mode = Required(options, "--mode");
        if (mode is not ("fullscreen" or "window" or "area"))
            throw new CommandException("INVALID_INPUT", "--mode 只支持 fullscreen、window、area", 2);
        var output = Path.GetFullPath(Required(options, "--output"));
        ValidateOutput(output, options.Flags.Contains("--overwrite"));
        var display = OptionalInt(options, "--display", 0, 0, Screen.AllScreens.Length - 1);
        long windowId = 0;
        if (mode == "window")
        {
            if (!long.TryParse(Required(options, "--window-id"), NumberStyles.Integer, CultureInfo.InvariantCulture, out windowId) || windowId <= 0)
                throw new CommandException("INVALID_INPUT", "--window-id 必须是正整数", 2);
        }
        Rectangle? region = ParseRectangle(options.Values.GetValueOrDefault("--rect"));
        if (options.Flags.Contains("--dry-run"))
        {
            return Success("capture", new
            {
                dryRun = true, mode, outputPath = output, displayIndex = display,
                windowID = mode == "window" ? (long?)windowId : null,
                rect = region is Rectangle value ? new { x = value.X, y = value.Y, width = value.Width, height = value.Height } : null
            });
        }

        var service = new CaptureService();
        using Bitmap bitmap = mode switch
        {
            "fullscreen" => service.CaptureFullscreen(display),
            "window" => service.CaptureWindow(windowId),
            _ => CaptureArea(service, region, options.Flags.Contains("--non-interactive"))
        };
        var descriptor = ImageOutput.Save(bitmap, output, options.Flags.Contains("--overwrite"));
        return Success("capture", new { dryRun = false, mode, output = descriptor });
    }

    private static Bitmap CaptureArea(CaptureService service, Rectangle? region, bool nonInteractive)
    {
        if (region is Rectangle value) return service.CaptureRegion(value);
        if (nonInteractive) throw new CommandException("INVALID_INPUT", "非交互区域截图必须提供 --rect x,y,width,height", 2);
        using var picker = new RegionSelectionForm();
        if (picker.ShowDialog() != DialogResult.OK)
            throw new CommandException("CANCELLED", "区域截图已取消", 4);
        return service.CaptureRegion(picker.SelectedRegion);
    }

    private sealed class TableShotOutputDto
    {
        public string Layout { get; set; } = "";
        public int BandCount { get; set; }
        public string Path { get; set; } = "";

        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public int? PixelWidth { get; set; }

        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public int? PixelHeight { get; set; }

        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public long? Bytes { get; set; }

        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public string? Sha256 { get; set; }
    }

    private static int TableShot(Options options)
    {
        RequirePositionals(options, 1);
        var useClipboard = options.Flags.Contains("--clipboard");
        var hasInput = options.Values.TryGetValue("--input", out var inputPath);
        if (useClipboard == hasInput)
            throw new CommandException("INVALID_INPUT", "请二选一指定来源：--clipboard（只读剪贴板表格）或 --input <路径>。", 2);

        var bandWidth = OptionalInt(options, "--band-width", TableSnapshotRenderer.DefaultBandWidth, TableSnapshotRenderer.MinBandWidth, TableSnapshotRenderer.MaxBandWidth);
        var layoutRaw = options.Values.GetValueOrDefault("--layout", "banded");
        if (layoutRaw is not ("banded" or "full" or "both"))
            throw new CommandException("INVALID_INPUT", "--layout 只支持 banded（分带可读图，默认）、full（整宽原图）或 both。", 2);

        var output = Path.GetFullPath(Required(options, "--output"));
        var overwrite = options.Flags.Contains("--overwrite");
        var targets = new List<(string Layout, string Path)>();
        if (layoutRaw == "both")
        {
            var ext = Path.GetExtension(output).ToLowerInvariant();
            if (ext is not ("" or ".png"))
                throw new CommandException("INVALID_INPUT", "--layout both 时 --output 请给路径前缀（或 .png 路径）。", 2);
            var prefix = ext == ".png" ? output[..^4] : output;
            targets.Add(("banded", prefix + "-banded.png"));
            targets.Add(("full", prefix + "-full.png"));
        }
        else
        {
            if (!string.Equals(Path.GetExtension(output), ".png", StringComparison.OrdinalIgnoreCase))
                throw new CommandException("INVALID_INPUT", "table-shot 单布局输出文件扩展名必须为 .png。", 2);
            targets.Add((layoutRaw, output));
        }

        TableGridModel model;
        string sourceLabel;
        if (useClipboard)
        {
            sourceLabel = "clipboard";
            var snapshot = ClipboardTableReader.ReadSnapshotSta();
            TableGridModel? parsed = null;
            if (!string.IsNullOrWhiteSpace(snapshot.Html) && snapshot.Html.Contains("<table", StringComparison.OrdinalIgnoreCase))
                parsed = TableGridParser.ParseHtmlTables(TableGridParser.ExtractHtmlFragment(snapshot.Html));
            parsed ??= TableGridParser.ParseText(snapshot.UnicodeText);
            model = parsed ?? throw new CommandException("INVALID_INPUT", "剪贴板里没有识别到表格。支持：网页/文档里复制的表格（HTML）、Markdown 表格、Excel 或飞书单元格区域复制的制表符文本、CSV 文本。", 2);
        }
        else
        {
            string fullInput;
            try { fullInput = Path.GetFullPath(inputPath!); }
            catch (Exception ex) { throw new CommandException("INVALID_INPUT", $"输入路径无效：{ex.Message}", 2); }
            if (!File.Exists(fullInput))
                throw new CommandException("NOT_FOUND", $"找不到输入文件：{fullInput}", 4);
            byte[] data;
            try { data = File.ReadAllBytes(fullInput); }
            catch (Exception ex) { throw new CommandException("NOT_FOUND", $"找不到输入文件或无法读取：{fullInput}（{ex.Message}）", 4); }
            string text;
            try { text = new UTF8Encoding(false, true).GetString(data); }
            catch (DecoderFallbackException) { throw new CommandException("INVALID_INPUT", $"输入文件不是 UTF-8 文本：{fullInput}", 2); }
            var parsed = TableGridParser.ParseText(text);
            model = parsed ?? throw new CommandException("INVALID_INPUT", "文件里没有识别到表格（--input 仅支持 Markdown 管道表格、TSV、CSV）。", 2);
            sourceLabel = fullInput;
        }

        var plans = targets.Select(t => TableSnapshotRenderer.MakePlan(model, t.Layout, bandWidth)).ToList();
        if (options.Flags.Contains("--dry-run"))
        {
            var dryItems = targets.Select((t, idx) => new TableShotOutputDto
            {
                Layout = t.Layout,
                BandCount = plans[idx].BandCount,
                Path = t.Path
            }).ToList();
            return Success("table-shot", new
            {
                dryRun = true,
                layout = layoutRaw,
                bandWidth,
                rowCount = model.RowCount,
                columnCount = model.ColumnCount,
                source = sourceLabel,
                outputs = dryItems
            });
        }

        foreach (var (_, path) in targets)
            if (!overwrite && File.Exists(path))
                throw new OutputExistsException($"输出文件已存在：{path}（如需替换请加 --overwrite）");

        var written = new List<TableShotOutputDto>();
        for (var idx = 0; idx < targets.Count; idx++)
        {
            var (layout, path) = targets[idx];
            try
            {
                using var bitmap = TableSnapshotRenderer.RenderTable(model, layout, bandWidth, out var renderedBandCount, out _, out _);
                var descriptor = ImageOutput.Save(bitmap, path, overwrite);
                written.Add(new TableShotOutputDto
                {
                    Layout = layout,
                    BandCount = renderedBandCount,
                    Path = descriptor.Path,
                    PixelWidth = descriptor.PixelWidth,
                    PixelHeight = descriptor.PixelHeight,
                    Bytes = descriptor.Bytes,
                    Sha256 = descriptor.Sha256
                });
            }
            catch (OutputExistsException)
            {
                throw;
            }
            catch (Exception ex)
            {
                throw new CommandException("RENDER_FAILED", $"表格渲染或编码失败：{ex.Message}", 5);
            }
        }

        return Success("table-shot", new
        {
            dryRun = false,
            layout = layoutRaw,
            bandWidth,
            rowCount = model.RowCount,
            columnCount = model.ColumnCount,
            source = sourceLabel,
            outputs = written
        });
    }

    private static void ValidateOutput(string path, bool overwrite)
    {
        if (Path.GetExtension(path).ToLowerInvariant() is not (".png" or ".jpg" or ".jpeg"))
            throw new CommandException("INVALID_INPUT", "输出只支持 PNG、JPG 或 JPEG", 2);
        if (!overwrite && File.Exists(path)) throw new OutputExistsException($"输出文件已存在：{path}");
    }

    private static Rectangle? ParseRectangle(string? text)
    {
        if (text is null) return null;
        var parts = text.Split(',');
        if (parts.Length != 4 || !parts.All(part => int.TryParse(part, NumberStyles.Integer, CultureInfo.InvariantCulture, out _)))
            throw new CommandException("INVALID_INPUT", "--rect 格式必须是整数 x,y,width,height", 2);
        var values = parts.Select(part => int.Parse(part, CultureInfo.InvariantCulture)).ToArray();
        try
        {
            CaptureService.ValidateDimensions(values[2], values[3]);
        }
        catch (ArgumentException error)
        {
            throw new CommandException("INVALID_INPUT", error.Message, 2);
        }
        return new Rectangle(values[0], values[1], values[2], values[3]);
    }

    private static int OptionalInt(Options options, string name, int fallback, int minimum, int maximum)
    {
        if (!options.Values.TryGetValue(name, out var text)) return fallback;
        if (!int.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out var value) || value < minimum || value > maximum)
            throw new CommandException("INVALID_INPUT", $"{name} 必须在 {minimum}...{maximum} 范围内", 2);
        return value;
    }

    private static string Required(Options options, string name)
    {
        if (!options.Values.TryGetValue(name, out var value) || string.IsNullOrWhiteSpace(value))
            throw new CommandException("USAGE_ERROR", $"缺少参数：{name}", 2);
        return value;
    }

    private static void RequirePositionals(Options options, int count)
    {
        if (options.Positionals.Count != count) throw new CommandException("USAGE_ERROR", "命令包含多余位置参数", 2);
    }

    private static Options Parse(string[] args)
    {
        var result = new Options();
        var valueOptions = new HashSet<string> { "--mode", "--output", "--window-id", "--display", "--rect", "--format", "--fps", "--max-width", "--duration", "--duration-minutes", "--audio", "--input", "--url", "--depth", "--transcript", "--acquire", "--playback-speed", "--max-source-minutes", "--root", "--port", "--layout", "--band-width" };
        var flags = new HashSet<string> { "--json", "--overwrite", "--dry-run", "--non-interactive", "--automatic", "--hide-cursor", "--help", "--version", "--wait", "--clipboard" };
        for (var index = 0; index < args.Length; index++)
        {
            var token = args[index];
            if (!token.StartsWith("--", StringComparison.Ordinal)) result.Positionals.Add(token);
            else if (flags.Contains(token)) result.Flags.Add(token);
            else if (valueOptions.Contains(token))
            {
                if (index + 1 >= args.Length || args[index + 1].StartsWith("--", StringComparison.Ordinal))
                    throw new CommandException("USAGE_ERROR", $"缺少参数值：{token}", 2);
                result.Values[token] = args[++index];
            }
            else throw new CommandException("USAGE_ERROR", $"未知选项：{token}", 2);
        }
        return result;
    }

    private static object MediaToolsStatus()
    {
        try
        {
            var tools = new FfmpegMediaService().Discover();
            var version = ExternalProcess.RunAsync(tools.Ffmpeg, new[] { "-version" }, TimeSpan.FromSeconds(10), CancellationToken.None).GetAwaiter().GetResult();
            return new { available = true, ffmpeg = tools.Ffmpeg, ffprobe = tools.Ffprobe, version = version.StandardOutput.Split('\n')[0].Trim() };
        }
        catch (IngestException) { return new { available = false, ffmpeg = "", ffprobe = "", version = "" }; }
    }

    private static int Success<T>(string command, T result)
    {
        Console.WriteLine(JsonSerializer.Serialize(new { ok = true, command, result }, JsonOptions));
        return 0;
    }

    private static int Failure(
        string code,
        string message,
        int exitCode,
        int? originalWidth = null,
        int? originalHeight = null,
        IReadOnlyList<OcrAttempt>? attempts = null)
    {
        var error = new Dictionary<string, object?> { ["code"] = code, ["message"] = message };
        if (originalWidth.HasValue) error["originalWidth"] = originalWidth.Value;
        if (originalHeight.HasValue) error["originalHeight"] = originalHeight.Value;
        if (attempts is not null) error["attempts"] = attempts;
        Console.Error.WriteLine(JsonSerializer.Serialize(new { ok = false, error }, JsonOptions));
        return exitCode;
    }

    private sealed class Options
    {
        public List<string> Positionals { get; } = new();
        public Dictionary<string, string> Values { get; } = new(StringComparer.Ordinal);
        public HashSet<string> Flags { get; } = new(StringComparer.Ordinal);
        public string Command => Positionals.FirstOrDefault() ?? "";
    }

    private sealed class CommandException : Exception
    {
        public string Code { get; }
        public int ExitCode { get; }
        public CommandException(string code, string message, int exitCode) : base(message) { Code = code; ExitCode = exitCode; }
    }

    private const string Help = """
    SnapFlow Windows 0.3.0-preview.1 · 截图、有声录制与视频知识萃取
      snapflow doctor --json
      snapflow windows list --json
      snapflow capture --mode fullscreen [--display 0] --output <png|jpg> --json
      snapflow capture --mode window --window-id <id> --output <png|jpg> --json
      snapflow capture --mode area [--rect x,y,width,height] --output <png|jpg> --json
      snapflow history --json
      snapflow ocr <image> --json
      snapflow table-shot (--clipboard | --input <md|tsv|csv>) --output <out.png|前缀> [--layout banded|full|both] [--band-width 1160] [--dry-run] [--overwrite] --json
      snapflow scroll --rect x,y,width,height [--automatic] [--non-interactive] --output long.png --json
      snapflow record --display 0 --format mp4 [--audio none|system|microphone|mix] --duration 10 --output demo.mp4 --json
      snapflow record --rect x,y,width,height --format gif --fps 12 --max-width 960 --duration 5 --output demo.gif --json
      snapflow ingest --input video.mp4 --depth standard|deep --transcript none|full --output knowledge [--wait] --json
      snapflow ingest --url https://... --acquire playback --playback-speed 2 --max-source-minutes 60 --depth standard --transcript none --output knowledge [--wait] --json
      snapflow record --rect x,y,width,height --format mp4 --audio system --duration-minutes 30 --output long.mp4 --json
      snapflow jobs status|result|cancel <job-id> --json
      snapflow kb search <query> --root <知识包根目录> --json
      snapflow serve --port 8787 --json（需要 SNAPFLOW_API_TOKEN）
    默认不覆盖输出、不上传；--overwrite 明确允许覆盖，--dry-run 只验证参数。
    """;
}
