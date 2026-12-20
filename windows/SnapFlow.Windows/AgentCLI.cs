using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

namespace SnapFlow.Windows;

public static class AgentCLI
{
    private const string Version = "0.2.0-preview.1";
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
                        capabilities = new[] { "fullscreen", "window", "area", "text", "arrow", "png", "jpeg", "history", "ocr", "scroll", "record", "mp4", "gif", "clipboard", "gui-ocr", "hotkeys", "media-history" },
                        notes = new[] { "本机处理，不上传", "滚动截图与录制最长 120 秒；多显示器和更多硬件仍待验收" }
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
                case "scroll":
                    return await Scroll(options);
                case "record":
                    return await Record(options);
                case "history":
                    RequirePositionals(options, 1);
                    return Success("history", new { items = new MediaHistory().List() });
                default:
                    throw new CommandException("USAGE_ERROR", $"未知命令：{options.Command}", 2);
            }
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
        if (!int.TryParse(Required(options, "--duration"), NumberStyles.Integer, CultureInfo.InvariantCulture, out var duration) || duration is < 1 or > 120)
            throw new CommandException("INVALID_INPUT", "--duration 必须为 1–120 秒", 2);
        var recordingOptions = new RecordingOptions(format, region, display, fps, maxWidth, !options.Flags.Contains("--hide-cursor"), duration);
        RecordingOptionsValidator.Validate(recordingOptions);
        var mediaOutput = new MediaOutput(output, RecordingOptionsValidator.Extension(format), options.Flags.Contains("--overwrite"));
        if (options.Flags.Contains("--dry-run"))
            return Success("record", new { dryRun = true, format = formatText, outputPath = output, duration, fps, maxWidth });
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
        using var controller = new ScrollCaptureController();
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
        var valueOptions = new HashSet<string> { "--mode", "--output", "--window-id", "--display", "--rect", "--format", "--fps", "--max-width", "--duration" };
        var flags = new HashSet<string> { "--json", "--overwrite", "--dry-run", "--non-interactive", "--automatic", "--hide-cursor", "--help", "--version" };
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
    SnapFlow Windows 0.2.0-preview.1 · 本机截图、滚动长图与录制
      snapflow doctor --json
      snapflow windows list --json
      snapflow capture --mode fullscreen [--display 0] --output <png|jpg> --json
      snapflow capture --mode window --window-id <id> --output <png|jpg> --json
      snapflow capture --mode area [--rect x,y,width,height] --output <png|jpg> --json
      snapflow history --json
      snapflow ocr <image> --json
      snapflow scroll --rect x,y,width,height [--automatic] [--non-interactive] --output long.png --json
      snapflow record --display 0 --format mp4 --duration 10 --output demo.mp4 --json
      snapflow record --rect x,y,width,height --format gif --fps 12 --max-width 960 --duration 5 --output demo.gif --json
    默认不覆盖输出、不上传；--overwrite 明确允许覆盖，--dry-run 只验证参数。
    """;
}
