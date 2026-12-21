import Foundation

struct TableAttachmentPayload: Decodable {
    let id: String
    let recordId: String
    let fieldId: String
    let name: String
    let mimeType: String
    let data: String
}

struct TableExportPayload: Decodable {
    let title: String
    let connector: String
    let schemaVersion: Int
    let rowCount: Int
    let columnCount: Int
    let attachmentCount: Int
    let width: Double
    let height: Double
    let csv: String
    let json: String
    let attachments: [TableAttachmentPayload]
}

struct TableExportFile: Encodable {
    let path: String
    let bytes: Int
    let sha256: String
}

struct TableExportResult: Encodable {
    let outputDirectory: String
    let title: String
    let connector: String
    let rowCount: Int
    let columnCount: Int
    let attachmentCount: Int
    let image: OutputDescriptor
    let json: TableExportFile
    let csv: TableExportFile
    let attachments: [TableExportFile]
}

struct TableExportPlan: Encodable {
    let dryRun: Bool
    let connector: String
    let sourceURL: String
    let outputDirectory: String
    let publishesDirectory: Bool
}

enum TableExportSupport {
    static func shareToken(from raw: String) throws -> String {
        guard let components = URLComponents(string: raw),
              components.user == nil, components.password == nil,
              let url = components.url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "my.feishu.cn" else {
            throw CLIError.invalidInput("table-export 首版仅支持 https://my.feishu.cn/share/base/view/<shareToken> 公开链接。")
        }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 4, parts[0...2] == ["share", "base", "view"],
              let token = parts.last,
              token.range(of: #"^[A-Za-z0-9_-]{8,128}$"#, options: .regularExpression) != nil else {
            throw CLIError.invalidInput("无法从 URL 识别飞书公开视图 shareToken。")
        }
        return token
    }
}
