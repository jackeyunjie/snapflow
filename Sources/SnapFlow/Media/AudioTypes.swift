import AVFoundation

struct RecordingWriteSummary {
    let videoFrames: Int
    let audioFrames: Int
    let droppedVideoFrames: Int
    let droppedAudioFrames: Int
    let firstPresentationTime: CMTime?
    let lastVideoEnd: CMTime?
}

enum AudioSampleFactory {
    static func makeSilenceBuffer(frameCount: Int, presentationTimeStamp: CMTime) throws -> CMSampleBuffer {
        guard frameCount > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else {
            throw RecordingError.audioEncodingFailed("无法创建静音帧。")
        }
        buffer.frameLength = AVAudioFrameCount(frameCount)
        for channel in 0..<2 {
            buffer.floatChannelData?[channel].initialize(repeating: 0, count: frameCount)
        }
        return try makeSampleBuffer(pcm: buffer, presentationTimeStamp: presentationTimeStamp)
    }

    static func makeSampleBuffer(pcm: AVAudioPCMBuffer, presentationTimeStamp: CMTime) throws -> CMSampleBuffer {
        guard pcm.frameLength > 0 else { throw RecordingError.audioCaptureFailed("收到空音频帧。") }
        var description = pcm.format.streamDescription.pointee
        var format: CMFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr,
              let format else {
            throw RecordingError.audioEncodingFailed("无法创建音频格式描述。")
        }
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
            sampleCount: CMItemCount(pcm.frameLength), presentationTimeStamp: presentationTimeStamp,
            packetDescriptions: nil, sampleBufferOut: &sample
        ) == noErr, let sample else {
            throw RecordingError.audioEncodingFailed("无法创建音频样本。")
        }
        guard CMSampleBufferSetDataBufferFromAudioBufferList(
            sample, blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            bufferList: pcm.mutableAudioBufferList
        ) == noErr else {
            throw RecordingError.audioEncodingFailed("无法复制音频样本。")
        }
        CMSampleBufferSetDataReady(sample)
        return sample
    }
}
