import AppKit
import Foundation

private final class RecordingResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Result<RecordingDescriptor, Error>?

    func set(_ r: Result<RecordingDescriptor, Error>) {
        lock.lock()
        value = r
        lock.unlock()
    }

    func get() -> Result<RecordingDescriptor, Error>? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

@MainActor
enum RecordingRuntimeSmoke {
    static func runOcclusionRecordSmoke() async throws -> Bool {
        let env = ProcessInfo.processInfo.environment
        guard let outPath = env["SNAPFLOW_OCCLUSION_OUT"], !outPath.isEmpty else {
            FileHandle.standardError.write("缺少 SNAPFLOW_OCCLUSION_OUT\n".data(using: .utf8)!)
            return false
        }
        let outputURL = URL(fileURLWithPath: outPath).standardizedFileURL
        try? FileManager.default.removeItem(at: outputURL)
        let targetString = env["SNAPFLOW_OCCLUSION_TARGET"] ?? "display:main"
        let targetSeconds = Double(env["SNAPFLOW_OCCLUSION_SECONDS"] ?? "") ?? 63
        let audioMode = RecordingAudioMode(rawValue: env["SNAPFLOW_OCCLUSION_AUDIO"] ?? "system") ?? .system
        let sizeCap = RecordingSizeCap(rawValue: env["SNAPFLOW_OCCLUSION_SIZE_CAP"] ?? "original") ?? .original
        let showsCursor = (env["SNAPFLOW_OCCLUSION_CURSOR"] ?? "1") != "0"

        let choice: RecordingChoice
        if targetString.hasPrefix("window:"), let wid = UInt32(targetString.dropFirst("window:".count)) {
            let displayID = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 1
            choice = .window(windowID: wid, displayID: displayID, title: "测试目标窗口#\(wid)", appName: "目标应用", pointSize: CGSize(width: 900, height: 620))
        } else if targetString.hasPrefix("area:") {
            let parts = targetString.dropFirst("area:".count).split(separator: ":")
            let dispID = UInt32(parts.first.map(String.init) ?? "") ?? (NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 1)
            let rectParts = (parts.dropFirst().first.map(String.init) ?? "100,100,640,480").split(separator: ",").compactMap { Double($0) }
            let rect = rectParts.count == 4 ? CGRect(x: rectParts[0], y: rectParts[1], width: rectParts[2], height: rectParts[3]) : CGRect(x: 100, y: 100, width: 640, height: 480)
            choice = .area(displayID: dispID, localRect: rect)
        } else if targetString.hasPrefix("display:"), targetString != "display:main", let did = UInt32(targetString.dropFirst("display:".count)) {
            choice = .screen(displayID: did, title: "显示器 \(did)", pointSize: NSScreen.main?.frame.size ?? CGSize(width: 1920, height: 1080))
        } else {
            guard let mainScreen = NSScreen.main,
                  let did = mainScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
                FileHandle.standardError.write("无可用显示器\n".data(using: .utf8)!)
                return false
            }
            choice = .screen(displayID: did, title: "主屏幕", pointSize: mainScreen.frame.size)
        }

        var config = RecordingSessionConfig()
        config.audioMode = audioMode
        config.sizeCap = sizeCap
        config.showsCursor = showsCursor

        let controller = SegmentedRecordingController()
        let options = RecordingSessionFactory.makeOptions(
            choice: choice, config: config, outputURL: outputURL,
            overwrite: false, allowsPermissionPrompt: false
        )
        let box = RecordingResultBox()
        let startMono = DispatchTime.now().uptimeNanoseconds
        let task = Task { @MainActor in
            do {
                let d = try await controller.record(options: options)
                box.set(.success(d))
            } catch {
                box.set(.failure(error))
            }
        }

        var earlyStopDetected = false
        var lastHeartbeat = -10.0
        while true {
            let wall = Double(DispatchTime.now().uptimeNanoseconds - startMono) / 1_000_000_000.0
            if box.get() != nil {
                earlyStopDetected = true
                break
            }
            if wall >= targetSeconds { break }
            if Int(wall) % 5 == 0, Int(wall) - Int(lastHeartbeat) >= 5 {
                lastHeartbeat = wall
                print(String(format: "OCCLUSION_HEARTBEAT wall=%.1fs isRecording=%@ elapsed=%.2fs", wall, controller.isRecording ? "true" : "false", controller.elapsed))
                fflush(stdout)
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }

        let wallBeforeStop = Double(DispatchTime.now().uptimeNanoseconds - startMono) / 1_000_000_000.0
        if !earlyStopDetected {
            await controller.stop()
        }
        // 等待 recordTask 回调写入结果
        var spins = 0
        while box.get() == nil, spins < 100 {
            try await Task.sleep(nanoseconds: 50_000_000)
            spins += 1
        }
        _ = task

        guard let result = box.get() else {
            FileHandle.standardError.write("录制任务在停止后未返回结果\n".data(using: .utf8)!)
            return false
        }

        let parent = outputURL.deletingLastPathComponent()
        let base = outputURL.deletingPathExtension().lastPathComponent
        let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []).filter {
            $0.hasPrefix(base + ".partial-")
        }
        let timelineSidecarExists = FileManager.default.fileExists(atPath: RecordingTimelineStore.path(for: outputURL).path)

        var summary: [String: Any] = [
            "outputPath": outputURL.path,
            "wallSecondsBeforeStop": wallBeforeStop,
            "targetSeconds": targetSeconds,
            "audioMode": audioMode.rawValue,
            "earlyAutoStopBeforeManualStop": earlyStopDetected,
            "leftoverPartialDirs": leftovers,
            "timelineSidecarExists": timelineSidecarExists,
            "targetKind": "\(choice.kind.rawValue)"
        ]

        switch result {
        case .success(let d):
            let audioDur = d.audioDuration ?? 0
            let avDiff = d.hasAudio ? abs(audioDur - d.duration) : -1
            let durationOK = d.duration >= targetSeconds - 1.5 && d.duration <= targetSeconds + 8.0 && wallBeforeStop >= targetSeconds - 0.2
            let audioOK = audioMode == .none ? !d.hasAudio : (d.hasAudio && avDiff < 0.5)
            let cleanOK = leftovers.isEmpty && !d.partial
            let pass = !earlyStopDetected && durationOK && audioOK && cleanOK && FileManager.default.fileExists(atPath: outputURL.path)
            summary["success"] = true
            summary["duration"] = d.duration
            summary["audioDuration"] = audioDur
            summary["audioVideoDiff"] = avDiff
            summary["pixelWidth"] = d.pixelWidth
            summary["pixelHeight"] = d.pixelHeight
            summary["bytes"] = d.bytes
            summary["frameCount"] = d.frameCount
            summary["droppedFrames"] = d.droppedFrames
            summary["droppedAudioFrames"] = d.droppedAudioFrames
            summary["hasAudio"] = d.hasAudio
            summary["partial"] = d.partial
            summary["stoppedEarly"] = d.stoppedEarly
            summary["durationOK"] = durationOK
            summary["audioOK"] = audioOK
            summary["tempDirCleaned"] = cleanOK
            summary["pass"] = pass
            writeSummary(summary, near: outputURL)
            let json = try JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted])
            print(String(data: json, encoding: .utf8) ?? "{}")
            fflush(stdout)
            return pass
        case .failure(let error):
            summary["success"] = false
            summary["error"] = error.localizedDescription
            summary["pass"] = false
            writeSummary(summary, near: outputURL)
            FileHandle.standardError.write("OCCLUSION_RECORD_FAIL: \(error.localizedDescription)\n".data(using: .utf8)!)
            return false
        }
    }

    private static func writeSummary(_ summary: [String: Any], near url: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted]) else { return }
        try? data.write(to: url.appendingPathExtension("summary.json"))
    }

    static func makeFixtureWindow() -> NSWindow {
        let env = ProcessInfo.processInfo.environment
        let text = env["SNAPFLOW_FIXTURE_TEXT"] ?? "FIXTURE-MARKER-0001"
        let name = env["SNAPFLOW_FIXTURE_NAME"] ?? text
        func rgb(_ s: String?, default def: (CGFloat, CGFloat, CGFloat)) -> NSColor {
            let parts = (s ?? "").split(separator: ",").compactMap { Double($0) }
            guard parts.count == 3 else { return NSColor(red: def.0, green: def.1, blue: def.2, alpha: 1) }
            return NSColor(red: parts[0] / 255.0, green: parts[1] / 255.0, blue: parts[2] / 255.0, alpha: 1)
        }
        let bg = rgb(env["SNAPFLOW_FIXTURE_BG"], default: (255, 255, 255))
        let fg = rgb(env["SNAPFLOW_FIXTURE_FG"], default: (10, 10, 10))
        let frameParts = (env["SNAPFLOW_FIXTURE_FRAME"] ?? "150,150,900,620").split(separator: ",").compactMap { Double($0) }
        let cgFrame = frameParts.count == 4
            ? CGRect(x: frameParts[0], y: frameParts[1], width: frameParts[2], height: frameParts[3])
            : CGRect(x: 150, y: 150, width: 900, height: 620)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080
        let cocoaFrame = WindowCandidateRules.appKitFrame(fromCG: cgFrame, primaryHeight: primaryHeight)
        let floating = (env["SNAPFLOW_FIXTURE_FLOATING"] ?? "0") == "1"

        let window = NSWindow(
            contentRect: cocoaFrame, styleMask: [.borderless],
            backing: .buffered, defer: false
        )
        window.title = name
        window.isReleasedWhenClosed = false
        window.isOpaque = true
        window.backgroundColor = bg
        window.level = floating ? .floating : .normal
        let view = FixtureMarkerView(frame: NSRect(origin: .zero, size: cocoaFrame.size), text: text, background: bg, foreground: fg)
        window.contentView = view
        if !floating { window.makeKeyAndOrderFront(nil) }
        window.orderFrontRegardless()
        if !floating { NSApp.activate(ignoringOtherApps: true) }
        view.startClock()

        let info: [String: Any] = [
            "fixtureReady": true,
            "pid": ProcessInfo.processInfo.processIdentifier,
            "windowID": window.windowNumber,
            "cgFrame": [cgFrame.minX, cgFrame.minY, cgFrame.width, cgFrame.height]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: info), let line = String(data: data, encoding: .utf8) {
            print(line)
            fflush(stdout)
        }
        return window
    }
}

private final class FixtureMarkerView: NSView {
    private let text: String
    private let background: NSColor
    private let foreground: NSColor
    private var tick = 0
    private let start = Date()
    private var timer: Timer?

    init(frame: NSRect, text: String, background: NSColor, foreground: NSColor) {
        self.text = text
        self.background = background
        self.foreground = foreground
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { nil }

    func startClock() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.tick += 1
            self.needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.fill()
        let fontSize = min(50, max(24, bounds.width / 17))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: fontSize),
            .foregroundColor: foreground
        ]
        for row in 0..<6 {
            let y = bounds.height - CGFloat(row + 1) * (bounds.height / 7.2)
            (text as NSString).draw(at: CGPoint(x: 28, y: y), withAttributes: attrs)
        }
        let elapsed = Date().timeIntervalSince(start)
        let clock = String(format: "LIVE CLOCK %.1f s   TICK %05d", elapsed, tick)
        (clock as NSString).draw(at: CGPoint(x: 28, y: 26), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 26, weight: .bold),
            .foregroundColor: foreground
        ])
        let stripeX = CGFloat((tick * 13) % Int(max(100, bounds.width - 120)))
        NSColor(calibratedRed: 0.15, green: 0.55, blue: 0.95, alpha: 0.35).setFill()
        NSRect(x: stripeX, y: bounds.height * 0.46, width: 90, height: 24).fill()
    }
}
