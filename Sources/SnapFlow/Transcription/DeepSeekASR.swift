@preconcurrency import AVFoundation
import CryptoKit
import Foundation

enum DeepSeekKeyStore {
    static let service = "SnapFlow.DeepSeek"
    static let account = "apiKey"

    private static var baseQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
    }

    static func load() -> String? {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data,
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    static func save(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try clear()
            return
        }
        let data = Data(trimmed.utf8)
        let attrs: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlocked
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attrs as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData] = data
            addQuery[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlocked
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw TranscriptionError.keychainFailed(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw TranscriptionError.keychainFailed(updateStatus)
        }
    }

    static func clear() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TranscriptionError.keychainFailed(status)
        }
    }

    static func isConfigured() -> Bool { load() != nil }
}

enum TranscriptionError: LocalizedError {
    case noAudioTrack(String)
    case audioExtractionFailed(String)
    case invalidWAV
    case httpFailure(statusCode: Int?, message: String)
    case invalidResponse(String)
    case keychainFailed(OSStatus)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noAudioTrack(let message), .audioExtractionFailed(let message), .invalidResponse(let message):
            return message
        case .invalidWAV:
            return "音频切片文件格式无效。"
        case .httpFailure(_, let message):
            return message
        case .keychainFailed(let status):
            return "写入 macOS 钥匙串失败（状态码 \(status)），请重试或重启应用。"
        case .cancelled:
            return "转写已取消。"
        }
    }

    var statusCode: Int? {
        if case .httpFailure(let code, _) = self { return code }
        return nil
    }

    var explicitMessage: String? {
        switch self {
        case .httpFailure(_, let message), .invalidResponse(let message): return message
        default: return nil
        }
    }
}

enum DeepSeekAudioExtractor {
    static let sampleRate = 16_000
    static let segmentSeconds = 100
    static let silencePeakThreshold = 250

    static func makeWAVData(pcm16: [Int16], sampleRate: Int = sampleRate) -> Data {
        let byteCount = pcm16.count * 2
        var bytes = [UInt8](repeating: 0, count: 44 + byteCount)
        func writeTag(_ s: String, at offset: Int) {
            let arr = Array(s.utf8)
            for (i, b) in arr.enumerated() { bytes[offset + i] = b }
        }
        func writeU32(_ v: UInt32, at offset: Int) {
            let le = v.littleEndian
            bytes[offset] = UInt8(truncatingIfNeeded: le)
            bytes[offset + 1] = UInt8(truncatingIfNeeded: le >> 8)
            bytes[offset + 2] = UInt8(truncatingIfNeeded: le >> 16)
            bytes[offset + 3] = UInt8(truncatingIfNeeded: le >> 24)
        }
        func writeU16(_ v: UInt16, at offset: Int) {
            let le = v.littleEndian
            bytes[offset] = UInt8(truncatingIfNeeded: le)
            bytes[offset + 1] = UInt8(truncatingIfNeeded: le >> 8)
        }
        writeTag("RIFF", at: 0)
        writeU32(UInt32(36 + byteCount), at: 4)
        writeTag("WAVE", at: 8)
        writeTag("fmt ", at: 12)
        writeU32(16, at: 16)
        writeU16(1, at: 20)
        writeU16(1, at: 22)
        writeU32(UInt32(sampleRate), at: 24)
        writeU32(UInt32(sampleRate * 2), at: 28)
        writeU16(2, at: 32)
        writeU16(16, at: 34)
        writeTag("data", at: 36)
        writeU32(UInt32(byteCount), at: 40)
        for i in 0..<pcm16.count {
            let le = UInt16(bitPattern: pcm16[i]).littleEndian
            bytes[44 + i * 2] = UInt8(truncatingIfNeeded: le)
            bytes[44 + i * 2 + 1] = UInt8(truncatingIfNeeded: le >> 8)
        }
        return Data(bytes)
    }

    static func peakAbsPCM16(_ pcm: [Int16]) -> Int {
        var peak = 0
        for v in pcm {
            let a = abs(Int(v))
            if a > peak { peak = a }
        }
        return peak
    }

    static func isSilentSamples(_ pcm: [Int16], threshold: Int = silencePeakThreshold) -> Bool {
        peakAbsPCM16(pcm) < threshold
    }

    static func isSilentWavFile(_ url: URL, threshold: Int = silencePeakThreshold) -> Bool {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count >= 44 else { return false }
        return isSilentWavData(data, threshold: threshold)
    }

    static func isSilentWavData(_ data: Data, threshold: Int = silencePeakThreshold) -> Bool {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard raw.count >= 44, let base = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
            func tag(_ off: Int) -> String {
                guard off + 4 <= raw.count else { return "" }
                return String(bytes: [base[off], base[off + 1], base[off + 2], base[off + 3]], encoding: .ascii) ?? ""
            }
            func u32(_ off: Int) -> UInt32 {
                UInt32(base[off]) | UInt32(base[off + 1]) << 8 | UInt32(base[off + 2]) << 16 | UInt32(base[off + 3]) << 24
            }
            func u16(_ off: Int) -> UInt16 { UInt16(base[off]) | UInt16(base[off + 1]) << 8 }
            guard tag(0) == "RIFF", tag(8) == "WAVE" else { return false }
            var offset = 12
            var audioFormat: UInt16 = 0
            var bits: UInt16 = 0
            while offset + 8 <= raw.count {
                let cid = tag(offset)
                let size = Int(u32(offset + 4))
                guard size >= 0, offset + 8 + size <= raw.count else { return false }
                if cid == "fmt " {
                    if size >= 16 {
                        audioFormat = u16(offset + 8)
                        bits = u16(offset + 8 + 14)
                    }
                } else if cid == "data" {
                    guard audioFormat == 1, bits == 16, size > 0 else { return false }
                    let end = offset + 8 + size - (size % 2)
                    var i = offset + 8
                    var peak = 0
                    while i + 1 < end {
                        let sample = Int16(truncatingIfNeeded: UInt16(base[i]) | UInt16(base[i + 1]) << 8)
                        let a = abs(Int(sample))
                        if a > peak { peak = a }
                        if peak >= threshold { return false }
                        i += 2
                    }
                    return peak < threshold
                }
                offset += 8 + size + (size % 2)
            }
            return false
        }
    }

    static func probeAudioDuration(videoURL: URL) async throws -> Double {
        let asset = AVURLAsset(url: videoURL)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else {
            throw TranscriptionError.noAudioTrack("该视频没有音轨（可能是静音录制），无法导出文字稿。")
        }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else {
            throw TranscriptionError.audioExtractionFailed("无法读取视频音频时长。")
        }
        return duration
    }

    static func extractWAVSegments(
        from videoURL: URL,
        to audioDirectory: URL,
        segmentSeconds: Int = segmentSeconds
    ) async throws -> (segmentURLs: [URL], audioDurationSeconds: Double) {
        try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        let asset = AVURLAsset(url: videoURL)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else {
            throw TranscriptionError.noAudioTrack("该视频没有音轨（可能是静音录制），无法导出文字稿。")
        }
        let maxFramesPerSegment = sampleRate * segmentSeconds
        return try await Task.detached(priority: .userInitiated) {
            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsNonInterleaved: true,
                AVLinearPCMIsBigEndianKey: false
            ]
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
            guard reader.canAdd(output) else {
                throw TranscriptionError.audioExtractionFailed("无法创建本地音频读取器。")
            }
            reader.add(output)
            guard reader.startReading() else {
                throw TranscriptionError.audioExtractionFailed(reader.error?.localizedDescription ?? "无法读取视频音轨。")
            }

            var converter: AVAudioConverter?
            var currentSourceFormat: AVAudioFormat?
            guard let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(sampleRate), channels: 1, interleaved: true) else {
                throw TranscriptionError.audioExtractionFailed("无法创建 16 kHz 单声道 PCM 目标格式。")
            }

            var chunkSamples: [Int16] = []
            chunkSamples.reserveCapacity(maxFramesPerSegment)
            var segmentURLs: [URL] = []

            func writeSegment(_ samples: [Int16]) throws {
                guard !samples.isEmpty else { return }
                if Task.isCancelled { throw TranscriptionError.cancelled }
                let url = audioDirectory.appendingPathComponent(String(format: "segment-%05d.wav", segmentURLs.count))
                try makeWAVData(pcm16: samples, sampleRate: sampleRate).write(to: url, options: .atomic)
                segmentURLs.append(url)
            }

            func appendConverted(_ outBuffer: AVAudioPCMBuffer) throws {
                let count = Int(outBuffer.frameLength)
                guard count > 0, let data = outBuffer.int16ChannelData?[0] else { return }
                var ptr = data
                var remaining = count
                while remaining > 0 {
                    if Task.isCancelled {
                        reader.cancelReading()
                        throw TranscriptionError.cancelled
                    }
                    let room = maxFramesPerSegment - chunkSamples.count
                    let take = min(room, remaining)
                    chunkSamples.append(contentsOf: UnsafeBufferPointer(start: ptr, count: take))
                    ptr = ptr.advanced(by: take)
                    remaining -= take
                    if chunkSamples.count >= maxFramesPerSegment {
                        try writeSegment(chunkSamples)
                        chunkSamples.removeAll(keepingCapacity: true)
                    }
                }
            }

            while let sample = output.copyNextSampleBuffer() {
                if Task.isCancelled {
                    reader.cancelReading()
                    throw TranscriptionError.cancelled
                }
                guard CMSampleBufferDataIsReady(sample), CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                let numFrames = CMSampleBufferGetNumSamples(sample)
                guard let fmtDesc = CMSampleBufferGetFormatDescription(sample) else { continue }
                let srcFormat = AVAudioFormat(cmAudioFormatDescription: fmtDesc)
                if currentSourceFormat == nil || currentSourceFormat != srcFormat {
                    converter = AVAudioConverter(from: srcFormat, to: targetFormat)
                    currentSourceFormat = srcFormat
                }
                guard let converter,
                      let inputBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: AVAudioFrameCount(numFrames)) else { continue }
                inputBuffer.frameLength = AVAudioFrameCount(numFrames)
                let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
                    sample, at: 0, frameCount: Int32(numFrames), into: inputBuffer.mutableAudioBufferList
                )
                guard copyStatus == noErr else {
                    reader.cancelReading()
                    throw TranscriptionError.audioExtractionFailed("无法读取音轨 PCM 样本。")
                }
                let capacity = AVAudioFrameCount(Double(numFrames) * Double(sampleRate) / srcFormat.sampleRate) + 4096
                guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { continue }
                var supplied = false
                var convError: NSError?
                _ = converter.convert(to: outBuffer, error: &convError) { _, status in
                    if supplied {
                        status.pointee = .noDataNow
                        return nil
                    }
                    supplied = true
                    status.pointee = .haveData
                    return inputBuffer
                }
                if let convError {
                    reader.cancelReading()
                    throw TranscriptionError.audioExtractionFailed("音频重采样失败：\(convError.localizedDescription)")
                }
                try appendConverted(outBuffer)
            }
            if reader.status == .failed {
                throw TranscriptionError.audioExtractionFailed(reader.error?.localizedDescription ?? "读取音轨中途失败。")
            }
            if let converter {
                for _ in 0..<8 {
                    guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: 16_384) else { break }
                    var convError: NSError?
                    let status = converter.convert(to: outBuffer, error: &convError) { _, inputStatus in
                        inputStatus.pointee = .endOfStream
                        return nil
                    }
                    try appendConverted(outBuffer)
                    if status != .haveData || outBuffer.frameLength == 0 { break }
                }
            }
            if !chunkSamples.isEmpty {
                try writeSegment(chunkSamples)
                chunkSamples.removeAll(keepingCapacity: true)
            }
            let exactSamples = segmentURLs.reduce(0) { acc, url in
                let size = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue) ?? 44
                return acc + max(0, size - 44) / 2
            }
            let audioSeconds = Double(exactSamples) / Double(sampleRate)
            return (segmentURLs, audioSeconds)
        }.value
    }
}

private final class CancellableHTTPBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var timeoutItem: DispatchWorkItem?
    private var userCancelled = false
    private var timedOut = false

    func setTask(_ t: URLSessionDataTask, timeoutWork: DispatchWorkItem) {
        lock.lock()
        if userCancelled || timedOut {
            t.cancel()
            timeoutWork.cancel()
        } else {
            task = t
            timeoutItem = timeoutWork
        }
        lock.unlock()
    }

    func cancelByUser() {
        lock.lock()
        userCancelled = true
        let current = task
        let timer = timeoutItem
        lock.unlock()
        timer?.cancel()
        current?.cancel()
    }

    func cancelByTimeout() {
        lock.lock()
        timedOut = true
        let current = task
        lock.unlock()
        current?.cancel()
    }

    func finish() {
        lock.lock()
        let timer = timeoutItem
        timeoutItem = nil
        lock.unlock()
        timer?.cancel()
    }

    var state: (userCancelled: Bool, timedOut: Bool) {
        lock.lock()
        defer { lock.unlock() }
        return (userCancelled, timedOut)
    }
}

final class DeepSeekASRClient: @unchecked Sendable {
    static let defaultEndpoint = URL(string: "https://api.deepseek.com/v1/tools/asr")!
    static let segmentSeconds = 100
    static let maxConcurrency = 3
    static let httpTimeoutSeconds: TimeInterval = 150
    static let retryDelaysSeconds = [2, 5, 10]
    static let silencePeakThreshold = 250

    struct ErrorDecision {
        let retryable: Bool
        let friendlyMessage: String
    }

    typealias Transport = @Sendable (URLRequest, TimeInterval) async throws -> (Data, HTTPURLResponse)

    private let session: URLSession
    private let customTransport: Transport?

    init(customTransport: Transport? = nil) {
        self.customTransport = customTransport
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = Self.httpTimeoutSeconds
        config.timeoutIntervalForResource = Self.httpTimeoutSeconds
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    static func classify(statusCode: Int?, bodyOrError: String?) -> ErrorDecision {
        if let code = statusCode {
            if [429, 503, 504, 408].contains(code) {
                return ErrorDecision(retryable: true, friendlyMessage: "服务繁忙或限流（HTTP \(code)），将自动重试")
            }
            if code == 401 || code == 403 {
                return ErrorDecision(retryable: false, friendlyMessage: "DeepSeek API Key 无效或无权限，请在『语音转写设置』中检查更新")
            }
            let insufficient = bodyOrError?.range(of: "Insufficient Balance", options: .caseInsensitive) != nil
            if code == 402 || insufficient {
                return ErrorDecision(retryable: false, friendlyMessage: "DeepSeek 账户余额不足，请前往 DeepSeek 开放平台充值后重试")
            }
            if code == 413 {
                return ErrorDecision(retryable: false, friendlyMessage: "音频切片超过 8 MiB 大小限制")
            }
            if code == 400 {
                return ErrorDecision(retryable: false, friendlyMessage: "音频格式不符合要求（需 16 位 PCM WAV，单段不超过 120 秒）")
            }
            return ErrorDecision(retryable: false, friendlyMessage: "DeepSeek 语音识别请求失败（HTTP \(code)）")
        }
        return ErrorDecision(retryable: true, friendlyMessage: "网络连接异常，将自动重试")
    }

    static func buildMultipartRequest(wavURL: URL, apiKey: String, endpoint: URL = defaultEndpoint) throws -> URLRequest {
        let wavData = try Data(contentsOf: wavURL)
        let rawName = wavURL.lastPathComponent
        let fileName = rawName.lowercased().hasSuffix(".wav") ? rawName : rawName + ".wav"
        let boundary = "SnapFlowBoundary" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        var body = Data()
        let header = "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: audio/wav\r\n\r\n"
        body.append(contentsOf: Array(header.utf8))
        body.append(wavData)
        body.append(contentsOf: Array("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: endpoint, timeoutInterval: httpTimeoutSeconds)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    static func parseTranscriptionText(_ data: Data) throws -> String {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any],
              dict.keys.contains("text") else {
            throw TranscriptionError.invalidResponse("DeepSeek 返回格式无效（缺少 text 字段）")
        }
        return dict["text"] as? String ?? ""
    }

    func transcribeChunk(wavURL: URL, apiKey: String, endpoint: URL = defaultEndpoint) async throws -> String {
        let request = try Self.buildMultipartRequest(wavURL: wavURL, apiKey: apiKey, endpoint: endpoint)
        let (data, response) = try await perform(request: request, apiKey: apiKey)
        let code = response.statusCode
        guard (200..<300).contains(code) else {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            let decision = Self.classify(statusCode: code, bodyOrError: bodyText)
            throw TranscriptionError.httpFailure(statusCode: code, message: decision.friendlyMessage)
        }
        return try Self.parseTranscriptionText(data)
    }

    private func perform(request: URLRequest, apiKey: String) async throws -> (Data, HTTPURLResponse) {
        _ = apiKey
        if let customTransport {
            return try await customTransport(request, Self.httpTimeoutSeconds)
        }
        let box = CancellableHTTPBox()
        do {
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>) in
                    let timeoutWork = DispatchWorkItem { box.cancelByTimeout() }
                    let task = session.dataTask(with: request) { data, resp, error in
                        box.finish()
                        let state = box.state
                        if state.userCancelled || Task.isCancelled {
                            continuation.resume(throwing: CancellationError())
                        } else if state.timedOut {
                            continuation.resume(throwing: TranscriptionError.httpFailure(statusCode: nil, message: "识别请求超时，将自动重试"))
                        } else if let error {
                            if let urlError = error as? URLError {
                                if urlError.code == .timedOut {
                                    continuation.resume(throwing: TranscriptionError.httpFailure(statusCode: nil, message: "识别请求超时，将自动重试"))
                                } else {
                                    continuation.resume(throwing: urlError)
                                }
                            } else {
                                continuation.resume(throwing: error)
                            }
                        } else if let http = resp as? HTTPURLResponse {
                            continuation.resume(returning: (data ?? Data(), http))
                        } else {
                            continuation.resume(throwing: URLError(.badServerResponse))
                        }
                    }
                    box.setTask(task, timeoutWork: timeoutWork)
                    DispatchQueue.global().asyncAfter(deadline: .now() + Self.httpTimeoutSeconds, execute: timeoutWork)
                    task.resume()
                }
            } onCancel: {
                box.cancelByUser()
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as TranscriptionError {
            throw error
        } catch let urlError as URLError where urlError.code == .cancelled && Task.isCancelled {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .timedOut {
            throw TranscriptionError.httpFailure(statusCode: nil, message: "识别请求超时，将自动重试")
        } catch {
            throw TranscriptionError.httpFailure(statusCode: nil, message: "网络连接异常，将自动重试")
        }
    }
}

struct TranscriptionChunkResult: Equatable {
    let index: Int
    let text: String
    let error: String?
    let completed: Bool
}

struct TranscriptionBatchResult {
    let total: Int
    let completedCount: Int
    let failedCount: Int
    let chunks: [TranscriptionChunkResult]
}

struct TranscriptionProgress {
    let total: Int
    let processed: Int
    let succeeded: Int
    var failed: Int { processed - succeeded }
}

private final class BatchWorkerState: @unchecked Sendable {
    let lock = NSLock()
    var cursor = 0
    var slots: [TranscriptionChunkResult?]
    var processed = 0
    var succeeded = 0

    init(total: Int, cached: [Int: TranscriptionChunkResult]) {
        slots = [TranscriptionChunkResult?](repeating: nil, count: total)
        for (idx, value) in cached {
            if idx >= 0 && idx < total { slots[idx] = value }
        }
        processed = cached.count
        succeeded = cached.count
    }
}

final class DeepSeekTranscriptionRunner: @unchecked Sendable {
    static let maxConcurrency = DeepSeekASRClient.maxConcurrency
    static let retryDelays = DeepSeekASRClient.retryDelaysSeconds

    let client: DeepSeekASRClient
    let apiKey: String
    let endpoint: URL
    let workDirectory: URL
    var delayHandler: (@Sendable (Int) async throws -> Void)?

    private let lock = NSLock()
    private var cancelledFlag = false
    private var currentTask: Task<TranscriptionBatchResult, Error>?

    init(
        client: DeepSeekASRClient = DeepSeekASRClient(),
        apiKey: String,
        endpoint: URL = DeepSeekASRClient.defaultEndpoint,
        workDirectory: URL,
        delayHandler: (@Sendable (Int) async throws -> Void)? = nil
    ) {
        self.client = client
        self.apiKey = apiKey
        self.endpoint = endpoint
        self.workDirectory = workDirectory
        self.delayHandler = delayHandler
    }

    func cancel() {
        lock.lock()
        cancelledFlag = true
        let task = currentTask
        lock.unlock()
        task?.cancel()
    }

    var isCancelled: Bool {
        lock.withLock { cancelledFlag } || Task.isCancelled
    }

    func run(wavFiles: [URL], progress: (@Sendable (TranscriptionProgress) -> Void)? = nil) async throws -> TranscriptionBatchResult {
        lock.withLock { cancelledFlag = false }
        let task = Task { try await perform(wavFiles: wavFiles, progress: progress) }
        lock.withLock { currentTask = task }
        defer {
            lock.withLock { currentTask = nil }
        }
        do {
            return try await task.value
        } catch is CancellationError {
            throw TranscriptionError.cancelled
        } catch let error as TranscriptionError {
            throw error
        } catch {
            if isCancelled { throw TranscriptionError.cancelled }
            throw error
        }
    }

    private func perform(wavFiles: [URL], progress: (@Sendable (TranscriptionProgress) -> Void)?) async throws -> TranscriptionBatchResult {
        try ensureActive()
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        let total = wavFiles.count
        var cached: [Int: TranscriptionChunkResult] = [:]
        var pending: [Int] = []
        for i in 0..<total {
            try ensureActive()
            let resultURL = Self.markerURL(workDirectory: workDirectory, index: i, kind: "result")
            if FileManager.default.fileExists(atPath: resultURL.path),
               let data = try? Data(contentsOf: resultURL),
               let text = String(data: data, encoding: .utf8) {
                cached[i] = TranscriptionChunkResult(index: i, text: text, error: nil, completed: true)
                let failURL = Self.markerURL(workDirectory: workDirectory, index: i, kind: "failure")
                try? FileManager.default.removeItem(at: failURL)
            } else {
                pending.append(i)
            }
        }
        let state = BatchWorkerState(total: total, cached: cached)
        if total > 0 {
            progress?(TranscriptionProgress(total: total, processed: state.processed, succeeded: state.succeeded))
        }
        let workerCount = min(Self.maxConcurrency, pending.count)
        if workerCount > 0 {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<workerCount {
                    group.addTask {
                        while true {
                            try self.ensureActive()
                            let nextIdx: Int? = state.lock.withLock {
                                guard state.cursor < pending.count else { return nil }
                                let idx = pending[state.cursor]
                                state.cursor += 1
                                return idx
                            }
                            guard let idx = nextIdx else { break }
                            let result = try await self.runOneWithRetry(wavPath: wavFiles[idx], index: idx)
                            let snap: TranscriptionProgress = state.lock.withLock {
                                state.slots[idx] = result
                                state.processed += 1
                                if result.completed { state.succeeded += 1 }
                                return TranscriptionProgress(total: total, processed: state.processed, succeeded: state.succeeded)
                            }
                            progress?(snap)
                        }
                    }
                }
                try await group.waitForAll()
            }
        }
        try ensureActive()
        var ordered: [TranscriptionChunkResult] = []
        var completedCount = 0
        for i in 0..<total {
            let item = state.slots[i] ?? TranscriptionChunkResult(index: i, text: "", error: "未完成", completed: false)
            ordered.append(item)
            if item.completed { completedCount += 1 }
        }
        return TranscriptionBatchResult(total: total, completedCount: completedCount, failedCount: total - completedCount, chunks: ordered)
    }

    private func runOneWithRetry(wavPath: URL, index: Int) async throws -> TranscriptionChunkResult {
        try ensureActive()
        let resultURL = Self.markerURL(workDirectory: workDirectory, index: index, kind: "result")
        let failureURL = Self.markerURL(workDirectory: workDirectory, index: index, kind: "failure")

        if DeepSeekAudioExtractor.isSilentWavFile(wavPath, threshold: DeepSeekASRClient.silencePeakThreshold) {
            try ensureActive()
            try Data().write(to: resultURL, options: .atomic)
            try? FileManager.default.removeItem(at: failureURL)
            return TranscriptionChunkResult(index: index, text: "", error: nil, completed: true)
        }

        var attempt = 0
        while true {
            try ensureActive()
            do {
                let text = try await client.transcribeChunk(wavURL: wavPath, apiKey: apiKey, endpoint: endpoint)
                try ensureActive()
                try Data(text.utf8).write(to: resultURL, options: .atomic)
                try? FileManager.default.removeItem(at: failureURL)
                return TranscriptionChunkResult(index: index, text: text, error: nil, completed: true)
            } catch {
                if isCancelled || error is CancellationError {
                    throw TranscriptionError.cancelled
                }
                let status = (error as? TranscriptionError)?.statusCode
                let explicit = (error as? TranscriptionError)?.explicitMessage
                let decision = DeepSeekASRClient.classify(statusCode: status, bodyOrError: explicit ?? error.localizedDescription)
                if decision.retryable, attempt < Self.retryDelays.count {
                    let delaySec = Self.retryDelays[attempt]
                    try await sleepCancellable(seconds: delaySec)
                    attempt += 1
                    continue
                }
                let baseMessage = explicit ?? decision.friendlyMessage
                let friendly = sanitizedErrorMessage(baseMessage)
                try? Data(friendly.utf8).write(to: failureURL, options: .atomic)
                return TranscriptionChunkResult(index: index, text: "", error: friendly, completed: false)
            }
        }
    }

    private func ensureActive() throws {
        if isCancelled { throw TranscriptionError.cancelled }
    }

    private func sleepCancellable(seconds: Int) async throws {
        if let delayHandler {
            try await delayHandler(seconds)
            try ensureActive()
            return
        }
        try await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
        try ensureActive()
    }

    private func sanitizedErrorMessage(_ message: String) -> String {
        var s = message
        if !apiKey.isEmpty { s = s.replacingOccurrences(of: apiKey, with: "***") }
        s = FeedbackInfoBuilder.redactSecrets(s)
        if s.count > 300 { s = String(s.prefix(300)) }
        return s
    }

    static func markerURL(workDirectory: URL, index: Int, kind: String) -> URL {
        workDirectory.appendingPathComponent(String(format: "%@-%05d.txt", kind, index))
    }
}

enum TranscriptOutputBuilder {
    static let allSilentMessage = "（本次录音未检测到说话声：纯静音时段已在本地免费跳过，未上传至云端、未产生识别费用）"

    static func buildText(results: [TranscriptionChunkResult]) -> String {
        var parts: [String] = []
        for item in results.sorted(by: { $0.index < $1.index }) {
            if item.completed {
                let t = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { parts.append(t) }
            } else {
                let reason = item.error ?? "未知原因"
                parts.append("[第 \(item.index + 1) 段识别失败：\(reason)]")
            }
        }
        if parts.isEmpty { return allSilentMessage }
        return parts.joined(separator: "\n\n")
    }

    static func uniqueTranscriptURL(forVideo videoURL: URL) -> URL {
        let dir = videoURL.deletingLastPathComponent()
        let base = videoURL.deletingPathExtension().lastPathComponent
        var candidate = dir.appendingPathComponent("\(base)-文字稿.txt")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base)-文字稿-\(counter).txt")
            counter += 1
        }
        return candidate
    }

    @discardableResult
    static func writeTranscript(_ text: String, forVideo videoURL: URL) throws -> URL {
        let url = uniqueTranscriptURL(forVideo: videoURL)
        try Data(text.utf8).write(to: url)
        return url
    }
}

enum TranscriptionJobPaths {
    static func jobDirectory(forVideo videoURL: URL, rootDirectory: URL? = nil) -> URL {
        let root = rootDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("SnapFlow/Transcriptions", isDirectory: true)
        let attrs = try? FileManager.default.attributesOfItem(atPath: videoURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let seed = "\(videoURL.standardizedFileURL.path)|\(size)|\(mtime)"
        let hash = SHA256.hash(data: Data(seed.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(String(hash.prefix(16)), isDirectory: true)
    }
}

struct TranscriptCostSummary {
    let durationSeconds: Double
    let segmentCount: Int
    let estimatedYuan: Double
    let costText: String
    let lines: [String]
}

enum TranscriptCostEstimator {
    static let referencePricePerHour = 0.78

    static func summarize(durationSeconds: Double) -> TranscriptCostSummary {
        let duration = max(0, durationSeconds)
        let segmentCount = max(1, Int(ceil(max(0.1, duration) / Double(DeepSeekASRClient.segmentSeconds))))
        let yuan = duration / 3600.0 * referencePricePerHour
        let costText = String(format: "约 ¥%.2f 元", yuan)
        let whole = Int(duration.rounded(.down))
        let timeLabel: String
        if whole >= 3600 {
            timeLabel = String(format: "%d:%02d:%02d", whole / 3600, (whole % 3600) / 60, whole % 60)
        } else {
            timeLabel = String(format: "%02d:%02d", whole / 60, whole % 60)
        }
        let lines = [
            "音频总时长：\(timeLabel)（约 \(String(format: "%.0f", duration)) 秒）",
            "切片段数：将切成 \(segmentCount) 段（每段 \(DeepSeekASRClient.segmentSeconds) 秒；peak < 250 的纯静音段在本地免费跳过，不上传）",
            "参考费用：\(costText)（按刊例价 \(String(format: "%.2f", referencePricePerHour)) 元/小时估算，以 DeepSeek 官网实时价格与账户账单为准）",
            "隐私说明：音频段将上传到 DeepSeek 官方 api.deepseek.com，不上传任何其他文件。只有你点击「确认上传并转写」后才会开始；点「取消」零网络流量、零扣费。",
            "结果保存：纯文字 UTF-8 .txt（无 BOM），保存在视频同一文件夹，重名自动加 -2 不覆盖。不做 AI 摘要、不写 Obsidian、不后台自动转写。"
        ]
        return TranscriptCostSummary(durationSeconds: duration, segmentCount: segmentCount, estimatedYuan: yuan, costText: costText, lines: lines)
    }
}
