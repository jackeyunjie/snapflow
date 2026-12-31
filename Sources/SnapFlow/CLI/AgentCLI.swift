import AppKit

struct CLIArguments {
    let command: String?
    let positionals: [String]
    let options: [String: String]
    let flags: Set<String>

    var dryRun: Bool { flags.contains("--dry-run") }
    var overwrite: Bool { flags.contains("--overwrite") }

    static func parse(_ arguments: [String]) throws -> CLIArguments {
        let valueOptions: Set<String> = ["--mode", "--window-id", "--display", "--rect", "--output", "--operations", "--image", "--duration", "--duration-minutes", "--fps", "--width", "--max-width", "--format", "--audio", "--layout", "--band-width", "--input"]
        let flagOptions: Set<String> = ["--json", "--dry-run", "--overwrite", "--non-interactive", "--allow-experimental-duration", "--help", "--version", "--clipboard", "--confirm-cost"]
        var positionals: [String] = []
        var options: [String: String] = [:]
        var flags = Set<String>()
        var index = 0
        let tokens = Array(arguments.dropFirst())
        while index < tokens.count {
            let token = tokens[index]
            if token.hasPrefix("--") {
                if flagOptions.contains(token) {
                    flags.insert(token)
                } else if valueOptions.contains(token) {
                    guard index + 1 < tokens.count, !tokens[index + 1].hasPrefix("--") else {
                        throw CLIError.usage("缺少参数值：\(token)")
                    }
                    index += 1
                    options[token] = tokens[index]
                } else {
                    throw CLIError.usage("未知选项：\(token)")
                }
            } else {
                positionals.append(token)
            }
            index += 1
        }
        return CLIArguments(command: positionals.first, positionals: positionals, options: options, flags: flags)
    }

    func requireOption(_ name: String) throws -> String {
        guard let value = options[name], !value.isEmpty else {
            throw CLIError.usage("缺少必需参数：\(name)")
        }
        return value
    }
}

struct DoctorDisplay: Encodable {
    let id: UInt32
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let scaleFactor: Double
    let primary: Bool
}

struct DoctorResult: Encodable {
    let cliVersion: String
    let appVersion: String
    let macOSVersion: String
    let architecture: String
    let displayCount: Int
    let displays: [DoctorDisplay]
    let screenRecordingGranted: Bool
    let accessibilityGranted: Bool
    let networkRequired: Bool
    let offlineCapable: Bool
    let missingSetup: [String]
    let notes: [String]
}

struct HistoryEntry: Encodable {
    let id: String
    let path: String
    let createdAt: Date
    let pixelWidth: Int
    let pixelHeight: Int
}

struct HistoryResult: Encodable {
    let items: [HistoryEntry]
}

enum AgentCLI {
    static let version = "0.3.0"
    private static let commands: Set<String> = ["doctor", "windows", "capture", "record", "transcribe", "ocr", "edit", "history", "table-export", "table-shot", "help", "version"]

    static func handles(_ arguments: [String]) -> Bool {
        let arguments = Array(arguments.dropFirst())
        guard let first = arguments.first else { return false }
        if first.hasPrefix("--capture-") || URL(fileURLWithPath: first).pathExtension.lowercased() == "snapflow" {
            return false
        }
        if legacyDiagnostics.contains(first) { return false }
        if first.hasPrefix("-psn_") { return false }
        return true
    }

    private static let legacyDiagnostics: Set<String> = [
        "--render-sample", "--list-windows", "--ocr-sample", "--ocr-small-smoke", "--project-smoke", "--safety-smoke",
        "--editor-sample", "--quick-access-sample", "--history-sample", "--keyboard-smoke", "--text-smoke",
        "--gif-smoke", "--recording-writer-smoke", "--audio-writer-smoke", "--audio-mixer-smoke", "--audio-correctness-smoke", "--audio-timestamp-smoke", "--microphone-lifecycle-smoke", "--segmented-recording-smoke", "--segmented-export-smoke", "--segmented-early-stop-smoke", "--recording-cancel-smoke", "--recording-sample", "--scroll-smoke", "--scroll-sample", "--scroll-real-smoke", "--diagnostic-error-smoke", "--recording-state-smoke", "--table-export-smoke", "--table-export-web-smoke", "--table-shot-smoke", "--region-crop-smoke", "--scroll-capture-run", "--selection-scroll-toolbar-smoke", "--window-switch-smoke",
        "--asr-smoke", "--feedback-smoke", "--export-audio-smoke", "--recording-ui-smoke", "--occlusion-record-smoke", "--fixture-window", "--ui-session-e2e-smoke", "--quick-copy-smoke", "--player-window-smoke", "--record-boundary-smoke", "--record-live-demo", "--annotate-preview", "--record-ui-showcase", "--smart-region-smoke", "--auto-stop-smoke"
    ]

    static func run(_ arguments: [String]) {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                let parsed = try CLIArguments.parse(arguments)
                try await dispatch(parsed)
            } catch {
                CLIOutput.fail(error, command: commandName(arguments))
            }
        }
        application.run()
    }

    private static func dispatch(_ arguments: CLIArguments) async throws {
        if arguments.flags.contains("--version") || arguments.command == "version" {
            if arguments.flags.contains("--json") {
                CLIOutput.success(command: "version", result: [
                    "cliVersion": version,
                    "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
                ])
            }
            print("SnapFlow CLI \(version)")
            exit(0)
        }
        if arguments.flags.contains("--help") || arguments.command == nil || arguments.command == "help" {
            if arguments.flags.contains("--json") {
                CLIOutput.success(command: "help", result: ["help": helpText])
            }
            print(helpText)
            exit(0)
        }
        switch arguments.command {
        case "doctor":
            try requireNoExtraPositionals(arguments, allowed: 1)
            CLIOutput.success(command: "doctor", result: makeDoctor())
        case "history":
            try requireNoExtraPositionals(arguments, allowed: 1)
            let items = CaptureStore.shared.list().map {
                HistoryEntry(
                    id: $0.id,
                    path: $0.url.path,
                    createdAt: $0.createdAt,
                    pixelWidth: Int($0.pixelSize.width),
                    pixelHeight: Int($0.pixelSize.height)
                )
            }
            CLIOutput.success(command: "history", result: HistoryResult(items: items))
        case "windows":
            try await AgentCaptureCommands.windows(arguments)
        case "capture":
            try await AgentCaptureCommands.capture(arguments)
        case "record":
            try await AgentRecordingCommands.record(arguments)
        case "transcribe":
            try await AgentTranscribeCommands.transcribe(arguments)
        case "ocr":
            try await AgentImageCommands.ocr(arguments)
        case "edit":
            try await AgentImageCommands.edit(arguments)
        case "table-export":
            try await AgentTableExportCommands.run(arguments)
        case "table-shot":
            try requireNoExtraPositionals(arguments, allowed: 1)
            try await AgentTableShotCommands.run(arguments)
        default:
            throw CLIError.usage("未知命令：\(arguments.command ?? "")。请使用 --help 查看可用命令。")
        }
    }

    private static func makeDoctor() -> DoctorResult {
        let screenGranted = CGPreflightScreenCaptureAccess()
        let accessibilityGranted = AXIsProcessTrusted()
        var missing: [String] = []
        if !screenGranted { missing.append("屏幕录制权限未授予；CLI 不会自动弹窗") }
        if !accessibilityGranted { missing.append("辅助功能权限未授予；仅 UI 自动化需要") }
        return DoctorResult(
            cliVersion: version,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development",
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: architecture,
            displayCount: NSScreen.screens.count,
            displays: discoveredDisplays(),
            screenRecordingGranted: screenGranted,
            accessibilityGranted: accessibilityGranted,
            networkRequired: false,
            offlineCapable: true,
            missingSetup: missing,
            notes: ["doctor 不请求权限、不访问网络", "截图、录屏、表格出图与 OCR 在本机执行"]
        )
    }

    private static func discoveredDisplays() -> [DoctorDisplay] {
        let screens = NSScreen.screens
        let globalHeight = screens.first?.frame.height ?? 0
        let geometryScale = screens.first?.backingScaleFactor ?? 1
        return screens.enumerated().compactMap { index, screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
            let scale = screen.backingScaleFactor
            return DoctorDisplay(
                id: id,
                x: Int((screen.frame.origin.x * geometryScale).rounded()),
                y: Int(((globalHeight - screen.frame.origin.y - screen.frame.height) * geometryScale).rounded()),
                width: Int((screen.frame.width * scale).rounded()),
                height: Int((screen.frame.height * scale).rounded()),
                scaleFactor: scale,
                primary: index == 0
            )
        }
    }

    private static var architecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x86_64"
        #endif
    }

    private static func requireNoExtraPositionals(_ arguments: CLIArguments, allowed: Int) throws {
        guard arguments.positionals.count <= allowed else {
            throw CLIError.usage("命令包含多余位置参数：\(arguments.positionals.dropFirst(allowed).joined(separator: " "))")
        }
    }

    private static func commandName(_ arguments: [String]) -> String {
        Array(arguments.dropFirst()).first(where: { !$0.hasPrefix("--") }) ?? "cli"
    }

    private static let helpText = """
    SnapFlow CLI \(version) · Mac 截图、OCR、编辑与录屏

    用法：
      snapflow doctor --json
      snapflow windows list --json
      snapflow capture --mode fullscreen --output <png> --json
      snapflow capture --mode window --window-id <id> --output <png> --json
      snapflow capture --mode area --display <display-id> --rect <x,y,w,h> --output <png> --json
      snapflow record --mode fullscreen --display <id> --duration <1...120> --output <mp4|gif> [--audio none|system|microphone|mix] [--fps 1...30 --max-width 160...1920] --json
      snapflow record --mode fullscreen --duration-minutes <1...120> --audio none|system|microphone|mix --output <mp4> --json
      snapflow record --mode window --window-id <id> (--duration <1...120> | --duration-minutes <1...120>) --audio system --output <mp4> --json
      snapflow transcribe <video.mp4> [--dry-run | --confirm-cost] [--output <txt>] [--overwrite] --json
      snapflow ocr <image> --json
      snapflow edit <image|snapflow> --operations <json> --output <png|jpg> --json
      snapflow history --json
      snapflow table-export <public-feishu-view-url> --output <new-directory> [--dry-run] --json
      snapflow table-shot (--clipboard | --input <md|csv>) [--layout banded|full|both] [--band-width <560...2400>] --output <png> [--dry-run] [--overwrite] --json

    通用选项：
      --json              输出机器可读 JSON
      --dry-run           只验证并报告计划，不截图、不写文件
      --overwrite         明确允许替换已有输出文件
      --non-interactive   禁止权限弹窗；CLI 默认即不自动弹窗
      --help              显示此帮助
      --version           显示版本

    坐标：capture 的显示器选区沿用逻辑点；编辑操作使用图像像素，均为顶部原点。
    doctor.displays 提供平台显示器 ID、全局物理几何和缩放比例。
    CLI 默认静音；麦克风/混音需要先在 App 中授权，CLI 不弹权限框。GIF 永远无声。record --mode window 后台静默录指定窗口（被遮挡仍干净、不激活窗口、别最小化），只支持 MP4。
    分钟录制 1–120 分钟直接可用，每 300 秒分段并生成 <名称>.timeline.json；GUI 录制视频默认不限分钟、手动停止保存。
    transcribe 默认只返回时长/段数/0.78 元/小时费用估算 JSON（零网络零扣费），只有显式加 --confirm-cost 才把 16kHz 单声道 WAV 段上传到 DeepSeek 官方 api.deepseek.com 转写并在本地生成 .txt；Key 读自 App 钥匙串，CLI 不自动弹窗。
    CLI 不上传、不删除、不发消息、从不写剪贴板；仅 table-shot 显式加 --clipboard 时只读剪贴板表格，其余命令不读剪贴板。缺权限时返回 PERMISSION_REQUIRED。
    table-shot 把表格文本或剪贴板表格渲染成分带可读图（默认）或整宽原图，无需屏幕录制权限；--layout both 输出 <前缀>-banded.png 与 <前缀>-full.png。
    高级编辑通过 --operations 的 JSON 文件提供，这是确定性原始操作入口。
    """
}
