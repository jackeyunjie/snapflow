import AppKit
import AVFoundation

@MainActor
enum RecordingDiagnostics {
    static func audioWriterSmoke() async throws {
        let directory = URL(fileURLWithPath: "Artifacts/audio")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let output = directory.appendingPathComponent("audio-writer-smoke.mp4")
        try? FileManager.default.removeItem(at: output)
        let writer = try VideoFrameWriter(outputURL: output, width: 64, height: 48, fps: 12, audioMode: .system)
        let tone = try makeSineBuffer(frameCount: 48_000, sampleRate: 48_000, channels: 2)
        let audio = try AudioSampleFactory.makeSampleBuffer(pcm: tone, presentationTimeStamp: CMTime(seconds: 4, preferredTimescale: 600))
        for index in 0..<12 {
            writer.append(try makeVideoFrame(index: index, timestamp: CMTime(seconds: 4 + Double(index) / 12, preferredTimescale: 600)))
            if index == 0 { try writer.appendAudio(audio) }
            try await Task.sleep(nanoseconds: 84_000_000)
        }
        let report = try await writer.finish()
        guard report.videoFrames == 12, report.audioFrames == 48_000 else {
            throw RecordingError.encodingFailed("音频或视频写入帧数不正确：\(report)")
        }
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.load(.tracks)
        guard tracks.contains(where: { $0.mediaType == .video }), tracks.contains(where: { $0.mediaType == .audio }) else {
            throw RecordingError.encodingFailed("音频写入结果缺少音轨")
        }
        let duration = try await asset.load(.duration).seconds
        guard abs(duration - 1) < 0.15 else {
            throw RecordingError.encodingFailed("音频首个时间戳未正确归一：\(duration)")
        }
        print("Audio writer smoke PASS: H.264 + AAC, 12 video frames, \(report.audioFrames) PCM samples, \(duration)s")
    }

    static func segmentedEarlyStopSmoke() async throws {
        guard let displayID = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
            throw CaptureError.displayUnavailable
        }
        let output = URL(fileURLWithPath: "Artifacts/audio/segmented-early-stop.mp4")
        let controller = SegmentedRecordingController()
        let task = Task { @MainActor in
            try await controller.record(options: SegmentedRecordingOptions(
                displayID: displayID, totalDurationSeconds: 20, segmentDurationLimitSeconds: 1,
                fps: 12, maxWidth: 960, audioMode: .system, outputURL: output, overwrite: true
            ))
        }
        try await Task.sleep(nanoseconds: 1_200_000_000)
        await controller.stop()
        do {
            _ = try await task.value
            throw RecordingError.encodingFailed("提前停止仍发布了完整输出。")
        } catch RecordingError.partialOutput(let details) {
            guard details.partial, !details.coverage.complete,
                  !FileManager.default.fileExists(atPath: output.path),
                  let timeline = details.timelinePath,
                  FileManager.default.fileExists(atPath: timeline),
                  !details.artifacts.isEmpty else {
                throw RecordingError.encodingFailed("提前停止的 partial 产物或目录不符合契约：\(details)")
            }
            for artifact in details.artifacts {
                guard FileManager.default.fileExists(atPath: artifact.path), !artifact.sha256.isEmpty else {
                    throw RecordingError.encodingFailed("partial 引用了不存在或未哈希的文件：\(artifact.path)")
                }
            }
        }
        let minuteOutput = URL(fileURLWithPath: "Artifacts/audio/segmented-minute-window-stop.mp4")
        let minuteController = SegmentedRecordingController()
        let minuteTask = Task { @MainActor in
            try await minuteController.record(options: SegmentedRecordingOptions(
                displayID: displayID, totalDurationSeconds: 60, segmentDurationLimitSeconds: 60,
                fps: 12, maxWidth: 960, audioMode: .system, outputURL: minuteOutput, overwrite: true
            ))
        }
        try await Task.sleep(nanoseconds: 800_000_000)
        await minuteController.stop()
        do {
            _ = try await minuteTask.value
            throw RecordingError.encodingFailed("GUI 一分钟窗口提前停止仍发布了完整输出。")
        } catch RecordingError.partialOutput(let details) {
            guard details.partial, !details.coverage.complete,
                  !FileManager.default.fileExists(atPath: minuteOutput.path),
                  let timeline = details.timelinePath,
                  FileManager.default.fileExists(atPath: timeline),
                  details.artifacts.contains(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
                throw RecordingError.encodingFailed("GUI 一分钟窗口提前停止没有保留真实 partial：\(details)")
            }
        }
        print("Segmented minute-window early stop PASS")
        let cancelledOutput = URL(fileURLWithPath: "Artifacts/audio/segmented-merge-cancel.mp4")
        let cancelledController = SegmentedRecordingController()
        cancelledController.diagnosticBeforeMerge = { await cancelledController.cancel() }
        do {
            _ = try await cancelledController.record(options: SegmentedRecordingOptions(
                displayID: displayID, totalDurationSeconds: 2, segmentDurationLimitSeconds: 1,
                fps: 12, maxWidth: 960, audioMode: .system, outputURL: cancelledOutput, overwrite: true
            ))
            throw RecordingError.encodingFailed("合流开始时的取消仍发布了完整输出。")
        } catch RecordingError.cancelled {
            guard !FileManager.default.fileExists(atPath: cancelledOutput.path) else {
                throw RecordingError.encodingFailed("合流取消后仍留下完整输出。")
            }
        }
        let lateOutput = URL(fileURLWithPath: "Artifacts/audio/segmented-late-cancel.mp4")
        let lateController = SegmentedRecordingController()
        lateController.diagnosticBeforeRecordReturn = { await lateController.cancel() }
        do {
            _ = try await lateController.record(options: SegmentedRecordingOptions(
                displayID: displayID, totalDurationSeconds: 2, segmentDurationLimitSeconds: 1,
                fps: 12, maxWidth: 960, audioMode: .system, outputURL: lateOutput, overwrite: true
            ))
            throw RecordingError.encodingFailed("分段成功返回前的取消仍发布了完整输出。")
        } catch RecordingError.cancelled {}
        guard !FileManager.default.fileExists(atPath: lateOutput.path),
              !FileManager.default.fileExists(atPath: RecordingTimelineStore.path(for: lateOutput).path) else {
            throw RecordingError.encodingFailed("分段成功返回前的取消留下了完整输出或时间轴。")
        }
        print("Segmented late-cancel rollback PASS")
        print("Segmented early-stop smoke PASS: structured PARTIAL_OUTPUT, real artifacts, merge cancellation publishes nothing")
    }

    static func segmentedRecordingSmoke() async throws {
        guard let displayID = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
            throw CaptureError.displayUnavailable
        }
        let output = URL(fileURLWithPath: "Artifacts/audio/segmented-smoke.mp4")
        let options = SegmentedRecordingOptions(
            displayID: displayID, totalDurationSeconds: 2, segmentDurationLimitSeconds: 1,
            fps: 12, maxWidth: 960, audioMode: .system, outputURL: output, overwrite: true
        )
        let controller = SegmentedRecordingController()
        let descriptor = try await controller.record(options: options)
        guard descriptor.frameCount > 0, descriptor.hasAudio, descriptor.duration >= 1.5,
              let timeline = RecordingTimelineStore.load(output.deletingPathExtension().appendingPathExtension("timeline.json")),
              !timeline.partial, timeline.segments.count == 2 else {
            throw RecordingError.encodingFailed("分段录制、时间轴或音轨不符合预期。")
        }
        let cancelledOutput = URL(fileURLWithPath: "Artifacts/audio/segmented-cancelled.mp4")
        let cancelledController = SegmentedRecordingController()
        let task = Task { @MainActor in
            try await cancelledController.record(options: SegmentedRecordingOptions(
                displayID: displayID, totalDurationSeconds: 20, segmentDurationLimitSeconds: 1,
                fps: 12, maxWidth: 960, audioMode: .system, outputURL: cancelledOutput, overwrite: true
            ))
        }
        try await Task.sleep(nanoseconds: 1_200_000_000)
        await cancelledController.cancel()
        do {
            _ = try await task.value
            throw RecordingError.encodingFailed("取消的分段录制仍然发布成功输出。")
        } catch RecordingError.cancelled {}
        guard !FileManager.default.fileExists(atPath: cancelledOutput.path) else {
            throw RecordingError.encodingFailed("取消的分段录制留下了完整输出。")
        }
        print("Segmented recording smoke PASS: 2 decodable segments, timeline, AAC, cancellation publishes nothing")
    }

    static func audioMixerSmoke() throws {
        guard RecordingContract.isValidRecordedDuration(120.9, limit: 120),
              !RecordingContract.isValidRecordedDuration(121.1, limit: 120),
              RecordingContract.isValidRecordedDuration(300, limit: 300),
              !RecordingContract.isValidRecordedDuration(301.1, limit: 300),
              !RecordingContract.isValidRecordedDuration(30, limit: 1),
              !RecordingContract.isValidRecordedDuration(0.5, limit: 30),
              !RecordingContract.isValidRecordedDuration(0.5, limit: 120),
              !RecordingContract.isValidRecordedDuration(30, limit: 120),
              RecordingContract.isValidUserStoppedDuration(0.5),
              !RecordingContract.isValidUserStoppedDuration(0),
              !RecordingContract.isValidUserStoppedDuration(.infinity),
              !RecordingContract.isCompleteSegment(targetDuration: 60, capturedDuration: 59.5, reachedLimit: true, fps: 12),
              RecordingContract.isCompleteSegment(targetDuration: 60, capturedDuration: 59.97, reachedLimit: true, fps: 12),
              !RecordingContract.isCompleteSegment(targetDuration: 60, capturedDuration: 60, reachedLimit: false, fps: 12),
              RecordingContract.hasCompleteAudioCoverage(videoDuration: 2.333333, audioEnd: 2.25, fps: 12),
              RecordingContract.hasCompleteAudioCoverage(videoDuration: 2.333333, audioEnd: 2.246667, fps: 12),
              !RecordingContract.hasCompleteAudioCoverage(videoDuration: 10, audioEnd: 9.88, fps: 12) else {
            throw RecordingError.invalidConfiguration("录制时长上限未按分段配置生效。")
        }
        let converter = AudioSampleConverter()
        let mono = try makeSineBuffer(frameCount: 22_050, sampleRate: 22_050, channels: 1)
        guard let converted = try converter.convert(AudioSampleFactory.makeSampleBuffer(pcm: mono, presentationTimeStamp: CMTime(seconds: 2, preferredTimescale: 48_000)), source: .microphone) else {
            throw RecordingError.audioEncodingFailed("连续 PCM 转换没有输出。")
        }
        let flushed = try converter.finish(source: .microphone)
        let convertedFrames = Int(converted.buffer.frameLength) + Int(flushed?.buffer.frameLength ?? 0)
        guard converted.buffer.format.sampleRate == 48_000, converted.buffer.format.channelCount == 2,
              convertedFrames == 48_000 else {
            throw RecordingError.audioEncodingFailed("PCM 转换没有保持时长与双声道格式：rate=\(converted.buffer.format.sampleRate)，channels=\(converted.buffer.format.channelCount)，frames=\(converted.buffer.frameLength)")
        }
        let mixer = AudioSampleMixer()
        let system = try makeConstantBuffer(value: 0.2, frameCount: 4_800, start: 0)
        let microphone = try makeConstantBuffer(value: -0.1, frameCount: 1_024, start: 0)
        mixer.append(system, source: .system)
        mixer.append(microphone, source: .microphone)
        for index in 1...4 {
            mixer.append(try makeConstantBuffer(value: -0.1, frameCount: index == 4 ? 768 : 1_024, start: Double(index * 1_024) / 48_000), source: .microphone)
        }
        let mixed = try mixer.drain()
        let outputFrames = mixed.reduce(0) { $0 + Int($1.buffer.frameLength) }
        guard outputFrames == 4_800 else {
            let chunks = mixed.map { "\($0.presentationTimeStamp.seconds):\($0.buffer.frameLength)" }.joined(separator: ", ")
            throw RecordingError.audioEncodingFailed("大帧混音的输入/输出帧数不守恒：\(outputFrames)，chunks=\(chunks)")
        }
        var previousEnd = 0.0
        for output in mixed {
            let start = output.presentationTimeStamp.seconds
            guard start + 0.000001 >= previousEnd else {
                let chunks = mixed.map { "\($0.presentationTimeStamp.seconds):\($0.buffer.frameLength)" }.joined(separator: ", ")
                throw RecordingError.audioEncodingFailed("混音时间戳倒退：start=\(start), previousEnd=\(previousEnd), chunks=\(chunks)")
            }
            previousEnd = start + Double(output.buffer.frameLength) / 48_000
            for channel in 0..<2 {
                guard let samples = output.buffer.floatChannelData?[channel] else {
                    throw RecordingError.audioEncodingFailed("混音结果缺少声道。")
                }
                for index in 0..<Int(output.buffer.frameLength) {
                    let expected: Float = 0.05
                    guard abs(samples[index] - expected) < 0.0001 else {
                        throw RecordingError.audioEncodingFailed("混音重复样本、静音补偿或幅度错误：PTS \(start), index \(index), value \(samples[index])")
                    }
                }
            }
        }
        let aligned = AudioSampleMixer()
        for index in 0..<20 {
            aligned.append(try makeConstantBuffer(value: -0.1, frameCount: 512, start: Double(index * 512) / 48_000), source: .microphone)
            if index == 0 {
                aligned.append(try makeConstantBuffer(value: 0.2, frameCount: 960, start: 0.1), source: .system)
            }
            if index == 2 {
                aligned.append(try makeConstantBuffer(value: 0.2, frameCount: 960, start: 0.12), source: .system)
            }
        }
        let alignedOutput = try aligned.drain()
        guard !alignedOutput.isEmpty else {
            throw RecordingError.audioEncodingFailed("延迟到达的两路输入没有形成应有的重叠区间。")
        }
        let early = AudioSampleMixer()
        early.append(try makeConstantBuffer(value: -0.1, frameCount: 512, start: 0), source: .microphone)
        early.append(try makeConstantBuffer(value: -0.1, frameCount: 512, start: 512.0 / 48_000), source: .microphone)
        early.append(try makeConstantBuffer(value: 0.2, frameCount: 960, start: 0.1), source: .system)
        let earlyOutput = try early.drain() + early.finish()
        let earlyFrames = earlyOutput.reduce(0) { $0 + Int($1.buffer.frameLength) }
        guard early.droppedFrames == 0, earlyFrames == 5_760 else {
            throw RecordingError.audioEncodingFailed("晚到的系统声丢弃了先前的麦克风：output=\(earlyFrames), dropped=\(early.droppedFrames)")
        }
        let realistic = AudioSampleMixer()
        let systemStart = 960.001 / 48_000
        var realisticOutput: [TimestampedPCMBuffer] = []
        for index in 0..<217 {
            realistic.append(try makeConstantBuffer(value: -0.1, frameCount: 512, start: Double(index * 512) / 48_000), source: .microphone)
            realisticOutput.append(contentsOf: try realistic.drain())
            if index % 2 == 0 {
                realistic.append(try makeConstantBuffer(value: 0.2, frameCount: 960, start: systemStart + Double(index / 2 * 960) / 48_000, timescale: 48_000_000), source: .system)
                realisticOutput.append(contentsOf: try realistic.drain())
            }
        }
        realisticOutput.append(contentsOf: try realistic.finish())
        var realisticEnd = -Double.infinity
        var realisticFrames = 0
        for output in realisticOutput {
            let start = output.presentationTimeStamp.seconds
            guard start + 0.000001 >= realisticEnd else {
                throw RecordingError.audioEncodingFailed("真实尺寸混音重复输出旧时间范围：previousEnd=\(realisticEnd), start=\(start)")
            }
            realisticFrames += Int(output.buffer.frameLength)
            realisticEnd = start + Double(output.buffer.frameLength) / 48_000
        }
        let unionEnd = max(systemStart + 106 * 960.0 / 48_000, 217 * 512.0 / 48_000)
        guard realistic.droppedFrames < 4_096, Double(realisticFrames) <= unionEnd * 48_000 + 1 else {
            throw RecordingError.audioEncodingFailed("真实尺寸混音队列或输出不守恒：outputFrames=\(realisticFrames), unionFrames=\(unionEnd * 48_000), dropped=\(realistic.droppedFrames)")
        }
        print("Audio mixer smoke PASS: PCM conversion, 4800/1024/768 buffers, exact frames, monotonic timestamps, delayed-source alignment")
    }

    static func audioTimestampSmoke() async throws {
        guard let displayID = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {
            throw CaptureError.displayUnavailable
        }
        let lock = NSLock()
        var events: [String] = []
        var counts: [String: Int] = [:]
        var lastPTS: [String: Double] = [:]
        func observe(_ source: String, _ sample: CMSampleBuffer) {
            let presentation = CMSampleBufferGetPresentationTimeStamp(sample)
            let outputPresentation = CMSampleBufferGetOutputPresentationTimeStamp(sample)
            let host = CMClockGetTime(CMClockGetHostTimeClock())
            var channels: UInt32 = 0
            var rate = 0.0
            if let description = CMSampleBufferGetFormatDescription(sample), CMFormatDescriptionGetMediaType(description) == kCMMediaType_Audio {
                let format = AVAudioFormat(cmAudioFormatDescription: description)
                channels = format.channelCount
                rate = format.sampleRate
            }
            let event = String(
                format: "%@ pts=%.9f outputPTS=%.9f hostDelta=%.9f duration=%.9f frames=%lld rate=%.0f channels=%u",
                source, presentation.seconds, outputPresentation.seconds,
                host.seconds - presentation.seconds, CMSampleBufferGetDuration(sample).seconds,
                CMSampleBufferGetNumSamples(sample), rate, channels
            )
            lock.lock()
            let index = counts[source, default: 0]
            counts[source] = index + 1
            if let previous = lastPTS[source], previous > presentation.seconds {
                events.append("OUT-OF-ORDER \(source): previous=\(previous), current=\(presentation.seconds)")
            }
            lastPTS[source] = presentation.seconds
            if index < 8 { events.append(event) }
            lock.unlock()
        }
        let recorder = ScreenRecorder()
        recorder.allowsPermissionPrompt = false
        recorder.automaticallyStopsAtLimit = false
        recorder.onAutomaticCompletion = { result in
            if case .failure(let error) = result { print("Automatic recording failure: \(error)") }
        }
        recorder.diagnosticSampleHandler = { type, sample in
            if type == .screen { observe("screen", sample) }
            if type == .audio { observe("system-raw", sample) }
        }
        recorder.diagnosticAudioHandler = { source, sample in
            if source == .microphone { observe("microphone-raw", sample) }
        }
        recorder.diagnosticMixerHandler = { event in
            lock.withLock { events.append("MIXER-DROP \(event)") }
        }
        let output = URL(fileURLWithPath: "Artifacts/audio/audio-timestamp-smoke.mp4")
        try await recorder.start(displayID: displayID, format: .mp4, audioMode: .mix, durationLimit: 2, outputURL: output, overwrite: true)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let descriptor: RecordingDescriptor
        do {
            descriptor = try await recorder.stop()
        } catch {
            let observedEvents = lock.withLock { events }
            observedEvents.forEach { print($0) }
            throw error
        }
        let observedCounts = lock.withLock { counts }
        let observedEvents = lock.withLock { events }
        observedEvents.forEach { print($0) }
        print("Timestamp smoke: \(observedCounts), descriptor PCM samples=\(descriptor.audioFrameCount), dropped PCM samples=\(descriptor.droppedAudioFrames)")
        guard !observedEvents.contains(where: { $0.hasPrefix("OUT-OF-ORDER") }),
              (observedCounts["screen"] ?? 0) > 0, (observedCounts["system-raw"] ?? 0) > 0,
              (observedCounts["microphone-raw"] ?? 0) > 0, descriptor.audioFrameCount >= 48_000,
              descriptor.droppedAudioFrames <= 9_600, (descriptor.audioDuration ?? 0) >= 1.5 else {
            throw RecordingError.audioCaptureFailed("真实混音时间戳探针缺少输入或 AAC 输出。")
        }
    }

    static func microphoneLifecycleSmoke() async throws {
        let controller = RecordingAudioController()
        let lock = NSLock()
        var firstSamples = 0
        var secondSamples = 0
        var failures: [String] = []
        await controller.configure(
            onSample: { _ in
                lock.withLock { firstSamples += 1 }
            },
            onFailure: { error in
                lock.withLock { failures.append(error.localizedDescription) }
            }
        )
        try await controller.start(mode: .microphone, allowsPermissionPrompt: false)
        try await Task.sleep(nanoseconds: 200_000_000)
        try await controller.stop()
        await controller.configure(
            onSample: { _ in
                lock.withLock { secondSamples += 1 }
            },
            onFailure: { error in
                lock.withLock { failures.append(error.localizedDescription) }
            }
        )
        try await controller.start(mode: .microphone, allowsPermissionPrompt: false)
        try await Task.sleep(nanoseconds: 200_000_000)
        await controller.cancel()
        guard firstSamples > 0, secondSamples > 0, failures.isEmpty else {
            throw RecordingError.audioCaptureFailed("麦克风两轮启动/停止失败：first=\(firstSamples), second=\(secondSamples), errors=\(failures)")
        }
        print("Microphone lifecycle smoke PASS: same controller start/stop/start/cancel, \(firstSamples)/\(secondSamples) buffers")
    }

    static func segmentedExportSmoke() async throws {
        let directory = URL(fileURLWithPath: "Artifacts/audio/export-smoke")
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let tone = try makeSineBuffer(frameCount: 48_000, sampleRate: 48_000, channels: 2)
        func segment(index: Int, start: Double) async throws -> RecordingSegmentInfo {
            let output = directory.appendingPathComponent("segment-\(index).mp4")
            let writer = try VideoFrameWriter(outputURL: output, width: 64, height: 48, fps: 12, audioMode: .system)
            for frame in 0..<12 {
                writer.append(try makeVideoFrame(index: frame, timestamp: CMTime(seconds: start + Double(frame) / 12, preferredTimescale: 600)))
                if frame == 0 {
                    try writer.appendAudio(try AudioSampleFactory.makeSampleBuffer(pcm: tone, presentationTimeStamp: CMTime(seconds: start, preferredTimescale: 600)))
                }
                try await Task.sleep(nanoseconds: 84_000_000)
            }
            let report = try await writer.finish()
            guard report.videoFrames == 12 else {
                throw RecordingError.encodingFailed("合流夹具的视频帧不完整：\(report.videoFrames)")
            }
            let data = try Data(contentsOf: output)
            return RecordingSegmentInfo(
                index: index, path: output.path, duration: 1, pixelWidth: 64, pixelHeight: 48,
                frameCount: report.videoFrames, droppedFrames: 0,
                audioFrameCount: report.audioFrames, droppedAudioFrames: 0,
                completed: true, hasAudio: true, sha256: OutputWriter.sha256(data),
                startedAt: nil, endedAt: nil, gapBefore: index == 0 ? nil : 0.25,
                firstSamplePTS: report.firstPresentationTime?.seconds,
                lastSampleEndPTS: report.lastVideoEnd?.seconds
            )
        }
        let segments = [try await segment(index: 0, start: 1_000), try await segment(index: 1, start: 1_001.25)]
        let passthroughController = SegmentedRecordingController()
        let passthrough = try await passthroughController.merge(segments, in: directory, audioMode: .system)
        try FileManager.default.copyItem(at: passthrough.url, to: directory.appendingPathComponent("passthrough-merge.mp4"))
        let controller = SegmentedRecordingController()
        controller.diagnosticForcePassthroughFailure = true
        controller.diagnosticDisableFallback = true
        do {
            _ = try await controller.merge(segments, in: directory, audioMode: .system)
            throw RecordingError.encodingFailed("禁用重编码后仍然完成了 passthrough 失败导出。")
        } catch RecordingError.encodingFailed {}
        controller.diagnosticDisableFallback = false
        let merged = try await controller.merge(segments, in: directory, audioMode: .system)
        guard merged.mode == "native-reencode" else {
            throw RecordingError.encodingFailed("passthrough 失败后没有使用原生重编码。")
        }
        let inspection = try await controller.inspect(merged.url, audioMode: .system)
        let duration = inspection.duration
        guard inspection.hasAudio, inspection.audioDuration > 1.95,
              duration >= 1.95, duration <= 2.05 else {
            throw RecordingError.encodingFailed("合流没有保留分段边界间隔：\(duration)")
        }
        try FileManager.default.copyItem(at: merged.url, to: directory.appendingPathComponent("verified-merge.mp4"))
        print("Native re-encode and compact media with explicit gap mapping PASS: \(duration)s")

        var timeline = RecordingTimeline(outputPath: directory.appendingPathComponent("output.mp4").path, requestedDurationSeconds: 2, segmentDurationLimitSeconds: 1, partial: true, stoppedEarly: false, segments: segments)
        let publishTimeline = controller.makePublishTimeline(timeline)
        guard timeline.segments.allSatisfy({ $0.path != nil }), publishTimeline.segments.allSatisfy({ $0.path == nil }) else {
            throw RecordingError.encodingFailed("完整发布清单破坏了 partial 恢复模型。")
        }
        let oldOutput = directory.appendingPathComponent("output.mp4")
        let oldTimeline = directory.appendingPathComponent("output.timeline.json")
        try Data("old media".utf8).write(to: oldOutput)
        try Data("old timeline".utf8).write(to: oldTimeline)
        let publishURL = directory.appendingPathComponent("publish-timeline.json")
        try RecordingTimelineStore.save(publishTimeline, to: publishURL)
        controller.diagnosticFailTimelineCommit = true
        do {
            _ = try controller.commit(merged.url, timelineSource: publishURL, output: oldOutput, timelinePath: oldTimeline, overwrite: true)
            throw RecordingError.encodingFailed("timeline 提交失败仍发布了输出。")
        } catch RecordingError.encodingFailed {}
        guard try Data(contentsOf: oldOutput) == Data("old media".utf8),
              try Data(contentsOf: oldTimeline) == Data("old timeline".utf8) else {
            throw RecordingError.encodingFailed("第二次提交失败没有恢复旧输出/时间轴。")
        }
        timeline.warnings.append("失败原因：timeline 提交失败")
        let partial = try controller.publishPartial(timeline, in: directory, requested: 2)
        guard partial.artifacts.count == 2, partial.artifacts.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }),
              partial.warnings.contains(where: { $0.contains("timeline 提交失败") }) else {
            throw RecordingError.encodingFailed("partial 丢失了真实分段或失败原因。")
        }
        print("Commit rollback and partial recovery PASS")
        print("Segmented export smoke PASS")
    }

    static func audioCorrectnessSmoke() async throws {
        let converter = AudioSampleConverter()
        let first = try makeConstantBuffer(value: 0.2, frameCount: 960, start: 0)
        let second = try makeConstantBuffer(value: 0.2, frameCount: 960, start: 0.1)
        let firstConverted = try converter.convert(AudioSampleFactory.makeSampleBuffer(pcm: first.buffer, presentationTimeStamp: first.presentationTimeStamp), source: .microphone)
        let secondConverted = try converter.convert(AudioSampleFactory.makeSampleBuffer(pcm: second.buffer, presentationTimeStamp: second.presentationTimeStamp), source: .microphone)
        guard let firstConverted, let secondConverted,
              firstConverted.presentationTimeStamp.seconds == 0,
              abs(secondConverted.presentationTimeStamp.seconds - 0.1) < 0.000001 else {
            throw RecordingError.audioCaptureFailed("转换器抹掉了真实输入 PTS 空洞。")
        }
        print("Converter real-PTS preservation PASS")

        let interleavedConverter = AudioSampleConverter()
        let interleaved = try makeSineBuffer(frameCount: 960, sampleRate: 48_000, channels: 2, interleaved: true)
        let deinterleaved = try interleavedConverter.convert(AudioSampleFactory.makeSampleBuffer(pcm: interleaved, presentationTimeStamp: .zero), source: .microphone)
        guard deinterleaved?.buffer.format.isInterleaved == false,
              deinterleaved?.buffer.floatChannelData?[1] != nil else {
            throw RecordingError.audioEncodingFailed("交错 Float32 没有转换为非交错 PCM。")
        }
        print("Interleaved PCM conversion PASS")

        let resamplingConverter = AudioSampleConverter()
        var resampledFrames = 0
        for index in 0..<16 {
            let buffer = try makeSineBuffer(frameCount: 512, sampleRate: 44_100, channels: 1)
            let converted = try resamplingConverter.convert(
                AudioSampleFactory.makeSampleBuffer(pcm: buffer, presentationTimeStamp: CMTime(seconds: Double(index * 512) / 44_100, preferredTimescale: 44_100)),
                source: .microphone
            )
            resampledFrames += Int(converted?.buffer.frameLength ?? 0)
        }
        resampledFrames += Int(try resamplingConverter.finish(source: .microphone)?.buffer.frameLength ?? 0)
        let expectedResampledFrames = Int((16 * 512 * 48_000.0 / 44_100).rounded())
        guard abs(resampledFrames - expectedResampledFrames) <= 3 else {
            throw RecordingError.audioEncodingFailed("连续重采样没有保持时长：actual=\(resampledFrames), expected=\(expectedResampledFrames)")
        }
        print("Streaming resampling PASS: \(resampledFrames) frames")

        let lowRateConverter = AudioSampleConverter()
        let lowRateMixer = AudioSampleMixer(sources: [.microphone])
        var lowRateMixerFrames = 0
        for index in 0..<10 {
            let buffer = try makeSineBuffer(frameCount: 512, sampleRate: 16_000, channels: 1)
            let inputPTS = CMTime(seconds: Double(index * 512) / 16_000, preferredTimescale: 48_000)
            if let converted = try lowRateConverter.convert(
                AudioSampleFactory.makeSampleBuffer(pcm: buffer, presentationTimeStamp: inputPTS),
                source: .microphone
            ) {
                lowRateMixer.append(converted, source: .microphone)
                lowRateMixerFrames += try lowRateMixer.drain().reduce(0) { $0 + Int($1.buffer.frameLength) }
            }
        }
        if let tail = try lowRateConverter.finish(source: .microphone) {
            lowRateMixer.append(tail, source: .microphone)
        }
        lowRateMixerFrames += try lowRateMixer.drain().reduce(0) { $0 + Int($1.buffer.frameLength) }
        lowRateMixerFrames += try lowRateMixer.finish().reduce(0) { $0 + Int($1.buffer.frameLength) }
        guard abs(lowRateMixerFrames - 15_360) <= 64, lowRateMixer.droppedFrames <= 2 else {
            throw RecordingError.audioEncodingFailed("16 kHz 重采样时间戳被拉伸或产生虚假缺口：frames=\(lowRateMixerFrames), dropped=\(lowRateMixer.droppedFrames)")
        }
        print("16 kHz resampling timeline PASS")

        let partial = AudioSampleMixer()
        partial.append(try makeConstantBuffer(value: 0.2, frameCount: 960, start: 0), source: .system)
        partial.append(try makeConstantBuffer(value: -0.1, frameCount: 960, start: 0.01), source: .microphone)
        let partialOutput = try partial.drain() + partial.finish()
        print("Partial overlap: \(partialOutput.map { "\($0.presentationTimeStamp.seconds):\($0.buffer.frameLength):\($0.buffer.floatChannelData?[0][0] ?? .nan)" }), dropped=\(partial.droppedFrames)")
        guard partialOutput.count >= 2 else {
            throw RecordingError.audioEncodingFailed("部分重叠没有生成完整的输出片段。")
        }
        let prefixBuffer = partialOutput[0].buffer
        let overlapBuffer = partialOutput[1].buffer
        let prefixStart = prefixBuffer.floatChannelData?[0][0] ?? .nan
        let prefixEnd = prefixBuffer.floatChannelData?[0][479] ?? .nan
        let overlapStart = overlapBuffer.floatChannelData?[0][0] ?? .nan
        guard partialOutput.reduce(0, { $0 + Int($1.buffer.frameLength) }) == 1_440,
              partial.droppedFrames == 0,
              abs(prefixStart - 0.2) < 0.0001,
              abs(prefixEnd - 0.2) < 0.0001,
              abs(overlapStart - 0.05) < 0.0001 else {
            throw RecordingError.audioEncodingFailed("部分重叠丢失了单源前缀或输出长度不守恒。")
        }
        print("Partial overlap union and PCM PASS")

        let starvation = AudioSampleMixer()
        var streamedFrames = 0
        for index in 0..<50 {
            starvation.append(try makeConstantBuffer(value: -0.1, frameCount: 960, start: Double(index * 960) / 48_000), source: .microphone)
            if index < 2 {
                starvation.append(try makeConstantBuffer(value: 0.2, frameCount: 960, start: Double(index * 960) / 48_000), source: .system)
            }
            if index == 49 { try await Task.sleep(nanoseconds: 120_000_000) }
            streamedFrames += try starvation.drain().reduce(0) { $0 + Int($1.buffer.frameLength) }
        }
        let starvationTail = try starvation.finish().reduce(0) { $0 + Int($1.buffer.frameLength) }
        guard streamedFrames >= 43_200, starvation.droppedFrames <= 50,
              streamedFrames + starvationTail >= 47_999 else {
            throw RecordingError.audioEncodingFailed("单路停止输入后，存活音频被队列饿死：output=\(streamedFrames), tail=\(starvationTail), dropped=\(starvation.droppedFrames)")
        }
        print("Single-source progress and bounded buffering PASS")

        let queuedArrival = AudioSampleMixer()
        try await Task.sleep(nanoseconds: 110_000_000)
        queuedArrival.noteArrival(.system)
        queuedArrival.append(try makeConstantBuffer(value: -0.1, frameCount: 960, start: 0.5), source: .microphone)
        guard try queuedArrival.drain().isEmpty else {
            throw RecordingError.audioEncodingFailed("输入队列中的另一路尚未入列，单源就提前覆盖了它。")
        }
        queuedArrival.append(try makeConstantBuffer(value: 0.2, frameCount: 960, start: 0.4), source: .system)
        let queuedOutput = try queuedArrival.drain() + queuedArrival.finish()
        let queuedFrames = queuedOutput.reduce(0) { $0 + Int($1.buffer.frameLength) }
        guard queuedFrames == 5_760, queuedArrival.droppedFrames == 0 else {
            throw RecordingError.audioEncodingFailed("真实回调到达后的两路输入没有完整输出：frames=\(queuedFrames), dropped=\(queuedArrival.droppedFrames)")
        }
        print("Queued source arrival ordering PASS")

        let silentOutput = URL(fileURLWithPath: "Artifacts/audio/zero-audio-input.mp4")
        try? FileManager.default.removeItem(at: silentOutput)
        let silentWriter = try VideoFrameWriter(outputURL: silentOutput, width: 64, height: 48, fps: 12, audioMode: .microphone)
        for index in 0..<12 {
            silentWriter.append(try makeVideoFrame(index: index, timestamp: CMTime(seconds: 4 + Double(index) / 12, preferredTimescale: 600)))
        }
        do {
            _ = try await silentWriter.finish()
            throw RecordingError.audioCaptureFailed("零真实音频输入被伪造成了静音 AAC。")
        } catch RecordingError.audioCaptureFailed {
            print("Zero-input rejection PASS")
        }

        let burstOutput = URL(fileURLWithPath: "Artifacts/audio/audio-burst.mp4")
        try? FileManager.default.removeItem(at: burstOutput)
        let burstWriter = try VideoFrameWriter(outputURL: burstOutput, width: 64, height: 48, fps: 12, audioMode: .mix)
        let gate = DispatchSemaphore(value: 0)
        burstWriter.diagnosticQueueGate = { gate.wait() }
        burstWriter.append(try makeVideoFrame(index: 0, timestamp: CMTime(seconds: 4, preferredTimescale: 600)))
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { gate.signal() }
        for _ in 0..<20 {
            try burstWriter.appendAudio(try AudioSampleFactory.makeSampleBuffer(pcm: first.buffer, presentationTimeStamp: CMTime(seconds: 4, preferredTimescale: 600)))
        }
        let burstReport = try await burstWriter.finish()
        let expectedTail = Int(ceil((4 + 1.0 / 12 - 4.02) * 48_000))
        guard abs(burstReport.audioFrames - 19_200 - expectedTail) <= 1,
              burstReport.droppedAudioFrames == 0 else {
            throw RecordingError.audioEncodingFailed("突发音频在 writer 队列被丢弃：written=\(burstReport.audioFrames), dropped=\(burstReport.droppedAudioFrames)")
        }
        print("Writer backpressure and PCM-unit accounting PASS")

        let tailOutput = URL(fileURLWithPath: "Artifacts/audio/audio-tail-padding.mp4")
        try? FileManager.default.removeItem(at: tailOutput)
        let tailWriter = try VideoFrameWriter(outputURL: tailOutput, width: 64, height: 48, fps: 12, audioMode: .system)
        let tailPCM = try makeSineBuffer(frameCount: 46_080, sampleRate: 48_000, channels: 2)
        for index in 0..<12 {
            tailWriter.append(try makeVideoFrame(index: index, timestamp: CMTime(seconds: 4 + Double(index) / 12, preferredTimescale: 600)))
            if index == 0 {
                try tailWriter.appendAudio(try AudioSampleFactory.makeSampleBuffer(pcm: tailPCM, presentationTimeStamp: CMTime(seconds: 4, preferredTimescale: 600)))
            }
            try await Task.sleep(nanoseconds: 84_000_000)
        }
        _ = try await tailWriter.finish()
        let tailAsset = AVURLAsset(url: tailOutput)
        let tailVideoDuration = try await tailAsset.loadTracks(withMediaType: .video).first!.load(.timeRange).duration.seconds
        let tailAudioDuration = try await tailAsset.loadTracks(withMediaType: .audio).first!.load(.timeRange).duration.seconds
        guard tailAudioDuration + 0.03 >= tailVideoDuration else {
            throw RecordingError.audioEncodingFailed("真实输入后的音轨尾部没有覆盖视频：audio=\(tailAudioDuration), video=\(tailVideoDuration)")
        }
        print("Real-input audio tail coverage PASS: \(tailAudioDuration)/\(tailVideoDuration)s")

        let largeGapOutput = URL(fileURLWithPath: "Artifacts/audio/audio-large-gap.mp4")
        try? FileManager.default.removeItem(at: largeGapOutput)
        let largeGapWriter = try VideoFrameWriter(outputURL: largeGapOutput, width: 64, height: 48, fps: 12, audioMode: .system)
        for index in 0..<12 {
            largeGapWriter.append(try makeVideoFrame(index: index, timestamp: CMTime(seconds: 4 + Double(index) / 12, preferredTimescale: 600)))
            if index == 0 {
                try largeGapWriter.appendAudio(try AudioSampleFactory.makeSampleBuffer(pcm: first.buffer, presentationTimeStamp: CMTime(seconds: 4, preferredTimescale: 600)))
            }
            try await Task.sleep(nanoseconds: 84_000_000)
        }
        do {
            _ = try await largeGapWriter.finish()
            throw RecordingError.audioCaptureFailed("大段缺失音频被静默补齐。")
        } catch RecordingError.audioCaptureFailed {
            print("Oversized audio-gap rejection PASS")
        }

        let partialDetails = RecordingPartialOutput(
            timelinePath: "partial/timeline.json", artifacts: [],
            coverage: RecordingCoverage(requestedDurationSeconds: 60, capturedDurationSeconds: 59.5, complete: false),
            warnings: ["提前停止"]
        )
        let partialEnvelope = CLIErrorEnvelope(ok: false, error: CLIErrorResult(
            code: "PARTIAL_OUTPUT", message: "提前停止",
            originalWidth: nil, originalHeight: nil, attempts: nil, result: nil
        ), result: partialDetails)
        let partialObject = try JSONSerialization.jsonObject(with: CLIOutput.data(for: partialEnvelope)) as? [String: Any]
        guard let result = partialObject?["result"] as? [String: Any],
              result["partial"] as? Bool == true else {
            throw RecordingError.encodingFailed("PARTIAL_OUTPUT 的 result 不在错误 envelope 顶层。")
        }
        print("Partial error envelope PASS")
        print("Audio correctness smoke PASS")
    }

    private static func makeConstantBuffer(value: Float, frameCount: Int, start: Double, timescale: CMTimeScale = 48_000) throws -> TimestampedPCMBuffer {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else {
            throw RecordingError.audioEncodingFailed("无法创建混音诊断帧。")
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        for channel in 0..<2 {
            buffer.floatChannelData?[channel].initialize(repeating: value, count: frameCount)
        }
        return TimestampedPCMBuffer(buffer: buffer, presentationTimeStamp: CMTime(seconds: start, preferredTimescale: timescale))
    }

    private static func makeSineBuffer(frameCount: Int, sampleRate: Double, channels: Int, interleaved: Bool = false) throws -> AVAudioPCMBuffer {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: AVAudioChannelCount(channels), interleaved: interleaved),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else {
            throw RecordingError.audioEncodingFailed("无法创建音频诊断帧。")
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        for channel in 0..<channels {
            guard let samples = buffer.floatChannelData?[interleaved ? 0 : channel] else { throw RecordingError.audioEncodingFailed("音频诊断帧缺少声道。") }
            for index in 0..<frameCount {
                samples[interleaved ? index * channels + channel : index] = sin(Float(index) * 440 * 2 * .pi / Float(sampleRate)) * 0.2
            }
        }
        return buffer
    }

    private static func makeVideoFrame(index: Int, timestamp: CMTime) throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, 64, 48, kCVPixelFormatType_32BGRA, nil, &pixelBuffer) == kCVReturnSuccess,
              let pixelBuffer else { throw RecordingError.noFrames }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let address = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(address, Int32(40 + index * 10), CVPixelBufferGetBytesPerRow(pixelBuffer) * 48)
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        var format: CMFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &format) == noErr,
              let format else { throw RecordingError.noFrames }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 12), presentationTimeStamp: timestamp, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
            sampleTiming: &timing, sampleBufferOut: &sample
        ) == noErr, let sample else { throw RecordingError.noFrames }
        return sample
    }
}
