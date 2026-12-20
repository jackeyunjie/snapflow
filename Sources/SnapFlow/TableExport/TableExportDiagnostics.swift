import AppKit

enum TableExportDiagnostics {
    static func run() throws {
        let valid = "https://my.feishu.cn/share/base/view/shrcnzUlWUM0LAGUkJKjfXTocXf"
        guard try TableExportSupport.shareToken(from: valid) == "shrcnzUlWUM0LAGUkJKjfXTocXf" else {
            throw CLIError.captureFailed("有效飞书分享 URL 解析失败")
        }
        for invalid in [
            "http://my.feishu.cn/share/base/view/shrcnzUlWUM0LAGUkJKjfXTocXf",
            "https://example.com/share/base/view/shrcnzUlWUM0LAGUkJKjfXTocXf",
            "https://my.feishu.cn/base/invalid",
            "https://user:password@my.feishu.cn/share/base/view/shrcnzUlWUM0LAGUkJKjfXTocXf",
            "not a URL"
        ] {
            guard (try? TableExportSupport.shareToken(from: invalid)) == nil else {
                throw CLIError.captureFailed("非法 URL 未被拒绝：\(invalid)")
            }
        }
        guard TableExportOutput.csvField("a,\"b\"\nnext") == "\"a,\"\"b\"\"\nnext\"",
              TableExportOutput.csvField("=1+1") == "'=1+1",
              TableExportOutput.csvField("@示例") == "'@示例" else {
            throw CLIError.captureFailed("CSV 转义或公式注入保护错误")
        }

        let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        guard let imageData = Data(base64Encoded: pngBase64), let image = NSImage(data: imageData) else {
            throw CLIError.captureFailed("诊断图片创建失败")
        }
        let root = URL(fileURLWithPath: "Artifacts/table-export-smoke", isDirectory: true)
        let output = root.appendingPathComponent("result", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let payload = TableExportPayload(
            title: "probe", connector: "feishu-public-view", schemaVersion: 1,
            rowCount: 1, columnCount: 1, attachmentCount: 1, width: 1, height: 1,
            csv: "名称\n\"好片，雷达\"\n",
            json: #"{"schemaVersion":1,"connector":"feishu-public-view","title":"probe","rowCount":1,"columnCount":1,"attachmentCount":1,"columns":[{"id":"fld1","name":"名称"}],"records":[{"id":"rec1","rank":"1","values":{"fld1":"好片，雷达"}}],"attachments":[{"id":"att1","recordId":"rec1","fieldId":"fld1","name":"card.png","mimeType":"image/png"}]}"#,
            attachments: [TableAttachmentPayload(id: "att1", recordId: "rec1", fieldId: "fld1", name: "card.png", mimeType: "image/png", data: pngBase64)]
        )
        let result = try TableExportOutput.write(payload: payload, image: image, to: output)
        guard result.rowCount == 1, result.attachmentCount == 1,
              let jsonData = FileManager.default.contents(atPath: output.appendingPathComponent("table.json").path),
              let object = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let attachments = object["attachments"] as? [[String: Any]],
              attachments.first?["path"] as? String == "attachments/0001-card.png",
              let csvData = FileManager.default.contents(atPath: output.appendingPathComponent("table.csv").path),
              csvData.starts(with: [0xEF, 0xBB, 0xBF]),
              FileManager.default.fileExists(atPath: output.appendingPathComponent("attachments/0001-card.png").path) else {
            throw CLIError.captureFailed("成功导出后的文件或 JSON 回读不正确")
        }
        do {
            _ = try TableExportOutput.write(payload: payload, image: image, to: output)
            throw CLIError.captureFailed("已有输出目录被重复发布")
        } catch CLIError.outputExists {}

        let invalidPayload = TableExportPayload(
            title: payload.title, connector: payload.connector, schemaVersion: 1,
            rowCount: 1, columnCount: 1, attachmentCount: 1, width: 1, height: 1,
            csv: payload.csv, json: payload.json,
            attachments: [TableAttachmentPayload(id: "att1", recordId: "rec1", fieldId: "fld1", name: "../escape.png", mimeType: "image/png", data: "not-base64")]
        )
        let invalidOutput = root.appendingPathComponent("invalid", isDirectory: true)
        guard (try? TableExportOutput.write(payload: invalidPayload, image: image, to: invalidOutput)) == nil,
              !FileManager.default.fileExists(atPath: invalidOutput.path),
              (try? FileManager.default.contentsOfDirectory(atPath: invalidOutput.path)) == nil else {
            throw CLIError.captureFailed("恶意附件或无效 Base64 留下了输出")
        }
        try? FileManager.default.removeItem(at: root)
        print("Table export smoke PASS: URL, CSV, safe publish, JSON readback, conflict and invalid attachment cleanup")
    }

    @MainActor
    static func runWebSmoke() async throws {
        guard Bundle.module.url(forResource: "FeishuPublicTable", withExtension: "js") != nil else {
            throw CLIError.captureFailed("飞书连接器资源缺失")
        }
        do {
            _ = try await WebTableExporter(sourceURL: "https://example.com/invalid").extract()
            throw CLIError.captureFailed("非飞书 URL 未被拒绝")
        } catch CLIError.invalidInput {}
        do {
            _ = try await WebTableExporter(sourceURL: "https://my.feishu.cn/share/base/view/shrcnzUlWUM0LAGUkJKjfXTocXf", timeout: 0).extract()
            throw CLIError.captureFailed("网页导出超时边界未生效")
        } catch CLIError.captureFailed(let message) where message.contains("超时") {}
        if ProcessInfo.processInfo.environment["SNAPFLOW_TABLE_EXPORT_LIVE"] == "1" {
            let exporter = WebTableExporter(sourceURL: "https://my.feishu.cn/share/base/view/shrcnzUlWUM0LAGUkJKjfXTocXf", timeout: 15)
            let payload = try await exporter.extract()
            let image = try await exporter.snapshot()
            let cgSize = image.cgImage(forProposedRect: nil, context: nil, hints: nil).map { "\($0.width)x\($0.height)" } ?? "missing"
            print("Live table export probe: \(payload.rowCount) rows, \(payload.columnCount) columns, \(payload.attachmentCount) attachments, page \(Int(payload.width))x\(Int(payload.height)), image \(Int(image.size.width))x\(Int(image.size.height)), cg \(cgSize)")
        }
        print("Table export web smoke PASS: connector resource, URL rejection and timeout")
    }
}
