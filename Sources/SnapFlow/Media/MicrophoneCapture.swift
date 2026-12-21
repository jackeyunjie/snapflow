import AVFoundation

final class MicrophoneCapture: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    var onSample: ((CMSampleBuffer) -> Void)?
    var onFailure: ((Error) -> Void)?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "ai.snapflow.microphone")
    private let output = AVCaptureAudioDataOutput()
    private var input: AVCaptureDeviceInput?
    private var runtimeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var disconnectionObserver: NSObjectProtocol?
    private var starting = false

    func start() async throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw RecordingError.audioAccessDenied
        }
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard !starting, !session.isRunning else {
                    continuation.resume()
                    return
                }
                starting = true
                defer { starting = false }
                do {
                    guard let device = AVCaptureDevice.default(for: .audio) else {
                        throw RecordingError.audioDeviceUnavailable("没有默认麦克风。")
                    }
                    session.beginConfiguration()
                    if input == nil { input = try AVCaptureDeviceInput(device: device) }
                    guard let input else { throw RecordingError.audioDeviceUnavailable("无法创建麦克风输入。") }
                    if !session.inputs.contains(input) {
                        guard session.canAddInput(input) else {
                            throw RecordingError.audioDeviceUnavailable("无法加入麦克风输入。")
                        }
                        session.addInput(input)
                    }
                    if !session.outputs.contains(output) {
                        guard session.canAddOutput(output) else {
                            throw RecordingError.audioDeviceUnavailable("无法加入麦克风输出。")
                        }
                        output.setSampleBufferDelegate(self, queue: queue)
                        session.addOutput(output)
                    }
                    session.commitConfiguration()
                    runtimeObserver = NotificationCenter.default.addObserver(
                        forName: .AVCaptureSessionRuntimeError, object: session, queue: nil
                    ) { [weak self] notification in
                        let error = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
                        self?.onFailure?(RecordingError.audioCaptureFailed(error?.localizedDescription ?? "麦克风会话中断。"))
                    }
                    interruptionObserver = NotificationCenter.default.addObserver(
                        forName: .AVCaptureSessionWasInterrupted, object: session, queue: nil
                    ) { [weak self] _ in
                        self?.onFailure?(RecordingError.audioCaptureFailed("麦克风会话被中断。"))
                    }
                    disconnectionObserver = NotificationCenter.default.addObserver(
                        forName: .AVCaptureDeviceWasDisconnected, object: device, queue: nil
                    ) { [weak self] _ in
                        self?.onFailure?(RecordingError.audioDeviceUnavailable("麦克风已断开。"))
                    }
                    session.startRunning()
                    guard session.isRunning else {
                        throw RecordingError.audioCaptureFailed("麦克风未能进入运行状态。")
                    }
                    continuation.resume()
                } catch let error as RecordingError {
                    cleanupConfiguration()
                    continuation.resume(throwing: error)
                } catch {
                    cleanupConfiguration()
                    continuation.resume(throwing: RecordingError.audioCaptureFailed(error.localizedDescription))
                }
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                cleanupConfiguration()
                continuation.resume()
            }
        }
    }

    private func cleanupConfiguration() {
        session.commitConfiguration()
        output.setSampleBufferDelegate(nil, queue: nil)
        session.stopRunning()
        session.beginConfiguration()
        if let input, session.inputs.contains(input) { session.removeInput(input) }
        if session.outputs.contains(output) { session.removeOutput(output) }
        session.commitConfiguration()
        input = nil
        for observer in [runtimeObserver, interruptionObserver, disconnectionObserver] {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
        runtimeObserver = nil
        interruptionObserver = nil
        disconnectionObserver = nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        onSample?(sampleBuffer)
    }
}
