import Foundation

enum RecordingAudioMode: String, Encodable {
    case none
    case system
    case microphone
    case mix
}

enum RecordingContract {
    static func isValidRecordedDuration(_ duration: TimeInterval, limit: TimeInterval) -> Bool {
        duration.isFinite && duration >= max(0.01, limit - 1) && duration <= limit + 1
    }

    static func isValidUserStoppedDuration(_ duration: TimeInterval) -> Bool {
        duration.isFinite && duration > 0
    }

    static func isCompleteSegment(targetDuration: Double, capturedDuration: Double, reachedLimit: Bool, fps: Int) -> Bool {
        reachedLimit && capturedDuration + max(1 / Double(fps), 0.05) >= targetDuration
    }

    static func hasCompleteAudioCoverage(videoDuration: Double, audioEnd: Double, fps: Int) -> Bool {
        videoDuration.isFinite && videoDuration > 0 && audioEnd.isFinite &&
            audioEnd + 1 / Double(fps) + 1_024 / 48_000 >= videoDuration
    }

    static func validate(
        format: RecordingFormat,
        audioMode: RecordingAudioMode,
        fps: Int,
        maxWidth: Int,
        durationSeconds: Double
    ) throws {
        guard (1...30).contains(fps), (160...1920).contains(maxWidth) else {
            throw CLIError.invalidInput("录制帧率必须为 1–30 fps，GIF 宽度必须为 160–1920 像素。")
        }
        guard (1...120).contains(durationSeconds) else {
            throw CLIError.invalidInput("录制时长必须为 1–120 秒。")
        }
        guard format != .gif || audioMode == .none else {
            throw CLIError.invalidInput("GIF 只支持静音录制，请使用 --audio none。")
        }
    }
}
