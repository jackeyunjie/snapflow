import AVFoundation
import CryptoKit

enum RecordingTaskContext {
    @TaskLocal static var inPerform = false
}

struct SegmentedRecordingOptions {
    let displayID: UInt32
    let totalDurationSeconds: Int
    var segmentDurationLimitSeconds = 300
    let fps: Int
    let maxWidth: Int
    let audioMode: RecordingAudioMode
    let outputURL: URL
    let overwrite: Bool
    var allowsPermissionPrompt = false
    var allowExperimentalDuration = false
    var captureTarget: ScreenRecordingTarget? = nil
    var sizeCap: RecordingSizeCap = .original
    var showsCursor: Bool = true
    var manualStopPublishesOutput: Bool = false
    var writeTimelineSidecar: Bool = true
    var verifyFullDecode: Bool = true
    var legacyDisplayPointSize: Bool = true
}

private final class StreamFailureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Error?

    func set(_ error: Error) {
        lock.lock()
        if value == nil { value = error }
        lock.unlock()
    }

    func get() -> Error? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

struct RecordingMergeResult {
    let url: URL
    let mode: String
}

struct RecordingPublication {
    let mediaURL: URL
    let timelineURL: URL
    let mediaBackup: URL?
    let timelineBackup: URL?
    let timelineCommitted: Bool
}

@MainActor
final class SegmentedRecordingController {
    var onAutomaticCompletion: ((Result<RecordingDescriptor, Error>) -> Void)?
    var diagnosticBeforeMerge: (() async -> Void)?
    var diagnosticBeforeRecordReturn: (() async -> Void)?
    var diagnosticForcePassthroughFailure = false
    var diagnosticDisableFallback = false
    var diagnosticFailTimelineCommit = false
    private var currentRecorder: ScreenRecorder?
    private var exporter: AVAssetExportSession?
    private var operation: Task<RecordingDescriptor, Error>?
    private var stopRequested = false
    private var cancelled = false
    private var busy = false
    private var startedAt: Date?
    private var completionDelivered = false
    private var publication: RecordingPublication?

    var isRecording: Bool { currentRecorder?.isRecording == true }
    var elapsed: TimeInterval { startedAt.map { Date().timeIntervalSince($0) } ?? 0 }

    func record(options: SegmentedRecordingOptions) async throws -> RecordingDescriptor {
        guard !busy else { throw RecordingError.invalidConfiguration("已有分段录制任务。") }
        busy = true
        stopRequested = false
        cancelled = false
        completionDelivered = false
        startedAt = Date()
        let task = Task { @MainActor [self] in
            try await RecordingTaskContext.$inPerform.withValue(true) {
                try await perform(options)
            }
        }
        operation = task
        do {
            let descriptor = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                Task { @MainActor [self] in await cancel() }
            }
            if let diagnosticBeforeRecordReturn { await diagnosticBeforeRecordReturn() }
            try ensureNotCancelled()
            completionDelivered = true
            discardPublicationBackups()
            operation = nil
            busy = false
            onAutomaticCompletion?(.success(descriptor))
            return descriptor
        } catch {
            let outcome: Error
            do {
                try rollbackPublication()
                outcome = error
            } catch let rollbackError {
                outcome = rollbackError
            }
            operation = nil
            busy = false
            onAutomaticCompletion?(.failure(outcome))
            throw outcome
        }
    }

    func stop() async {
        stopRequested = true
        if !RecordingTaskContext.inPerform, let operation { _ = try? await operation.value }
    }

    func cancel() async {
        guard busy, !completionDelivered else { return }
        cancelled = true
        stopRequested = true
        exporter?.cancelExport()
        await currentRecorder?.cancel()
        if !RecordingTaskContext.inPerform, let operation { _ = try? await operation.value }
        try? rollbackPublication()
    }

    private func perform(_ options: SegmentedRecordingOptions) async throws -> RecordingDescriptor {
        guard options.totalDurationSeconds >= 1, options.totalDurationSeconds <= 86_400,
              options.segmentDurationLimitSeconds >= 1, options.segmentDurationLimitSeconds <= 300 else {
            throw RecordingError.invalidConfiguration("总时长必须在 1 秒至 24 小时内部安全上限内，单段不超过 300 秒。")
        }
        guard options.outputURL.pathExtension.lowercased() == "mp4" else {
            throw RecordingError.invalidConfiguration("分段录制只支持 MP4。")
        }
        let output = options.outputURL
        let timelinePath = RecordingTimelineStore.path(for: output)
        try OutputWriter.preflight(output, overwrite: options.overwrite)
        if options.writeTimelineSidecar, !options.overwrite, FileManager.default.fileExists(atPath: timelinePath.path) {
            throw CLIError.outputExists("时间轴已存在：\(timelinePath.path)")
        }
        let parent = output.deletingLastPathComponent()
        let work = parent.appendingPathComponent("\(output.deletingPathExtension().lastPathComponent).partial-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        } catch {
            throw RecordingError.encodingFailed("无法创建分段输出目录：\(error.localizedDescription)")
        }
        var timeline = RecordingTimeline(
            outputPath: output.path, requestedDurationSeconds: options.totalDurationSeconds,
            segmentDurationLimitSeconds: options.segmentDurationLimitSeconds,
            partial: true, stoppedEarly: false, segments: []
        )
        timeline.experimental = options.allowExperimentalDuration
        do {
            var scheduled = 0
            while scheduled < options.totalDurationSeconds, !stopRequested, !cancelled {
                let duration = min(options.segmentDurationLimitSeconds, options.totalDurationSeconds - scheduled)
                let segmentURL = work.appendingPathComponent("segment-\(timeline.segments.count).mp4")
                let recorder = ScreenRecorder()
                recorder.allowsPermissionPrompt = options.allowsPermissionPrompt
                recorder.automaticallyStopsAtLimit = false
                recorder.allowsEarlyStop = true
                let failureBox = StreamFailureBox()
                recorder.onAutomaticCompletion = { result in
                    if case .failure(let error) = result { failureBox.set(error) }
                }
                currentRecorder = recorder
                let target = options.captureTarget ?? .display(displayID: options.displayID)
                try await recorder.start(
                    target: target, format: .mp4, fps: options.fps,
                    maxWidth: options.maxWidth, audioMode: options.audioMode,
                    durationLimit: TimeInterval(duration), outputURL: segmentURL, overwrite: false,
                    sizeCap: options.sizeCap, showsCursor: options.showsCursor,
                    legacyDisplayPointSize: options.legacyDisplayPointSize
                )
                try ensureNotCancelled()
                let reachedLimit = try await wait(for: duration, recorder: recorder, failureBox: failureBox)
                if cancelled {
                    await recorder.cancel()
                    currentRecorder = nil
                    throw RecordingError.cancelled
                }
                let segment: RecordingDescriptor
                do {
                    segment = try await recorder.stop()
                } catch RecordingError.noFrames where stopRequested && options.manualStopPublishesOutput {
                    await recorder.cancel()
                    currentRecorder = nil
                    break
                }
                try ensureNotCancelled()
                currentRecorder = nil
                let completed = RecordingContract.isCompleteSegment(
                    targetDuration: Double(duration), capturedDuration: segment.duration,
                    reachedLimit: reachedLimit, fps: options.fps
                )
                let previousSampleEnd = timeline.segments.last?.lastSampleEndPTS
                timeline.segments.append(RecordingSegmentInfo(
                    index: timeline.segments.count, path: segment.path,
                    duration: segment.duration, pixelWidth: segment.pixelWidth, pixelHeight: segment.pixelHeight,
                    frameCount: segment.frameCount, droppedFrames: segment.droppedFrames,
                    audioFrameCount: segment.audioFrameCount, droppedAudioFrames: segment.droppedAudioFrames,
                    completed: completed, hasAudio: segment.hasAudio, sha256: segment.sha256,
                    startedAt: segment.startedAt, endedAt: segment.endedAt,
                    gapBefore: segment.firstSamplePTS.flatMap { start in previousSampleEnd.map { max(0, start - $0) } },
                    firstSamplePTS: segment.firstSamplePTS, lastSampleEndPTS: segment.lastSampleEndPTS
                ))
                scheduled += duration
                timeline.capturedDurationSeconds += segment.duration
                timeline.actualDurationSeconds = timeline.capturedDurationSeconds
                timeline.hasAudio = options.audioMode != .none && timeline.segments.allSatisfy { $0.hasAudio == true }
                if !completed {
                    timeline.warnings.append("第 \(timeline.segments.count) 个分段未达到目标窗口。")
                }
                if let gap = timeline.segments.last?.gapBefore, gap > 0.05 {
                    timeline.warnings.append("第 \(timeline.segments.count) 个分段边界有 \(String(format: "%.3f", gap)) 秒未采集间隔；MP4 使用紧凑媒体时间轴，真实映射见 timeline。")
                }
                timeline.artifacts = timeline.segments.compactMap { segment in
                    guard let path = segment.path, FileManager.default.fileExists(atPath: path) else { return nil }
                    return RecordingArtifact(kind: "segment", path: path, duration: segment.duration, sha256: segment.sha256)
                }
                try RecordingTimelineStore.save(timeline, to: work.appendingPathComponent("timeline.json"))
            }
            try ensureNotCancelled()
            guard !timeline.segments.isEmpty else { throw RecordingError.noFrames }
            if let diagnosticBeforeMerge { await diagnosticBeforeMerge() }
            try ensureNotCancelled()
            let merged = try await merge(timeline.segments, in: work, audioMode: options.audioMode)
            let temporary = merged.url
            try ensureNotCancelled()
            let inspection = try await inspect(temporary, audioMode: options.audioMode, verifyFullDecode: options.verifyFullDecode)
            if options.manualStopPublishesOutput {
                timeline.actualDurationSeconds = inspection.duration
                timeline.hasAudio = inspection.hasAudio
                timeline.outputSHA256 = try digest(temporary)
                timeline.exportMode = merged.mode
                timeline.partial = false
                timeline.stoppedEarly = stopRequested
                let audioTolerance = max(0.5, 3.0 / Double(options.fps))
                let audioCoverageOK = options.audioMode == .none || inspection.hasAudio &&
                    inspection.audioEnd + audioTolerance >= inspection.duration
                if !audioCoverageOK {
                    timeline.warnings.append("音轨终点 \(String(format: "%.3f", inspection.audioEnd)) 秒早于视频终点 \(String(format: "%.3f", inspection.duration)) 秒，音轨有少量缺失。")
                }
                if options.allowExperimentalDuration == false { timeline.experimental = false }
                let publishTimeline = makePublishTimeline(timeline)
                try RecordingTimelineStore.save(publishTimeline, to: work.appendingPathComponent("publish-timeline.json"))
                try ensureNotCancelled()
                let discardSidecar = work.appendingPathComponent("discard-sidecar.json")
                publication = try commit(
                    temporary, timelineSource: work.appendingPathComponent("publish-timeline.json"),
                    output: output,
                    timelinePath: options.writeTimelineSidecar ? timelinePath : discardSidecar,
                    overwrite: options.overwrite
                )
                try? FileManager.default.removeItem(at: work)
                return RecordingDescriptor(
                    path: output.path, format: "mp4",
                    bytes: (try FileManager.default.attributesOfItem(atPath: output.path)[.size] as? NSNumber)?.intValue ?? 0,
                    pixelWidth: timeline.segments[0].pixelWidth, pixelHeight: timeline.segments[0].pixelHeight,
                    duration: inspection.duration,
                    frameCount: timeline.segments.reduce(0) { $0 + $1.frameCount },
                    droppedFrames: timeline.segments.reduce(0) { $0 + $1.droppedFrames },
                    sha256: timeline.outputSHA256 ?? "", audioMode: options.audioMode.rawValue,
                    hasAudio: inspection.hasAudio,
                    audioFrameCount: timeline.segments.reduce(0) { $0 + $1.audioFrameCount },
                    droppedAudioFrames: timeline.segments.reduce(0) { $0 + $1.droppedAudioFrames },
                    partial: false, stoppedEarly: timeline.stoppedEarly,
                    startedAt: timeline.segments.first?.startedAt, endedAt: timeline.segments.last?.endedAt,
                    audioDuration: inspection.audioDuration,
                    timelinePath: options.writeTimelineSidecar ? timelinePath.path : nil,
                    firstSamplePTS: timeline.segments.first?.firstSamplePTS,
                    lastSampleEndPTS: timeline.segments.last?.lastSampleEndPTS,
                    experimental: options.allowExperimentalDuration
                )
            }
            let tolerance = max(1 / Double(options.fps), 0.05)
            let audioComplete = options.audioMode == .none || inspection.hasAudio &&
                RecordingContract.hasCompleteAudioCoverage(videoDuration: inspection.duration, audioEnd: inspection.audioEnd, fps: options.fps)
            let complete = !cancelled && timeline.capturedDurationSeconds + tolerance >= Double(options.totalDurationSeconds)
                && timeline.segments.allSatisfy(\.completed) && audioComplete
            timeline.actualDurationSeconds = inspection.duration
            timeline.hasAudio = inspection.hasAudio
            timeline.outputSHA256 = try digest(temporary)
            timeline.exportMode = merged.mode
            timeline.stoppedEarly = stopRequested && !complete
            if !audioComplete {
                timeline.warnings.append("音轨终点 \(String(format: "%.3f", inspection.audioEnd)) 秒早于视频终点 \(String(format: "%.3f", inspection.duration)) 秒，不能标为完整。")
            }
            guard complete else {
                throw RecordingError.partialOutput(try publishPartial(timeline, in: work, requested: options.totalDurationSeconds))
            }
            timeline.partial = false
            let publishTimeline = makePublishTimeline(timeline)
            try RecordingTimelineStore.save(publishTimeline, to: work.appendingPathComponent("publish-timeline.json"))
            try ensureNotCancelled()
            publication = try commit(temporary, timelineSource: work.appendingPathComponent("publish-timeline.json"), output: output, timelinePath: timelinePath, overwrite: options.overwrite)
            try? FileManager.default.removeItem(at: work)
            return RecordingDescriptor(
                path: output.path, format: "mp4",
                bytes: (try FileManager.default.attributesOfItem(atPath: output.path)[.size] as? NSNumber)?.intValue ?? 0,
                pixelWidth: timeline.segments[0].pixelWidth, pixelHeight: timeline.segments[0].pixelHeight,
                duration: inspection.duration,
                frameCount: timeline.segments.reduce(0) { $0 + $1.frameCount },
                droppedFrames: timeline.segments.reduce(0) { $0 + $1.droppedFrames },
                sha256: timeline.outputSHA256 ?? "", audioMode: options.audioMode.rawValue,
                hasAudio: inspection.hasAudio,
                audioFrameCount: timeline.segments.reduce(0) { $0 + $1.audioFrameCount },
                droppedAudioFrames: timeline.segments.reduce(0) { $0 + $1.droppedAudioFrames },
                partial: false, stoppedEarly: timeline.stoppedEarly,
                startedAt: timeline.segments.first?.startedAt, endedAt: timeline.segments.last?.endedAt,
                audioDuration: inspection.audioDuration, timelinePath: timelinePath.path,
                firstSamplePTS: timeline.segments.first?.firstSamplePTS,
                lastSampleEndPTS: timeline.segments.last?.lastSampleEndPTS,
                experimental: options.allowExperimentalDuration
            )
        } catch {
            await currentRecorder?.cancel()
            currentRecorder = nil
            exporter?.cancelExport()
            exporter = nil
            if cancelled {
                do {
                    try rollbackPublication()
                } catch {
                    throw error
                }
                try? FileManager.default.removeItem(at: work)
                throw RecordingError.cancelled
            }
            if case RecordingError.partialOutput = error { throw error }
            if timeline.segments.isEmpty {
                try? rollbackPublication()
                try? FileManager.default.removeItem(at: work)
                throw error
            }
            timeline.warnings.append("失败原因：\(CLIError.wrap(error).message)")
            throw RecordingError.partialOutput(try publishPartial(timeline, in: work, requested: options.totalDurationSeconds))
        }
    }

    private func ensureNotCancelled() throws {
        if cancelled || Task.isCancelled { throw RecordingError.cancelled }
    }

    private func wait(for duration: Int, recorder: ScreenRecorder, failureBox: StreamFailureBox) async throws -> Bool {
        let deadline = Date().addingTimeInterval(TimeInterval(duration))
        while Date() < deadline, !stopRequested, !cancelled {
            if let error = failureBox.get() { throw error }
            if let error = recorder.terminalError { throw error }
            if !recorder.isRecording {
                throw failureBox.get() ?? recorder.terminalError ?? RecordingError.encodingFailed("录制画面流提前结束。")
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        if let error = failureBox.get() { throw error }
        if let error = recorder.terminalError { throw error }
        return Date() >= deadline && !stopRequested && !cancelled
    }

    func merge(_ segments: [RecordingSegmentInfo], in work: URL, audioMode: RecordingAudioMode) async throws -> RecordingMergeResult {
        let composition = AVMutableComposition()
        for segment in segments {
            try ensureNotCancelled()
            guard let path = segment.path else { throw RecordingError.encodingFailed("分段路径缺失。") }
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            let duration = try await asset.load(.duration)
            try ensureNotCancelled()
            guard duration.isValid, duration.seconds > 0 else { throw RecordingError.encodingFailed("分段时长无效：\(path)") }
            try await composition.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: asset, at: composition.duration)
            try ensureNotCancelled()
        }
        let merged = work.appendingPathComponent("merged.mp4")
        do {
            if diagnosticForcePassthroughFailure { throw RecordingError.encodingFailed("诊断：passthrough 失败。") }
            try await export(composition, preset: AVAssetExportPresetPassthrough, to: merged)
            return RecordingMergeResult(url: merged, mode: "passthrough")
        } catch {
            if cancelled || error is RecordingError && isCancellation(error) || diagnosticDisableFallback { throw error }
            try? FileManager.default.removeItem(at: merged)
            try await export(composition, preset: AVAssetExportPresetHighestQuality, to: merged)
            return RecordingMergeResult(url: merged, mode: "native-reencode")
        }
    }

    private func export(_ composition: AVMutableComposition, preset: String, to output: URL) async throws {
        guard let export = AVAssetExportSession(asset: composition, presetName: preset),
              export.supportedFileTypes.contains(.mp4) else {
            throw RecordingError.encodingFailed("原生合流器不支持 MP4 输出。")
        }
        export.outputURL = output
        export.outputFileType = .mp4
        export.shouldOptimizeForNetworkUse = true
        exporter = export
        try ensureNotCancelled()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                export.exportAsynchronously {
                    switch export.status {
                    case .completed: continuation.resume()
                    case .cancelled: continuation.resume(throwing: RecordingError.cancelled)
                    default:
                        continuation.resume(throwing: RecordingError.encodingFailed(export.error?.localizedDescription ?? "分段合流失败。"))
                    }
                }
            }
        } onCancel: {
            export.cancelExport()
        }
        exporter = nil
        try ensureNotCancelled()
    }

    func inspect(_ url: URL, audioMode: RecordingAudioMode, verifyFullDecode: Bool = true) async throws -> (duration: Double, audioDuration: Double, hasAudio: Bool, audioEnd: Double) {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw RecordingError.encodingFailed("合流视频时长无效。") }
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard !videoTracks.isEmpty else { throw RecordingError.encodingFailed("合流结果缺少视频轨。") }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        if audioMode != .none, audioTracks.isEmpty {
            throw RecordingError.audioEncodingFailed("选择音频模式但合流结果没有音轨。")
        }
        for track in videoTracks {
            let videoDuration = try await track.load(.timeRange).duration.seconds
            guard videoDuration + 0.05 >= duration else {
                throw RecordingError.encodingFailed("视频轨覆盖 \(videoDuration) 秒短于合流总时长 \(duration) 秒。")
            }
            for description in try await track.load(.formatDescriptions) {
                guard CMFormatDescriptionGetMediaSubType(description) == kCMVideoCodecType_H264 else {
                    throw RecordingError.encodingFailed("合流视频不是 H.264。")
                }
            }
        }
        for track in audioTracks {
            for description in try await track.load(.formatDescriptions) {
                let format = AVAudioFormat(cmAudioFormatDescription: description)
                guard format.sampleRate == 48_000, format.channelCount == 2 else {
                    throw RecordingError.audioEncodingFailed("合流音频不是 48 kHz 双声道。")
                }
            }
        }
        if verifyFullDecode { try await decodeFully(url: url) }
        let audioTimeRange = try await audioTracks.first?.load(.timeRange)
        let audioDuration = audioTimeRange?.duration.seconds ?? 0
        let audioEnd = audioTimeRange.map { CMTimeRangeGetEnd($0).seconds } ?? 0
        return (duration, audioDuration, !audioTracks.isEmpty, audioEnd)
    }

    private func decodeFully(url: URL) async throws {
        let cancellation = MediaDecodeCancellation()
        try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                try await MediaDecodeWorker.decodeFully(url: url, cancellation: cancellation)
            }.value
        } onCancel: {
            cancellation.cancel()
        }
        try ensureNotCancelled()
    }

    func commit(_ media: URL, timelineSource: URL, output: URL, timelinePath: URL, overwrite: Bool) throws -> RecordingPublication {
        let mediaBackup = try replace(media, destination: output, overwrite: overwrite)
        do {
            if diagnosticFailTimelineCommit { throw RecordingError.encodingFailed("诊断：timeline 提交失败。") }
            let timelineBackup = try replace(timelineSource, destination: timelinePath, overwrite: overwrite)
            return RecordingPublication(mediaURL: output, timelineURL: timelinePath, mediaBackup: mediaBackup, timelineBackup: timelineBackup, timelineCommitted: true)
        } catch {
            publication = RecordingPublication(mediaURL: output, timelineURL: timelinePath, mediaBackup: mediaBackup, timelineBackup: nil, timelineCommitted: false)
            do {
                try rollbackPublication()
            } catch {
                throw RecordingError.encodingFailed("timeline 提交与回滚均失败：\(error.localizedDescription)")
            }
            throw error
        }
    }

    private func replace(_ source: URL, destination: URL, overwrite: Bool) throws -> URL? {
        if FileManager.default.fileExists(atPath: destination.path) {
            guard overwrite else { throw CLIError.outputExists("输出文件已存在：\(destination.path)") }
            let backup = destination.deletingLastPathComponent().appendingPathComponent(".\(destination.lastPathComponent).backup-\(UUID().uuidString)")
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: source, backupItemName: backup.lastPathComponent, options: .withoutDeletingBackupItem)
            return backup
        }
        try FileManager.default.linkItem(at: source, to: destination)
        return nil
    }

    func makePublishTimeline(_ timeline: RecordingTimeline) -> RecordingTimeline {
        var publishTimeline = timeline
        for index in publishTimeline.segments.indices { publishTimeline.segments[index].path = nil }
        publishTimeline.artifacts = [RecordingArtifact(
            kind: "mp4", path: publishTimeline.outputPath, duration: publishTimeline.actualDurationSeconds,
            sha256: publishTimeline.outputSHA256 ?? ""
        )]
        return publishTimeline
    }

    private func rollbackPublication() throws {
        guard let publication else { return }
        do {
            for (url, backup) in [(publication.mediaURL, publication.mediaBackup), (publication.timelineURL, publication.timelineBackup)] {
                if url == publication.timelineURL, !publication.timelineCommitted { continue }
                if let backup {
                    _ = try FileManager.default.replaceItemAt(url, withItemAt: backup)
                } else {
                    try FileManager.default.removeItem(at: url)
                }
            }
            self.publication = nil
        } catch {
            throw RecordingError.encodingFailed("分段发布回滚失败，请检查输出与备份：\(error.localizedDescription)")
        }
    }

    private func discardPublicationBackups() {
        guard let publication else { return }
        for url in [publication.mediaBackup, publication.timelineBackup] {
            if let url { try? FileManager.default.removeItem(at: url) }
        }
        self.publication = nil
    }

    func publishPartial(_ timeline: RecordingTimeline, in work: URL, requested: Int) throws -> RecordingPartialOutput {
        var timeline = timeline
        timeline.partial = true
        timeline.stoppedEarly = true
        timeline.warnings.append("只保留已完成或已验证的部分，未发布到完整输出路径。")
        timeline.artifacts = timeline.segments.compactMap { segment in
            guard let path = segment.path, FileManager.default.fileExists(atPath: path) else { return nil }
            return RecordingArtifact(kind: "segment", path: path, duration: segment.duration, sha256: segment.sha256)
        }
        let merged = work.appendingPathComponent("merged.mp4")
        if FileManager.default.fileExists(atPath: merged.path), timeline.actualDurationSeconds > 0,
           let hash = timeline.outputSHA256, !hash.isEmpty {
            timeline.artifacts.append(RecordingArtifact(kind: "partial-mp4", path: merged.path, duration: timeline.actualDurationSeconds, sha256: hash))
        }
        let timelinePath = work.appendingPathComponent("timeline.json")
        do {
            try RecordingTimelineStore.save(timeline, to: timelinePath)
        } catch {
            timeline.warnings.append("部分时间轴写入失败：\(error.localizedDescription)")
            return RecordingPartialOutput(
                timelinePath: nil, artifacts: timeline.artifacts,
                coverage: RecordingCoverage(requestedDurationSeconds: requested, capturedDurationSeconds: timeline.capturedDurationSeconds, complete: false),
                warnings: timeline.warnings
            )
        }
        return RecordingPartialOutput(
            timelinePath: timelinePath.path,
            artifacts: timeline.artifacts,
            coverage: RecordingCoverage(
                requestedDurationSeconds: requested,
                capturedDurationSeconds: timeline.capturedDurationSeconds,
                complete: false
            ),
            warnings: timeline.warnings
        )
    }

    private func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func isCancellation(_ error: Error) -> Bool {
        if case RecordingError.cancelled = error { return true }
        return false
    }
}

private final class MediaDecodeCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

private enum MediaDecodeWorker {
    static func decodeFully(url: URL, cancellation: MediaDecodeCancellation) async throws {
        let asset = AVURLAsset(url: url)
        for track in try await asset.loadTracks(withMediaType: .video) {
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            try readAll(asset: asset, output: output, cancellation: cancellation)
        }
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            try readAll(asset: asset, output: output, cancellation: cancellation)
        }
    }

    private static func readAll(asset: AVAsset, output: AVAssetReaderTrackOutput, cancellation: MediaDecodeCancellation) throws {
        if cancellation.isCancelled { throw RecordingError.cancelled }
        let reader = try AVAssetReader(asset: asset)
        guard reader.canAdd(output) else { throw RecordingError.encodingFailed("无法创建完整媒体校验读取器。") }
        reader.add(output)
        guard reader.startReading() else {
            throw RecordingError.encodingFailed(reader.error?.localizedDescription ?? "无法开始完整媒体校验。")
        }
        defer { reader.cancelReading() }
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            if cancellation.isCancelled {
                reader.cancelReading()
                throw RecordingError.cancelled
            }
            guard CMSampleBufferDataIsReady(sample) else {
                throw RecordingError.encodingFailed("完整媒体校验遇到不可解码样本。")
            }
            count += 1
        }
        guard reader.status == .completed else {
            if cancellation.isCancelled { throw RecordingError.cancelled }
            throw RecordingError.encodingFailed(reader.error?.localizedDescription ?? "媒体未能完整解码。")
        }
    }
}

extension AVAssetExportSession: @retroactive @unchecked Sendable {}
