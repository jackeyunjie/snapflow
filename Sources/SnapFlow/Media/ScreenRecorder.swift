import AppKit
import AVFoundation
import ScreenCaptureKit

@MainActor
final class ScreenRecorder: NSObject, SCStreamDelegate, SCStreamOutput {
    var allowsPermissionPrompt = true
    var automaticallyStopsAtLimit = true
    var allowsEarlyStop = false
    var onAutomaticCompletion: ((Result<RecordingDescriptor, Error>) -> Void)?
    var diagnosticPreparationHook: (() async -> Void)?
    var diagnosticBeforeStopReturn: (() async -> Void)?
    nonisolated(unsafe) var diagnosticSampleHandler: ((SCStreamOutputType, CMSampleBuffer) -> Void)?
    var diagnosticAudioHandler: ((AudioChannel, CMSampleBuffer) -> Void)?
    var diagnosticMixerHandler: ((String) -> Void)?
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
    private var audioController: RecordingAudioController?
    private var mixerDroppedAudioFrames = 0
    private let frameSink = RecordingFrameSink()
    private var temporaryVideoURL: URL?
    private var outputURL: URL?
    private var format = RecordingFormat.mp4
    private var audioMode = RecordingAudioMode.none
    private var fps = 12
    private var durationLimit: TimeInterval = 120
    private var maximumWidth = 960
    private var overwrite = false
    private var sourceSize = CGSize.zero
    private var startedAt: Date?
    private var limitTask: Task<Void, Never>?
    private var streamError: Error?
    private var stopTask: Task<RecordingDescriptor, Error>?
    private var lastDescriptor: RecordingDescriptor?
    private var cancelRequested = false
    private var completionDelivered = false
    private var publicationBackup: URL?
    private var publicationWritten = false
    private let callbackQueue = DispatchQueue(label: "ai.snapflow.recording-callback")

    func start(
        displayID: UInt32,
        format: RecordingFormat,
        fps: Int = 12,
        maxWidth: Int = 960,
        audioMode: RecordingAudioMode = .none,
        durationLimit: TimeInterval = 120,
        outputURL: URL,
        overwrite: Bool = false
    ) async throws {
        guard state == .idle || state == .finished || state == .failed else {
            throw RecordingError.invalidConfiguration("已有录制任务，请先停止或取消。")
        }
        guard (1...30).contains(fps), (160...1920).contains(maxWidth) else {
            throw RecordingError.invalidConfiguration("录制帧率必须为 1–30 fps，GIF 宽度必须为 160–1920 像素。")
        }
        guard format != .gif || audioMode == .none else {
            throw RecordingError.invalidConfiguration("GIF 只支持静音录制。")
        }
        guard outputURL.pathExtension.lowercased() == format.rawValue else {
            throw RecordingError.invalidConfiguration("输出扩展名必须与录制格式一致。")
        }
        guard (1...300).contains(durationLimit) else {
            throw RecordingError.invalidConfiguration("单段录制时长上限必须为 1–300 秒。")
        }
        try OutputWriter.preflight(outputURL, overwrite: overwrite)
        generation &+= 1
        let token = generation
        state = .preparing
        frameSink.clear()
        frameSink.onFailure = { [weak self] error, source in
            Task { @MainActor in await self?.handleStreamFailure(error, source: source) }
        }
        stream = nil
        frameWriter = nil
        temporaryVideoURL = nil
        startedAt = nil
        terminalError = nil
        self.outputURL = outputURL
        self.format = format
        self.fps = fps
        self.maximumWidth = maxWidth
        self.audioMode = audioMode
        self.durationLimit = durationLimit
        self.overwrite = overwrite
        streamError = nil
        audioController = nil
        stopTask = nil
        lastDescriptor = nil
        cancelRequested = false
        completionDelivered = false
        publicationBackup = nil
        publicationWritten = false
        mixerDroppedAudioFrames = 0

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
            configuration.capturesAudio = format == .mp4 && (audioMode == .system || audioMode == .mix)
            configuration.sampleRate = 48_000
            configuration.channelCount = 2
            sourceSize = CGSize(width: display.width, height: display.height)

            let temporary = FileManager.default.temporaryDirectory
                .appendingPathComponent("SnapFlow-recording-\(UUID().uuidString).mp4")
            let writer = try VideoFrameWriter(
                outputURL: temporary, width: display.width, height: display.height, fps: fps,
                audioMode: format == .mp4 ? audioMode : .none
            )
            localWriter = writer
            localTemporary = temporary
            temporaryVideoURL = temporary
            frameWriter = writer
            let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
            localStream = stream
            self.stream = stream
            frameSink.set(stream: stream, writer: writer)
            if format == .mp4, audioMode == .microphone || audioMode == .mix {
                let controller = RecordingAudioController()
                controller.diagnosticInputHandler = diagnosticAudioHandler
                controller.diagnosticMixerHandler = diagnosticMixerHandler
                await controller.configure(
                    onSample: { [frameSink] sample in try frameSink.appendCapturedAudio(sample) },
                    onFailure: { [weak self] error in
                        Task { @MainActor in await self?.handleStreamFailure(error) }
                    }
                )
                audioController = controller
                frameSink.audioController = controller
                try await controller.prepare(mode: audioMode, allowsPermissionPrompt: allowsPermissionPrompt)
                try ensurePreparing(token)
            }
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: callbackQueue)
            if configuration.capturesAudio {
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: callbackQueue)
            }
            try await stream.startCapture()
            try await audioController?.startMicrophone()
            try ensurePreparing(token)
            state = .recording
            isRecording = true
            startedAt = Date()
            if automaticallyStopsAtLimit {
                limitTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(durationLimit * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    await self?.automaticStop()
                }
            }
        } catch {
            try? await localStream?.stopCapture()
            await audioController?.cancel()
            audioController = nil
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
        if let stopTask { return try await stopTask.value }
        if state == .finished, let lastDescriptor, completionDelivered { return lastDescriptor }
        if state == .failed, let terminalError { throw terminalError }
        if state == .cancelled { throw RecordingError.cancelled }
        guard state == .recording, let frameWriter, let temporaryVideoURL, let outputURL else {
            throw RecordingError.invalidConfiguration("当前没有可停止的录制。")
        }
        state = .stopping
        isRecording = false
        limitTask?.cancel()
        limitTask = nil
        let task = Task { @MainActor [self] in
            try await finishStop(frameWriter: frameWriter, temporaryVideoURL: temporaryVideoURL, outputURL: outputURL)
        }
        stopTask = task
        do {
            let descriptor = try await task.value
            if let diagnosticBeforeStopReturn { await diagnosticBeforeStopReturn() }
            try ensureNotCancelled()
            completionDelivered = true
            if let publicationBackup { try? FileManager.default.removeItem(at: publicationBackup) }
            publicationBackup = nil
            stopTask = nil
            lastDescriptor = descriptor
            return descriptor
        } catch {
            stopTask = nil
            if let terminalError { throw terminalError }
            throw error
        }
    }

    private func finishStop(frameWriter: VideoFrameWriter, temporaryVideoURL: URL, outputURL: URL) async throws -> RecordingDescriptor {
        let captureStartedAt = startedAt
        do {
            do {
                try await stream?.stopCapture()
            } catch {
                if streamError == nil { streamError = error }
            }
            do {
                try await audioController?.stop()
            } catch {
                if streamError == nil { streamError = error }
            }
            mixerDroppedAudioFrames = audioController?.droppedFrames ?? 0
            audioController = nil
            frameSink.clear()
            try ensureNotCancelled()
            if let streamError { throw streamError }
            let report = try await frameWriter.finish()
            try ensureNotCancelled()
            let asset = AVURLAsset(url: temporaryVideoURL)
            let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
            let audioDuration = try await audioTrack?.load(.timeRange).duration.seconds ?? 0
            if audioMode != .none, audioTrack == nil || report.audioFrames == 0 || audioDuration <= 0 {
                throw RecordingError.audioCaptureFailed("没有写出真实音轨，未发布有声录制。")
            }
            let duration = try await asset.load(.duration).seconds
            let durationIsValid = RecordingContract.isValidRecordedDuration(duration, limit: durationLimit) ||
                allowsEarlyStop && RecordingContract.isValidUserStoppedDuration(duration)
            guard durationIsValid else {
                throw RecordingError.encodingFailed(String(format: "生成的视频时长与本次请求不符（实际 %.3f 秒，请求 %.1f 秒）。", duration, durationLimit))
            }
            try ensureNotCancelled()
            if overwrite, FileManager.default.fileExists(atPath: outputURL.path) {
                let backup = outputURL.deletingLastPathComponent()
                    .appendingPathComponent(".\(outputURL.lastPathComponent).backup-\(UUID().uuidString)")
                try FileManager.default.linkItem(at: outputURL, to: backup)
                publicationBackup = backup
            }
            let descriptor: RecordingDescriptor
            switch format {
            case .mp4:
                let output = try OutputWriter.writeMedia(
                    from: temporaryVideoURL, to: outputURL, overwrite: overwrite,
                    pixelWidth: Int(sourceSize.width), pixelHeight: Int(sourceSize.height)
                )
                publicationWritten = true
                descriptor = RecordingDescriptor(
                    path: output.path, format: format.rawValue, bytes: output.bytes,
                    pixelWidth: output.pixelWidth, pixelHeight: output.pixelHeight,
                    duration: duration, frameCount: report.videoFrames,
                    droppedFrames: report.droppedVideoFrames, sha256: output.sha256,
                    audioMode: audioMode.rawValue, hasAudio: audioTrack != nil,
                    audioFrameCount: report.audioFrames,
                    droppedAudioFrames: report.droppedAudioFrames + mixerDroppedAudioFrames,
                    startedAt: captureStartedAt, endedAt: Date(), audioDuration: audioDuration,
                    firstSamplePTS: report.firstPresentationTime?.seconds,
                    lastSampleEndPTS: report.lastVideoEnd?.seconds
                )
            case .gif:
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try await GIFEncoder.encode(
                            asset: asset, to: outputURL, fps: self.fps, maxWidth: self.maximumWidth,
                            overwrite: self.overwrite
                        )
                    }.value
                    publicationWritten = true
                } catch {
                    throw RecordingError.gifFailed(videoPath: temporaryVideoURL.path, message: error.localizedDescription)
                }
                guard let source = CGImageSourceCreateWithURL(outputURL as CFURL, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int else {
                    throw RecordingError.gifFailed(videoPath: temporaryVideoURL.path, message: "GIF 无法回读")
                }
                let data = try Data(contentsOf: outputURL)
                descriptor = RecordingDescriptor(
                    path: outputURL.path, format: format.rawValue, bytes: data.count,
                    pixelWidth: width, pixelHeight: height, duration: duration,
                    frameCount: CGImageSourceGetCount(source), droppedFrames: report.droppedVideoFrames,
                    sha256: OutputWriter.sha256(data), audioMode: RecordingAudioMode.none.rawValue,
                    hasAudio: false, audioFrameCount: 0, droppedAudioFrames: 0,
                    startedAt: captureStartedAt, endedAt: Date(), audioDuration: nil,
                    firstSamplePTS: report.firstPresentationTime?.seconds,
                    lastSampleEndPTS: report.lastVideoEnd?.seconds
                )
                try? FileManager.default.removeItem(at: temporaryVideoURL)
            }
            try ensureNotCancelled()
            state = .finished
            terminalError = nil
            startedAt = nil
            return descriptor
        } catch {
            let rollbackSucceeded = rollbackPublication()
            let mappedError = rollbackSucceeded ? mapped(streamError ?? error) : RecordingError.encodingFailed("发布回滚失败，请检查输出文件与备份。原始错误：\(error.localizedDescription)")
            await audioController?.cancel()
            audioController = nil
            frameSink.clear()
            await frameWriter.cancel()
            if case RecordingError.gifFailed = mappedError {
            } else {
                try? FileManager.default.removeItem(at: temporaryVideoURL)
            }
            state = .failed
            terminalError = mappedError
            isRecording = false
            startedAt = nil
            throw mappedError
        }
    }

    @discardableResult
    private func rollbackPublication() -> Bool {
        var succeeded = true
        if publicationWritten, let outputURL {
            do {
                if let publicationBackup {
                    _ = try FileManager.default.replaceItemAt(outputURL, withItemAt: publicationBackup)
                } else {
                    try FileManager.default.removeItem(at: outputURL)
                }
            } catch {
                succeeded = false
            }
        } else if let publicationBackup {
            try? FileManager.default.removeItem(at: publicationBackup)
        }
        publicationBackup = nil
        publicationWritten = false
        return succeeded
    }

    private func ensureNotCancelled() throws {
        if cancelRequested { throw RecordingError.cancelled }
    }

    func cancel() async {
        if state == .idle { return }
        if state == .failed {
            await audioController?.cancel()
            audioController = nil
            await frameWriter?.cancel()
            frameSink.clear()
            if let temporaryVideoURL { try? FileManager.default.removeItem(at: temporaryVideoURL) }
            return
        }
        if state == .finished, completionDelivered { return }
        cancelRequested = true
        if state == .finished {
            let restored = rollbackPublication()
            terminalError = restored ? RecordingError.cancelled : RecordingError.encodingFailed("取消后的发布回滚失败，请检查输出文件与备份。")
            state = .idle
            return
        }
        terminalError = RecordingError.cancelled
        if state == .stopping {
            state = .cancelled
            frameSink.clear()
            isRecording = false
            limitTask?.cancel()
            limitTask = nil
            try? await stream?.stopCapture()
            await audioController?.cancel()
            audioController = nil
            await frameWriter?.cancel()
            if let stopTask { _ = try? await stopTask.value }
            stopTask = nil
            if let temporaryVideoURL { try? FileManager.default.removeItem(at: temporaryVideoURL) }
            if !rollbackPublication() {
                terminalError = RecordingError.encodingFailed("取消后的发布回滚失败，请检查输出文件与备份。")
            }
            state = .idle
            return
        }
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
        try? await streamToCancel?.stopCapture()
        await audioController?.cancel()
        audioController = nil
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
        diagnosticSampleHandler?(type, sampleBuffer)
        if type == .audio {
            frameSink.appendAudio(sampleBuffer, from: stream)
            return
        }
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
        if state == .preparing {
            streamError = error
            terminalError = mapped(error)
            return
        }
        if state == .stopping {
            if streamError == nil { streamError = error }
            return
        }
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
        if let streamError { throw streamError }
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
        return RecordingError.encodingFailed(error.localizedDescription)
    }
}


private final class RecordingFrameSink: @unchecked Sendable {
    private let lock = NSLock()
    private var stream: SCStream?
    private var writer: VideoFrameWriter?
    var audioController: RecordingAudioController?
    var onFailure: ((Error, SCStream) -> Void)?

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
        audioController = nil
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

    func appendCapturedAudio(_ sampleBuffer: CMSampleBuffer) throws {
        lock.lock()
        let writer = self.writer
        lock.unlock()
        try writer?.appendAudio(sampleBuffer)
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer, from source: SCStream) {
        lock.lock()
        let controller = audioController
        let writer = self.writer
        let activeStream = stream
        lock.unlock()
        if let controller {
            controller.receiveSystem(sampleBuffer)
        } else if activeStream === source {
            do {
                try writer?.appendAudio(sampleBuffer)
            } catch {
                onFailure?(error, source)
            }
        }
    }
}
