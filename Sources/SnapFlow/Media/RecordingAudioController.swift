import AVFoundation

actor RecordingAudioController {
    typealias SampleHandler = (CMSampleBuffer) throws -> Void

    nonisolated(unsafe) var onSample: SampleHandler?
    nonisolated(unsafe) var onFailure: ((Error) -> Void)?
    nonisolated(unsafe) var diagnosticInputHandler: ((AudioChannel, CMSampleBuffer) -> Void)?
    nonisolated(unsafe) var diagnosticMixerHandler: ((String) -> Void)?
    nonisolated var droppedFrames: Int { mixer.droppedFrames }

    private let microphone = MicrophoneCapture()
    nonisolated(unsafe) private var converters: [AudioChannel: AudioSampleConverter] = [
        .system: AudioSampleConverter(), .microphone: AudioSampleConverter()
    ]
    nonisolated(unsafe) private var mixer = AudioSampleMixer()
    private let inputQueues: [AudioChannel: DispatchQueue] = [
        .system: DispatchQueue(label: "ai.snapflow.audio-system"),
        .microphone: DispatchQueue(label: "ai.snapflow.audio-microphone")
    ]
    private let stateLock = NSLock()
    private let admissionCondition = NSCondition()
    nonisolated(unsafe) private var queuedSampleCounts: [AudioChannel: Int] = [.system: 0, .microphone: 0]
    private let queueCapacity = 32
    private var mode = RecordingAudioMode.none
    nonisolated(unsafe) private var running = false
    private var finalized = false

    func configure(onSample: @escaping SampleHandler, onFailure: @escaping (Error) -> Void) {
        self.onSample = onSample
        self.onFailure = onFailure
    }

    static func requestMicrophoneAccess() async -> Bool {
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else { return false }
        return await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    func start(mode: RecordingAudioMode, allowsPermissionPrompt: Bool) async throws {
        try await prepare(mode: mode, allowsPermissionPrompt: allowsPermissionPrompt)
        try await startMicrophone()
    }

    func prepare(mode: RecordingAudioMode, allowsPermissionPrompt: Bool) async throws {
        guard mode == .microphone || mode == .mix else {
            self.mode = mode
            return
        }
        guard !running else { return }
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
            throw RecordingError.audioAccessDenied
        }
        if allowsPermissionPrompt, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await Self.requestMicrophoneAccess()
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw RecordingError.audioAccessDenied
        }
        self.mode = mode
        mixer = AudioSampleMixer(sources: mode == .mix ? [.system, .microphone] : [.microphone])
        mixer.diagnosticDropHandler = diagnosticMixerHandler
        converters = [.system: AudioSampleConverter(), .microphone: AudioSampleConverter()]
        finalized = false
        setRunning(true)
        microphone.onSample = { [weak self] sample in
            self?.receive(sample, source: .microphone)
        }
        microphone.onFailure = { [weak self] error in
            self?.onFailure?(error)
        }
    }

    func startMicrophone() async throws {
        guard mode == .microphone || mode == .mix else { return }
        do {
            try await microphone.start()
        } catch {
            setRunning(false)
            mixer.cancel()
            throw error
        }
    }

    nonisolated func receiveSystem(_ sampleBuffer: CMSampleBuffer) {
        receive(sampleBuffer, source: .system)
    }

    nonisolated func receive(_ sampleBuffer: CMSampleBuffer, source: AudioChannel) {
        admissionCondition.lock()
        while (queuedSampleCounts[source] ?? 0) >= queueCapacity, isRunning() {
            admissionCondition.wait()
        }
        guard isRunning() else {
            admissionCondition.unlock()
            return
        }
        mixer.noteArrival(source)
        queuedSampleCounts[source, default: 0] += 1
        admissionCondition.unlock()
        inputQueues[source]?.async { [self] in
            process(sampleBuffer, source: source)
            admissionCondition.lock()
            queuedSampleCounts[source, default: 1] -= 1
            admissionCondition.broadcast()
            admissionCondition.unlock()
        }
    }

    func stop() async throws {
        guard !finalized else { return }
        await microphone.stop()
        drainInputQueues()
        setRunning(false)
        finalized = true
        microphone.onSample = nil
        microphone.onFailure = nil
        for source in [AudioChannel.system, .microphone] {
            if let converted = try converters[source]?.finish(source: source) {
                mixer.append(converted, source: source)
            }
        }
        for output in try mixer.finish() {
            try onSample?(AudioSampleFactory.makeSampleBuffer(pcm: output.buffer, presentationTimeStamp: output.presentationTimeStamp))
        }
    }

    func cancel() async {
        setRunning(false)
        await microphone.stop()
        drainInputQueues()
        finalized = true
        microphone.onSample = nil
        microphone.onFailure = nil
        mixer.cancel()
        converters[.system]?.reset()
        converters[.microphone]?.reset()
    }

    nonisolated private func process(_ sampleBuffer: CMSampleBuffer, source: AudioChannel) {
        guard isRunning() else { return }
        diagnosticInputHandler?(source, sampleBuffer)
        do {
            guard let converted = try converters[source]?.convert(sampleBuffer, source: source) else { return }
            mixer.append(converted, source: source)
            for output in try mixer.drain() {
                try onSample?(AudioSampleFactory.makeSampleBuffer(pcm: output.buffer, presentationTimeStamp: output.presentationTimeStamp))
            }
        } catch {
            setRunning(false)
            onFailure?(error)
        }
    }

    private func drainInputQueues() {
        for queue in [inputQueues[.system], inputQueues[.microphone]] {
            queue?.sync {}
        }
    }

    nonisolated private func isRunning() -> Bool {
        stateLock.withLock { running }
    }

    nonisolated private func setRunning(_ value: Bool) {
        stateLock.withLock { running = value }
        admissionCondition.lock()
        admissionCondition.broadcast()
        admissionCondition.unlock()
    }
}

extension CMSampleBuffer: @retroactive @unchecked Sendable {}
