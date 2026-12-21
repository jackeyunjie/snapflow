import AVFoundation

enum AudioChannel: Hashable {
    case system
    case microphone
}

final class AudioSampleMixer: @unchecked Sendable {
    private struct Entry {
        let sample: TimestampedPCMBuffer
        var consumedFrames = 0

        var nextPTS: CMTime { sample.presentationTimeStamp + CMTime(value: CMTimeValue(consumedFrames), timescale: 48_000) }
        var endPTS: CMTime { sample.presentationTimeStamp + CMTime(value: CMTimeValue(sample.buffer.frameLength), timescale: 48_000) }
        var remaining: Int { Int(sample.buffer.frameLength) - consumedFrames }
    }

    private let sources: Set<AudioChannel>
    private let lock = NSLock()
    private var pending: [AudioChannel: [Entry]] = [.system: [], .microphone: []]
    private var queuedFrames: [AudioChannel: Int] = [.system: 0, .microphone: 0]
    private var lastQueuedEnd: [AudioChannel: CMTime] = [:]
    private var lastArrival: [AudioChannel: Date] = [:]
    private var sessionStarted = Date()
    private var forceDrain = false
    private var lastEmittedEnd: CMTime?
    private var finishing = false
    private let bufferLimit = 32
    private let frameLimit = 96_000
    private(set) var droppedFrames = 0
    var diagnosticDropHandler: ((String) -> Void)?

    init(sources: Set<AudioChannel> = [.system, .microphone]) {
        self.sources = sources
    }

    func noteArrival(_ source: AudioChannel) {
        lock.lock()
        lastArrival[source] = Date()
        lock.unlock()
    }

    func append(_ sample: TimestampedPCMBuffer, source: AudioChannel) {
        lock.lock()
        defer { lock.unlock() }
        guard sample.buffer.frameLength > 0, sources.contains(source) else { return }
        var entry = Entry(sample: sample)
        if let lastEnd = lastQueuedEnd[source], CMTimeCompare(lastEnd, entry.nextPTS) > 0 {
            let overlap = min(Int(sample.buffer.frameLength), framesBetween(entry.nextPTS, lastEnd, rounding: .roundAwayFromZero))
            entry.consumedFrames = overlap
            drop(overlap, source: source, reason: "append-overlap")
            if entry.remaining == 0 { return }
        }
        if (pending[source]?.count ?? 0) >= bufferLimit || (queuedFrames[source] ?? 0) + entry.remaining > frameLimit {
            forceDrain = true
        }
        queuedFrames[source]? += entry.remaining
        pending[source]?.append(entry)
        if let previous = lastQueuedEnd[source] {
            lastQueuedEnd[source] = later(previous, entry.endPTS)
        } else {
            lastQueuedEnd[source] = entry.endPTS
        }
    }

    func drain() throws -> [TimestampedPCMBuffer] {
        lock.lock()
        defer { lock.unlock() }
        var result: [TimestampedPCMBuffer] = []
        var producedFrames = 0
        while producedFrames < frameLimit {
            if discardStaleEntries() { continue }
            guard let (source, entry) = earliestEntry() else { break }
            let otherSource: AudioChannel = source == .system ? .microphone : .system
            let other = pending[otherSource]?.first
            if other != nil { forceDrain = false }
            if other == nil, !finishing, sources.count > 1, !canAdvanceSingleSource(source) { break }
            let start = lastEmittedEnd.map { later(entry.nextPTS, $0) } ?? entry.nextPTS
            if try emitGap(before: start, into: &result, producedFrames: &producedFrames) { continue }

            if let other, CMTimeCompare(entry.nextPTS, other.nextPTS) < 0 {
                let end = earlier(entry.endPTS, other.nextPTS)
                if CMTimeCompare(end, start) > 0 {
                    let count = frameCount(for: entry, start: start, end: end)
                    if count > 0 {
                        result.append(try solo(entry, start: start, frameCount: count))
                        let advancedEnd = start + CMTime(value: CMTimeValue(count), timescale: 48_000)
                        advance(source, to: advancedEnd)
                        lastEmittedEnd = advancedEnd
                        producedFrames += count
                        continue
                    }
                }
            }

            if let other {
                let overlapStart = later(start, other.nextPTS)
                let end = earlier(entry.endPTS, other.endPTS)
                if CMTimeCompare(end, overlapStart) > 0 {
                    let count = min(
                        960, framesBetween(overlapStart, end, rounding: .roundAwayFromZero),
                        Int(entry.sample.buffer.frameLength) - offset(of: entry, at: overlapStart),
                        Int(other.sample.buffer.frameLength) - offset(of: other, at: overlapStart)
                    )
                    if count > 0 {
                        let system = source == .system ? entry : other
                        let microphone = source == .microphone ? entry : other
                        result.append(try mix(system, microphone, start: overlapStart, frameCount: count))
                        let advancedEnd = overlapStart + CMTime(value: CMTimeValue(count), timescale: 48_000)
                        advance(source, to: advancedEnd)
                        advance(otherSource, to: advancedEnd)
                        lastEmittedEnd = advancedEnd
                        producedFrames += count
                        continue
                    }
                }
                let staleSource = CMTimeCompare(entry.endPTS, other.endPTS) <= 0 ? source : otherSource
                drop(pending[staleSource]?.first?.remaining ?? 0, source: staleSource, reason: "overlap-expired")
                removeFirst(staleSource)
                continue
            }

            let count = frameCount(for: entry, start: start, end: entry.endPTS)
            guard count > 0 else {
                drop(entry.remaining, source: source, reason: "empty-solo")
                removeFirst(source)
                continue
            }
            result.append(try solo(entry, start: start, frameCount: count))
            let advancedEnd = start + CMTime(value: CMTimeValue(count), timescale: 48_000)
            advance(source, to: advancedEnd)
            lastEmittedEnd = advancedEnd
            producedFrames += count
        }
        return result
    }

    func finish() throws -> [TimestampedPCMBuffer] {
        lock.lock()
        finishing = true
        lock.unlock()
        return try drain()
    }

    func cancel() {
        reset()
    }

    func reset() {
        lock.lock()
        pending = [.system: [], .microphone: []]
        queuedFrames = [.system: 0, .microphone: 0]
        lastQueuedEnd.removeAll()
        lastArrival.removeAll()
        sessionStarted = Date()
        forceDrain = false
        lastEmittedEnd = nil
        droppedFrames = 0
        finishing = false
        lock.unlock()
    }

    private func drop(_ count: Int, source: AudioChannel, reason: String) {
        guard count > 0 else { return }
        droppedFrames += count
        diagnosticDropHandler?("\(reason) source=\(source) count=\(count) lastEmitted=\(lastEmittedEnd?.seconds ?? -1)")
    }

    private func earliestEntry() -> (AudioChannel, Entry)? {
        sources.compactMap { source in
            pending[source]?.first.map { (source, $0) }
        }.min { CMTimeCompare($0.1.nextPTS, $1.1.nextPTS) < 0 }
    }

    private func discardStaleEntries() -> Bool {
        guard let emittedEnd = lastEmittedEnd else { return false }
        for source in sources {
            if let entry = pending[source]?.first, CMTimeCompare(entry.endPTS, emittedEnd) <= 0 {
                drop(entry.remaining, source: source, reason: "stale")
                removeFirst(source)
                return true
            }
        }
        return false
    }

    private func canAdvanceSingleSource(_ source: AudioChannel) -> Bool {
        if forceDrain {
            forceDrain = false
            return true
        }
        let other: AudioChannel = source == .system ? .microphone : .system
        if let arrived = lastArrival[other], Date().timeIntervalSince(arrived) < 0.1 {
            return false
        }
        if lastArrival[other] == nil, Date().timeIntervalSince(sessionStarted) < 0.1 {
            return false
        }
        return true
    }

    private func emitGap(before start: CMTime, into result: inout [TimestampedPCMBuffer], producedFrames: inout Int) throws -> Bool {
        guard let emittedEnd = lastEmittedEnd, CMTimeCompare(start, emittedEnd) > 0 else { return false }
        let count = min(960, framesBetween(emittedEnd, start, rounding: .roundTowardZero))
        guard count > 0 else { return false }
        result.append(try makeSilence(start: emittedEnd, frameCount: count))
        lastEmittedEnd = emittedEnd + CMTime(value: CMTimeValue(count), timescale: 48_000)
        producedFrames += count
        return true
    }

    private func frameCount(for entry: Entry, start: CMTime, end: CMTime) -> Int {
        min(
            960, framesBetween(start, end, rounding: .roundAwayFromZero),
            Int(entry.sample.buffer.frameLength) - offset(of: entry, at: start)
        )
    }

    private func solo(_ entry: Entry, start: CMTime, frameCount: Int) throws -> TimestampedPCMBuffer {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else {
            throw RecordingError.audioEncodingFailed("无法分配单源音频缓冲区。")
        }
        output.frameLength = AVAudioFrameCount(frameCount)
        let offset = offset(of: entry, at: start)
        guard offset >= 0, offset + frameCount <= Int(entry.sample.buffer.frameLength) else {
            throw RecordingError.audioEncodingFailed("单源音频的时间戳超出样本范围。")
        }
        for channel in 0..<2 {
            guard let source = entry.sample.buffer.floatChannelData?[channel], let target = output.floatChannelData?[channel] else {
                throw RecordingError.audioEncodingFailed("单源音频缺少非交错声道。")
            }
            for index in 0..<frameCount {
                target[index] = source[offset + index]
            }
        }
        return TimestampedPCMBuffer(buffer: output, presentationTimeStamp: start)
    }

    private func mix(_ system: Entry, _ microphone: Entry, start: CMTime, frameCount: Int) throws -> TimestampedPCMBuffer {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else {
            throw RecordingError.audioEncodingFailed("无法分配混音缓冲区。")
        }
        output.frameLength = AVAudioFrameCount(frameCount)
        let systemStart = offset(of: system, at: start)
        let microphoneStart = offset(of: microphone, at: start)
        guard systemStart >= 0, microphoneStart >= 0,
              systemStart + frameCount <= Int(system.sample.buffer.frameLength),
              microphoneStart + frameCount <= Int(microphone.sample.buffer.frameLength) else {
            throw RecordingError.audioEncodingFailed("混音输入的时间戳超出样本范围。")
        }
        for channel in 0..<2 {
            guard let left = system.sample.buffer.floatChannelData?[channel], let right = microphone.sample.buffer.floatChannelData?[channel],
                  let target = output.floatChannelData?[channel] else {
                throw RecordingError.audioEncodingFailed("混音输入缺少非交错声道。")
            }
            for index in 0..<frameCount {
                target[index] = max(-1, min(1, (left[systemStart + index] + right[microphoneStart + index]) * 0.5))
            }
        }
        return TimestampedPCMBuffer(buffer: output, presentationTimeStamp: start)
    }

    private func advance(_ source: AudioChannel, to time: CMTime) {
        guard var entry = pending[source]?.first else { return }
        if CMTimeCompare(time, entry.endPTS) >= 0 {
            removeFirst(source)
            return
        }
        let previousRemaining = entry.remaining
        let consumed = max(0, framesBetween(entry.nextPTS, time, rounding: .roundTowardZero))
        entry.consumedFrames = min(Int(entry.sample.buffer.frameLength), entry.consumedFrames + consumed)
        pending[source]?[0] = entry
        queuedFrames[source]? -= previousRemaining - entry.remaining
    }

    private func removeFirst(_ source: AudioChannel) {
        guard let entry = pending[source]?.first else { return }
        queuedFrames[source]? -= entry.remaining
        pending[source]?.removeFirst()
    }

    private func offset(of entry: Entry, at time: CMTime) -> Int {
        entry.consumedFrames + max(0, framesBetween(entry.nextPTS, time, rounding: .roundTowardZero))
    }

    private func framesBetween(_ start: CMTime, _ end: CMTime, rounding: CMTimeRoundingMethod) -> Int {
        max(0, Int(CMTimeConvertScale(CMTimeSubtract(end, start), timescale: 48_000, method: rounding).value))
    }

    private func makeSilence(start: CMTime, frameCount: Int) throws -> TimestampedPCMBuffer {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else {
            throw RecordingError.audioEncodingFailed("无法创建静音补偿帧。")
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        for channel in 0..<2 {
            buffer.floatChannelData?[channel].initialize(repeating: 0, count: frameCount)
        }
        return TimestampedPCMBuffer(buffer: buffer, presentationTimeStamp: start)
    }

    private func later(_ lhs: CMTime, _ rhs: CMTime) -> CMTime { CMTimeCompare(lhs, rhs) >= 0 ? lhs : rhs }
    private func earlier(_ lhs: CMTime, _ rhs: CMTime) -> CMTime { CMTimeCompare(lhs, rhs) <= 0 ? lhs : rhs }
}
