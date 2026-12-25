import AppKit

@MainActor
final class TranscriptionSettingsWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    let keyField = NSSecureTextField()
    let statusLabel = NSTextField(labelWithString: "")
    let resultLabel = NSTextField(wrappingLabelWithString: "")

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false
        )
        window.title = "语音转写设置"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        installContent()
        refreshStatus()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func installContent() {
        keyField.placeholderString = "粘贴 DeepSeek API Key（sk-...）"
        let saveButton = NSButton(title: "保存到钥匙串", target: self, action: #selector(saveKey))
        saveButton.bezelStyle = .rounded
        saveButton.bezelColor = .systemBlue
        saveButton.contentTintColor = .white
        saveButton.keyEquivalent = "\r"
        let clearButton = NSButton(title: "清除 Key", target: self, action: #selector(clearKey))
        clearButton.bezelStyle = .rounded
        let linkButton = NSButton(title: "打开 DeepSeek 开放平台", target: self, action: #selector(openPlatform))
        linkButton.bezelStyle = .inline

        let detail = NSTextField(wrappingLabelWithString: "Key 只保存在 macOS 钥匙串（Keychain），不写入明文配置文件或日志。语音转写只在你每次确认后把音频段上传到 DeepSeek 官方 api.deepseek.com（参考价 0.78 元/小时，以官网实时价格与账单为准）。可在 platform.deepseek.com 获取或充值 Key。")
        detail.font = NSFont.systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor

        let row = NSStackView(views: [saveButton, clearButton, linkButton])
        row.orientation = .horizontal
        row.spacing = 12

        let stack = NSStackView(views: [statusLabel, keyField, row, resultLabel, detail])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 22, bottom: 22, right: 22)
        stack.translatesAutoresizingMaskIntoConstraints = false
        window?.contentView?.addSubview(stack)
        if let content = window?.contentView {
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                stack.topAnchor.constraint(equalTo: content.topAnchor),
                keyField.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -44)
            ])
        }
        resultLabel.textColor = .systemGreen
    }

    func refreshStatus() {
        statusLabel.stringValue = "当前状态：" + (DeepSeekKeyStore.isConfigured() ? "已配置（Key 已存于钥匙串）" : "未配置")
    }

    @objc func saveKey() {
        do {
            try DeepSeekKeyStore.save(keyField.stringValue)
            keyField.stringValue = ""
            refreshStatus()
            resultLabel.stringValue = "已保存到 macOS 钥匙串。"
        } catch {
            RuntimeErrorLog.record(error)
            resultLabel.stringValue = error.localizedDescription
        }
    }

    @objc func clearKey() {
        do {
            try DeepSeekKeyStore.clear()
            keyField.stringValue = ""
            refreshStatus()
            resultLabel.stringValue = "已从钥匙串清除 DeepSeek Key。"
        } catch {
            resultLabel.stringValue = error.localizedDescription
        }
    }

    @objc private func openPlatform() {
        if let url = URL(string: "https://platform.deepseek.com/api_keys") {
            NSWorkspace.shared.open(url)
        }
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
