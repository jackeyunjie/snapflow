import AppKit
@preconcurrency import AVFoundation
import Foundation

private final class DelayRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int] = []

    func record(_ sec: Int) {
        lock.lock()
        values.append(sec)
        lock.unlock()
    }

    var snapshot: [Int] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

private final class ConcurrencyProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var current = 0
    private var maxValue = 0

    func enter() {
        lock.lock()
        current += 1
        if current > maxValue { maxValue = current }
        lock.unlock()
    }

    func leave() {
        lock.lock()
        current -= 1
        lock.unlock()
    }

    var maxSeen: Int {
        lock.lock()
        defer { lock.unlock() }
        return maxValue
    }
}

@MainActor
enum TranscriptionDiagnostics {
    struct MockServerHandle {
        let process: Process
        let directory: URL
        let port: Int

        func setMode(_ mode: String) async throws {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/__mode/\(mode)")!)
            request.httpMethod = "POST"
            let (_, resp) = try await URLSession.shared.data(for: request)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                throw RecordingError.encodingFailed("Mock 设置模式失败：\(mode)")
            }
        }

        func totalCount() async throws -> Int {
            let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/__count")!)
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            return obj?["count"] as? Int ?? -1
        }

        func requestRecords() -> [[String: Any]] {
            guard let raw = try? String(contentsOf: directory.appendingPathComponent("requests.jsonl"), encoding: .utf8) else { return [] }
            return raw.split(separator: "\n").compactMap { line in
                (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
            }
        }
    }

    static func startMockServer(tempRoot: URL) async throws -> MockServerHandle {
        let serverDir = tempRoot.appendingPathComponent("mock-server", isDirectory: true)
        try FileManager.default.createDirectory(at: serverDir, withIntermediateDirectories: true)
        let scriptURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Transcription
            .deletingLastPathComponent() // SnapFlow
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("scripts/mock_asr_server.py")
        guard FileManager.default.fileExists(atPath: scriptURL.path) else {
            throw RecordingError.encodingFailed("找不到 Mock 脚本：\(scriptURL.path)")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", scriptURL.path, "--dir", serverDir.path]
        var env = ProcessInfo.processInfo.environment
        for k in ["HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy", "ALL_PROXY", "all_proxy"] { env.removeValue(forKey: k) }
        process.environment = env
        let errURL = serverDir.appendingPathComponent("server.err.log")
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        process.standardError = try FileHandle(forWritingTo: errURL)
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let portFile = serverDir.appendingPathComponent("port")
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            if let text = try? String(contentsOf: portFile, encoding: .utf8),
               let port = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), port > 0 {
                return MockServerHandle(process: process, directory: serverDir, port: port)
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        process.terminate()
        throw RecordingError.encodingFailed("Mock ASR 服务器启动超时。")
    }

    static func writeSineMP4(to url: URL, seconds: Int = 4, toneSeconds: Double = 2.0) async throws {
        let writer = try VideoFrameWriter(outputURL: url, width: 96, height: 64, fps: 12, audioMode: .system)
        let rate = 48_000
        let chunk = 4_800
        let totalSamples = seconds * rate
        var written = 0
        var index = 0
        while written < totalSamples {
            let n = min(chunk, totalSamples - written)
            guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 2, interleaved: false),
                  let pcm = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n)) else {
                throw RecordingError.audioEncodingFailed("测试 PCM buffer 创建失败")
            }
            pcm.frameLength = AVAudioFrameCount(n)
            for ch in 0..<2 {
                let arr = pcm.floatChannelData![ch]
                for i in 0..<n {
                    let sampleIndex = written + i
                    arr[i] = Double(sampleIndex) / Double(rate) < toneSeconds
                        ? Float(sin(Double(sampleIndex) * 440.0 * 2.0 * .pi / Double(rate))) * 0.45
                        : 0
                }
            }
            try writer.appendAudio(AudioSampleFactory.makeSampleBuffer(
                pcm: pcm, presentationTimeStamp: CMTime(value: CMTimeValue(10 * rate + written), timescale: CMTimeScale(rate))
            ))
            while index < 12 * seconds {
                let framePTS = 10.0 + Double(index) / 12.0
                let audioEndAfter = 10.0 + Double(min(totalSamples, written + chunk)) / Double(rate)
                if framePTS >= 10.0 && framePTS < audioEndAfter {
                    writer.append(try makeTestVideoSample(pts: framePTS))
                    index += 1
                } else {
                    break
                }
            }
            written += n
        }
        while index < 12 * seconds {
            writer.append(try makeTestVideoSample(pts: 10.0 + Double(index) / 12.0))
            index += 1
        }
        _ = try await writer.finish()
    }

    private static func makeTestVideoSample(pts: Double) throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, 96, 64, kCVPixelFormatType_32BGRA, nil, &pixelBuffer) == kCVReturnSuccess,
              let pixelBuffer else { throw RecordingError.noFrames }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let addr = CVPixelBufferGetBaseAddress(pixelBuffer) {
            memset(addr, 128, CVPixelBufferGetBytesPerRow(pixelBuffer) * 64)
        }
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        var fmt: CMFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &fmt) == noErr,
              let fmt else { throw RecordingError.noFrames }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 12), presentationTimeStamp: CMTime(seconds: pts, preferredTimescale: 600), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: fmt,
            sampleTiming: &timing, sampleBufferOut: &sample
        ) == noErr, let sample else { throw RecordingError.noFrames }
        return sample
    }

    private static func pcmSamples(fromWAVData data: Data) -> [Int16] {
        guard data.count > 44 else { return [] }
        return data.withUnsafeBytes { raw -> [Int16] in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return [] }
            var out: [Int16] = []
            out.reserveCapacity((raw.count - 44) / 2)
            var i = 44
            while i + 1 < raw.count {
                out.append(Int16(truncatingIfNeeded: UInt16(base[i]) | UInt16(base[i + 1]) << 8))
                i += 2
            }
            return out
        }
    }

    private static func makeToneWAV(samples: Int, amplitude: Int16 = 8000, fillToDurationSeconds: Double? = nil) -> Data {
        var pcm = [Int16](repeating: 0, count: samples)
        for i in 0..<samples {
            pcm[i] = i % 40 < 20 ? amplitude : -amplitude
        }
        _ = fillToDurationSeconds
        return DeepSeekAudioExtractor.makeWAVData(pcm16: pcm)
    }

    private static func runProcess(_ launchPath: String, _ args: [String]) throws -> (Int32, String, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        try p.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: outData, encoding: .utf8) ?? "", String(data: errData, encoding: .utf8) ?? "")
    }

    static func runExportAudioSmoke(inputPath: String? = nil) async throws {
        let tempRoot = URL(fileURLWithPath: "/tmp/SnapFlow-m4a-smoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sourceVideo: URL
        var cleanSource = false
        if let inputPath {
            sourceVideo = URL(fileURLWithPath: inputPath)
        } else {
            sourceVideo = tempRoot.appendingPathComponent("fixture-tone.mp4")
            try await writeSineMP4(to: sourceVideo, seconds: 3, toneSeconds: 3)
            cleanSource = true
        }
        _ = cleanSource

        let m4a1 = try await AudioExporter.exportM4A(from: sourceVideo)
        let m4a2 = try await AudioExporter.exportM4A(from: sourceVideo)
        guard m4a1.pathExtension == "m4a", m4a1.lastPathComponent.hasSuffix("-声音.m4a"),
              m4a2.lastPathComponent.hasSuffix("-声音-2.m4a"),
              m4a1 != m4a2,
              FileManager.default.fileExists(atPath: m4a1.path),
              FileManager.default.fileExists(atPath: m4a2.path) else {
            throw RecordingError.audioEncodingFailed("M4A 命名与防覆盖不符合预期：\(m4a1.lastPathComponent), \(m4a2.lastPathComponent)")
        }
        let srcDur = try await AVURLAsset(url: sourceVideo).load(.duration).seconds
        let m4aDur = try await AVURLAsset(url: m4a1).load(.duration).seconds
        let m4aTracks = try await AVURLAsset(url: m4a1).loadTracks(withMediaType: .audio)
        guard abs(m4aDur - srcDur) < 0.5, !m4aTracks.isEmpty else {
            throw RecordingError.audioEncodingFailed("M4A 时长与源视频不一致：src=\(srcDur), m4a=\(m4aDur)")
        }
        let afinfo = try runProcess("/usr/bin/afinfo", [m4a1.path])
        guard afinfo.0 == 0, afinfo.1.contains("48000") || afinfo.1.contains("Hz") else {
            throw RecordingError.audioEncodingFailed("afinfo 验证 M4A 失败：\(afinfo.1) \(afinfo.2)")
        }

        let silentMP4 = tempRoot.appendingPathComponent("silent.mp4")
        let sw = try VideoFrameWriter(outputURL: silentMP4, width: 64, height: 48, fps: 12, audioMode: .none)
        for i in 0..<12 { sw.append(try makeTestVideoSample(pts: Double(i) / 12.0)) }
        _ = try await sw.finish()
        do {
            _ = try await AudioExporter.exportM4A(from: silentMP4)
            throw RecordingError.audioEncodingFailed("无音轨视频导出 M4A 未报错。")
        } catch AudioExportError.noAudioTrack {
            // expected
        }
        let silentM4A = silentMP4.deletingLastPathComponent().appendingPathComponent("silent-声音.m4a")
        guard !FileManager.default.fileExists(atPath: silentM4A.path) else {
            throw RecordingError.audioEncodingFailed("无音轨导出失败后仍留下 M4A 文件。")
        }
        print("Export M4A smoke PASS: \(m4a1.lastPathComponent), duration=\(String(format: "%.2f", m4aDur))s (src \(String(format: "%.2f", srcDur))s), afinfo ok, unique -2 suffix, silent video rejected")
        print("EXPORTED_M4A_PATH=\(inputPath != nil ? m4a1.path : "")")
    }

    static func runFeedbackSmoke() async throws {
        let redacted = FeedbackInfoBuilder.redactSecrets("Authorization=abc sk-1234567890abcdef api_key: sk-ABCDEF123456")
        guard !redacted.contains("1234567890abcdef"), !redacted.contains("ABCDEF123456"), redacted.contains("sk-***") else {
            throw RecordingError.encodingFailed("密钥脱敏失败：\(redacted)")
        }
        let kv = FeedbackInfoBuilder.redactSecrets("password: hunter23456 token=xyz123456789")
        guard !kv.contains("hunter23456"), !kv.contains("xyz123456789"), kv.contains("password=***"), kv.contains("token=***") else {
            throw RecordingError.encodingFailed("KV 脱敏失败：\(kv)")
        }
        let longText = String(repeating: "a", count: 800)
        let truncated = FeedbackInfoBuilder.sanitizeField(longText)
        guard truncated.count == 601, truncated.hasSuffix("…") else {
            throw RecordingError.encodingFailed("600 字截断失败：count=\(truncated.count)")
        }

        let report = FeedbackInfoBuilder.buildReport(
            appVersionText: "0.3.0-beta.8 (build 11)", systemText: "macOS 14", archText: "arm64",
            memoryText: "总量约 32 GB", screenText: "3840 × 2160", keyConfiguredText: "已配置",
            lastError: "录音异常 key sk-1234567890abcdef api_key=sk-ABCDEF123456 \(longText)",
            userNote: "token: zzzzzz1234567"
        )
        guard !report.contains("1234567890abcdef"), !report.contains("ABCDEF123456"), !report.contains("zzzzzz1234567"),
              report.contains("sk-***"), report.contains("api_key=***"), report.contains("DeepSeek Key 状态：已配置") else {
            throw RecordingError.encodingFailed("报告脱敏失败：\(report)")
        }

        let pb = NSPasteboard.general
        let previousString = pb.string(forType: .string)
        defer {
            pb.clearContents()
            if let previousString { pb.setString(previousString, forType: .string) }
        }
        pb.clearContents()
        pb.setString("BEFORE-SMOKE-SENTINEL", forType: .string)
        let controller = FeedbackWindowController(userNote: "初始")
        controller.noteField.stringValue = "测试 sk-1234567890abcdef 脱敏"
        controller.noteChanged()
        guard pb.string(forType: .string) == "BEFORE-SMOKE-SENTINEL" else {
            throw RecordingError.encodingFailed("未点击复制按钮前剪贴板已被改写！")
        }
        guard !controller.previewTextView.string.contains("1234567890abcdef"),
              controller.previewTextView.string.contains("sk-***") else {
            throw RecordingError.encodingFailed("预览文本未脱敏：\(controller.previewTextView.string)")
        }
        controller.copyButton.performClick(nil)
        let clip = pb.string(forType: .string) ?? ""
        guard clip == controller.previewTextView.string, clip.contains("sk-***"),
              !clip.contains("1234567890abcdef"),
              controller.statusLabel.stringValue.contains("去微信"),
              controller.statusLabel.stringValue.contains("截图") else {
            throw RecordingError.encodingFailed("点击复制后剪贴板与提示不符合预期。")
        }
        controller.close()
        print("Feedback smoke PASS: sk-1234567890abcdef -> sk-***, kv value -> ***, 600-char truncation, clipboard untouched before click, button copy verified")
    }

    static func runASRSmoke(extractOnlyVideo: String? = nil, extractOutDir: String? = nil) async throws {
        if let videoPath = extractOnlyVideo {
            let outDir = URL(fileURLWithPath: extractOutDir ?? "/tmp/sf-extract-wav-\(UUID().uuidString)", isDirectory: true)
            let (urls, dur) = try await DeepSeekAudioExtractor.extractWAVSegments(from: URL(fileURLWithPath: videoPath), to: outDir)
            guard !urls.isEmpty, dur > 0 else { throw RecordingError.audioEncodingFailed("提取 WAV 为空") }
            for u in urls {
                let w = try Data(contentsOf: u)
                guard w.count > 44, !DeepSeekAudioExtractor.isSilentWavFile(u) else {
                    throw RecordingError.audioEncodingFailed("提取的 WAV 为静音或无效：\(u.lastPathComponent)")
                }
            }
            let pyCheck = try runProcess("/usr/bin/env", ["python3", "-c", "import sys,wave,glob\nfor p in sorted(glob.glob(sys.argv[1]+'/*.wav')):\n w=wave.open(p); assert w.getnchannels()==1 and w.getsampwidth()==2 and w.getframerate()==16000, w.getparams(); w.close()\nprint('WAVE_PY_OK')", outDir.path])
            guard pyCheck.0 == 0, pyCheck.1.contains("WAVE_PY_OK") else {
                throw RecordingError.audioEncodingFailed("Python wave 校验失败：\(pyCheck.1) \(pyCheck.2)")
            }
            print("EXTRACT_WAV_SMOKE PASS: segments=\(urls.count), audioSeconds=\(String(format: "%.2f", dur)), dir=\(outDir.path)")
            return
        }

        let tempRoot = URL(fileURLWithPath: "/tmp/SnapFlow-asr-smoke-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        // 1. WAV 44-byte header & silence threshold pure checks
        let tinyWav = DeepSeekAudioExtractor.makeWAVData(pcm16: [0, 100, -100], sampleRate: 16_000)
        guard tinyWav.count == 50, tinyWav.count - 44 == 6 else { throw RecordingError.encodingFailed("WAV 字节数不对") }
        guard DeepSeekAudioExtractor.isSilentSamples([0, 249, -249]),
              !DeepSeekAudioExtractor.isSilentSamples([0, 250]),
              !DeepSeekAudioExtractor.isSilentSamples([-250]),
              DeepSeekAudioExtractor.isSilentSamples([]) else {
            throw RecordingError.encodingFailed("静音阈值 peak < 250 判断不符")
        }
        let nearSilentWav = DeepSeekAudioExtractor.makeWAVData(pcm16: [0, 249, -249, 0])
        let loudWav = DeepSeekAudioExtractor.makeWAVData(pcm16: [0, 250, -300])
        guard DeepSeekAudioExtractor.isSilentWavData(nearSilentWav),
              !DeepSeekAudioExtractor.isSilentWavData(loudWav) else {
            throw RecordingError.encodingFailed("WAV 静音解析判断不符")
        }
        print("PASS 1/11 WAV header & peak<250 silence rules")

        // 2. Real AVAssetReader + AVAudioConverter extraction -> WAV format (Python wave + afinfo)
        let fixtureMP4 = tempRoot.appendingPathComponent("fixture-audio.mp4")
        try await writeSineMP4(to: fixtureMP4, seconds: 3, toneSeconds: 1.5)
        let extractDir = tempRoot.appendingPathComponent("extracted-audio")
        let extracted = try await DeepSeekAudioExtractor.extractWAVSegments(from: fixtureMP4, to: extractDir)
        guard extracted.segmentURLs.count == 1, abs(extracted.audioDurationSeconds - 3.0) < 0.2 else {
            throw RecordingError.audioEncodingFailed("提取段数或时长异常：count=\(extracted.segmentURLs.count), dur=\(extracted.audioDurationSeconds)")
        }
        let wav0 = extracted.segmentURLs[0]
        let pcm = pcmSamples(fromWAVData: try Data(contentsOf: wav0))
        guard pcm.count > 40_000 else { throw RecordingError.audioEncodingFailed("PCM 样本数过少：\(pcm.count)") }
        let firstPeak = DeepSeekAudioExtractor.peakAbsPCM16(Array(pcm[16_000..<(16_000 * 14 / 10)])) // 1.0s..1.4s tone
        let silentPeak = DeepSeekAudioExtractor.peakAbsPCM16(Array(pcm[(16_000 * 2)..<(16_000 * 5 / 2)])) // 2.0s..2.5s silence
        guard firstPeak > 2_000, silentPeak < 250 else {
            throw RecordingError.audioEncodingFailed("提取后人声与静音区间峰值异常：tonePeak=\(firstPeak), silencePeak=\(silentPeak)")
        }
        let pyWave = try runProcess("/usr/bin/env", [
            "python3", "-c",
            "import sys,wave\nw=wave.open(sys.argv[1]); assert w.getnchannels()==1 and w.getsampwidth()==2 and w.getframerate()==16000, w.getparams(); print('pywave-ok', w.getnframes())",
            wav0.path
        ])
        guard pyWave.0 == 0, pyWave.1.contains("pywave-ok") else {
            throw RecordingError.audioEncodingFailed("Python wave 读取 WAV 失败：\(pyWave.1) \(pyWave.2)")
        }
        let af = try runProcess("/usr/bin/afinfo", [wav0.path])
        guard af.0 == 0 else { throw RecordingError.audioEncodingFailed("afinfo 读取 WAV 失败：\(af.2)") }
        print("PASS 2/11 AVAssetReader+AVAudioConverter -> 16kHz mono PCM16 WAV (tonePeak=\(firstPeak), silencePeak=\(silentPeak), pywave & afinfo OK)")

        // Mock server
        let server = try await startMockServer(tempRoot: tempRoot)
        defer {
            server.process.terminate()
            if server.process.isRunning { server.process.waitUntilExit() }
        }
        let endpoint = URL(string: "http://127.0.0.1:\(server.port)/v1/tools/asr")!
        let testKey = "sk-mockcontractkey1234567890"
        func endpointTag(_ tag: String) -> URL {
            URL(string: "http://127.0.0.1:\(server.port)/v1/tools/asr?tag=\(tag)")!
        }

        // 3. Single multipart HTTP contract
        let segA = tempRoot.appendingPathComponent("seg-a.wav")
        try makeToneWAV(samples: 32_000).write(to: segA)
        let textA = try await DeepSeekASRClient().transcribeChunk(wavURL: segA, apiKey: testKey, endpoint: endpointTag("single"))
        let singleReqs = server.requestRecords().filter { ($0["query"] as? String) == "tag=single" }
        guard textA == "seg-a.wav 的识别文本", singleReqs.count == 1,
              let r = singleReqs.first else {
            throw RecordingError.encodingFailed("单次转写响应或请求数异常：\(textA)")
        }
        let auth = r["authorization"] as? String ?? ""
        let names = r["filenames"] as? [String] ?? []
        let ctypes = r["partContentTypes"] as? [String] ?? []
        let hasModel = r["hasModelPart"] as? Bool ?? true
        let nameCount = r["nameCount"] as? Int ?? 0
        let wavOK = r["wavHeaderOK"] as? Bool ?? false
        guard auth == "Bearer \(testKey)",
              (r["contentType"] as? String ?? "").contains("multipart/form-data"),
              nameCount == 1, names == ["seg-a.wav"],
              ctypes == ["audio/wav"], !hasModel, wavOK else {
            throw RecordingError.encodingFailed("multipart 契约不符：\(r)")
        }
        print("PASS 3/11 HTTP multipart exact contract: 1 field 'file', filename seg-a.wav, audio/wav, no model, Bearer auth")

        // 4. Concurrency cap == 3 via injected transport
        let probe = ConcurrencyProbe()
        let concurrentClient = DeepSeekASRClient(customTransport: { _, _ in
            probe.enter()
            try? await Task.sleep(nanoseconds: 60_000_000)
            probe.leave()
            let body = Data("{\"text\":\"ok\"}".utf8)
            let resp = HTTPURLResponse(url: URL(string: "https://mock.local/")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (body, resp)
        })
        var manyWavs: [URL] = []
        let concDir = tempRoot.appendingPathComponent("conc")
        for i in 0..<12 {
            let u = concDir.appendingPathComponent(String(format: "c-%05d.wav", i))
            try FileManager.default.createDirectory(at: concDir, withIntermediateDirectories: true)
            try makeToneWAV(samples: 16_000, amplitude: 900).write(to: u)
            manyWavs.append(u)
        }
        let concRunner = DeepSeekTranscriptionRunner(client: concurrentClient, apiKey: testKey, workDirectory: tempRoot.appendingPathComponent("conc-work"))
        let concResult = try await concRunner.run(wavFiles: manyWavs)
        guard concResult.failedCount == 0, probe.maxSeen == 3 else {
            throw RecordingError.encodingFailed("并发上限不符：maxSeen=\(probe.maxSeen), failed=\(concResult.failedCount)")
        }
        print("PASS 4/11 Concurrency max == 3 (observed max concurrent in-flight = \(probe.maxSeen))")

        // 5. Silence skipped locally (0 network) + empty text success
        try await server.setMode("ok")
        let countBeforeSilent = try await server.totalCount()
        let silenceDir = tempRoot.appendingPathComponent("silence-case")
        try FileManager.default.createDirectory(at: silenceDir, withIntermediateDirectories: true)
        let sTone = silenceDir.appendingPathComponent("tone.wav")
        let sQuiet = silenceDir.appendingPathComponent("quiet.wav")
        try makeToneWAV(samples: 32_000).write(to: sTone)
        try DeepSeekAudioExtractor.makeWAVData(pcm16: [Int16](repeating: 0, count: 32_000)).write(to: sQuiet)
        let silenceWork = tempRoot.appendingPathComponent("silence-work")
        let silenceRes = try await DeepSeekTranscriptionRunner(apiKey: testKey, endpoint: endpoint, workDirectory: silenceWork).run(wavFiles: [sQuiet, sTone])
        let countAfterSilent = try await server.totalCount()
        guard silenceRes.completedCount == 2, silenceRes.failedCount == 0,
              silenceRes.chunks[0].text == "", silenceRes.chunks[1].text.contains("tone.wav"),
              countAfterSilent - countBeforeSilent == 1 else {
            let toneSilent = DeepSeekAudioExtractor.isSilentWavFile(sTone)
            let quietSilent = DeepSeekAudioExtractor.isSilentWavFile(sQuiet)
            throw RecordingError.encodingFailed("静音跳过失败：completed=\(silenceRes.completedCount), failed=\(silenceRes.failedCount), chunks=\(silenceRes.chunks), before=\(countBeforeSilent), after=\(countAfterSilent), toneSilent=\(toneSilent), quietSilent=\(quietSilent)")
        }
        let silentMarker = try Data(contentsOf: DeepSeekTranscriptionRunner.markerURL(workDirectory: silenceWork, index: 0, kind: "result"))
        guard silentMarker.count == 0 else { throw RecordingError.encodingFailed("静音段 result marker 应为空文本") }
        try await server.setMode("empty")
        let emptyText = try await DeepSeekASRClient().transcribeChunk(wavURL: sTone, apiKey: testKey, endpoint: endpoint)
        guard emptyText.isEmpty else { throw RecordingError.encodingFailed("空 text 字符串应视为成功") }
        print("PASS 5/11 Silence peak<250 skipped locally with 0 HTTP uploads; empty text string counts as success")

        // 6. Retry 503 backoff {2,5} then success, and exhaustion {2,5,10} after 4 attempts
        try await server.setMode("retry503")
        let delays1 = DelayRecorder()
        let retryWork = tempRoot.appendingPathComponent("retry-work")
        let retryRes = try await DeepSeekTranscriptionRunner(
            apiKey: testKey, endpoint: endpoint, workDirectory: retryWork,
            delayHandler: { sec in delays1.record(sec) }
        ).run(wavFiles: [segA])
        guard retryRes.completedCount == 1, retryRes.chunks[0].text.hasPrefix("retry-ok-"), delays1.snapshot == [2, 5] else {
            throw RecordingError.encodingFailed("503 退避重试不符：delays=\(delays1.snapshot), res=\(retryRes.chunks)")
        }
        try await server.setMode("fail503always")
        let delays2 = DelayRecorder()
        let countBeforeFail = try await server.totalCount()
        let failWork = tempRoot.appendingPathComponent("fail-work")
        let failRes = try await DeepSeekTranscriptionRunner(
            apiKey: testKey, endpoint: endpoint, workDirectory: failWork,
            delayHandler: { sec in delays2.record(sec) }
        ).run(wavFiles: [segA])
        let countAfterFail = try await server.totalCount()
        guard failRes.failedCount == 1, delays2.snapshot == [2, 5, 10], countAfterFail - countBeforeFail == 4,
              FileManager.default.fileExists(atPath: DeepSeekTranscriptionRunner.markerURL(workDirectory: failWork, index: 0, kind: "failure").path) else {
            throw RecordingError.encodingFailed("503 耗尽重试不符：attemptsDelta=\(countAfterFail - countBeforeFail), delays=\(delays2.snapshot)")
        }
        print("PASS 6/11 Retryable 503 backoff {2,5,10} max 3 retries (4 requests total), failure marker written")

        // 7. Non-retryable exact Chinese error messages, never containing Key
        let errorCases: [(String, String)] = [
            ("401", "DeepSeek API Key 无效或无权限，请在『语音转写设置』中检查更新"),
            ("403", "DeepSeek API Key 无效或无权限，请在『语音转写设置』中检查更新"),
            ("402", "DeepSeek 账户余额不足，请前往 DeepSeek 开放平台充值后重试"),
            ("balance", "DeepSeek 账户余额不足，请前往 DeepSeek 开放平台充值后重试"),
            ("413", "音频切片超过 8 MiB 大小限制"),
            ("400", "音频格式不符合要求（需 16 位 PCM WAV，单段不超过 120 秒）")
        ]
        for (mode, expectedMsg) in errorCases {
            try await server.setMode(mode)
            let before = try await server.totalCount()
            let work = tempRoot.appendingPathComponent("err-\(mode)")
            let res = try await DeepSeekTranscriptionRunner(
                apiKey: testKey, endpoint: endpoint, workDirectory: work,
                delayHandler: { _ in }
            ).run(wavFiles: [segA])
            let after = try await server.totalCount()
            guard res.failedCount == 1, after - before == 1,
                  res.chunks[0].error == expectedMsg,
                  !(res.chunks[0].error ?? "").contains(testKey),
                  !(res.chunks[0].error ?? "").contains("sk-") else {
                throw RecordingError.encodingFailed("错误文案不符 mode=\(mode)：got \(String(describing: res.chunks[0].error)) expected \(expectedMsg), delta=\(after - before)")
            }
        }
        print("PASS 7/11 401/403/402/Insufficient Balance/413/400 exact Chinese messages, no retry, zero Key leak")

        // 8. Checkpoint resume: silent skipped, succeeded not re-uploaded, only failed re-sent; order preserved
        try await server.setMode("flaky500")
        let resumeDir = tempRoot.appendingPathComponent("resume-wavs")
        try FileManager.default.createDirectory(at: resumeDir, withIntermediateDirectories: true)
        let rWavs = (0..<4).map { i -> URL in
            let u = resumeDir.appendingPathComponent(String(format: "segment-%05d.wav", i))
            if i == 1 {
                try? DeepSeekAudioExtractor.makeWAVData(pcm16: [Int16](repeating: 0, count: 32_000)).write(to: u)
            } else {
                try? makeToneWAV(samples: 32_000, amplitude: 7000).write(to: u)
            }
            return u
        }
        let resumeWork = tempRoot.appendingPathComponent("resume-work")
        let beforeBatch1 = try await server.totalCount()
        let batch1 = try await DeepSeekTranscriptionRunner(apiKey: testKey, endpoint: endpoint, workDirectory: resumeWork)
            .run(wavFiles: rWavs, progress: nil)
        let afterBatch1 = try await server.totalCount()
        guard batch1.completedCount == 3, batch1.failedCount == 1, !batch1.chunks[2].completed,
              afterBatch1 - beforeBatch1 == 3 else {
            throw RecordingError.encodingFailed("首轮断点测试不符：\(batch1.completedCount)/\(batch1.failedCount), delta=\(afterBatch1 - beforeBatch1)")
        }
        try await server.setMode("ok")
        let batch2 = try await DeepSeekTranscriptionRunner(apiKey: testKey, endpoint: endpoint, workDirectory: resumeWork)
            .run(wavFiles: rWavs)
        let afterBatch2 = try await server.totalCount()
        let deltaRun2 = afterBatch2 - afterBatch1
        let combinedDelta = afterBatch2 - beforeBatch1
        guard batch2.failedCount == 0, batch2.completedCount == 4, deltaRun2 == 1, combinedDelta == 4 else {
            throw RecordingError.encodingFailed("重试未完成段发生了重复上传：第二轮新增请求 \(deltaRun2)（期望 1），两轮总请求 \(combinedDelta)（期望 4）")
        }
        guard batch2.chunks[0].text.contains("segment-00000.wav"),
              batch2.chunks[1].text.isEmpty,
              batch2.chunks[2].text.contains("segment-00002.wav"),
              batch2.chunks[3].text.contains("segment-00003.wav") else {
            throw RecordingError.encodingFailed("拼接顺序与缓存结果不符：\(batch2.chunks)")
        }
        let joined = TranscriptOutputBuilder.buildText(results: batch2.chunks)
        let failLine = TranscriptOutputBuilder.buildText(results: [
            TranscriptionChunkResult(index: 0, text: "第一段", error: nil, completed: true),
            TranscriptionChunkResult(index: 1, text: "", error: "DeepSeek 账户余额不足，请前往 DeepSeek 开放平台充值后重试", completed: false),
            TranscriptionChunkResult(index: 2, text: "第三段", error: nil, completed: true)
        ])
        guard failLine.contains("[第 2 段识别失败："), joined.contains("segment-00000.wav"), joined.contains("segment-00003.wav") else {
            throw RecordingError.encodingFailed("文字稿拼接或失败占位格式不符：\(failLine)")
        }
        let fakeVideo = tempRoot.appendingPathComponent("我的视频.mp4")
        try Data("dummy".utf8).write(to: fakeVideo)
        let txt1 = try TranscriptOutputBuilder.writeTranscript(joined, forVideo: fakeVideo)
        let txt2 = try TranscriptOutputBuilder.writeTranscript("第二次内容", forVideo: fakeVideo)
        let txt1Data = try Data(contentsOf: txt1)
        guard txt1.lastPathComponent == "我的视频-文字稿.txt", txt2.lastPathComponent == "我的视频-文字稿-2.txt",
              txt1.deletingLastPathComponent() == fakeVideo.deletingLastPathComponent(),
              !txt1Data.starts(with: [0xEF, 0xBB, 0xBF]),
              String(data: txt1Data, encoding: .utf8) == joined,
              TranscriptOutputBuilder.allSilentMessage == TranscriptOutputBuilder.buildText(results: [
                  TranscriptionChunkResult(index: 0, text: "", error: nil, completed: true)
              ]) else {
            throw RecordingError.encodingFailed(".txt 命名、防覆盖、UTF-8 无 BOM 或全静音提示不符")
        }
        let fileInfo = try runProcess("/usr/bin/file", ["-I", txt1.path])
        guard fileInfo.1.contains("charset=utf-8") else { throw RecordingError.encodingFailed("file -I 未识别 UTF-8：\(fileInfo.1)") }
        print("PASS 8/11 Checkpoint markers: round1 3 uploads (silent 0), retry only 1 failed segment re-uploaded, ordered .txt UTF-8 no BOM unique names")

        // 9. Cancel in-flight requests promptly; zero result/failure markers and zero output on cancel
        try await server.setMode("slow")
        let cancelWork = tempRoot.appendingPathComponent("cancel-work")
        let cancelRunner = DeepSeekTranscriptionRunner(apiKey: testKey, endpoint: endpoint, workDirectory: cancelWork)
        let cancelTask = Task { try await cancelRunner.run(wavFiles: [rWavs[0], rWavs[2], rWavs[3]]) }
        try await Task.sleep(nanoseconds: 600_000_000)
        let cancelStart = Date()
        cancelRunner.cancel()
        do {
            _ = try await cancelTask.value
            throw RecordingError.encodingFailed("取消后的转写任务仍返回成功")
        } catch TranscriptionError.cancelled {
            // expected
        }
        let cancelElapsed = Date().timeIntervalSince(cancelStart)
        let filesInCancelWork = (try? FileManager.default.contentsOfDirectory(atPath: cancelWork.path)) ?? []
        try await server.setMode("ok")
        guard cancelElapsed < 3.0, filesInCancelWork.isEmpty else {
            throw RecordingError.encodingFailed("取消转写耗时过长或留下 marker：elapsed=\(cancelElapsed), files=\(filesInCancelWork)")
        }
        print("PASS 9/11 Cancel in-flight transcription immediately (<3s: \(String(format: "%.2f", cancelElapsed))s), zero markers / no output")

        // 10. Keychain round-trip (save/load/security CLI/no UserDefaults/clear) preserving any pre-existing key
        let previousKey = DeepSeekKeyStore.load()
        defer {
            if let k = previousKey { try? DeepSeekKeyStore.save(k) } else { try? DeepSeekKeyStore.clear() }
        }
        let kcKey = "sk-keychainsmoke9876543210"
        try DeepSeekKeyStore.save(kcKey)
        let loaded = DeepSeekKeyStore.load()
        let secFind = try runProcess("/usr/bin/security", ["find-generic-password", "-s", DeepSeekKeyStore.service])
        let defaultsDump = String(describing: UserDefaults.standard.dictionaryRepresentation())
        let secCountBeforeClear = loaded != nil
        try DeepSeekKeyStore.clear()
        let afterClearLoad = DeepSeekKeyStore.load()
        let secFindAfter = try runProcess("/usr/bin/security", ["find-generic-password", "-s", DeepSeekKeyStore.service])
        guard loaded == kcKey, secFind.0 == 0, !defaultsDump.contains("keychainsmoke9876543210"),
              secCountBeforeClear, afterClearLoad == nil, secFindAfter.0 != 0 else {
            throw RecordingError.encodingFailed("Keychain 存取/清除验证失败")
        }
        print("PASS 10/11 Keychain round-trip via SecItem* (security CLI verified), no UserDefaults plaintext, clean clear")

        // 11. Cost / confirmation summary math (0.78 yuan/hour, 100s segments)
        let s150 = TranscriptCostEstimator.summarize(durationSeconds: 150)
        let s3600 = TranscriptCostEstimator.summarize(durationSeconds: 3600)
        let s100 = TranscriptCostEstimator.summarize(durationSeconds: 100)
        guard s150.segmentCount == 2, s150.costText == "约 ¥0.03 元",
              s3600.segmentCount == 36, s3600.costText == "约 ¥0.78 元",
              s100.segmentCount == 1,
              s150.lines.joined(separator: "\n").contains("api.deepseek.com"),
              s150.lines.joined(separator: "\n").contains("0.78") else {
            throw RecordingError.encodingFailed("费用与段数估算不符：\(s150.costText), \(s3600.costText)")
        }
        print("PASS 11/11 Cost estimate 0.78 yuan/hour & segment count math (150s -> 2 段 ¥0.03; 3600s -> 36 段 ¥0.78)")

        print("DeepSeek ASR smoke ALL PASS (11/11 groups, real loopback HTTP + AVAssetReader WAV + Keychain)")
    }
}
