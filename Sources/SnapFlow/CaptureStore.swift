import AppKit

final class CaptureStore {
    static let shared = CaptureStore()

    private let directory: URL
    private let fileManager = FileManager.default

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else if let override = ProcessInfo.processInfo.environment["SNAPFLOW_HOME"], !override.isEmpty {
            self.directory = URL(fileURLWithPath: override).appendingPathComponent("Captures", isDirectory: true)
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.directory = base.appendingPathComponent("SnapFlow/Captures", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    func save(image: NSImage, source: CaptureSource) throws -> CaptureItem {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let data = CaptureRenderer.pngData(for: image) else {
            throw CaptureError.captureFailed("无法编码这张截图。")
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(8)).png"
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return CaptureItem(
            id: name,
            url: url,
            createdAt: Date(),
            pixelSize: CGSize(width: cgImage.width, height: cgImage.height),
            source: source
        )
    }

    func list() -> [CaptureItem] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return urls.compactMap { url in
            guard url.pathExtension.lowercased() == "png",
                  let image = NSImage(contentsOf: url),
                  let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return CaptureItem(
                id: url.lastPathComponent,
                url: url,
                createdAt: date,
                pixelSize: CGSize(width: cgImage.width, height: cgImage.height),
                source: .imported
            )
        }.sorted { $0.createdAt > $1.createdAt }
    }

    func image(for item: CaptureItem) -> NSImage? {
        guard let loaded = NSImage(contentsOf: item.url),
              let cgImage = loaded.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    func delete(_ item: CaptureItem) throws {
        try fileManager.trashItem(at: item.url, resultingItemURL: nil)
    }

    @discardableResult
    func copyImageToPasteboard(_ image: NSImage) -> Bool {
        guard let png = CaptureRenderer.pngData(for: image) else { return false }
        let pasteboard = NSPasteboard.general
        for attempt in 0..<5 {
            pasteboard.clearContents()
            if pasteboard.setData(png, forType: .png), pasteboard.data(forType: .png) != nil, pasteboard.data(forType: .fileURL) == nil {
                return true
            }
            if attempt < 4 { usleep(60_000) }
        }
        return false
    }

    @discardableResult
    func copyFileURLToPasteboard(_ item: CaptureItem) -> Bool {
        let pasteboard = NSPasteboard.general
        for attempt in 0..<5 {
            pasteboard.clearContents()
            if pasteboard.writeObjects([item.url as NSURL]) {
                return true
            }
            if attempt < 4 { usleep(60_000) }
        }
        return false
    }

    @discardableResult
    func copyToPasteboard(_ item: CaptureItem) -> Bool {
        guard let image = image(for: item) else { return false }
        return copyImageToPasteboard(image)
    }

    func saveAs(_ item: CaptureItem, to destination: URL) throws {
        let source = item.url.standardizedFileURL
        let target = destination.standardizedFileURL
        if source.path == target.path { return }
        let data = try Data(contentsOf: source)
        try data.write(to: target, options: .atomic)
    }
}
