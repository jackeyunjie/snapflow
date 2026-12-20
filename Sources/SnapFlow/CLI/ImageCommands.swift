import AppKit

struct CLIOCRResult: Encodable {
    let path: String
    let text: String
    let characters: Int
    let originalWidth: Int
    let originalHeight: Int
    let selectedStrategy: String
    let attempts: [OCRAttempt]
}

struct CLIEditResult: Encodable {
    let dryRun: Bool
    let inputPath: String
    let operationsPath: String
    let outputPath: String
    let annotationsAdded: Int
    let cropsApplied: Int
    let output: OutputDescriptor?
}

enum AgentImageCommands {
    static func ocr(_ arguments: CLIArguments) async throws {
        guard arguments.positionals.count == 2 else {
            throw CLIError.usage("用法：snapflow ocr <image> --json")
        }
        let inputURL = OutputWriter.url(for: arguments.positionals[1])
        let image = try ProjectDocument.readImage(at: inputURL)
        let report = try await OCRService.recognizeDetailed(image: image)
        CLIOutput.success(
            command: "ocr",
            result: CLIOCRResult(
                path: inputURL.path,
                text: report.text,
                characters: report.text.count,
                originalWidth: report.originalWidth,
                originalHeight: report.originalHeight,
                selectedStrategy: report.selectedStrategy,
                attempts: report.attempts
            )
        )
    }

    static func edit(_ arguments: CLIArguments) async throws {
        guard arguments.positionals.count == 2 else {
            throw CLIError.usage("用法：snapflow edit <image|snapflow> --operations <json> --output <png|jpg> --json")
        }
        let inputURL = OutputWriter.url(for: arguments.positionals[1])
        let operationsURL = OutputWriter.url(for: try arguments.requireOption("--operations"))
        let outputURL = OutputWriter.url(for: try arguments.requireOption("--output"))
        try OutputWriter.preflight(outputURL, overwrite: arguments.overwrite, inputs: [inputURL, operationsURL])

        let document: CaptureDocument
        if inputURL.pathExtension.lowercased() == "snapflow" {
            document = try ProjectDocument.open(from: inputURL)
        } else {
            document = CaptureDocument(image: try ProjectDocument.readImage(at: inputURL))
        }
        let operations = try EditOperationEngine.load(from: operationsURL)
        let summary = try EditOperationEngine.apply(operations, to: document)

        if arguments.dryRun {
            CLIOutput.success(
                command: "edit",
                result: CLIEditResult(
                    dryRun: true,
                    inputPath: inputURL.path,
                    operationsPath: operationsURL.path,
                    outputPath: outputURL.path,
                    annotationsAdded: summary.annotationsAdded,
                    cropsApplied: summary.cropsApplied,
                    output: nil
                )
            )
        }

        let output = CaptureRenderer.render(document: document)
        let descriptor = try OutputWriter.writeImage(output, to: outputURL, overwrite: arguments.overwrite)
        CLIOutput.success(
            command: "edit",
            result: CLIEditResult(
                dryRun: false,
                inputPath: inputURL.path,
                operationsPath: operationsURL.path,
                outputPath: outputURL.path,
                annotationsAdded: summary.annotationsAdded,
                cropsApplied: summary.cropsApplied,
                output: descriptor
            )
        )
    }
}
