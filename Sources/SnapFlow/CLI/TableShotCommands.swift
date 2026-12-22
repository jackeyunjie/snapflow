import AppKit
import Foundation

struct TableShotOutputItem: Encodable {
    let layout: String
    let bandCount: Int
    let path: String
    let pixelWidth: Int?
    let pixelHeight: Int?
    let bytes: Int?
    let sha256: String?
}

struct TableShotResult: Encodable {
    let dryRun: Bool
    let layout: String
    let bandWidth: Int
    let rowCount: Int
    let columnCount: Int
    let source: String
    let outputs: [TableShotOutputItem]
}

@MainActor
enum AgentTableShotCommands {
    static func run(_ arguments: CLIArguments) async throws {
        let useClipboard = arguments.flags.contains("--clipboard")
        let inputPath = arguments.options["--input"]
        guard useClipboard != (inputPath != nil) else {
            throw CLIError.invalidInput("请二选一指定来源：--clipboard（只读剪贴板表格）或 --input <Markdown/CSV 文件路径>。")
        }

        let bandWidth: Int
        if let rawBand = arguments.options["--band-width"] {
            guard let value = Int(rawBand), (560...2400).contains(value) else {
                throw CLIError.invalidInput("--band-width 需为 560–2400 的整数。")
            }
            bandWidth = value
        } else {
            bandWidth = TableSnapshotRenderer.defaultBandWidth
        }

        let layoutRaw = arguments.options["--layout"] ?? "banded"
        let layouts: [TableSnapshotLayout]
        switch layoutRaw {
        case "banded": layouts = [.banded]
        case "full": layouts = [.full]
        case "both": layouts = [.banded, .full]
        default:
            throw CLIError.invalidInput("--layout 只支持 banded（分带可读图，默认）、full（整宽原图）或 both。")
        }

        let outputOption = try arguments.requireOption("--output")
        let outputURL = OutputWriter.url(for: outputOption)
        let targets: [(layout: TableSnapshotLayout, url: URL)] = try layouts.map { layout in
            if layouts.count == 1 {
                guard ["png"].contains(outputURL.pathExtension.lowercased()) else {
                    throw CLIError.invalidInput("table-shot 输出文件扩展名必须为 .png：\(outputURL.path)")
                }
                return (layout, outputURL)
            }
            let ext = outputURL.pathExtension.lowercased()
            guard ext.isEmpty || ext == "png" else {
                throw CLIError.invalidInput("--layout both 时 --output 请给路径前缀（或 .png 路径）。")
            }
            let base = ext == "png" ? outputURL.deletingPathExtension() : outputURL
            let suffix = layout == .banded ? "-banded.png" : "-full.png"
            return (layout, base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + suffix))
        }

        for target in targets {
            try OutputWriter.preflight(target.url, overwrite: arguments.overwrite)
        }

        let model: TableGridModel
        let sourceLabel: String
        if useClipboard {
            model = try await ClipboardTableLoader().loadFromPasteboard()
            sourceLabel = "clipboard"
        } else if let path = inputPath {
            let inputURL = OutputWriter.url(for: path)
            let data: Data
            do {
                data = try Data(contentsOf: inputURL)
            } catch {
                throw CLIError.notFound("找不到输入文件或无法读取：\(inputURL.path)")
            }
            guard let text = String(data: data, encoding: .utf8) else {
                throw CLIError.invalidInput("输入文件不是 UTF-8 文本：\(inputURL.path)")
            }
            guard let parsed = TableGridParser.parseText(text) else {
                throw CLIError.invalidInput("文件里没有识别到表格（支持 Markdown 管道表格、TSV、CSV）。")
            }
            model = parsed
            sourceLabel = inputURL.path
        } else {
            throw CLIError.invalidInput("缺少输入来源。")
        }

        let plans = targets.map { ($0.url, TableSnapshotRenderer.makePlan(model: model, layout: $0.layout, bandWidth: bandWidth)) }

        if arguments.dryRun {
            let items = targets.enumerated().map { idx, target -> TableShotOutputItem in
                let plan = plans[idx].1
                return TableShotOutputItem(
                    layout: target.layout.rawValue,
                    bandCount: plan.bandCount,
                    path: target.url.path,
                    pixelWidth: nil,
                    pixelHeight: nil,
                    bytes: nil,
                    sha256: nil
                )
            }
            CLIOutput.success(command: "table-shot", result: TableShotResult(
                dryRun: true,
                layout: layoutRaw,
                bandWidth: plans.first?.1.bandWidth ?? bandWidth,
                rowCount: model.rowCount,
                columnCount: model.columnCount,
                source: sourceLabel,
                outputs: items
            ))
        }

        let renderer = TableSnapshotRenderer()
        var written: [TableShotOutputItem] = []
        for (url, plan) in plans {
            let rendered = try await renderer.render(model: model, layout: plan.layout, bandWidth: plan.bandWidth)
            let descriptor = try OutputWriter.writeImage(rendered.image, to: url, overwrite: arguments.overwrite)
            written.append(TableShotOutputItem(
                layout: plan.layout.rawValue,
                bandCount: rendered.bandCount,
                path: descriptor.path,
                pixelWidth: descriptor.pixelWidth,
                pixelHeight: descriptor.pixelHeight,
                bytes: descriptor.bytes,
                sha256: descriptor.sha256
            ))
        }
        withExtendedLifetime(renderer) {}

        CLIOutput.success(command: "table-shot", result: TableShotResult(
            dryRun: false,
            layout: layoutRaw,
            bandWidth: plans.first?.1.bandWidth ?? bandWidth,
            rowCount: model.rowCount,
            columnCount: model.columnCount,
            source: sourceLabel,
            outputs: written
        ))
    }
}
