import AppKit
import UniformTypeIdentifiers

@MainActor
final class RecordingWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let recorder = ScreenRecorder()
    private var segmented: SegmentedRecordingController?
    private let statusLabel = NSTextField(wrappingLabelWithString: "MP4 默认录制系统声音；GIF 无声；支持秒级与分钟分段录制。")
    private let formatPopup = NSPopUpButton()
    private let audioPopup = NSPopUpButton()
    private let durationPopup = NSPopUpButton()
    private let fpsPopup = NSPopUpButton()
    private let widthPopup = NSPopUpButton()
    private let startButton = NSButton(title: "开始录制…", target: nil, action: nil)
    private let stopButton = NSButton(title: "停止并保存", target: nil, action: nil)
    private let cancelButton = NSButton(title: "取消录制", target: nil, action: nil)
    private var timer: Timer?
    private var busy = false
    private var endingSegmentedRecording = false

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 355),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "屏幕录制"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        installContent()
        recorder.allowsEarlyStop = true
        recorder.onAutomaticCompletion = { [weak self] result in self?.complete(result) }
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func installContent() {
        formatPopup.addItems(withTitles: ["MP4 视频", "GIF 动图"])
        formatPopup.target = self
        formatPopup.action = #selector(formatChanged)
        audioPopup.addItems(withTitles: ["系统声音", "麦克风", "系统声音 + 麦克风", "静音"])
        audioPopup.selectItem(at: 0)
        durationPopup.addItems(withTitles: ["120 秒", "1 分钟"])
        durationPopup.selectItem(at: 0)
        fpsPopup.addItems(withTitles: ["6", "12", "15", "24", "30"])
        fpsPopup.selectItem(withTitle: "12")
        widthPopup.addItems(withTitles: ["640", "960", "1280", "1920"])
        widthPopup.selectItem(withTitle: "960")
        widthPopup.isEnabled = false
        startButton.target = self
        startButton.action = #selector(startRecording)
        startButton.bezelStyle = .rounded
        startButton.keyEquivalent = "\r"
        stopButton.target = self
        stopButton.action = #selector(stopRecording)
        stopButton.isEnabled = false
        cancelButton.target = self
        cancelButton.action = #selector(cancelRecording)
        cancelButton.isEnabled = false

        let formatRow = row("格式", control: formatPopup)
        let fpsRow = row("帧率 fps", control: fpsPopup)
        let widthRow = row("GIF 最大宽度", control: widthPopup)
        let buttons = NSStackView(views: [startButton, stopButton, cancelButton])
        buttons.orientation = .horizontal
        buttons.spacing = 10
        let stack = NSStackView(views: [formatRow, row("音频", control: audioPopup), row("时长", control: durationPopup), fpsRow, widthRow, statusLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            statusLabel.widthAnchor.constraint(equalToConstant: 380)
        ])
        window?.contentView = content
    }

    private func row(_ title: String, control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.spacing = 12
        return row
    }

    @objc private func formatChanged() {
        widthPopup.isEnabled = formatPopup.indexOfSelectedItem == 1
        audioPopup.isEnabled = formatPopup.indexOfSelectedItem == 0
        durationPopup.isEnabled = formatPopup.indexOfSelectedItem == 0
    }

    @objc private func startRecording() {
        guard !busy,
              let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main,
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return }
        let format: RecordingFormat = formatPopup.indexOfSelectedItem == 1 ? .gif : .mp4
        let audioModes: [RecordingAudioMode] = [.system, .microphone, .mix, .none]
        let audioMode = format == .mp4 ? audioModes[audioPopup.indexOfSelectedItem] : .none
        let minuteDurations = [0, 60]
        let minuteDuration = format == .mp4 ? minuteDurations[durationPopup.indexOfSelectedItem] : 0
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SnapFlow-\(Int(Date().timeIntervalSince1970)).\(format.rawValue)"
        panel.allowedContentTypes = [UTType(filenameExtension: format.rawValue) ?? .movie]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if minuteDuration > 0 {
            endingSegmentedRecording = false
            let controller = SegmentedRecordingController()
            segmented = controller
            controller.onAutomaticCompletion = { [weak self] result in
                self?.segmented = nil
                self?.complete(result)
            }
            setBusy(true)
            statusLabel.stringValue = "正在准备分段录制…"
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.updateTimer() }
            }
            Task { @MainActor in
                do {
                    _ = try await controller.record(options: SegmentedRecordingOptions(
                        displayID: displayID, totalDurationSeconds: minuteDuration,
                        fps: Int(fpsPopup.titleOfSelectedItem ?? "12") ?? 12,
                        maxWidth: Int(widthPopup.titleOfSelectedItem ?? "960") ?? 960,
                        audioMode: audioMode, outputURL: url, overwrite: true,
                        allowsPermissionPrompt: true
                    ))
                } catch {}
            }
            return
        }
        setBusy(true)
        statusLabel.stringValue = "正在准备录制…"
        Task { @MainActor in
            do {
                try await recorder.start(
                    displayID: displayID, format: format,
                    fps: Int(fpsPopup.titleOfSelectedItem ?? "12") ?? 12,
                    maxWidth: Int(widthPopup.titleOfSelectedItem ?? "960") ?? 960,
                    audioMode: audioMode, outputURL: url, overwrite: true
                )
                setBusy(true)
                statusLabel.stringValue = "正在录制当前显示器 · 00:00 / 02:00"
                timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.updateTimer() }
                }
            } catch {
                setBusy(false)
                statusLabel.stringValue = error.localizedDescription
            }
        }
    }

    private func updateTimer() {
        if let segmented {
            stopButton.isEnabled = segmented.isRecording && !endingSegmentedRecording
            let limit = [0, 60][durationPopup.indexOfSelectedItem]
            let elapsed = Int(min(Double(limit), segmented.elapsed))
            statusLabel.stringValue = String(format: "正在分段录制 · %02d:%02d / %02d:%02d", elapsed / 60, elapsed % 60, limit / 60, limit % 60)
            return
        }
        let elapsed = Int(min(120, recorder.elapsed))
        statusLabel.stringValue = String(format: "正在录制当前显示器 · %02d:%02d / 02:00", elapsed / 60, elapsed % 60)
    }

    @objc private func stopRecording() {
        if let segmented {
            endingSegmentedRecording = true
            statusLabel.stringValue = "正在结束当前段并保存已完成部分（部分输出）…"
            startButton.isEnabled = false
            stopButton.isEnabled = false
            cancelButton.isEnabled = false
            Task { @MainActor in await segmented.stop() }
            return
        }
        guard recorder.isRecording else { return }
        timer?.invalidate()
        timer = nil
        statusLabel.stringValue = "正在保存视频或生成 GIF，请稍候…"
        startButton.isEnabled = false
        stopButton.isEnabled = false
        cancelButton.isEnabled = false
        Task { @MainActor in
            do {
                let descriptor = try await recorder.stop()
                complete(.success(descriptor))
            } catch {
                complete(.failure(error))
            }
        }
    }

    @objc private func cancelRecording() {
        if let segmented {
            endingSegmentedRecording = true
            stopButton.isEnabled = false
            cancelButton.isEnabled = false
            Task { @MainActor in await segmented.cancel() }
            return
        }
        guard busy, recorder.isRecording || recorder.isPreparing else { return }
        stopButton.isEnabled = false
        cancelButton.isEnabled = false
        Task { @MainActor in
            await recorder.cancel()
            timer?.invalidate()
            timer = nil
            setBusy(false)
            statusLabel.stringValue = "已取消，没有生成 MP4 或 GIF。"
        }
    }

    private func complete(_ result: Result<RecordingDescriptor, Error>) {
        endingSegmentedRecording = false
        segmented = nil
        timer?.invalidate()
        timer = nil
        setBusy(false)
        switch result {
        case .success(let descriptor):
            statusLabel.stringValue = "已保存 \(descriptor.path) · \(String(format: "%.1f", descriptor.duration)) 秒，\(descriptor.bytes) 字节"
        case .failure(let error):
            if case RecordingError.partialOutput = error {
                statusLabel.stringValue = "仅保留已完成或已验证的部分：\(error.localizedDescription)"
            } else {
                statusLabel.stringValue = error.localizedDescription
            }
        }
    }

    private func setBusy(_ busy: Bool) {
        self.busy = busy
        startButton.isEnabled = !busy
        stopButton.isEnabled = busy && (recorder.isRecording || segmented?.isRecording == true)
        cancelButton.isEnabled = busy
        formatPopup.isEnabled = !busy
        durationPopup.isEnabled = !busy && formatPopup.indexOfSelectedItem == 0
        fpsPopup.isEnabled = !busy
        widthPopup.isEnabled = !busy && formatPopup.indexOfSelectedItem == 1
        audioPopup.isEnabled = !busy && formatPopup.indexOfSelectedItem == 0
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let segmented {
            let alert = NSAlert()
            alert.messageText = "正在分段录制"
            alert.informativeText = "关闭窗口需要先取消录制，取消后不会发布完整视频。"
            alert.addButton(withTitle: "取消录制并关闭")
            alert.addButton(withTitle: "继续录制")
            guard alert.runModal() == .alertFirstButtonReturn else { return false }
            Task { @MainActor in
                await segmented.cancel()
                self.close()
            }
            return false
        }
        guard busy else { return true }
        if recorder.isPreparing {
            Task { @MainActor in
                await self.recorder.cancel()
                self.close()
            }
            return false
        }
        if recorder.isRecording {
            let alert = NSAlert()
            alert.messageText = "正在录制"
            alert.informativeText = "关闭窗口需要先取消录制，取消后不会生成文件。"
            alert.addButton(withTitle: "取消录制并关闭")
            alert.addButton(withTitle: "继续录制")
            guard alert.runModal() == .alertFirstButtonReturn else { return false }
            Task { @MainActor in
                await self.recorder.cancel()
                self.close()
            }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        onClose?()
    }
}
