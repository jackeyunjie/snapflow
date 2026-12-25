import AppKit
import Foundation

enum RecordingFormat: String {
    case mp4
    case gif
}

enum ScreenRecordingTarget: Equatable {
    case display(displayID: UInt32)
    case window(windowID: UInt32)
    case area(displayID: UInt32, localRect: CGRect)

    var displayIDHint: UInt32? {
        switch self {
        case .display(let id), .area(let id, _): return id
        case .window: return nil
        }
    }
}

enum RecordingSizeCap: String, CaseIterable {
    case original
    case p1080
    case p720

    var title: String {
        switch self {
        case .original: return "原始尺寸"
        case .p1080: return "1080p 上限"
        case .p720: return "720p 上限"
        }
    }

    func outputPixelSize(for native: CGSize) -> CGSize {
        let maxW = Int(native.width.rounded())
        let maxH = Int(native.height.rounded())
        guard maxW >= 2, maxH >= 2 else { return CGSize(width: 2, height: 2) }
        let longLimit: Double
        let shortLimit: Double
        switch self {
        case .original:
            return CGSize(width: evenDimension(maxW), height: evenDimension(maxH))
        case .p1080:
            longLimit = 1920
            shortLimit = 1080
        case .p720:
            longLimit = 1280
            shortLimit = 720
        }
        let longest = Double(max(maxW, maxH))
        let shortest = Double(min(maxW, maxH))
        let scale = min(1.0, min(longLimit / longest, shortLimit / shortest))
        return CGSize(
            width: evenDimension(Int((Double(maxW) * scale).rounded(.down))),
            height: evenDimension(Int((Double(maxH) * scale).rounded(.down)))
        )
    }

    private func evenDimension(_ value: Int) -> Int {
        let clamped = max(2, min(8192, value))
        return clamped % 2 == 0 ? clamped : clamped - 1
    }
}

struct RecordingDescriptor: Encodable {
    let path: String
    let format: String
    let bytes: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let duration: Double
    let frameCount: Int
    let droppedFrames: Int
    let sha256: String
    let audioMode: String
    let hasAudio: Bool
    let audioFrameCount: Int
    let droppedAudioFrames: Int
    let partial: Bool
    let stoppedEarly: Bool
    let startedAt: Date?
    let endedAt: Date?
    let audioDuration: Double?
    let timelinePath: String?
    let firstSamplePTS: Double?
    let lastSampleEndPTS: Double?
    let experimental: Bool

    init(
        path: String, format: String, bytes: Int, pixelWidth: Int, pixelHeight: Int,
        duration: Double, frameCount: Int, droppedFrames: Int, sha256: String,
        audioMode: String, hasAudio: Bool, audioFrameCount: Int, droppedAudioFrames: Int,
        partial: Bool = false, stoppedEarly: Bool = false,
        startedAt: Date? = nil, endedAt: Date? = nil,
        audioDuration: Double? = nil, timelinePath: String? = nil,
        firstSamplePTS: Double? = nil, lastSampleEndPTS: Double? = nil,
        experimental: Bool = false
    ) {
        self.path = path
        self.format = format
        self.bytes = bytes
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.duration = duration
        self.frameCount = frameCount
        self.droppedFrames = droppedFrames
        self.sha256 = sha256
        self.audioMode = audioMode
        self.hasAudio = hasAudio
        self.audioFrameCount = audioFrameCount
        self.droppedAudioFrames = droppedAudioFrames
        self.partial = partial
        self.stoppedEarly = stoppedEarly
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.audioDuration = audioDuration
        self.timelinePath = timelinePath
        self.firstSamplePTS = firstSamplePTS
        self.lastSampleEndPTS = lastSampleEndPTS
        self.experimental = experimental
    }
}

enum RecordingError: LocalizedError {
    case invalidConfiguration(String)
    case permissionRequired
    case noFrames
    case cancelled
    case encodingFailed(String)
    case audioDeviceUnavailable(String)
    case audioAccessDenied
    case audioCaptureFailed(String)
    case audioEncodingFailed(String)
    case gifFailed(videoPath: String, message: String)
    case partialOutput(RecordingPartialOutput)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let message): message
        case .permissionRequired: "需要屏幕录制与系统音频权限。请在系统设置 › 隐私与安全性 › 屏幕录制与系统音频中允许瞬图，再重试录制。"
        case .noFrames: "没有收到可录制的画面，未生成视频。"
        case .cancelled: "录制已取消，未生成文件。"
        case .encodingFailed(let message): "录制失败：\(message)"
        case .audioDeviceUnavailable(let message): "音频设备不可用：\(message)"
        case .audioAccessDenied: "需要麦克风权限。请先在 SnapFlow App 中授权，或在系统设置中允许瞬图使用麦克风。"
        case .audioCaptureFailed(let message): "音频采集失败：\(message)"
        case .audioEncodingFailed(let message): "音频编码失败：\(message)"
        case .gifFailed(let videoPath, let message): "GIF 转换失败：\(message)。MP4 源视频已保留：\(videoPath)"
        case .partialOutput(let details): "录制未完整完成。可靠分段与时间轴已保留：\(details.timelinePath ?? "无时间轴文件")"
        }
    }
}
