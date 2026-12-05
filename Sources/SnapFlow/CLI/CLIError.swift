import Foundation

enum CLIError: Error, Equatable {
    case usage(String)
    case invalidInput(String)
    case permissionRequired
    case notFound(String)
    case captureFailed(String)
    case outputExists(String)
    case noText
    case notImplemented(String)
    case encodingFailed(String)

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
        }
    }

    var exitCode: Int32 {
        switch self {
        case .usage, .invalidInput, .notImplemented: 2
        case .permissionRequired: 3
        case .notFound: 4
        case .captureFailed, .encodingFailed: 5
        case .outputExists: 6
        case .noText: 7
        }
    }

    var message: String {
        switch self {
        case .usage(let message), .invalidInput(let message), .notFound(let message),
             .captureFailed(let message), .outputExists(let message), .notImplemented(let message),
             .encodingFailed(let message): message
        case .permissionRequired: "屏幕录制权限未授予。CLI 不会自动弹窗；请先在 SnapFlow App 中授权。"
        case .noText: "图片中没有识别到文字。剪贴板未被修改。"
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
        if let error = error as? OCRError {
            switch error {
            case .noText: return .noText
            case .invalidImage: return .invalidInput(error.localizedDescription)
            case .recognitionFailed(let message): return .captureFailed(message)
            }
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(nsError.code) {
            return .notFound("输入文件不存在。")
        }
        return .invalidInput(error.localizedDescription)
    }
}
