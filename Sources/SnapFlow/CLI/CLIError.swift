import Foundation

enum CLIError: Error, Equatable {
    case usage(String)
    case invalidInput(String)
    case permissionRequired
    case notFound(String)
    case captureFailed(String)
    case outputExists(String)
    case noText(width: Int, height: Int, attempts: [OCRAttempt])
    case notImplemented(String)
    case encodingFailed(String)
    case audioDeviceUnavailable(String)
    case audioAccessDenied
    case audioCaptureFailed(String)
    case audioEncodingFailed(String)
    case cancelled
    case partialOutput(RecordingPartialOutput)

    var code: String {
        switch self {
        case .usage: "USAGE_ERROR"
        case .invalidInput: "INVALID_INPUT"
        case .permissionRequired: "PERMISSION_REQUIRED"
        case .notFound: "NOT_FOUND"
        case .captureFailed: "CAPTURE_FAILED"
        case .outputExists: "OUTPUT_EXISTS"
        case .noText: "NO_TEXT"
        case .notImplemented: "NOT_IMPLEMENTED"
        case .encodingFailed: "ENCODING_FAILED"
        case .audioDeviceUnavailable: "AUDIO_DEVICE_UNAVAILABLE"
        case .audioAccessDenied: "AUDIO_ACCESS_DENIED"
        case .audioCaptureFailed: "AUDIO_CAPTURE_FAILED"
        case .audioEncodingFailed: "AUDIO_ENCODING_FAILED"
        case .cancelled: "CANCELLED"
        case .partialOutput: "PARTIAL_OUTPUT"
        }
    }

    var exitCode: Int32 {
        switch self {
        case .usage, .invalidInput, .notImplemented: 2
        case .permissionRequired, .audioAccessDenied: 3
        case .notFound, .cancelled: 4
        case .captureFailed, .encodingFailed, .audioDeviceUnavailable, .audioCaptureFailed, .audioEncodingFailed, .partialOutput: 5
        case .outputExists: 6
        case .noText: 7
        }
    }

    var message: String {
        switch self {
        case .usage(let message), .invalidInput(let message), .notFound(let message),
             .captureFailed(let message), .outputExists(let message), .notImplemented(let message),
             .encodingFailed(let message), .audioDeviceUnavailable(let message),
             .audioCaptureFailed(let message), .audioEncodingFailed(let message): message
        case .audioAccessDenied: RecordingError.audioAccessDenied.localizedDescription
        case .cancelled: RecordingError.cancelled.localizedDescription
        case .partialOutput(let details): "录制未完整完成。可靠分段与时间轴：\(details.timelinePath ?? "无时间轴文件")"
        case .permissionRequired: "屏幕录制权限未授予。CLI 不会自动弹窗；请先在 SnapFlow App 中授权。"
        case .noText(let width, let height, let attempts):
            OCRError.noText(width: width, height: height, attempts: attempts).localizedDescription
        }
    }

    static func wrap(_ error: Error) -> CLIError {
        if let error = error as? CLIError { return error }
        if let error = error as? CaptureError {
            switch error {
            case .permissionRequired: return .permissionRequired
            case .windowUnavailable: return .notFound(error.localizedDescription)
            case .displayUnavailable, .invalidSelection: return .invalidInput(error.localizedDescription)
            case .captureFailed(let message): return .captureFailed(message)
            }
        }
        if let error = error as? TableSnapshotError {
            switch error {
            case .noTableInClipboard, .invalidTable:
                return .invalidInput(error.localizedDescription)
            case .renderFailed:
                return .captureFailed(error.localizedDescription)
            }
        }
        if let error = error as? OCRError {
            switch error {
            case .noText(let width, let height, let attempts):
                return .noText(width: width, height: height, attempts: attempts)
            case .invalidImage: return .invalidInput(error.localizedDescription)
            case .recognitionFailed: return .captureFailed(error.localizedDescription)
            }
        }
        if let error = error as? RecordingError {
            switch error {
            case .permissionRequired: return .permissionRequired
            case .invalidConfiguration(let message): return .invalidInput(message)
            case .noFrames, .encodingFailed: return .captureFailed(error.localizedDescription)
            case .cancelled: return .cancelled
            case .partialOutput(let details): return .partialOutput(details)
            case .audioDeviceUnavailable: return .audioDeviceUnavailable(error.localizedDescription)
            case .audioAccessDenied: return .audioAccessDenied
            case .audioCaptureFailed: return .audioCaptureFailed(error.localizedDescription)
            case .audioEncodingFailed: return .audioEncodingFailed(error.localizedDescription)
            case .gifFailed: return .encodingFailed(error.localizedDescription)
            }
        }
        if let error = error as? TranscriptionError {
            switch error {
            case .noAudioTrack, .invalidWAV:
                return .invalidInput(error.localizedDescription)
            case .cancelled:
                return .cancelled
            default:
                return .encodingFailed(FeedbackInfoBuilder.redactSecrets(error.localizedDescription))
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(nsError.code) {
            return .notFound("输入文件不存在。")
        }
        return .captureFailed(error.localizedDescription)
    }
}
