import AppKit
import ImageIO

struct ProjectDocument: Codable {
    static let currentVersion = 1
    private static let maximumFileBytes = 128 * 1024 * 1024
    private static let maximumPixels = 50_000_000

    var version: Int
    var imagePNG: Data
    var annotations: [Annotation]
    var style: CanvasStyle
    var nextCounter: Int

    init(document: CaptureDocument) throws {
        guard let data = CaptureRenderer.pngData(for: document.image) else {
            throw ProjectError.encodingFailed
        }
        version = Self.currentVersion
        imagePNG = data
        annotations = document.annotations
        style = document.style
        nextCounter = document.nextCounter
    }

    func makeDocument() throws -> CaptureDocument {
        guard version == Self.currentVersion,
              imagePNG.count <= Self.maximumFileBytes,
              annotations.count <= 10_000,
              nextCounter >= 1 && nextCounter <= 1_000_000,
              Self.valid(style: style),
              annotations.allSatisfy(Self.valid(annotation:)) else {
            throw ProjectError.invalidData
        }
        let image = try Self.decodeImage(from: imagePNG)
        let document = CaptureDocument(image: image)
        document.annotations = annotations
        document.style = style
        document.nextCounter = nextCounter
        return document
    }

    static func save(document: CaptureDocument, to url: URL) throws {
        let project = try ProjectDocument(document: document)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(project)
        guard data.count <= maximumFileBytes else { throw ProjectError.invalidData }
        try data.write(to: url, options: .atomic)
    }

    static func open(from url: URL) throws -> CaptureDocument {
        let data = try readFile(at: url)
        return try JSONDecoder().decode(ProjectDocument.self, from: data).makeDocument()
    }

    static func readImage(at url: URL) throws -> NSImage {
        try decodeImage(from: try readFile(at: url))
    }

    private static func readFile(at url: URL) throws -> Data {
        let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard fileSize > 0, fileSize <= maximumFileBytes else { throw ProjectError.invalidData }
        let data = try Data(contentsOf: url)
        guard data.count <= maximumFileBytes else { throw ProjectError.invalidData }
        return data
    }

    private static func decodeImage(from data: Data) throws -> NSImage {
        guard data.count <= maximumFileBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.intValue > 0,
              height.intValue > 0,
              width.intValue <= 32_768,
              height.intValue <= 32_768,
              width.intValue * height.intValue <= maximumPixels,
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ProjectError.invalidData
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    static func valid(style: CanvasStyle) -> Bool {
        style.padding.isFinite && (0...160).contains(style.padding) &&
        style.cornerRadius.isFinite && (0...48).contains(style.cornerRadius) &&
        style.shadow.isFinite && (0...1).contains(style.shadow)
    }

    static func valid(annotation: Annotation) -> Bool {
        let validTextWidth = annotation.textWidth.map { $0.isFinite && (16...4096).contains($0) } ?? true
        let validFont = annotation.fontName.map { ["System", "Rounded", "Serif", "Monospaced"].contains($0) } ?? true
        guard validTextWidth, validFont,
              annotation.points.count <= 100_000,
              annotation.text.count <= 100_000,
              annotation.number >= 0 && annotation.number <= 1_000_000,
              annotation.lineWidth.isFinite && (0.1...200).contains(annotation.lineWidth),
              annotation.fontSize.isFinite && (1...500).contains(annotation.fontSize) else { return false }
        let coordinates = [annotation.start.x, annotation.start.y, annotation.end.x, annotation.end.y] +
            annotation.points.flatMap { [$0.x, $0.y] }
        let colors = [annotation.color.red, annotation.color.green, annotation.color.blue, annotation.color.alpha]
        return coordinates.allSatisfy { $0.isFinite && abs($0) <= 1_000_000 } &&
            colors.allSatisfy { $0.isFinite && (0...1).contains($0) }
    }
}

enum ProjectError: LocalizedError {
    case encodingFailed
    case unsupported
    case invalidData

    var errorDescription: String? {
        switch self {
        case .encodingFailed: "无法把原图写入项目文件。"
        case .unsupported: "项目文件版本不受支持。"
        case .invalidData: "项目文件包含无效数值、过大图片或超出限制的内容。"
        }
    }
}
