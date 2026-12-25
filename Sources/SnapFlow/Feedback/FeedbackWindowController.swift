import AppKit

@MainActor
final class FeedbackWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    let noteField = NSTextField()
    let previewTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 580, height: 330))
    let copyButton = NSButton(title: "复制全部反馈信息", target: nil, action: nil)
    let statusLabel = NSTextField(wrappingLabelWithString: "尚未写入剪贴板")

    init(userNote: String = "") {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = "问题反馈 · SnapFlow"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 480)
        super.init(window: window)
        window.delegate = self
        buildUI(initialNote: userNote)
        refreshPreview()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func buildUI(initialNote: String) {
        guard let content = window?.contentView else { return }
        noteField.placeholderString = "用一句话描述你遇到的问题（可选）"
        noteField.stringValue = initialNote
        noteField.target = self
        noteField.action = #selector(noteChanged)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        previewTextView.isEditable = true
        previewTextView.isSelectable = true
        previewTextView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        previewTextView.frame = NSRect(x: 0, y: 0, width: 580, height: 330)
        scroll.documentView = previewTextView

        copyButton.target = self
        copyButton.action = #selector(copyAll)
        copyButton.bezelStyle = .rounded
        copyButton.bezelColor = .systemBlue
        copyButton.contentTintColor = .white

        let regenButton = NSButton(title: "重新生成预览", target: self, action: #selector(refreshPreview))
        regenButton.bezelStyle = .rounded
        let closeButton = NSButton(title: "关闭", target: self, action: #selector(closeWindow))
        closeButton.bezelStyle = .rounded

        let buttons = NSStackView(views: [copyButton, regenButton, closeButton])
        buttons.orientation = .horizontal
        buttons.spacing = 12

        let title = NSTextField(labelWithString: "核对以下信息（可修改）。不自动上传，不读取录音或文字稿内容。")
        title.font = NSFont.systemFont(ofSize: 12, weight: .medium)

        let stack = NSStackView(views: [title, noteField, scroll, buttons, statusLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            noteField.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 300)
        ])
        statusLabel.textColor = .secondaryLabelColor
    }

    @objc func noteChanged() {
        refreshPreview()
    }

    @objc func refreshPreview() {
        previewTextView.string = FeedbackInfoBuilder.makeLocalReport(
            keyConfigured: DeepSeekKeyStore.isConfigured(),
            userNote: noteField.stringValue
        )
    }

    @objc func copyAll() {
        let clean = FeedbackInfoBuilder.redactSecrets(previewTextView.string)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(clean, forType: .string)
        previewTextView.string = clean
        statusLabel.stringValue = "已复制！去微信按 Ctrl/Cmd+V 发给作者并附一张问题截图。"
        statusLabel.textColor = .systemGreen
    }

    @objc private func closeWindow() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
