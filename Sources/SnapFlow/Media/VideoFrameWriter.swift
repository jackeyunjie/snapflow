import AVFoundation

final class VideoFrameWriter: @unchecked Sendable {
    private let outputURL: URL
    private let queue = DispatchQueue(label: "ai.snapflow.video-writer")
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audioMode: RecordingAudioMode
    private let videoFrameDuration: Double
    private var audioInput: AVAssetWriterInput?
    private var firstPresentationTime: CMTime?
    private var lastVideoEnd: CMTime?
    private var lastAudioEnd: CMTime?
    private var frameCount = 0
    private var audioFrameCount = 0
    private var droppedFrames = 0
    private var droppedAudioFrames = 0
    private var stopped = false
    private var cancelled = false
    private var failure: Error?
    private let pendingLock = NSCondition()
    private var pendingVideo = 0
    private var pendingAudio = 0
    var diagnosticQueueGate: (() -> Void)?

    init(outputURL: URL, width: Int, height: Int, fps: Int, audioMode: RecordingAudioMode = .none) throws {
        guard (1...120).contains(fps), width >= 2, height >= 2,
              width <= 8192, height <= 8192, width * height <= 50_000_000 else {
            throw RecordingError.invalidConfiguration("视频帧率或尺寸无效。")
        }
        guard audioMode == .none || outputURL.pathExtension.lowercased() == "mp4" else {
            throw RecordingError.invalidConfiguration("音频只能写入 MP4。")
        }
        self.outputURL = outputURL
        self.audioMode = audioMode
        self.videoFrameDuration = 1 / Double(fps)
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        writer = try AVAssetWriter(url: outputURL, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: width * height * 3,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoAllowFrameReorderingKey: false
            ]
        ])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        guard writer.canAdd(input) else { throw RecordingError.encodingFailed("无法创建视频写入器。") }
        writer.add(input)
        if audioMode != .none {
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000
            ])
            audioInput.expectsMediaDataInRealTime = true
            guard writer.canAdd(audioInput) else { throw RecordingError.audioEncodingFailed("无法创建 AAC 音轨。") }
            writer.add(audioInput)
            self.audioInput = audioInput
        }
    }

    func append(_ sampleBuffer: CMSampleBuffer) {
        guard reserve(video: true) else {
            queue.async { self.droppedFrames += 1 }
            return
        }
        queue.async { [self] in
            defer { release(video: true) }
            diagnosticQueueGate?()
            guard !stopped, !cancelled, failure == nil else { return }
            guard CMSampleBufferDataIsReady(sampleBuffer), let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                droppedFrames += 1
                return
            }
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard beginIfNeeded(timestamp: timestamp) else {
                droppedFrames += 1
                return
            }
            guard input.isReadyForMoreMediaData else {
                droppedFrames += 1
                return
            }
            if adaptor.append(pixelBuffer, withPresentationTime: timestamp) {
                frameCount += 1
                let duration = CMSampleBufferGetDuration(sampleBuffer)
                lastVideoEnd = timestamp + (duration.isNumeric ? duration : .zero)
            } else {
                markFailure(writer.error ?? RecordingError.encodingFailed("视频帧写入失败。"))
            }
        }
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) throws {
        guard reserve(video: false) else {
            if let failure = currentFailure() { throw failure }
            throw RecordingError.audioCaptureFailed("音频输入在录制停止后到达。")
        }
        queue.async { [self] in
            writeAudio(sampleBuffer)
        }
    }

    func finish() async throws -> RecordingWriteSummary {
        pendingLock.withLock {
            stopped = true
            pendingLock.broadcast()
        }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                finalizeWhenReady(continuation: continuation)
            }
        }
    }

    func cancel() async {
        pendingLock.withLock {
            stopped = true
            cancelled = true
            pendingLock.broadcast()
        }
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                cancelWriting()
                continuation.resume()
            }
        }
    }

    private func finalizeWhenReady(continuation: CheckedContinuation<RecordingWriteSummary, Error>) {
        if pendingVideo > 0 || pendingAudio > 0 {
            queue.asyncAfter(deadline: .now() + 0.002) { [self] in
                finalizeWhenReady(continuation: continuation)
            }
            return
        }
        if let failure {
            cancelWriting()
            continuation.resume(throwing: failure)
            return
        }
        guard frameCount > 0, writer.status == .writing else {
            let error = writer.error ?? RecordingError.noFrames
            cancelWriting()
            continuation.resume(throwing: error)
            return
        }
        if audioMode != .none, audioFrameCount == 0 {
            cancelWriting()
            continuation.resume(throwing: RecordingError.audioCaptureFailed("选择了音频输入，但没有收到任何真实音频样本。"))
            return
        }
        if audioMode != .none, let videoEnd = lastVideoEnd {
            guard let audioEnd = lastAudioEnd else {
                cancelWriting()
                continuation.resume(throwing: RecordingError.audioCaptureFailed("音轨缺少有效末端时间。"))
                return
            }
            let gap = CMTimeGetSeconds(CMTimeSubtract(videoEnd, audioEnd))
            if gap > 0.000001 {
                guard gap <= max(0.1, videoFrameDuration) else {
                    cancelWriting()
                    continuation.resume(throwing: RecordingError.audioCaptureFailed("音轨末端缺口 \(gap) 秒超出允许补齐范围。"))
                    return
                }
                do {
                    let silence = try AudioSampleFactory.makeSilenceBuffer(
                        frameCount: max(1, Int(ceil(gap * 48_000))), presentationTimeStamp: audioEnd
                    )
                    pendingLock.lock()
                    pendingAudio += 1
                    pendingLock.unlock()
                    writeAudio(silence)
                    finalizeWhenReady(continuation: continuation)
                    return
                } catch {
                    cancelWriting()
                    continuation.resume(throwing: error)
                    return
                }
            }
        }
        input.markAsFinished()
        audioInput?.markAsFinished()
        writer.finishWriting { [self] in
            queue.async { [self] in
                if writer.status == .completed, !cancelled {
                    continuation.resume(returning: RecordingWriteSummary(
                        videoFrames: frameCount,
                        audioFrames: audioFrameCount,
                        droppedVideoFrames: droppedFrames,
                        droppedAudioFrames: droppedAudioFrames,
                        firstPresentationTime: firstPresentationTime,
                        lastVideoEnd: lastVideoEnd
                    ))
                } else if cancelled || writer.status == .cancelled {
                    continuation.resume(throwing: RecordingError.cancelled)
                } else {
                    let error = audioMode != .none
                        ? RecordingError.audioEncodingFailed(writer.error?.localizedDescription ?? "AAC 完成失败。")
                        : RecordingError.encodingFailed(writer.error?.localizedDescription ?? "视频完成失败。")
                    cancelWriting()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func writeAudio(_ sampleBuffer: CMSampleBuffer) {
        guard audioMode != .none, !cancelled, failure == nil else {
            release(video: false)
            return
        }
        guard let audioInput else {
            markFailure(RecordingError.audioEncodingFailed("AAC 输入未创建。"))
            release(video: false)
            return
        }
        guard audioInput.isReadyForMoreMediaData else {
            queue.asyncAfter(deadline: .now() + 0.002) { [self] in
                writeAudio(sampleBuffer)
            }
            return
        }
        defer { release(video: false) }
        do {
            guard CMSampleBufferDataIsReady(sampleBuffer),
                  let format = CMSampleBufferGetFormatDescription(sampleBuffer),
                  CMFormatDescriptionGetMediaType(format) == kCMMediaType_Audio else {
                droppedAudioFrames += 1
                return
            }
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard beginIfNeeded(timestamp: timestamp) else {
                droppedAudioFrames += CMSampleBufferGetNumSamples(sampleBuffer)
                return
            }
            if audioInput.append(sampleBuffer) {
                let samples = CMSampleBufferGetNumSamples(sampleBuffer)
                audioFrameCount += samples
                lastAudioEnd = timestamp + CMTime(value: CMTimeValue(samples), timescale: 48_000)
            } else {
                throw RecordingError.audioEncodingFailed(writer.error?.localizedDescription ?? "AAC 音频写入失败。")
            }
        } catch {
            markFailure(error)
        }
    }

    private func beginIfNeeded(timestamp: CMTime) -> Bool {
        guard timestamp.isValid, timestamp.isNumeric else { return false }
        if firstPresentationTime == nil {
            guard writer.startWriting() else {
                markFailure(writer.error ?? RecordingError.encodingFailed("媒体写入器启动失败。"))
                return false
            }
            firstPresentationTime = timestamp
            writer.startSession(atSourceTime: timestamp)
        }
        return true
    }

    private func reserve(video: Bool) -> Bool {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        if video {
            guard !stopped, !cancelled, failure == nil, pendingVideo < 4 else { return false }
            pendingVideo += 1
            return true
        }
        while pendingAudio >= 4, !stopped, !cancelled, failure == nil {
            pendingLock.wait()
        }
        guard !stopped, !cancelled, failure == nil else { return false }
        pendingAudio += 1
        return true
    }

    private func release(video: Bool) {
        pendingLock.lock()
        if video { pendingVideo -= 1 } else { pendingAudio -= 1 }
        pendingLock.broadcast()
        pendingLock.unlock()
    }

    private func markFailure(_ error: Error) {
        pendingLock.lock()
        if failure == nil { failure = error }
        pendingLock.broadcast()
        pendingLock.unlock()
    }

    private func currentFailure() -> Error? {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        return failure
    }

    private func cancelWriting() {
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: outputURL)
    }
}
