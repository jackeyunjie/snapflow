import AppKit

@MainActor
final class ScrollCaptureController: NSObject, NSWindowDelegate {
    var onComplete: ((NSImage) -> Void)?
    var onCancel: (() -> Void)?

    private let captureService = CaptureService()
    private var stitcher = ScrollStitcher()
    private var region: CGRect?
    private var displayID: UInt32?
    private var window: NSPanel?
    private let statusLabel = NSTextField(wrappingLabelWithString: "先框选要滚动截取的区域。")
    private let nextButton = NSButton(title: "下一屏", target: nil, action: nil)
    private let finishButton = NSButton(title: "完成长图", target: nil, action: nil)
    private let cancelButton = NSButton(title: "取消", target: nil, action: nil)
    private let automaticButton = NSButton(checkboxWithTitle: "自动滚动（需已授予辅助功能权限）", target: nil, action: nil)
    private var capturing = false
    private var automatic = false
    private var automaticTask: Task<Void, Never>?
    private var deadlineTimer: Timer?
    private var startedAt = Date()
    private var closed = false

    override init() {
        super.init()
        nextButton.target = self
        nextButton.action = #selector(captureNext)
        finishButton.target = self
        finishButton.action = #selector(finish)
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        automaticButton.target = self
        automaticButton.action = #selector(automaticChanged)
        captureService.onCapture = { [weak self] result in self?.received(result) }
        captureService.onFailure = { [weak self] error in self?.failed(error) }
        captureService.onCancel = { [weak self] in self?.selectionCancelled() }
    }

    func begin(region initialRegion: CGRect? = nil, displayID initialDisplayID: UInt32? = nil) {
        guard window == nil else { return }
        closed = false
        startedAt = Date()
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 240),
            styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.title = "滚动截图"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        window = panel
        installContent(panel)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        deadlineTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkDeadline() }
        }
        if let initialRegion, let initialDisplayID {
            region = initialRegion
            displayID = initialDisplayID
            captureNext()
        } else {
            startSelection()
        }    }

    private func installContent(_ panel: NSPanel) {
        let explanation = NSTextField(wrappingLabelWithString: "固定选区，手动滚动后点击“下一屏”。自动滚动必须主动开启；最多 60 屏或 120 秒。")
        explanation.font = .systemFont(ofSize: 12)
        explanation.textColor = .secondaryLabelColor
        let buttons = NSStackView(views: [nextButton, finishButton, cancelButton])
        buttons.orientation = .horizontal
        buttons.spacing = 12
        let stack = NSStackView(views: [explanation, automaticButton, statusLabel, buttons])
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
            explanation.widthAnchor.constraint(equalToConstant: 432),
            statusLabel.widthAnchor.constraint(equalToConstant: 432)
        ])
        panel.contentView = content
        updateButtons()
    }

    private func startSelection() {
        guard !closed else { return }
        window?.orderOut(nil)
        capturing = true
        statusLabel.stringValue = "拖拽框选固定区域；Esc 取消。后续截图会复用此区域。"
        updateButtons()
        captureService.captureArea()
    }

    @objc func captureNext() {
        guard !closed, !capturing else { return }
        guard stitcher.frameCount < 60, Date().timeIntervalSince(startedAt) < 120 else {
            stopAutomatic()
            statusLabel.stringValue = "已达到时间或屏数上限，请点击“完成长图”。"
            updateButtons()
            return
        }
        guard let region, let displayID else {
            startSelection()
            return
        }
        window?.orderOut(nil)
        capturing = true
        statusLabel.stringValue = "正在截取固定区域…"
        updateButtons()
        captureService.captureArea(rect: region, displayID: displayID)
    }

    private func received(_ result: CaptureResult) {
        guard !closed else { return }
        window?.makeKeyAndOrderFront(nil)
        capturing = false
        do {
            if self.region == nil {
                guard let region = result.region, let displayID = result.displayID else {
                    throw CaptureError.invalidSelection
                }
                self.region = region
                self.displayID = displayID
            }
            let update = try stitcher.append(result.image)
            switch update.status {
            case .appended:
                statusLabel.stringValue = "已保留 \(stitcher.frameCount) 屏 · 长图高度 \(update.outputHeight) 像素 · 重叠置信度 \(Int(update.confidence * 100))%"
            case .duplicate:
                statusLabel.stringValue = "画面未变化。请先滚动内容，再点击“下一屏”。"
            case .end:
                statusLabel.stringValue = "连续画面重复，可能已到底。可完成长图；若仍有内容，可继续点击“下一屏”。"
                stopAutomatic()
            }
        } catch {
            stopAutomatic()
            statusLabel.stringValue = error.localizedDescription
        }
        updateButtons()
        if automatic { scheduleAutomatic() }
    }

    private func failed(_ error: Error) {
        guard !closed else { return }
        window?.makeKeyAndOrderFront(nil)
        capturing = false
        stopAutomatic()
        statusLabel.stringValue = "\(error.localizedDescription) 已保留 \(stitcher.frameCount) 屏，可重试或完成。"
        updateButtons()
    }

    private func selectionCancelled() {
        guard !closed else { return }
        capturing = false
        if stitcher.frameCount == 0 {
            cancel()
        } else {
            window?.makeKeyAndOrderFront(nil)
            stopAutomatic()
            statusLabel.stringValue = "本次截图已取消；已有 \(stitcher.frameCount) 屏仍可完成。"
            updateButtons()
        }
    }

    @objc private func automaticChanged() {
        if automaticButton.state == .on {
            guard AXIsProcessTrusted() else {
                automaticButton.state = .off
                automatic = false
                statusLabel.stringValue = "未授予辅助功能权限，已保持手动模式。滚动后点击“下一屏”即可。"
                return
            }
            automatic = true
            scheduleAutomatic()
        } else {
            stopAutomatic()
        }
    }

    private func scheduleAutomatic() {
        guard automatic, !capturing, !closed, automaticTask == nil,
              stitcher.frameCount < 60, Date().timeIntervalSince(startedAt) < 120 else { return }
        automaticTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard let self, !Task.isCancelled, self.automatic, !self.closed else { return }
            self.sendScroll()
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled, self.automatic, !self.closed else { return }
            self.automaticTask = nil
            self.captureNext()
        }
    }

    private func sendScroll() {
        guard let region, let displayID,
              let screen = NSScreen.screens.first(where: {
                  $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 == displayID
              }) else {
            stopAutomatic()
            return
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let point = CGPoint(
            x: screen.frame.minX + region.midX,
            y: primaryHeight - screen.frame.minY - screen.frame.height + region.midY
        )
        let distance = Int32(max(80, region.height * 0.65))
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
            wheel1: -distance, wheel2: 0, wheel3: 0
        ) else { return }
        event.location = point
        event.post(tap: .cghidEventTap)
        statusLabel.stringValue = "已按你的选择滚动一屏，等待画面稳定…"
    }

    private func stopAutomatic() {
        automatic = false
        automaticButton.state = .off
        automaticTask?.cancel()
        automaticTask = nil
    }

    private func checkDeadline() {
        guard !closed else { return }
        if Date().timeIntervalSince(startedAt) >= 120 {
            stopAutomatic()
            if !capturing {
                statusLabel.stringValue = "已达到 120 秒上限，请完成长图或取消。"
            }
        }
        updateButtons()
    }

    private func updateButtons() {
        let withinLimits = stitcher.frameCount < 60 && Date().timeIntervalSince(startedAt) < 120
        nextButton.isEnabled = !capturing && withinLimits
        nextButton.title = capturing ? "正在截图…" : (region == nil ? "重新框选" : "下一屏")
        finishButton.isEnabled = stitcher.frameCount > 0 && !capturing
        automaticButton.isEnabled = region != nil && !capturing && withinLimits
    }

    @objc func finish() {
        guard !closed, !capturing, stitcher.frameCount > 0 else { return }
        do {
            let image = try stitcher.render()
            closed = true
            stopAutomatic()
            deadlineTimer?.invalidate()
            deadlineTimer = nil
            captureService.cancel()
            window?.close()
            window = nil
            onComplete?(image)
        } catch {
            statusLabel.stringValue = error.localizedDescription
        }
    }

    @objc func cancel() {
        guard !closed else { return }
        closed = true
        capturing = false
        stopAutomatic()
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        captureService.cancel()
        window?.close()
        window = nil
        onCancel?()
    }

    func windowWillClose(_ notification: Notification) {
        if !closed { cancel() }
    }
}
