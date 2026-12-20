import AVFoundation

final class VideoFrameWriter: @unchecked Sendable {
    private let outputURL: URL
    private let queue = DispatchQueue(label: "ai.snapflow.video-writer")
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var firstPresentationTime: CMTime?
    private var frameCount = 0
    private var stopped = false
    private var failure: Error?

    init(outputURL: URL, width: Int, height: Int, fps: Int) throws {
        guard (1...120).contains(fps), width >= 2, height >= 2,
              width <= 8192, height <= 8192, width * height <= 50_000_000 else {
            throw RecordingError.invalidConfiguration("视频帧率或尺寸无效。")
        }
        self.outputURL = outputURL
        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        writer = try AVAssetWriter(url: outputURL, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: width * height * 3,
                AVVideoExpectedSourceFrameRateKey: fps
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
    }

    func append(_ sampleBuffer: CMSampleBuffer) {
        queue.async { [self] in
            guard !stopped, failure == nil,
                  CMSampleBufferDataIsReady(sampleBuffer),
                  let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard timestamp.isValid, timestamp.isNumeric else { return }
            if firstPresentationTime == nil {
                guard writer.startWriting() else {
                    failure = writer.error ?? RecordingError.encodingFailed("视频写入器启动失败。")
                    return
                }
                firstPresentationTime = timestamp
                writer.startSession(atSourceTime: timestamp)
            }
            guard input.isReadyForMoreMediaData else { return }
            if adaptor.append(pixelBuffer, withPresentationTime: timestamp) {
                frameCount += 1
            } else {
                failure = writer.error ?? RecordingError.encodingFailed("视频帧写入失败。")
            }
        }
    }

    func finish() async throws -> Int {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                stopped = true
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
                input.markAsFinished()
                writer.finishWriting {
                    if let error = self.writer.error {
                        try? FileManager.default.removeItem(at: self.outputURL)
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: self.frameCount)
                    }
                }
            }
        }
    }

    func cancel() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                stopped = true
                cancelWriting()
                continuation.resume()
            }
        }
    }

    private func cancelWriting() {
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: outputURL)
    }
}
