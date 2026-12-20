import AppKit
import AVFoundation
import ScreenCaptureKit

@MainActor
final class ScreenRecorder: NSObject, SCStreamDelegate, SCStreamOutput {
    var allowsPermissionPrompt = true
    var automaticallyStopsAtLimit = true
    var onAutomaticCompletion: ((Result<RecordingDescriptor, Error>) -> Void)?
    var diagnosticPreparationHook: (() async -> Void)?
    private(set) var isRecording = false
    private(set) var terminalError: Error?
    var isPreparing: Bool { state == .preparing }
    var elapsed: TimeInterval { startedAt.map { Date().timeIntervalSince($0) } ?? 0 }

    private enum State {
        case idle, preparing, recording, stopping, cancelled, failed, finished
    }

    private var state = State.idle
    private var generation: UInt = 0
    private var stream: SCStream?
    private var frameWriter: VideoFrameWriter?
    private let frameSink = RecordingFrameSink()
    private var temporaryVideoURL: URL?
    private var outputURL: URL?
    private var format = RecordingFormat.mp4
    private var fps = 12
    private var maximumWidth = 960
    private var overwrite = false
    private var sourceSize = CGSize.zero
    private var startedAt: Date?
    private var limitTask: Task<Void, Never>?
    private var streamError: Error?
    private let callbackQueue = DispatchQueue(label: "ai.snapflow.recording-callback")

    func start(
        displayID: UInt32,
        format: RecordingFormat,
        fps: Int = 12,
        maxWidth: Int = 960,
        outputURL: URL,
        overwrite: Bool = false
    ) async throws {
        guard state == .idle || state == .finished || state == .failed else {
            throw RecordingError.invalidConfiguration("已有录制任务，请先停止或取消。")
        }
        guard (1...30).contains(fps), (160...1920).contains(maxWidth) else {
            throw RecordingError.invalidConfiguration("录制帧率必须为 1–30 fps，GIF 宽度必须为 160–1920 像素。")
        }
        guard outputURL.pathExtension.lowercased() == format.rawValue else {
            throw RecordingError.invalidConfiguration("输出扩展名必须与录制格式一致。")
        }
        try OutputWriter.preflight(outputURL, overwrite: overwrite)
        generation &+= 1
        let token = generation
        state = .preparing
        frameSink.clear()
        stream = nil
        frameWriter = nil
        temporaryVideoURL = nil
        startedAt = nil
        terminalError = nil
        self.outputURL = outputURL
        self.format = format
        self.fps = fps
        self.maximumWidth = maxWidth
        self.overwrite = overwrite
        streamError = nil

        var localStream: SCStream?
        var localWriter: VideoFrameWriter?
        var localTemporary: URL?
        do {
            if let diagnosticPreparationHook {
                await diagnosticPreparationHook()
                try ensurePreparing(token)
            }
            if !CGPreflightScreenCaptureAccess() {
                guard allowsPermissionPrompt, CGRequestScreenCaptureAccess() else {
                    throw RecordingError.permissionRequired
                }
            }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            try ensurePreparing(token)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw CaptureError.displayUnavailable
            }
            let excluded = content.windows.filter {
                $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
            }
            let filter = SCContentFilter(display: display, excludingWindows: excluded)
            let configuration = SCStreamConfiguration()
            configuration.width = display.width
            configuration.height = display.height
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
            configuration.queueDepth = 5
            configuration.showsCursor = true
            configuration.capturesAudio = false
            sourceSize = CGSize(width: display.width, height: display.height)

            let temporary = FileManager.default.temporaryDirectory
                .appendingPathComponent("SnapFlow-recording-\(UUID().uuidString).mp4")
            let writer = try VideoFrameWriter(
                outputURL: temporary, width: display.width, height: display.height, fps: fps
            )
            localWriter = writer
            localTemporary = temporary
            temporaryVideoURL = temporary
            frameWriter = writer
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            localStream = stream
            self.stream = stream
            frameSink.set(stream: stream, writer: writer)
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: callbackQueue)
            try await stream.startCapture()
            try ensurePreparing(token)
            state = .recording
            isRecording = true
            startedAt = Date()
            if automaticallyStopsAtLimit {
                limitTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 120_000_000_000)
                    guard !Task.isCancelled else { return }
                    await self?.automaticStop()
                }
            }
        } catch {
            try? await localStream?.stopCapture()
            await localWriter?.cancel()
            if let localTemporary { try? FileManager.default.removeItem(at: localTemporary) }
            if generation == token {
                frameSink.clear()
                stream = nil
                frameWriter = nil
                temporaryVideoURL = nil
                startedAt = nil
                isRecording = false
                state = .idle
            }
            throw mapped(error)
        }
    }

    func stop() async throws -> RecordingDescriptor {
        guard state == .recording, let frameWriter, let temporaryVideoURL, let outputURL else {
            throw RecordingError.invalidConfiguration("当前没有可停止的录制。")
        }
        state = .stopping
        frameSink.clear()
        isRecording = false
        limitTask?.cancel()
        limitTask = nil
        do {
            try await stream?.stopCapture()
            if let streamError { throw streamError }
            let frameCount = try await frameWriter.finish()
            let asset = AVURLAsset(url: temporaryVideoURL)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0, duration <= 121 else {
                throw RecordingError.encodingFailed("生成的视频时长无效。")
            }
            let descriptor: RecordingDescriptor
            switch format {
            case .mp4:
                let output = try OutputWriter.writeMedia(
                    from: temporaryVideoURL, to: outputURL, overwrite: overwrite,
                    pixelWidth: Int(sourceSize.width), pixelHeight: Int(sourceSize.height)
                )
                descriptor = RecordingDescriptor(
                    path: output.path, format: format.rawValue, bytes: output.bytes,
                    pixelWidth: output.pixelWidth, pixelHeight: output.pixelHeight,
                    duration: duration, frameCount: frameCount, sha256: output.sha256
                )
            case .gif:
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try await GIFEncoder.encode(
                            asset: asset, to: outputURL, fps: self.fps, maxWidth: self.maximumWidth,
                            overwrite: self.overwrite
                        )
                    }.value
                } catch {
                    state = .failed
                    throw RecordingError.gifFailed(videoPath: temporaryVideoURL.path, message: error.localizedDescription)
                }
                guard let source = CGImageSourceCreateWithURL(outputURL as CFURL, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int else {
                    state = .failed
                    throw RecordingError.gifFailed(videoPath: temporaryVideoURL.path, message: "GIF 无法回读")
                }
                let data = try Data(contentsOf: outputURL)
                descriptor = RecordingDescriptor(
                    path: outputURL.path, format: format.rawValue, bytes: data.count,
                    pixelWidth: width, pixelHeight: height, duration: duration,
                    frameCount: CGImageSourceGetCount(source), sha256: OutputWriter.sha256(data)
                )
                try? FileManager.default.removeItem(at: temporaryVideoURL)
            }
            state = .finished
            terminalError = nil
            startedAt = nil
            return descriptor
        } catch {
            let mappedError = mapped(error)
            state = .failed
            terminalError = mappedError
            isRecording = false
            startedAt = nil
            throw mappedError
        }
    }

    func cancel() async {
        guard state == .recording || state == .preparing else { return }
        generation &+= 1
        let token = generation
        state = .cancelled
        frameSink.clear()
        isRecording = false
        limitTask?.cancel()
        limitTask = nil
        let streamToCancel = stream
        let writerToCancel = frameWriter
        let temporaryToCancel = temporaryVideoURL
        stream = nil
        frameWriter = nil
        temporaryVideoURL = nil
        startedAt = nil
        terminalError = nil
        try? await streamToCancel?.stopCapture()
        await writerToCancel?.cancel()
        if let temporaryToCancel { try? FileManager.default.removeItem(at: temporaryToCancel) }
        if generation == token { state = .idle }
    }

    func injectStreamFailureForDiagnostic(_ error: Error) {
        Task { @MainActor [weak self] in
            await self?.handleStreamFailure(error)
        }
    }

    nonisolated func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [Any],
              let attachment = attachments.first as? [String: Any],
              let rawStatus = attachment[SCStreamFrameInfo.status.rawValue] as? Int,
              SCFrameStatus(rawValue: rawStatus) == .complete else { return }
        frameSink.append(sampleBuffer, from: stream)
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in
            await self?.handleStreamFailure(error, source: stream)
        }
    }

    private func handleStreamFailure(_ error: Error, source: SCStream? = nil) async {
        guard state == .recording else { return }
        if let source, source !== stream { return }
        streamError = error
        isRecording = false
        do {
            _ = try await stop()
            onAutomaticCompletion?(.failure(error))
        } catch {
            onAutomaticCompletion?(.failure(error))
        }
    }

    private func ensurePreparing(_ token: UInt) throws {
        guard generation == token, state == .preparing else { throw RecordingError.cancelled }
    }

    private func automaticStop() async {
        guard state == .recording else { return }
        do {
            let descriptor = try await stop()
            onAutomaticCompletion?(.success(descriptor))
        } catch {
            onAutomaticCompletion?(.failure(error))
        }
    }

    private func mapped(_ error: Error) -> Error {
        if error is RecordingError || error is CLIError || error is CaptureError { return error }
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain && [-3801, -3803].contains(nsError.code) {
            return RecordingError.permissionRequired
        }
        if nsError.localizedDescription.localizedCaseInsensitiveContains("permission") ||
            nsError.localizedDescription.localizedCaseInsensitiveContains("declined") {
            return RecordingError.permissionRequired
        }
        return RecordingError.encodingFailed(error.localizedDescription)
    }
}


private final class RecordingFrameSink: @unchecked Sendable {
    private let lock = NSLock()
    private var stream: SCStream?
    private var writer: VideoFrameWriter?

    func set(stream: SCStream, writer: VideoFrameWriter) {
        lock.lock()
        self.stream = stream
        self.writer = writer
        lock.unlock()
    }

    func clear() {
        lock.lock()
        stream = nil
        writer = nil
        lock.unlock()
    }

    func append(_ sampleBuffer: CMSampleBuffer, from source: SCStream) {
        lock.lock()
        guard stream === source, let writer else {
            lock.unlock()
            return
        }
        lock.unlock()
        writer.append(sampleBuffer)
    }
}
