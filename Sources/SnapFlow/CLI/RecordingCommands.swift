import AppKit

struct CLIRecordingPlan: Encodable {
    let dryRun: Bool
    let mode: String
    let displayID: UInt32
    let duration: Double
    let fps: Int
    let maxWidth: Int
    let outputPath: String
}

@MainActor
enum AgentRecordingCommands {
    static func record(_ arguments: CLIArguments) async throws {
        try requireOnlyRecordingPositionals(arguments)
        guard try arguments.requireOption("--mode") == "fullscreen" else {
            throw CLIError.invalidInput("record 当前只支持 --mode fullscreen")
        }
        let duration = try number(arguments.requireOption("--duration"), name: "--duration", range: 1...120)
        let fps = try integer(arguments.options["--fps"] ?? "12", name: "--fps", range: 1...30)
        let width = try integer(arguments.options["--width"] ?? "960", name: "--width", range: 160...1920)
        let output = OutputWriter.url(for: try arguments.requireOption("--output"))
        guard let format = RecordingFormat(rawValue: output.pathExtension.lowercased()) else {
            throw CLIError.invalidInput("record --output 只支持 .mp4 或 .gif")
        }
        try OutputWriter.preflight(output, overwrite: arguments.overwrite)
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
        if arguments.dryRun {
            CLIOutput.success(command: "record", result: CLIRecordingPlan(
                dryRun: true, mode: "fullscreen", displayID: displayID, duration: duration,
                fps: fps, maxWidth: width, outputPath: output.path
            ))
        }
        let recorder = ScreenRecorder()
        recorder.allowsPermissionPrompt = false
        recorder.automaticallyStopsAtLimit = false
        try await recorder.start(
            displayID: displayID, format: format, fps: fps, maxWidth: width,
            outputURL: output, overwrite: arguments.overwrite
        )
        do {
            try await waitForDuration(duration, recorder: recorder)
            let descriptor = try await recorder.stop()
            withExtendedLifetime(recorder) {}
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
