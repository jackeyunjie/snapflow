import AppKit
import AVFoundation
import ImageIO

struct GIFFrame {
    let image: NSImage
    let duration: Double
}

enum GIFError: LocalizedError {
    case invalidInput(String)
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidInput(let message): message
        case .encodingFailed: "GIF 编码失败，请尝试降低帧率或缩短录制时间。"
        }
    }
}

enum GIFEncoder {
    static func encode(frames: [GIFFrame], to url: URL, loopCount: Int = 0, overwrite: Bool = false) throws {
        guard !frames.isEmpty, frames.count <= 3600, loopCount >= 0 else {
            throw GIFError.invalidInput("GIF 需要 1–3600 帧，循环次数不能为负数。")
        }
        let temporary = try makeTemporaryURL(for: url, overwrite: overwrite)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let writer = try FrameWriter(url: temporary, loopCount: loopCount)
        var expectedSize: CGSize?
        for frame in frames {
            guard let image = frame.image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw GIFError.invalidInput("GIF 帧无法解码。")
            }
            let size = CGSize(width: image.width, height: image.height)
            if let expectedSize {
                guard size == expectedSize else { throw GIFError.invalidInput("GIF 所有帧的尺寸必须一致。") }
            } else {
                expectedSize = size
            }
            try writer.append(image: image, duration: frame.duration)
        }
        try writer.finish()
        try publish(temporary, to: url, overwrite: overwrite)
    }

    static func encode(asset: AVAsset, to url: URL, fps: Int, maxWidth: Int, overwrite: Bool = false) async throws {
        guard (1...30).contains(fps), (160...1920).contains(maxWidth) else {
            throw GIFError.invalidInput("GIF 帧率必须为 1–30 fps，宽度必须为 160–1920 像素。")
        }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, duration <= 121 else {
            throw GIFError.invalidInput("GIF 源视频时长无效或超过 120 秒。")
        }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw GIFError.invalidInput("源视频没有视频轨道。")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? GIFError.encodingFailed }

        let naturalSize = try await track.load(.naturalSize)
        let preferredTransform = try await track.load(.preferredTransform)
        let transformedSize = naturalSize.applying(preferredTransform)
        let sourceWidth = abs(transformedSize.width)
        let sourceHeight = abs(transformedSize.height)
        guard sourceWidth > 0, sourceHeight > 0 else { throw GIFError.invalidInput("GIF 源视频尺寸无效。") }
        let width = min(maxWidth, Int(sourceWidth.rounded(.down)))
        let height = max(2, Int((Double(width) * sourceHeight / sourceWidth).rounded()))
        let size = CGSize(width: width, height: height)
        let temporary = try makeTemporaryURL(for: url, overwrite: overwrite)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let writer = try FrameWriter(url: temporary, loopCount: 0)
        let context = CIContext(options: [.cacheIntermediates: false])
        let interval = 1.0 / Double(fps)
        var nextFrameTime = 0.0
        var count = 0
        var completed = false
        defer { if !completed { writer.cancel() } }

        while let sample = output.copyNextSampleBuffer() {
            let timestamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            guard timestamp.isFinite else { continue }
            if timestamp + 0.0001 < nextFrameTime { continue }
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let cgImage: CGImage? = autoreleasepool {
                let scaled = CIImage(cvPixelBuffer: buffer)
                    .transformed(by: CGAffineTransform(scaleX: size.width / sourceWidth, y: size.height / sourceHeight))
                return context.createCGImage(scaled, from: CGRect(origin: .zero, size: size))
            }
            guard let cgImage else { throw GIFError.encodingFailed }
            try writer.append(image: cgImage, duration: interval)
            nextFrameTime = timestamp + interval
            count += 1
        }
        if let error = reader.error { throw error }
        guard count > 0 else { throw GIFError.invalidInput("没有可写入 GIF 的视频帧。") }
        try writer.finish()
        try publish(temporary, to: url, overwrite: overwrite)
        completed = true
    }

    private static func makeTemporaryURL(for url: URL, overwrite: Bool) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            if isDirectory.boolValue { throw CLIError.invalidInput("输出路径是目录：\(url.path)") }
            if !overwrite { throw CLIError.outputExists("输出文件已存在：\(url.path)") }
        }
        return url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
    }

    private static func publish(_ temporary: URL, to url: URL, overwrite: Bool) throws {
        if overwrite, FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary, backupItemName: nil, options: [])
            return
        }
        do {
            try FileManager.default.linkItem(at: temporary, to: url)
        } catch {
            if overwrite, FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary, backupItemName: nil, options: [])
            } else if FileManager.default.fileExists(atPath: url.path) {
                throw CLIError.outputExists("输出文件已存在：\(url.path)")
            } else {
                throw error
            }
        }
    }

    private final class FrameWriter {
        private let destination: CGImageDestination
        private var failed = false
        private var expectedSize: CGSize?

        init(url: URL, loopCount: Int) throws {
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, 0, nil) else {
                throw GIFError.encodingFailed
            }
            self.destination = destination
            CGImageDestinationSetProperties(destination, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount]
            ] as CFDictionary)
        }

        func append(image: CGImage, duration: Double) throws {
            let size = CGSize(width: image.width, height: image.height)
            guard !failed, duration.isFinite, (0.01...120).contains(duration),
                  image.width > 0, image.height > 0,
                  image.width <= 32_768, image.height <= 32_768,
                  image.width * image.height <= 50_000_000,
                  expectedSize == nil || expectedSize == size else {
                throw GIFError.invalidInput("GIF 帧尺寸或帧间隔无效。")
            }
            expectedSize = size
            CGImageDestinationAddImage(destination, image, [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: duration,
                    kCGImagePropertyGIFUnclampedDelayTime: duration
                ]
            ] as CFDictionary)
        }

        func finish() throws {
            guard !failed, CGImageDestinationFinalize(destination) else {
                failed = true
                throw GIFError.encodingFailed
            }
        }

        func cancel() {
            failed = true
        }
    }
}
