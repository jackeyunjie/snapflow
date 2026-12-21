import AppKit

@MainActor
enum AgentTableExportCommands {
    static func run(_ arguments: CLIArguments) async throws {
        guard arguments.positionals.count == 2 else {
            throw CLIError.usage("用法：snapflow table-export <public-feishu-view-url> --output <new-directory> [--dry-run] --json")
        }
        guard !arguments.overwrite else {
            throw CLIError.invalidInput("table-export 不覆盖已有目录，请选择新的 --output 路径。")
        }
        let sourceURL = arguments.positionals[1]
        _ = try TableExportSupport.shareToken(from: sourceURL)
        let output = OutputWriter.url(for: try arguments.requireOption("--output"))
        if FileManager.default.fileExists(atPath: output.path) {
            throw CLIError.outputExists("输出目录已存在，请选择一个新的空目录：\(output.path)")
        }
        if arguments.dryRun {
            CLIOutput.success(command: "table-export", result: TableExportPlan(
                dryRun: true,
                connector: "feishu-public-view",
                sourceURL: sourceURL,
                outputDirectory: output.path,
                publishesDirectory: false
            ))
        }
        let exporter = WebTableExporter(sourceURL: sourceURL)
        let payload = try await exporter.extract()
        let image = try await exporter.snapshot()
        let result = try TableExportOutput.write(payload: payload, image: image, to: output)
        withExtendedLifetime(exporter) {}
        CLIOutput.success(command: "table-export", result: result)
    }
}
