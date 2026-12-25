import CryptoKit
import Foundation

struct TranscribePlanResult: Encodable {
    let dryRun: Bool
    let networkUsed: Bool
    let videoPath: String
    let durationSeconds: Double
    let segmentSeconds: Int
    let segmentCount: Int
    let estimatedYuan: Double
    let costText: String
    let pricePerHour: Double
    let requiresConfirmCostFlag: Bool
    let note: String
}

struct TranscribeRunResult: Encodable {
    let dryRun: Bool
    let networkUsed: Bool
    let videoPath: String
    let txtPath: String
    let txtSha256: String
    let durationSeconds: Double
    let segmentCount: Int
    let completedSegments: Int
    let failedSegments: Int
    let skippedSilentSegments: Int
    let reusedFromCacheSegments: Int
    let partial: Bool
    let estimatedYuan: Double
    let costText: String
}

@MainActor
enum AgentTranscribeCommands {
    static func transcribe(_ arguments: CLIArguments) async throws {
        guard arguments.positionals.count == 2, let pathArg = arguments.positionals.last, !pathArg.isEmpty else {
            throw CLIError.usage("用法：snapflow transcribe <video.mp4> [--dry-run | --confirm-cost] [--output out.txt] [--overwrite] --json")
        }
        let videoURL = URL(fileURLWithPath: pathArg, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true))
            .standardizedFileURL
        guard videoURL.pathExtension.lowercased() == "mp4" else {
            throw CLIError.invalidInput("transcribe 目前只支持 .mp4 文件。")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: videoURL.path, isDirectory: &isDir), !isDir.boolValue else {
            throw CLIError.notFound("输入视频不存在：\(videoURL.path)")
        }

        let duration = try await DeepSeekAudioExtractor.probeAudioDuration(videoURL: videoURL)
        let summary = TranscriptCostEstimator.summarize(durationSeconds: duration)
        let explicitOutput = try arguments.options["--output"].map { value -> URL in
            let url = OutputWriter.url(for: value)
            guard url.pathExtension.lowercased() == "txt" else {
                throw CLIError.invalidInput("transcribe --output 只支持 .txt 路径。")
            }
            return url
        }
        if let explicitOutput {
            if FileManager.default.fileExists(atPath: explicitOutput.path), !arguments.overwrite {
                throw CLIError.outputExists("文字稿已存在：\(explicitOutput.path)。如需替换请显式加 --overwrite。")
            }
        }

        if arguments.dryRun || !arguments.flags.contains("--confirm-cost") {
            CLIOutput.success(command: "transcribe", result: TranscribePlanResult(
                dryRun: true, networkUsed: false, videoPath: videoURL.path,
                durationSeconds: summary.durationSeconds, segmentSeconds: DeepSeekASRClient.segmentSeconds,
                segmentCount: summary.segmentCount, estimatedYuan: summary.estimatedYuan,
                costText: summary.costText, pricePerHour: TranscriptCostEstimator.referencePricePerHour,
                requiresConfirmCostFlag: true,
                note: "默认不联网、不扣费。确认费用并经用户同意后加 --confirm-cost 才真正上传音频段到 DeepSeek；静音段本地跳过。DeepSeek Key 读取自 SnapFlow 钥匙串。"
            ))
        }

        let envKey = ProcessInfo.processInfo.environment["SNAPFLOW_DEEPSEEK_API_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey = (envKey?.isEmpty == false ? envKey : nil) ?? DeepSeekKeyStore.load()
        guard let apiKey, !apiKey.isEmpty else {
            throw CLIError.invalidInput("未配置 DeepSeek API Key：请先在 SnapFlow「语音转写设置」保存到钥匙串，或显式设置环境变量 SNAPFLOW_DEEPSEEK_API_KEY。")
        }

        let workDir = TranscriptionJobPaths.jobDirectory(forVideo: videoURL)
        let audioDir = workDir.appendingPathComponent("audio", isDirectory: true)
        let wavFiles = try await ensureWAVSegments(videoURL: videoURL, audioDir: audioDir, expectedCount: summary.segmentCount)

        var reusedCount = 0
        var silentNewCount = 0
        for (index, wav) in wavFiles.enumerated() {
            let resultMarker = DeepSeekTranscriptionRunner.markerURL(workDirectory: workDir, index: index, kind: "result")
            if FileManager.default.fileExists(atPath: resultMarker.path) {
                reusedCount += 1
            } else if DeepSeekAudioExtractor.isSilentWavFile(wav) {
                silentNewCount += 1
            }
        }

        let endpoint: URL = {
            if let override = ProcessInfo.processInfo.environment["SNAPFLOW_ASR_ENDPOINT_OVERRIDE"],
               let url = URL(string: override), url.scheme == "http" || url.scheme == "https" {
                return url
            }
            return DeepSeekASRClient.defaultEndpoint
        }()

        let runner = DeepSeekTranscriptionRunner(
            apiKey: apiKey, endpoint: endpoint, workDirectory: workDir
        )
        let signalScope = RecordingSignalScope { runner.cancel() }
        let result = try await runner.run(wavFiles: wavFiles)
        withExtendedLifetime(signalScope) {}

        guard result.completedCount > 0 else {
            let firstReason = result.chunks.first(where: { !$0.completed })?.error ?? "未知原因"
            throw CLIError.encodingFailed("所有音频段均未完成转写（\(result.failedCount) 段失败），未生成文字稿。首个原因：\(firstReason)。可用相同命令重试，已成功段会读断点缓存不重传。")
        }

        let text = TranscriptOutputBuilder.buildText(results: result.chunks)
        let txtURL: URL
        if let explicitOutput {
            try FileManager.default.createDirectory(at: explicitOutput.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: explicitOutput, options: .atomic)
            txtURL = explicitOutput
        } else {
            txtURL = try TranscriptOutputBuilder.writeTranscript(text, forVideo: videoURL)
        }
        let data = try Data(contentsOf: txtURL)
        CLIOutput.success(command: "transcribe", result: TranscribeRunResult(
            dryRun: false, networkUsed: true, videoPath: videoURL.path,
            txtPath: txtURL.path, txtSha256: sha256Hex(data), durationSeconds: duration,
            segmentCount: result.total, completedSegments: result.completedCount,
            failedSegments: result.failedCount, skippedSilentSegments: silentNewCount,
            reusedFromCacheSegments: reusedCount, partial: result.failedCount > 0,
            estimatedYuan: summary.estimatedYuan, costText: summary.costText
        ))
    }

    private static func ensureWAVSegments(videoURL: URL, audioDir: URL, expectedCount: Int) async throws -> [URL] {
        let fm = FileManager.default
        let existing = ((try? fm.contentsOfDirectory(atPath: audioDir.path)) ?? [])
            .filter { $0.hasPrefix("segment-") && $0.hasSuffix(".wav") }
            .sorted()
        if existing.count == expectedCount, expectedCount > 0 {
            let urls = existing.map { audioDir.appendingPathComponent($0) }
            if urls.allSatisfy({ ((try? fm.attributesOfItem(atPath: $0.path)[.size] as? NSNumber)?.intValue ?? 0) > 44 }) {
                return urls
            }
        }
        try? fm.removeItem(at: audioDir)
        let extracted = try await DeepSeekAudioExtractor.extractWAVSegments(from: videoURL, to: audioDir)
        return extracted.segmentURLs
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
