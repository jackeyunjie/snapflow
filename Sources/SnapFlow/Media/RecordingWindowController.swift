import AppKit
import UniformTypeIdentifiers

@MainActor
final class RecordingWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let recorder = ScreenRecorder()
    private let statusLabel = NSTextField(wrappingLabelWithString: "仅录制当前显示器，不含音频；最长 120 秒。")
    private let formatPopup = NSPopUpButton()
    private let fpsPopup = NSPopUpButton()
    private let widthPopup = NSPopUpButton()
    private let startButton = NSButton(title: "开始录制…", target: nil, action: nil)
    private let stopButton = NSButton(title: "停止并保存", target: nil, action: nil)
    private let cancelButton = NSButton(title: "取消录制", target: nil, action: nil)
    private var timer: Timer?
    private var busy = false

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 275),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "屏幕录制"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        installContent()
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
        let stack = NSStackView(views: [formatRow, fpsRow, widthRow, statusLabel, buttons])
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
    }

    @objc private func startRecording() {
        guard !busy,
              let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main,
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return }
        let format: RecordingFormat = formatPopup.indexOfSelectedItem == 1 ? .gif : .mp4
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "SnapFlow-\(Int(Date().timeIntervalSince1970)).\(format.rawValue)"
        panel.allowedContentTypes = [UTType(filenameExtension: format.rawValue) ?? .movie]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setBusy(true)
        statusLabel.stringValue = "正在准备录制…"
        Task { @MainActor in
            do {
                try await recorder.start(
                    displayID: displayID, format: format,
                    fps: Int(fpsPopup.titleOfSelectedItem ?? "12") ?? 12,
                    maxWidth: Int(widthPopup.titleOfSelectedItem ?? "960") ?? 960,
                    outputURL: url, overwrite: true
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
        let elapsed = Int(min(120, recorder.elapsed))
        statusLabel.stringValue = String(format: "正在录制当前显示器 · %02d:%02d / 02:00", elapsed / 60, elapsed % 60)
    }

    @objc private func stopRecording() {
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
        timer?.invalidate()
        timer = nil
        setBusy(false)
        switch result {
        case .success(let descriptor):
            statusLabel.stringValue = "已保存 \(descriptor.path) · \(String(format: "%.1f", descriptor.duration)) 秒，\(descriptor.bytes) 字节"
        case .failure(let error):
            statusLabel.stringValue = error.localizedDescription
        }
    }

    private func setBusy(_ busy: Bool) {
        self.busy = busy
        startButton.isEnabled = !busy
        stopButton.isEnabled = busy && recorder.isRecording
        cancelButton.isEnabled = busy
        formatPopup.isEnabled = !busy
        fpsPopup.isEnabled = !busy
        widthPopup.isEnabled = !busy && formatPopup.indexOfSelectedItem == 1
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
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
