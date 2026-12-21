import AVFoundation

struct TimestampedPCMBuffer {
    let buffer: AVAudioPCMBuffer
    let presentationTimeStamp: CMTime
}

final class AudioSampleConverter {
    private struct State {
        var converter: AVAudioConverter?
        var inputFormat: AVAudioFormat?
        var anchorInputPTS: CMTime?
        var lastInputEndPTS: CMTime?
    }

    private var states: [AudioChannel: State] = [:]

    func convert(_ sampleBuffer: CMSampleBuffer, source: AudioChannel) throws -> TimestampedPCMBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false) else {
            throw RecordingError.audioEncodingFailed("无法读取音频格式。")
        }
        let inputFormat = AVAudioFormat(cmAudioFormatDescription: description)
        let input = try Self.pcmBuffer(from: sampleBuffer, format: inputFormat)
        let inputPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard inputPTS.isValid, inputPTS.isNumeric else {
            throw RecordingError.audioCaptureFailed("音频输入缺少有效时间戳。")
        }
        if inputFormat.commonFormat == .pcmFormatFloat32, inputFormat.sampleRate == 48_000,
           inputFormat.channelCount == 2, !inputFormat.isInterleaved {
            return TimestampedPCMBuffer(buffer: input, presentationTimeStamp: inputPTS)
        }

        var state = states[source] ?? State()
        if let previousFormat = state.inputFormat, previousFormat != inputFormat {
            throw RecordingError.audioCaptureFailed("音频输入格式在录制中发生变化；请重新开始录制。")
        }
        if state.converter == nil {
            guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
                throw RecordingError.audioEncodingFailed("无法创建 48 kHz 双声道转换器。")
            }
            state.converter = converter
            state.inputFormat = inputFormat
            state.anchorInputPTS = inputPTS
        }
        state.lastInputEndPTS = inputPTS + CMTime(value: CMTimeValue(input.frameLength), timescale: CMTimeScale(inputFormat.sampleRate))
        states[source] = state
        return try convert(input, using: state.converter!, outputFormat: outputFormat, presentationTimeStamp: inputPTS, endOfStream: false)
    }

    func finish(source: AudioChannel) throws -> TimestampedPCMBuffer? {
        guard let state = states[source], let converter = state.converter,
              let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false),
              let empty = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 0) else { return nil }
        let outputPTS = state.lastInputEndPTS ?? state.anchorInputPTS ?? .zero
        return try convert(empty, using: converter, outputFormat: outputFormat, presentationTimeStamp: outputPTS, endOfStream: true)
    }

    func reset() {
        states.removeAll()
    }

    private func convert(
        _ input: AVAudioPCMBuffer,
        using converter: AVAudioConverter,
        outputFormat: AVAudioFormat,
        presentationTimeStamp: CMTime,
        endOfStream: Bool
    ) throws -> TimestampedPCMBuffer? {
        let ratio = input.frameLength > 0 ? 48_000 / input.format.sampleRate : 1
        let capacity = max(4_096, Int(ceil(Double(input.frameLength) * ratio)) + 4_096)
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(capacity)) else {
            throw RecordingError.audioEncodingFailed("无法分配转换后的音频缓冲区。")
        }
        var consumed = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, status in
            if input.frameLength == 0 || consumed {
                status.pointee = endOfStream ? .endOfStream : .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return input
        }
        if let conversionError {
            throw RecordingError.audioEncodingFailed("\(conversionError.localizedDescription) status=\(status.rawValue), inputFrames=\(input.frameLength), inputRate=\(input.format.sampleRate), outputFrames=\(output.frameLength), end=\(endOfStream)")
        }
        if status == .error {
            throw RecordingError.audioEncodingFailed("PCM 转换失败，输入 \(input.frameLength) 帧。")
        }
        guard output.frameLength > 0 else { return nil }
        return TimestampedPCMBuffer(buffer: output, presentationTimeStamp: presentationTimeStamp)
    }

    static func pcmBuffer(from sampleBuffer: CMSampleBuffer, format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let bufferCount = format.isInterleaved ? 1 : Int(format.channelCount)
        let list = AudioBufferList.allocate(maximumBuffers: bufferCount)
        list.unsafeMutablePointer.pointee.mNumberBuffers = UInt32(bufferCount)
        var blockBuffer: CMBlockBuffer?
        let bufferBytes = MemoryLayout<AudioBufferList>.size + max(0, bufferCount - 1) * MemoryLayout<AudioBuffer>.size
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: list.unsafeMutablePointer,
            bufferListSize: bufferBytes, blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else {
            throw RecordingError.audioEncodingFailed("无法提取 PCM 缓冲区，CoreMedia 状态 \(status)。")
        }
        let listPointer = list.unsafeMutablePointer
        guard let input = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: listPointer, deallocator: { _ in
            _ = blockBuffer
            free(listPointer)
        }) else {
            throw RecordingError.audioEncodingFailed("PCM 缓冲区格式不匹配。")
        }
        return input
    }
}
