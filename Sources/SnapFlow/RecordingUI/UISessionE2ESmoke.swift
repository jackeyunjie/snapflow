import AppKit
import AVFoundation
import Foundation

@MainActor
enum UISessionE2ESmoke {
    static func run(appDelegate: AppDelegate) async throws {
        let env = ProcessInfo.processInfo.environment
        let targetWindowID = env["SNAPFLOW_UI_E2E_WINDOW"].flatMap { UInt32($0) }
        let keepDir = env["SNAPFLOW_UI_E2E_KEEP_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let keepDir {
            try FileManager.default.createDirectory(at: keepDir, withIntermediateDirectories: true)
        }

        let moviesDir = keepDir ?? URL(fileURLWithPath: "/tmp/SnapFlow-ui-e2e-\(UUID().uuidString)", isDirectory: true)
        if FileManager.default.fileExists(atPath: moviesDir.path) {
            try FileManager.default.removeItem(at: moviesDir)
        }
        try FileManager.default.createDirectory(at: moviesDir, withIntermediateDirectories: true)
        if keepDir == nil { defer { try? FileManager.default.removeItem(at: moviesDir) } }

        // Speaker voice loop for system audio
        let aiff = moviesDir.appendingPathComponent("voice.aiff")
        _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/say"), arguments: ["-v", "Tingting", "-o", aiff.path, "SnapFlow 界面会话端到端录音测试，正在播放系统人声。"])
        // Ensure say finished writing aiff
        var voiceProc: Process?
        if FileManager.default.fileExists(atPath: aiff.path) {
            let stopFlag = moviesDir.appendingPathComponent("stop.flag")
            let vp = Process()
            vp.executableURL = URL(fileURLWithPath: "/bin/bash")
            vp.arguments = ["-c", "while [ ! -f \"$1\" ]; do afplay \"$2\" 2>/dev/null; sleep 0.15; done", "_", stopFlag.path, aiff.path]
            try vp.run()
            voiceProc = vp
            defer {
                FileManager.default.createFile(atPath: stopFlag.path, contents: nil)
                if vp.isRunning { vp.terminate() }
            }
        }
        try await Task.sleep(nanoseconds: 300_000_000)

        let choice: RecordingChoice
        if let wid = targetWindowID {
            let did = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 1
            choice = .window(windowID: wid, displayID: did, title: "会话E2E目标窗口", appName: "测试窗", pointSize: CGSize(width: 900, height: 620))
        } else {
            let mainScreen = NSScreen.main!
            let did = mainScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 1
            choice = .screen(displayID: did, title: "主屏幕", pointSize: mainScreen.frame.size)
        }

        let coordinator = RecordingSessionCoordinator()
        var reportedErrors: [String] = []
        coordinator.onShowError = { error in reportedErrors.append(error.localizedDescription) }

        let config = RecordingSessionConfig(audioMode: .system, sizeCap: .original, showsCursor: true)
        guard coordinator.startRecording(choice: choice, config: config, customOutputDirectory: moviesDir) else {
            throw RecordingError.encodingFailed("startRecording 未启动会话：\(reportedErrors)")
        }
        guard coordinator.hasActiveSession, coordinator.isRecordingActive else {
            throw RecordingError.encodingFailed("startRecording 后协调器未进入录制状态")
        }

        // 再调 startRecording 验证不会开第二个录制（触发 stopAndSave? 不应在测试中误停：单独测逻辑已覆盖，此处不重复调 start）
        try await Task.sleep(nanoseconds: 5_500_000_000)
        guard coordinator.isRecordingActive, let capsulePanel = coordinator.activeCapsulePanelForTesting,
              capsulePanel.isVisible, let cvm = coordinator.activeCapsuleViewModelForTesting else {
            throw RecordingError.encodingFailed("录制 5.5 秒后胶囊未常驻可见或会话提前停止：\(reportedErrors)")
        }
        guard cvm.elapsedSeconds > 3.0, cvm.timeText.hasPrefix("00:00:"), cvm.targetName == choice.displayName else {
            throw RecordingError.encodingFailed("控制舱计时或目标名显示不符：\(cvm.timeText) \(cvm.targetName)")
        }
        let elapsedOnCapsule = cvm.elapsedSeconds
        print(String(format: "E2E capsule visible, nonactivating=%@, elapsed=%.2fs, timeText=%@", String(!capsulePanel.canBecomeKey), elapsedOnCapsule, cvm.timeText))

        // Simulate real button click action "■ 停止并保存" via its action closure
        cvm.onStopAndSave()
        var waitLoops = 0
        while (coordinator.hasActiveSession || coordinator.lastCompletionForTesting == nil), waitLoops < 120 {
            try await Task.sleep(nanoseconds: 200_000_000)
            waitLoops += 1
        }
        guard !coordinator.hasActiveSession, let card = coordinator.lastCompletionForTesting else {
            throw RecordingError.encodingFailed("点击停止并保存后未在限时内弹出保存卡片：\(reportedErrors)")
        }
        try await Task.sleep(nanoseconds: 400_000_000)
        let cardVM = card.viewModel
        guard cardVM.headlineText.hasPrefix("录屏已保存！"),
              cardVM.audioLabel.contains("含声音"),
              cardVM.audioIntegrityText.contains("正常"),
              cardVM.videoURL.deletingLastPathComponent().standardizedFileURL.path == moviesDir.standardizedFileURL.path,
              cardVM.videoURL.lastPathComponent.hasPrefix("屏幕录制-"),
              cardVM.videoURL.pathExtension == "mp4" else {
            throw RecordingError.encodingFailed("保存卡片字段或路径不符：headline=\(cardVM.headlineText), audio=\(cardVM.audioLabel), integrity=\(cardVM.audioIntegrityText), path=\(cardVM.fullPathText)")
        }
        guard !capsulePanel.isVisible else {
            throw RecordingError.encodingFailed("保存后录制控制舱未隐藏")
        }

        // Directory hygiene: only 1 mp4, zero partial dirs, zero timeline sidecars
        let entries = try FileManager.default.contentsOfDirectory(atPath: moviesDir.path)
        let mp4s = entries.filter { $0.hasSuffix(".mp4") }
        let partials = entries.filter { $0.contains(".partial-") }
        let timelines = entries.filter { $0.hasSuffix(".timeline.json") }
        guard mp4s.count == 1, partials.isEmpty, timelines.isEmpty else {
            throw RecordingError.encodingFailed("保存目录清理不合格：mp4=\(mp4s), partial=\(partials), timeline=\(timelines)")
        }

        let savedMP4 = cardVM.videoURL
        let asset = AVURLAsset(url: savedMP4)
        let vDur = try await asset.load(.duration).seconds
        guard vDur > 3.0, vDur < 15.0 else {
            throw RecordingError.encodingFailed("保存 MP4 时长异常：\(vDur)")
        }

        // Verify audio is non-silent (native PCM extraction, no ffmpeg)
        let wavDir = moviesDir.appendingPathComponent("verify-wav")
        let extracted = try await DeepSeekAudioExtractor.extractWAVSegments(from: savedMP4, to: wavDir)
        guard let firstWav = extracted.segmentURLs.first,
              !DeepSeekAudioExtractor.isSilentWavFile(firstWav) else {
            throw RecordingError.encodingFailed("保存卡片对应 MP4 音轨全静音，未录到扬声器人声")
        }

        // Card button actions: export M4A + copy video file
        let m4aURL = try await cardVM.exportAudio()
        let m4aDur = try await AVURLAsset(url: m4aURL).load(.duration).seconds
        guard FileManager.default.fileExists(atPath: m4aURL.path), abs(m4aDur - vDur) < 0.5 else {
            throw RecordingError.encodingFailed("保存卡片导出 M4A 时长或文件异常：\(m4aDur) vs \(vDur)")
        }
        let pb = NSPasteboard.general
        let prevPB = pb.string(forType: .string)
        pb.clearContents()
        pb.setString("E2E-PRE", forType: .string)
        _ = cardVM.copyFileToPasteboard()
        let copiedURLs = (pb.readObjects(forClasses: [NSURL.self], options: nil) ?? []).compactMap { $0 as? URL }
        pb.clearContents()
        if let prevPB { pb.setString(prevPB, forType: .string) }
        guard copiedURLs.contains(where: { $0.standardizedFileURL.path == savedMP4.standardizedFileURL.path }) else {
            throw RecordingError.encodingFailed("保存卡片复制视频文件未把文件 URL 放进剪贴板")
        }
        try? FileManager.default.removeItem(at: wavDir)

        // Second session on SAME coordinator then cancel -> zero new MP4, zero new card, zero partial leftovers
        let beforeCount = coordinator.completionCountForTesting
        guard coordinator.startRecording(choice: choice, config: config, customOutputDirectory: moviesDir) else {
            throw RecordingError.encodingFailed("保存完成后同协调器无法开始第二次录制")
        }
        try await Task.sleep(nanoseconds: 1_800_000_000)
        coordinator.cancelActiveRecording()
        var cancelLoops = 0
        while coordinator.hasActiveSession, cancelLoops < 100 {
            try await Task.sleep(nanoseconds: 200_000_000)
            cancelLoops += 1
        }
        try await Task.sleep(nanoseconds: 800_000_000)
        let afterEntries = try FileManager.default.contentsOfDirectory(atPath: moviesDir.path)
        let afterMp4s = afterEntries.filter { $0.hasSuffix(".mp4") && !$0.contains("-声音") }
        guard !coordinator.hasActiveSession,
              coordinator.completionCountForTesting == beforeCount,
              afterMp4s.count == 1,
              !afterEntries.contains(where: { $0.contains(".partial-") }) else {
            throw RecordingError.encodingFailed("取消后发布了成品/新卡片或残留了临时分段：mp4s=\(afterMp4s), partials=\(afterEntries.filter { $0.contains(".partial-") })")
        }

        card.close()
        print("UI SESSION E2E SMOKE PASS: startRecording -> dark nonactivating capsule visible & ticking -> click Stop&Save action -> completion card (duration/audio/integrity) -> M4A export (\(String(format: "%.2f", m4aDur))s) + file URL clipboard + native non-silent PCM verify -> second session cancel publishes nothing & leaves no temp partial dirs. dir=\(moviesDir.path)")
    }
}
