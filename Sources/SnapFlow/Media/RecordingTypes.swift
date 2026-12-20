import Foundation

enum RecordingFormat: String {
    case mp4
    case gif
}

struct RecordingDescriptor: Encodable {
    let path: String
    let format: String
    let bytes: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let duration: Double
    let frameCount: Int
    let sha256: String
}

enum RecordingError: LocalizedError {
    case invalidConfiguration(String)
    case permissionRequired
    case noFrames
    case cancelled
    case encodingFailed(String)
    case gifFailed(videoPath: String, message: String)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let message): message
        case .permissionRequired: "需要屏幕录制权限。请在系统设置 › 隐私与安全性 › 屏幕录制与系统音频中允许瞬图，再重试录制。"
        case .noFrames: "没有收到可录制的画面，未生成视频。"
        case .cancelled: "录制已取消，未生成文件。"
        case .encodingFailed(let message): "录制失败：\(message)"
        case .gifFailed(let videoPath, let message): "GIF 转换失败：\(message)。MP4 源视频已保留：\(videoPath)"
        }
    }
}
