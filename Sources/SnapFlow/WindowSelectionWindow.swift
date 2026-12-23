import AppKit
import ScreenCaptureKit

final class WindowSwitchPickerWindow: NSPanel, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSTextFieldDelegate {
    private struct Row {
        let candidate: CaptureWindowCandidate
        var thumbnail: NSImage?
    }

    private var allRows: [Row] = []
    private var filteredRows: [Row] = []
    private let tableView = NSTableView()
    private let searchField = NSSearchField()
    private let statusLabel = NSTextField(labelWithString: "")

    var onSwitchAndFrame: ((CaptureWindowCandidate) -> Void)?
    var onDirectCapture: ((CaptureWindowCandidate) -> Void)?
    var onCancelPicker: (() -> Void)?

    init(candidates: [CaptureWindowCandidate]) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        title = "SnapFlow 选择窗口截图"
        level = .floating
        collectionBehavior = [.fullScreenAuxiliary]
        isReleasedWhenClosed = false
        buildUI()
        allRows = candidates.map { Row(candidate: $0, thumbnail: nil) }
        applyFilter("")
        loadThumbnailsAsync()
    }

    override var canBecomeKey: Bool { true }

    private func buildUI() {
        guard let content = contentView else { return }

        let titleLabel = NSTextField(labelWithString: "选择要截取的窗口（在其他桌面也能选，自动切过去）")
        titleLabel.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(titleLabel)

        searchField.placeholderString = "搜索应用名或窗口标题，例如：微信"
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchFieldSubmitted(_:))
        searchField.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(searchField)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("window"))
        column.width = 720
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 62
        tableView.dataSource = self
        tableView.delegate = self
        tableView.allowsMultipleSelection = false
        tableView.selectionHighlightStyle = .regular
        tableView.target = self
        tableView.action = #selector(tableClicked(_:))
        tableView.doubleAction = #selector(tableDoubleClicked(_:))

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .controlBackgroundColor
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scrollView)

        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 2
        statusLabel.stringValue = "双击或 Enter：自动切到该窗口所在桌面并框选（可微调）；也可点「直接截整窗」立即出图。Esc 取消。"
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(statusLabel)

        let cancelButton = NSButton(title: "取消", target: self, action: #selector(cancelClicked(_:)))
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(cancelButton)

        let directButton = NSButton(title: "直接截整窗 ⌘↩", target: self, action: #selector(directClicked(_:)))
        directButton.bezelStyle = .rounded
        directButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(directButton)

        let switchButton = NSButton(title: "切到该窗口并框选", target: self, action: #selector(switchClicked(_:)))
        switchButton.bezelStyle = .rounded
        switchButton.keyEquivalent = "\r"
        switchButton.bezelColor = .systemBlue
        switchButton.contentTintColor = .white
        switchButton.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(switchButton)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            titleLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            searchField.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            searchField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            searchField.widthAnchor.constraint(equalToConstant: 300),

            scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),

            statusLabel.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 10),
            statusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),

            cancelButton.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 10),
            cancelButton.trailingAnchor.constraint(equalTo: directButton.leadingAnchor, constant: -10),
            directButton.centerYAnchor.constraint(equalTo: cancelButton.centerYAnchor),
            directButton.trailingAnchor.constraint(equalTo: switchButton.leadingAnchor, constant: -10),
            switchButton.centerYAnchor.constraint(equalTo: cancelButton.centerYAnchor),
            switchButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            switchButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14)
        ])
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        center()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(tableView)
    }

    func reloadCandidates(_ candidates: [CaptureWindowCandidate]) {
        allRows = candidates.map { cand in
            Row(candidate: cand, thumbnail: allRows.first(where: { $0.candidate.windowID == cand.windowID })?.thumbnail)
        }
        applyFilter(searchField.stringValue)
    }

    private func applyFilter(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            filteredRows = allRows
        } else {
            filteredRows = allRows.filter {
                $0.candidate.appName.lowercased().contains(q) || $0.candidate.title.lowercased().contains(q)
            }
        }
        tableView.reloadData()
        let preferred = filteredRows.firstIndex(where: { $0.candidate.appName.contains("微信") || $0.candidate.title.contains("微信") }) ?? (filteredRows.isEmpty ? nil : 0)
        if let preferred {
            tableView.selectRowIndexes(IndexSet(integer: preferred), byExtendingSelection: false)
        }
        statusLabel.stringValue = "共 \(filteredRows.count) 个候选窗口。双击或 Enter 切到该窗口并框选；点「直接截整窗」或按 ⌘Enter 立即截下整窗。"
    }

    private func selectedCandidate() -> CaptureWindowCandidate? {
        let r = tableView.selectedRow
        guard r >= 0, r < filteredRows.count else { return nil }
        return filteredRows[r].candidate
    }

    private func loadThumbnailsAsync() {
        let onScreenIDs = allRows.map { $0.candidate }
        Task { [weak self] in
            let thumbs = await WindowThumbnailLoader.captureThumbnails(for: onScreenIDs)
            guard let self, self.isVisible else { return }
            for (id, img) in thumbs {
                if let idx = self.allRows.firstIndex(where: { $0.candidate.windowID == id }) {
                    self.allRows[idx].thumbnail = img
                }
            }
            self.tableView.reloadData()
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filteredRows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cellID = NSUserInterfaceItemIdentifier("WindowRowCell")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: 720, height: 60))
            cell.identifier = cellID
            let iconView = NSImageView(frame: NSRect(x: 10, y: 7, width: 78, height: 48))
            iconView.imageScaling = .scaleProportionallyUpOrDown
            iconView.wantsLayer = true
            iconView.layer?.cornerRadius = 5
            iconView.layer?.masksToBounds = true
            iconView.layer?.borderWidth = 1
            iconView.layer?.borderColor = NSColor.separatorColor.cgColor
            iconView.identifier = NSUserInterfaceItemIdentifier("icon")

            let titleField = NSTextField(labelWithString: "")
            titleField.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            titleField.lineBreakMode = .byTruncatingMiddle
            titleField.frame = NSRect(x: 98, y: 32, width: 605, height: 20)

            let subField = NSTextField(labelWithString: "")
            subField.font = NSFont.systemFont(ofSize: 11.5)
            subField.textColor = .secondaryLabelColor
            subField.lineBreakMode = .byTruncatingTail
            subField.frame = NSRect(x: 98, y: 11, width: 605, height: 18)

            cell.addSubview(iconView)
            cell.addSubview(titleField)
            cell.addSubview(subField)
            cell.imageView = iconView
            cell.textField = titleField
        }
        guard row >= 0, row < filteredRows.count else { return cell }
        let item = filteredRows[row]
        let cand = item.candidate
        cell.imageView?.image = item.thumbnail ?? Self.appIcon(for: cand)
        if cand.title.isEmpty || cand.title == cand.appName {
            cell.textField?.stringValue = cand.appName
        } else {
            cell.textField?.stringValue = "\(cand.appName)  —  \(cand.title)"
        }
        let sizeStr = "\(Int(cand.cgFrame.width))×\(Int(cand.cgFrame.height))"
        let stateStr = cand.isOnScreen ? "当前桌面可见" : "需自动切换到该窗口桌面/置前"
        cell.subviews.compactMap { $0 as? NSTextField }.dropFirst().first?.stringValue = "\(sizeStr) · \(stateStr)"
        return cell
    }

    private static func appIcon(for candidate: CaptureWindowCandidate) -> NSImage? {
        if let bundleID = candidate.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSImage(systemSymbolName: "app.window", accessibilityDescription: "窗口")
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSSearchField, field === searchField else { return }
        applyFilter(field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            makeFirstResponder(tableView)
            if !filteredRows.isEmpty, tableView.selectedRow < 0 {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return true
        }
        return false
    }

    @objc private func searchFieldSubmitted(_ sender: Any?) {
        switchAndFrame()
    }

    @objc private func tableClicked(_ sender: Any?) {}

    @objc private func tableDoubleClicked(_ sender: Any?) {
        switchAndFrame()
    }

    @objc private func cancelClicked(_ sender: Any?) { cancel() }
    @objc private func switchClicked(_ sender: Any?) { switchAndFrame() }
    @objc private func directClicked(_ sender: Any?) { directCapture() }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53:
            cancel()
        case 36, 76:
            if event.modifierFlags.contains(.command) {
                directCapture()
            } else {
                switchAndFrame()
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        cancel()
    }

    private func switchAndFrame() {
        guard let cand = selectedCandidate() else {
            statusLabel.stringValue = "请先选择一个窗口（可先在右上角输入「微信」搜索）。"
            return
        }
        let cb = onSwitchAndFrame
        close()
        cb?(cand)
    }

    private func directCapture() {
        guard let cand = selectedCandidate() else {
            statusLabel.stringValue = "请先选择一个窗口。"
            return
        }
        let cb = onDirectCapture
        close()
        cb?(cand)
    }

    private func cancel() {
        let cb = onCancelPicker
        close()
        cb?()
    }
}

enum WindowThumbnailLoader {
    static func captureThumbnails(for candidates: [CaptureWindowCandidate], maxPixelWidth: Int = 180, maxPixelHeight: Int = 120) async -> [UInt32: NSImage] {
        var result: [UInt32: NSImage] = [:]
        guard let scContent = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return result }
        let scByID = Dictionary(uniqueKeysWithValues: scContent.windows.map { ($0.windowID, $0) })
        let onScreenIDs = candidates.filter { $0.isOnScreen }.map { $0.windowID }
        for id in onScreenIDs.prefix(24) {
            guard let scWin = scByID[id] else { continue }
            let f = scWin.frame
            let scale = min(Double(maxPixelWidth) / max(1, f.width), Double(maxPixelHeight) / max(1, f.height))
            guard scale > 0 else { continue }
            let cfg = SCStreamConfiguration()
            cfg.width = max(32, Int((f.width * scale).rounded()))
            cfg.height = max(24, Int((f.height * scale).rounded()))
            cfg.showsCursor = false
            cfg.queueDepth = 1
            let filter = SCContentFilter(desktopIndependentWindow: scWin)
            if let cg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) {
                result[id] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
        }
        return result
    }
}
