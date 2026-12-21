import AppKit
import ImageIO

enum TableExportOutput {
    static func csvField(_ value: String) -> String {
        let dangerous = value.first(where: { !$0.isWhitespace }).map { ["=", "+", "-", "@"].contains(String($0)) } ?? false
        let protected = dangerous ? "'" + value : value
        guard protected.contains(",") || protected.contains("\"") || protected.contains("\n") || protected.contains("\r") else {
            return protected
        }
        return "\"\(protected.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    static func write(payload: TableExportPayload, image: NSImage, to output: URL) throws -> TableExportResult {
        var isDirectory = ObjCBool(false)
        if FileManager.default.fileExists(atPath: output.path, isDirectory: &isDirectory) {
            throw CLIError.outputExists("输出目录已存在，请选择一个新的空目录：\(output.path)")
        }
        var manifest = try validate(payload: payload)
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let png = CaptureRenderer.pngData(for: image) else {
            throw CLIError.encodingFailed("整表图片无法编码为 PNG。")
        }
        guard abs(cgImage.width - Int(payload.width.rounded())) <= 2,
              abs(cgImage.height - Int(payload.height.rounded())) <= 2 else {
            throw CLIError.captureFailed("整表快照尺寸与页面不一致：页面 \(Int(payload.width.rounded()))x\(Int(payload.height.rounded()))，实际 \(cgImage.width)x\(cgImage.height)。")
        }

        let parent = output.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(".\(output.lastPathComponent).snapflow-\(UUID().uuidString).tmp", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            try png.write(to: staging.appendingPathComponent("table.png"), options: .withoutOverwriting)

            var csv = Data([0xEF, 0xBB, 0xBF])
            guard let csvBody = payload.csv.data(using: .utf8) else {
                throw CLIError.encodingFailed("CSV 无法编码为 UTF-8。")
            }
            csv.append(csvBody)
            try csv.write(to: staging.appendingPathComponent("table.csv"), options: .withoutOverwriting)

            var metadata = manifest["attachments"] as? [[String: Any]] ?? []
            var attachmentResults: [TableExportFile] = []
            if !payload.attachments.isEmpty {
                try FileManager.default.createDirectory(at: staging.appendingPathComponent("attachments", isDirectory: true), withIntermediateDirectories: false)
            }
            for (index, attachment) in payload.attachments.enumerated() {
                let name = try safeName(attachment.name, index: index)
                guard let bytes = Data(base64Encoded: attachment.data), !bytes.isEmpty,
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil), CGImageSourceGetCount(source) > 0 else {
                    throw CLIError.captureFailed("附件不是可解码的图片：\(attachment.name)")
                }
                let relative = "attachments/\(name)"
                let destination = staging.appendingPathComponent(relative)
                try bytes.write(to: destination, options: .withoutOverwriting)
                metadata[index]["path"] = relative
                metadata[index]["bytes"] = bytes.count
                metadata[index]["sha256"] = OutputWriter.sha256(bytes)
                attachmentResults.append(TableExportFile(path: output.appendingPathComponent(relative).path, bytes: bytes.count, sha256: OutputWriter.sha256(bytes)))
            }
            manifest["attachments"] = metadata
            let json = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            try json.write(to: staging.appendingPathComponent("table.json"), options: .withoutOverwriting)
            try FileManager.default.moveItem(at: staging, to: output)

            return TableExportResult(
                outputDirectory: output.path,
                title: payload.title,
                connector: payload.connector,
                rowCount: payload.rowCount,
                columnCount: payload.columnCount,
                attachmentCount: payload.attachmentCount,
                image: OutputDescriptor(
                    path: output.appendingPathComponent("table.png").path,
                    bytes: png.count,
                    pixelWidth: cgImage.width,
                    pixelHeight: cgImage.height,
                    sha256: OutputWriter.sha256(png)
                ),
                json: TableExportFile(path: output.appendingPathComponent("table.json").path, bytes: json.count, sha256: OutputWriter.sha256(json)),
                csv: TableExportFile(path: output.appendingPathComponent("table.csv").path, bytes: csv.count, sha256: OutputWriter.sha256(csv)),
                attachments: attachmentResults
            )
        } catch {
            try? FileManager.default.removeItem(at: staging)
            if FileManager.default.fileExists(atPath: output.path), !(error is CLIError) {
                throw CLIError.outputExists("输出目录已存在，请选择一个新的空目录：\(output.path)")
            }
            throw error
        }
    }

    private static func validate(payload: TableExportPayload) throws -> [String: Any] {
        guard payload.schemaVersion == 1, payload.connector == "feishu-public-view",
              payload.rowCount > 0, payload.columnCount > 0,
              payload.attachmentCount == payload.attachments.count,
              payload.width > 0, payload.height > 0, payload.height <= 32768,
              payload.width * payload.height <= 100_000_000 else {
            throw CLIError.captureFailed("网页返回的表格尺寸或计数无效。")
        }
        guard let jsonData = payload.json.data(using: .utf8),
              let manifest = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              manifest["schemaVersion"] as? Int == 1,
              manifest["connector"] as? String == payload.connector,
              manifest["rowCount"] as? Int == payload.rowCount,
              manifest["columnCount"] as? Int == payload.columnCount,
              manifest["attachmentCount"] as? Int == payload.attachmentCount,
              (manifest["columns"] as? [Any])?.count == payload.columnCount,
              (manifest["records"] as? [Any])?.count == payload.rowCount,
              let attachments = manifest["attachments"] as? [[String: Any]],
              attachments.count == payload.attachmentCount else {
            throw CLIError.captureFailed("网页返回的结构化清单不完整。")
        }
        let expectedIDs = Set(payload.attachments.map(\.id))
        let manifestIDs = Set(attachments.compactMap { $0["id"] as? String })
        guard expectedIDs.count == payload.attachmentCount, manifestIDs == expectedIDs else {
            throw CLIError.captureFailed("附件元数据与记录不对应。")
        }
        for (index, attachment) in payload.attachments.enumerated() {
            guard attachments[index]["id"] as? String == attachment.id,
                  attachments[index]["recordId"] as? String == attachment.recordId,
                  attachments[index]["fieldId"] as? String == attachment.fieldId,
                  attachment.mimeType.hasPrefix("image/") else {
                throw CLIError.captureFailed("附件元数据顺序或类型不一致。")
            }
            _ = try safeName(attachment.name, index: index)
        }
        return manifest
    }

    private static func safeName(_ raw: String, index: Int) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\\"),
              !name.contains("\0"), !name.contains("\n"), !name.contains("\r") else {
            throw CLIError.invalidInput("附件文件名不安全：\(raw)")
        }
        return String(format: "%04d", index + 1) + "-" + String(name.prefix(120))
    }
}
