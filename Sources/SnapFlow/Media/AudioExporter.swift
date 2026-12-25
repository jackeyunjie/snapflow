import AVFoundation
import Foundation

enum AudioExportError: LocalizedError {
    case noAudioTrack
    case sessionUnavailable
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .noAudioTrack:
            return "该视频没有音轨（可能是静音录制），无法导出声音。"
        case .sessionUnavailable:
            return "当前系统不支持导出 M4A 音频。"
        case .exportFailed(let message):
            return "导出 M4A 失败：\(message)"
        }
    }
}

enum AudioExporter {
    static func uniqueM4AURL(forVideo videoURL: URL) -> URL {
        let dir = videoURL.deletingLastPathComponent()
        let base = videoURL.deletingPathExtension().lastPathComponent
        var candidate = dir.appendingPathComponent("\(base)-声音.m4a")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base)-声音-\(counter).m4a")
            counter += 1
        }
        return candidate
    }

    @discardableResult
    static func exportM4A(from videoURL: URL, to explicitDestination: URL? = nil) async throws -> URL {
        let destination = explicitDestination ?? uniqueM4AURL(forVideo: videoURL)
        if explicitDestination != nil, FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        let asset = AVURLAsset(url: videoURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else { throw AudioExportError.noAudioTrack }

        if let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A),
           session.supportedFileTypes.contains(.m4a) {
            do {
                try await runExport(session, outputURL: destination, fileType: .m4a)
                return destination
            } catch {
                try? FileManager.default.removeItem(at: destination)
                if error is CancellationError || Task.isCancelled { throw error }
            }
        }
        guard let passthrough = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
              passthrough.supportedFileTypes.contains(.m4a) else {
            throw AudioExportError.sessionUnavailable
        }
        do {
            try await runExport(passthrough, outputURL: destination, fileType: .m4a)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return destination
    }

    private static func runExport(_ export: AVAssetExportSession, outputURL: URL, fileType: AVFileType) async throws {
        export.outputURL = outputURL
        export.outputFileType = fileType
        export.shouldOptimizeForNetworkUse = false
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                export.exportAsynchronously {
                    switch export.status {
                    case .completed:
                        continuation.resume()
                    case .cancelled:
                        continuation.resume(throwing: CancellationError())
                    default:
                        continuation.resume(throwing: AudioExportError.exportFailed(export.error?.localizedDescription ?? "未知导出错误"))
                    }
                }
            }
        } onCancel: {
            export.cancelExport()
        }
    }
}
