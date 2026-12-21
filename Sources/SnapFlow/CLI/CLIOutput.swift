import Foundation

struct CLIEnvelope<Result: Encodable>: Encodable {
    let ok: Bool
    let command: String
    let result: Result
}

struct CLIErrorResult: Encodable {
    let code: String
    let message: String
    let originalWidth: Int?
    let originalHeight: Int?
    let attempts: [OCRAttempt]?
    let result: RecordingPartialOutput?
}

struct CLIErrorEnvelope: Encodable {
    let ok: Bool
    let error: CLIErrorResult
    let result: RecordingPartialOutput?
}

enum CLIOutput {
    static func data<Value: Encodable>(for value: Value) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    static func success<Result: Encodable>(command: String, result: Result) -> Never {
        do {
            let data = try data(for: CLIEnvelope(ok: true, command: command, result: result))
            try write(data, to: .standardOutput)
            exit(0)
        } catch {
            fail(CLIError.encodingFailed(error.localizedDescription), command: command)
        }
    }

    static func fail(_ error: Error, command: String = "cli") -> Never {
        let cliError = CLIError.wrap(error)
        var originalWidth: Int?
        var originalHeight: Int?
        var attempts: [OCRAttempt]?
        if case .noText(let width, let height, let reportedAttempts) = cliError {
            originalWidth = width
            originalHeight = height
            attempts = reportedAttempts
        }
        var partialResult: RecordingPartialOutput?
        if case .partialOutput(let details) = cliError { partialResult = details }
        let envelope = CLIErrorEnvelope(
            ok: false,
            error: CLIErrorResult(
                code: cliError.code, message: cliError.message,
                originalWidth: originalWidth, originalHeight: originalHeight, attempts: attempts,
                result: partialResult
            ),
            result: partialResult
        )
        if let data = try? data(for: envelope) {
            try? write(data, to: .standardError)
        }
        exit(cliError.exitCode)
    }

    private static func write(_ data: Data, to handle: FileHandle) throws {
        try handle.write(contentsOf: data)
        try handle.write(contentsOf: Data([0x0A]))
    }
}
