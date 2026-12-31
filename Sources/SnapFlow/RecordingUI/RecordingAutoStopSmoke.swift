import AppKit
import AVFoundation
import Foundation

@MainActor
enum RecordingAutoStopSmoke {
    static func run() async throws {
        let ud = UserDefaults.standard
        let oldMode = ud.string(forKey: RecordingAutoStopPreferences.modeKey)
        let hadSeconds = ud.object(forKey: RecordingAutoStopPreferences.secondsKey) != nil
        let oldSeconds = ud.double(forKey: RecordingAutoStopPreferences.secondsKey)
        defer {
            if let oldMode { ud.set(oldMode, forKey: RecordingAutoStopPreferences.modeKey) }
            else { ud.removeObject(forKey: RecordingAutoStopPreferences.modeKey) }
            if hadSeconds { ud.set(oldSeconds, forKey: RecordingAutoStopPreferences.secondsKey) }
            else { ud.removeObject(forKey: RecordingAutoStopPreferences.secondsKey) }
        }

        ud.removeObject(forKey: RecordingAutoStopPreferences.modeKey)
        ud.removeObject(forKey: RecordingAutoStopPreferences.secondsKey)
        guard RecordingAutoStopMode.allCases == [.manual, .duration],
              RecordingAutoStopPreferences.mode == .manual,
              RecordingSessionConfig().autoStopMode == .manual else {
            throw CaptureError.captureFailed("默认自动停必须为 manual（默认不自动停）")
        }

        ud.set("sceneChange", forKey: RecordingAutoStopPreferences.modeKey)
        guard RecordingAutoStopPreferences.mode == .manual,
              RecordingSessionConfig().autoStopMode == .manual else {
            throw CaptureError.captureFailed("旧的 sceneChange 持久化配置未安全回退为 manual")
        }
        ud.removeObject(forKey: RecordingAutoStopPreferences.modeKey)

        let vm = RecordingPickerViewModel()
        guard vm.autoStopMode == .manual, vm.currentConfig.autoStopMode == .manual,
              vm.autoStopSummaryText == "不限分钟，手动停止保存" else {
            throw CaptureError.captureFailed("选择面板默认自动停配置不符")
        }
        vm.autoStopMode = .duration
        vm.autoStopSeconds = 83
        guard vm.currentConfig.autoStopMode == .duration, vm.currentConfig.autoStopSeconds == 83,
              RecordingAutoStopPreferences.mode == .duration else {
            throw CaptureError.captureFailed("选择面板定时自动停未写入 config 或未持久化")
        }
        vm.autoStopSeconds = 1
        guard vm.currentConfig.autoStopSeconds == 5 else {
            throw CaptureError.captureFailed("定时自动停最小 5 秒防误触保护失效")
        }
        ud.removeObject(forKey: RecordingAutoStopPreferences.modeKey)
        ud.removeObject(forKey: RecordingAutoStopPreferences.secondsKey)
        print("PASS AUTO-1 Default manual only, legacy sceneChange fallback to manual, config propagation & min guard")

        guard let screen = NSScreen.main,
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
            throw CaptureError.displayUnavailable
        }
        let tempDir = URL(fileURLWithPath: "/tmp/SnapFlow-auto-stop-smoke-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let coordinator = RecordingSessionCoordinator()
        let area = CGRect(x: 120, y: 120, width: 640, height: 360)
        let choice = RecordingChoice.area(displayID: displayID, localRect: area)
        let targetSecs = 5.5
        let cfg = RecordingSessionConfig(audioMode: .none, autoStopMode: .duration, autoStopSeconds: targetSecs)
        let startWall = Date().timeIntervalSince1970
        guard coordinator.startRecording(choice: choice, config: cfg, customOutputDirectory: tempDir) else {
            throw CaptureError.captureFailed("定时自动停自检无法启动真实录制")
        }
        guard coordinator.hasActiveSession, coordinator.activeCapsuleViewModelForTesting?.autoStopHintText.contains("剩余") == true else {
            throw CaptureError.captureFailed("启动后未显示定时自动停剩余秒数")
        }

        while Date().timeIntervalSince1970 - startWall < 3.0 {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let stillActiveAt3s = coordinator.hasActiveSession

        var wallAtStop = -1.0
        let deadline = startWall + 30.0
        while Date().timeIntervalSince1970 < deadline {
            if !coordinator.hasActiveSession, coordinator.completionCountForTesting >= 1 {
                wallAtStop = Date().timeIntervalSince1970 - startWall
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }

        guard stillActiveAt3s else {
            coordinator.cancelActiveRecording()
            throw CaptureError.captureFailed("定时自动停 3 秒时提前误停")
        }
        guard wallAtStop >= targetSecs - 0.3, wallAtStop <= 30 else {
            coordinator.cancelActiveRecording()
            throw CaptureError.captureFailed("定时自动停未在预期时间自动停止，wall=\(wallAtStop)")
        }

        let mp4s = ((try? FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "mp4" }
        guard mp4s.count == 1 else {
            throw CaptureError.captureFailed("定时自动停成品 MP4 数量异常：\(mp4s.count)")
        }
        let videoURL = mp4s[0]
        let asset = AVURLAsset(url: videoURL)
        let cmDuration = try await asset.load(.duration)
        let mediaSeconds = CMTimeGetSeconds(cmDuration)
        let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: tempDir.path)) ?? []).filter {
            $0.contains(".partial-")
        }
        guard mediaSeconds >= 4.8, mediaSeconds <= 10.0, leftovers.isEmpty,
              coordinator.activeBoundaryWindowForTesting == nil else {
            throw CaptureError.captureFailed("定时自动停成片时长或临时目录清理异常：duration=\(mediaSeconds), leftovers=\(leftovers)")
        }

        if let card = coordinator.lastCompletionForTesting {
            card.close()
        }
        try? FileManager.default.removeItem(at: tempDir)
        print(String(format: "PASS AUTO-2 Live timed auto-stop without manual stop: target=%.1fs, wall=%.2fs, media=%.2fs, card shown & closed, temp cleaned", targetSecs, wallAtStop, mediaSeconds))
    }
}
