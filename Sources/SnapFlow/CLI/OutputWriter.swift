import AppKit
import CryptoKit

struct OutputDescriptor: Encodable {
    let path: String
    let bytes: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let sha256: String
}

enum OutputWriter {
    static func url(for path: String) -> URL {
        URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
            .standardizedFileURL
            .absoluteURL
    }

    static func preflight(_ url: URL, overwrite: Bool, inputs: [URL] = []) throws {
        guard ["png", "jpg", "jpeg", "mp4", "gif"].contains(url.pathExtension.lowercased()) else {
            throw CLIError.invalidInput("输出扩展名只支持 png、jpg、jpeg、mp4、gif：\(url.path)")
        }
        for input in inputs {
            if url.standardizedFileURL.resolvingSymlinksInPath() == input.standardizedFileURL.resolvingSymlinksInPath() || sameFile(url, input) {
                throw CLIError.invalidInput("输出不能覆盖输入文件，即使指定 --overwrite：\(input.path)")
            }
        }
        var isDirectory = ObjCBool(false)
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            if isDirectory.boolValue {
                throw CLIError.invalidInput("输出路径是目录：\(url.path)")
            }
            if !overwrite {
                throw CLIError.outputExists("输出文件已存在：\(url.path)。如需替换，请显式使用 --overwrite。")
            }
        }
    }

    private static func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let left = try? FileManager.default.attributesOfItem(atPath: lhs.path),
              let right = try? FileManager.default.attributesOfItem(atPath: rhs.path),
              let leftSystem = left[.systemNumber] as? NSNumber,
              let rightSystem = right[.systemNumber] as? NSNumber,
              let leftFile = left[.systemFileNumber] as? NSNumber,
              let rightFile = right[.systemFileNumber] as? NSNumber else { return false }
        return leftSystem == rightSystem && leftFile == rightFile
    }

    static func writeImage(_ image: NSImage, to url: URL, overwrite: Bool) throws -> OutputDescriptor {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw CLIError.encodingFailed("无法读取渲染后的图片。")
        }
        let data: Data?
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg": data = CaptureRenderer.jpegData(for: image)
        case "png": data = CaptureRenderer.pngData(for: image)
        default:
            throw CLIError.invalidInput("输出扩展名只支持 png、jpg、jpeg：\(url.path)")
        }
        guard let data else {
            throw CLIError.encodingFailed("图片编码失败：\(url.path)")
        }
        try preflight(url, overwrite: overwrite)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            if overwrite {
                try data.write(to: url, options: .atomic)
            } else {
                let temporary = url.deletingLastPathComponent()
                    .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
                do {
                    try data.write(to: temporary, options: .withoutOverwriting)
                    try FileManager.default.linkItem(at: temporary, to: url)
                    try? FileManager.default.removeItem(at: temporary)
                } catch {
                    try? FileManager.default.removeItem(at: temporary)
                    if FileManager.default.fileExists(atPath: url.path) {
                        throw CLIError.outputExists("输出文件已存在：\(url.path)")
                    }
                    throw error
                }
            }
        } catch let error as CLIError {
            throw error
        } catch let error as NSError {
            if !overwrite && error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
                throw CLIError.outputExists("输出文件已存在：\(url.path)")
            }
            throw CLIError.captureFailed("写入输出失败：\(error.localizedDescription)")
        }
        return OutputDescriptor(
            path: url.path,
            bytes: data.count,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            sha256: sha256(data)
        )
    }

    static func writeMedia(from temporary: URL, to url: URL, overwrite: Bool, pixelWidth: Int, pixelHeight: Int) throws -> OutputDescriptor {
        try preflight(url, overwrite: overwrite)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try Data(contentsOf: temporary, options: .mappedIfSafe)
        do {
            if overwrite {
                try data.write(to: url, options: .atomic)
                try? FileManager.default.removeItem(at: temporary)
            } else {
                try FileManager.default.linkItem(at: temporary, to: url)
                try FileManager.default.removeItem(at: temporary)
            }
        } catch {
            if !overwrite && FileManager.default.fileExists(atPath: url.path) {
                throw CLIError.outputExists("输出文件已存在：\(url.path)")
            }
            throw error
        }
        return OutputDescriptor(
            path: url.path, bytes: data.count, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            sha256: sha256(data)
        )
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).compactMap { String(format: "%02x", $0) }.joined()
    }
}
