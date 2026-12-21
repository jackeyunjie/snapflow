import AppKit

struct CLIRecordingPlan: Encodable {
    let dryRun: Bool
    let mode: String
    let displayID: UInt32
    let duration: Double
    let durationMinutes: Int?
    let fps: Int
    let maxWidth: Int
    let outputPath: String
    let format: String
    let audioMode: String
}

@MainActor
final class RecordingSignalScope {
    private var sources: [DispatchSourceSignal] = []

    init(onSignal: @escaping () async -> Void) {
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                Task { @MainActor in await onSignal() }
            }
            source.resume()
            sources.append(source)
        }
    }

    deinit {
        sources.forEach { $0.cancel() }
    }
}

@MainActor
enum AgentRecordingCommands {
    static func record(_ arguments: CLIArguments) async throws {
        try requireOnlyRecordingPositionals(arguments)
        if arguments.options["--rect"] != nil {
            throw CLIError.notImplemented("record --rect 尚未完成真实区域录制验收；不会退化为全屏录制。")
        }
        let mode = arguments.options["--mode"] ?? "fullscreen"
        guard mode == "fullscreen" else {
            if mode == "area" { throw CLIError.notImplemented("record --mode area 尚未实现。") }
            throw CLIError.invalidInput("record --mode 只支持 fullscreen。")
        }
        let output = OutputWriter.url(for: try arguments.requireOption("--output"))
        guard let inferredFormat = RecordingFormat(rawValue: output.pathExtension.lowercased()) else {
            throw CLIError.invalidInput("record --output 只支持 .mp4 或 .gif")
        }
        let format: RecordingFormat
        if let formatOption = arguments.options["--format"] {
            guard let selected = RecordingFormat(rawValue: formatOption) else {
                throw CLIError.invalidInput("--format 只支持 mp4 或 gif")
            }
            guard selected == inferredFormat else {
                throw CLIError.invalidInput("--format 与输出扩展名不一致。")
            }
            format = selected
        } else {
            format = inferredFormat
        }
        let audioMode: RecordingAudioMode
        if let audioOption = arguments.options["--audio"] {
            guard let selected = RecordingAudioMode(rawValue: audioOption) else {
                throw CLIError.invalidInput("--audio 只支持 none、system、microphone、mix")
            }
            audioMode = selected
        } else {
            audioMode = .none
        }
        let commonWidthText = arguments.options["--max-width"]
        let legacyWidthText = arguments.options["--width"]
        let commonWidth = try commonWidthText.map { try integer($0, name: "--max-width", range: 160...1920) }
        let legacyWidth = try legacyWidthText.map { try integer($0, name: "--width", range: 160...1920) }
        if let commonWidth, let legacyWidth, commonWidth != legacyWidth {
            throw CLIError.invalidInput("--width 与 --max-width 的值不一致。")
        }
        let width = commonWidth ?? legacyWidth ?? 960
        let fps = try integer(arguments.options["--fps"] ?? "12", name: "--fps", range: 1...30)
        let minutes = try arguments.options["--duration-minutes"].map {
            try integer($0, name: "--duration-minutes", range: 1...120)
        }
        if minutes != nil {
            guard arguments.options["--duration"] == nil else {
                throw CLIError.invalidInput("--duration 与 --duration-minutes 不能同时使用。")
            }
            guard format == .mp4 else { throw CLIError.invalidInput("--duration-minutes 只支持 MP4。") }
        }
        let duration: Double
        if let minutes {
            duration = Double(minutes * 60)
        } else {
            let seconds = try number(arguments.requireOption("--duration"), name: "--duration", range: 1...120)
            try RecordingContract.validate(format: format, audioMode: audioMode, fps: fps, maxWidth: width, durationSeconds: seconds)
            duration = seconds
        }
        try OutputWriter.preflight(output, overwrite: arguments.overwrite)
        if minutes != nil, !arguments.overwrite, FileManager.default.fileExists(atPath: RecordingTimelineStore.path(for: output).path) {
            throw CLIError.outputExists("时间轴已存在：\(RecordingTimelineStore.path(for: output).path)")
        }
        let displayID: UInt32
        if let value = arguments.options["--display"] {
            guard let id = UInt32(value), id > 0 else { throw CLIError.invalidInput("--display 必须是正整数") }
            displayID = id
        } else {
            guard let id = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
                throw CaptureError.displayUnavailable
            }
            displayID = id
        }
        if let minutes, minutes > 1, !arguments.flags.contains("--allow-experimental-duration") || minutes != 30 {
            throw CLIError.notImplemented("超过 1 分钟只允许显式标记的 30 分钟验收录制；60/120 分钟尚未开放。")
        }
        if arguments.dryRun {
            CLIOutput.success(command: "record", result: CLIRecordingPlan(
                dryRun: true, mode: "fullscreen", displayID: displayID,
                duration: duration, durationMinutes: minutes,
                fps: fps, maxWidth: width, outputPath: output.path,
                format: format.rawValue, audioMode: audioMode.rawValue
            ))
        }
        if minutes != nil {
            let controller = SegmentedRecordingController()
            let signalScope = RecordingSignalScope { await controller.cancel() }
            let descriptor = try await controller.record(options: SegmentedRecordingOptions(
                displayID: displayID, totalDurationSeconds: Int(duration.rounded()),
                fps: fps, maxWidth: width, audioMode: audioMode,
                outputURL: output, overwrite: arguments.overwrite,
                allowExperimentalDuration: arguments.flags.contains("--allow-experimental-duration")
            ))
            withExtendedLifetime(signalScope) {}
            CLIOutput.success(command: "record", result: descriptor)
        }
        let recorder = ScreenRecorder()
        let signalScope = RecordingSignalScope { await recorder.cancel() }
        recorder.allowsPermissionPrompt = false
        recorder.automaticallyStopsAtLimit = false
        try await recorder.start(
            displayID: displayID, format: format, fps: fps, maxWidth: width,
            audioMode: audioMode, durationLimit: duration,
            outputURL: output, overwrite: arguments.overwrite
        )
        do {
            try await waitForDuration(duration, recorder: recorder)
            let descriptor = try await recorder.stop()
            withExtendedLifetime((recorder, signalScope)) {}
            CLIOutput.success(command: "record", result: descriptor)
        } catch {
            await recorder.cancel()
            throw error
        }
    }

    static func waitForDuration(_ duration: Double, recorder: ScreenRecorder) async throws {
        let deadline = Date().addingTimeInterval(duration)
        while Date() < deadline {
            if let error = recorder.terminalError { throw error }
            let interval = min(0.1, max(0.01, deadline.timeIntervalSinceNow))
            try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
        }
        if let error = recorder.terminalError { throw error }
    }

    private static func requireOnlyRecordingPositionals(_ arguments: CLIArguments) throws {
        guard arguments.positionals.count == 1 else { throw CLIError.usage("record 不接受额外位置参数") }
    }

    private static func integer(_ value: String, name: String, range: ClosedRange<Double>) throws -> Int {
        let number = try number(value, name: name, range: range)
        guard let integer = Int(exactly: number) else {
            throw CLIError.invalidInput("\(name) 必须是整数")
        }
        return integer
    }

    private static func number(_ value: String, name: String, range: ClosedRange<Double>) throws -> Double {
        guard let value = Double(value), value.isFinite, range.contains(value) else {
            throw CLIError.invalidInput("\(name) 必须在 \(Int(range.lowerBound))...\(Int(range.upperBound)) 范围内")
        }
        return value
    }
}
