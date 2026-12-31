import AppKit
import Carbon
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let captureService = CaptureService()
    private let quickAccess = QuickAccessController()
    private let hotKeys = HotKeyService()
    private var statusItem: NSStatusItem?
    private lazy var history = HistoryWindowController()
    private var welcome: WelcomeWindowController?
    private var editors: [EditorWindowController] = []
    private var pins: [PinWindowController] = []
    private var recording: RecordingWindowController?
    private lazy var recordingCoordinator = RecordingSessionCoordinator()
    private var scrolling: ScrollCaptureController?
    private var dockIconMenuItem: NSMenuItem?
    private let dockIconDefaultsKey = "snapflow.showDockIcon"
    private var previewCardMenuItem: NSMenuItem?
    private let showPreviewCardDefaultsKey = "snapflowShowPreviewCardAfterCapture"
    private var previousFrontmostApp: NSRunningApplication?

    private var isDiagnosticLaunch: Bool {
        CommandLine.arguments.dropFirst().contains { $0.hasPrefix("--") && $0 != "--welcome" }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMainMenu()
        configureCapture()
        configureMenuBar()
        applyDockIconPreference()
        recordingCoordinator.onShowError = { [weak self] error in self?.showError(error) }
        if !isDiagnosticLaunch {
            NonSelfFrontmostTracker.shared.start()
        }
        if !isDiagnosticLaunch {
            registerHotKeys()
        }
        if !isDiagnosticLaunch || CommandLine.arguments.contains("--welcome") {
            showWelcome()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeys.invalidate()
    }

    func application(_ application: NSApplication, openFile filename: String) -> Bool {
        guard !isDiagnosticLaunch else { return false }
        open(url: URL(fileURLWithPath: filename))
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWelcome() }
        return true
    }

    func openEditor(item: CaptureItem, restoreFocusApp: NSRunningApplication? = nil) {
        do {
            let editor = try EditorWindowController(item: item)
            editor.restoreFocusApp = restoreFocusApp
            editors.append(editor)
            editor.onClose = { [weak self, weak editor] in
                guard let editor else { return }
                self?.editors.removeAll { $0 === editor }
            }
            editor.present()
        } catch {
            showError(error)
        }
    }

    func pin(item: CaptureItem) {
        let pin = PinWindowController(item: item)
        pins.append(pin)
        pin.onClose = { [weak self, weak pin] in
            guard let pin else { return }
            self?.pins.removeAll { $0 === pin }
        }
        pin.present()
    }

    func showHistory() {
        history.onEdit = { [weak self] in self?.openEditor(item: $0) }
        history.onPin = { [weak self] in self?.pin(item: $0) }
        history.onSample = { [weak self] in self?.openSample() }
        history.present()
    }

    func openSample() {
        do {
            let item = try CaptureStore.shared.save(image: SampleFactory.makeImage(), source: .sample)
            quickAccess.show(item: item)
            openEditor(item: item)
        } catch {
            showError(error)
        }
    }

    private func configureCapture() {
        captureService.onCapture = { [weak self] result in
            self?.handleCaptureResult(result)
        }
        captureService.onFailure = { [weak self] in self?.showError($0) }
        captureService.onCancel = { [weak self] in
            guard let self else { return }
            self.quickAccess.close()
            self.restoreFocusToPreviousApp()
        }
        captureService.onScrollCapture = { [weak self] rect, displayID in
            self?.startScrolling(region: rect, displayID: displayID)
        }
        quickAccess.onEdit = { [weak self] in self?.openEditor(item: $0) }
        quickAccess.onPin = { [weak self] in self?.pin(item: $0) }
    }

    private func notePreviousApp() {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        } else if previousFrontmostApp == nil || previousFrontmostApp?.isTerminated == true,
                  let pid = NonSelfFrontmostTracker.shared.lastFrontmostPID,
                  pid != ProcessInfo.processInfo.processIdentifier,
                  let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
            previousFrontmostApp = app
        }
    }

    private func restoreFocusToPreviousApp() {
        if let app = previousFrontmostApp, !app.isTerminated, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            app.activate(options: [])
            return
        }
        if let pid = NonSelfFrontmostTracker.shared.lastFrontmostPID,
           pid != ProcessInfo.processInfo.processIdentifier,
           let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
            previousFrontmostApp = app
            app.activate(options: [])
        }
    }

    private func handleCaptureResult(_ result: CaptureResult) {
        let savedItem = try? CaptureStore.shared.save(image: result.image, source: result.source)
        switch result.actionKind {
        case .copyImage:
            let copied = CaptureStore.shared.copyImageToPasteboard(result.image)
            if UserDefaults.standard.bool(forKey: showPreviewCardDefaultsKey), let savedItem {
                quickAccess.show(item: savedItem)
            } else {
                quickAccess.close()
                restoreFocusToPreviousApp()
            }
            if copied {
                CopyToastController.shared.show("已复制图片，可直接 Cmd+V 粘贴", duration: 1.6)
            }
        case .ocrText:
            quickAccess.close()
            runOCRAndCopy(image: result.image)
        case .annotate:
            quickAccess.close()
            CaptureStore.shared.copyImageToPasteboard(result.image)
            guard let savedItem else {
                restoreFocusToPreviousApp()
                CopyToastController.shared.show("原图已复制（历史保存失败，未打开编辑器）", duration: 1.8)
                return
            }
            openEditor(item: savedItem, restoreFocusApp: previousFrontmostApp)
        }
    }

    private func runOCRAndCopy(image: NSImage) {
        restoreFocusToPreviousApp()
        CopyToastController.shared.show("正在本机识别文字…", duration: 2.0)
        Task { @MainActor [weak self] in
            do {
                let text = try await OCRService.recognize(image: image)
                let cleaned = OCRService.cleanOCRText(text).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty, OCRService.copyText(cleaned) else {
                    self?.copyImageFallback(image, message: "未识别到清晰文字，已改为复制图片（可直接粘贴）")
                    return
                }
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                    self?.restoreFocusToPreviousApp()
                }
                CopyToastController.shared.show("已提取并复制 \(cleaned.count) 个字，可直接粘贴", duration: 1.6)
            } catch {
                RuntimeErrorLog.record(error)
                self?.copyImageFallback(image, message: "未识别到清晰文字，已改为复制图片（可直接粘贴）")
            }
        }
    }

    private func copyImageFallback(_ image: NSImage, message: String) {
        CaptureStore.shared.copyImageToPasteboard(image)
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            restoreFocusToPreviousApp()
        }
        CopyToastController.shared.show(message, duration: 1.8)
    }

    private func configureMenuBar() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.statusItem = statusItem
        statusItem.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "瞬图")
        statusItem.button?.toolTip = "瞬图 SnapFlow"

        let menu = NSMenu()
        menu.addItem(menuItem("区域截图  ⌃⌥S", action: #selector(captureArea), key: ""))
        menu.addItem(menuItem("截图提取文字", action: #selector(captureAreaForOCR), key: ""))
        let previewItem = menuItem("截图后显示预览卡片", action: #selector(togglePreviewCard), key: "")
        previewItem.keyEquivalent = ""
        previewItem.state = UserDefaults.standard.bool(forKey: showPreviewCardDefaultsKey) ? .on : .off
        previewCardMenuItem = previewItem
        menu.addItem(previewItem)
        menu.addItem(menuItem("全屏截图  ⌃⌥F", action: #selector(captureFullscreen), key: ""))
        menu.addItem(menuItem("窗口截图  ⌃⌥W", action: #selector(captureWindow), key: ""))
        menu.addItem(menuItem("打开剪贴板图片", action: #selector(openClipboard), key: "4"))
        menu.addItem(menuItem("剪贴板表格出分带图", action: #selector(tableFromClipboardBanded), key: "5"))
        menu.addItem(menuItem("剪贴板表格出整宽图", action: #selector(tableFromClipboardFull), key: ""))
        let recordItem = menuItem("录制视频…  ⌃⌥R", action: #selector(recordScreen), key: "")
        recordItem.keyEquivalent = ""
        menu.addItem(recordItem)
        menu.addItem(menuItem("纯净画面录制（框住视频去边框）…", action: #selector(recordPureVideoArea), key: ""))
        menu.addItem(menuItem("重录上次画面区域", action: #selector(repeatLastRecordingArea), key: ""))
        let stopItem = menuItem("■ 停止并保存当前录制  ⌃⌥R", action: #selector(stopActiveRecording), key: "")
        stopItem.keyEquivalent = ""
        menu.addItem(stopItem)
        menu.addItem(menuItem("高级录制参数（GIF / 帧率）…", action: #selector(recordAdvancedSettings), key: ""))
        menu.addItem(menuItem("已有视频转文字稿…", action: #selector(openExistingVideoTranscript), key: ""))
        menu.addItem(menuItem("语音转写设置…", action: #selector(openTranscriptionSettings), key: ""))
        menu.addItem(menuItem("滚动截图…", action: #selector(captureScrolling), key: ""))
        menu.addItem(.separator())
        menu.addItem(menuItem("截图历史", action: #selector(showHistoryAction), key: ""))
        menu.addItem(menuItem("打开图片 / 视频 / 项目…", action: #selector(openFilePanel), key: ""))
        menu.addItem(menuItem("使用示例图", action: #selector(openSampleAction), key: ""))
        menu.addItem(.separator())
        menu.addItem(menuItem("使用指南", action: #selector(showWelcomeAction), key: ""))
        menu.addItem(menuItem("问题反馈", action: #selector(openFeedback), key: ""))
        let dockItem = menuItem("在程序坞显示图标", action: #selector(toggleDockIcon), key: "")
        dockItem.keyEquivalent = ""
        dockItem.state = (UserDefaults.standard.object(forKey: dockIconDefaultsKey) as? Bool ?? true) ? .on : .off
        menu.addItem(dockItem)
        dockIconMenuItem = dockItem
        menu.addItem(menuItem("屏幕录制权限设置…", action: #selector(openCaptureSettings), key: ""))
        menu.addItem(.separator())
        menu.addItem(menuItem("退出瞬图", action: #selector(quit), key: "q"))
        statusItem.menu = menu
    }

    private func configureMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "瞬图 SnapFlow")
        appMenuItem.submenu = appMenu
        let aboutItem = NSMenuItem(title: "关于瞬图 SnapFlow", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        aboutItem.target = NSApp
        appMenu.addItem(aboutItem)
        appMenu.addItem(.separator())
        let hideItem = NSMenuItem(title: "隐藏瞬图", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        hideItem.target = NSApp
        appMenu.addItem(hideItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出瞬图", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quitItem.target = NSApp
        appMenu.addItem(quitItem)

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenuItem.submenu = editMenu
        editMenu.addItem(editItem("撤销", selector: "undo:", key: "z", modifiers: [.command]))
        editMenu.addItem(editItem("重做", selector: "redo:", key: "z", modifiers: [.command, .shift]))
        editMenu.addItem(.separator())
        editMenu.addItem(editItem("剪切", selector: "cut:", key: "x", modifiers: [.command]))
        editMenu.addItem(editItem("拷贝", selector: "copy:", key: "c", modifiers: [.command]))
        editMenu.addItem(editItem("粘贴", selector: "paste:", key: "v", modifiers: [.command]))
        editMenu.addItem(editItem("全选", selector: "selectAll:", key: "a", modifiers: [.command]))

        let recordMenuItem = NSMenuItem()
        mainMenu.addItem(recordMenuItem)
        let recordMenu = NSMenu(title: "录制")
        recordMenuItem.submenu = recordMenu
        recordMenu.addItem(menuItem("录制视频…", action: #selector(recordScreen), key: ""))
        recordMenu.addItem(menuItem("高级录制参数（GIF / 帧率）…", action: #selector(recordAdvancedSettings), key: ""))
        recordMenu.addItem(menuItem("已有视频转文字稿…", action: #selector(openExistingVideoTranscript), key: ""))
        recordMenu.addItem(.separator())
        recordMenu.addItem(menuItem("语音转写设置…", action: #selector(openTranscriptionSettings), key: ""))
        recordMenu.addItem(menuItem("问题反馈", action: #selector(openFeedback), key: ""))

        NSApp.mainMenu = mainMenu
    }

    private func editItem(_ title: String, selector: String, key: String, modifiers: NSEvent.ModifierFlags) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    @objc private func toggleDockIcon() {
        let current = UserDefaults.standard.object(forKey: dockIconDefaultsKey) as? Bool ?? true
        UserDefaults.standard.set(!current, forKey: dockIconDefaultsKey)
        applyDockIconPreference()
    }

    private func applyDockIconPreference() {
        let showDockIcon = UserDefaults.standard.object(forKey: dockIconDefaultsKey) as? Bool ?? true
        let interactiveCapture = CommandLine.arguments.contains("--capture-area") || CommandLine.arguments.contains("--capture-window")
        if isDiagnosticLaunch && !interactiveCapture {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(showDockIcon ? .regular : .accessory)
        }
        dockIconMenuItem?.state = showDockIcon ? .on : .off
    }

    @objc private func recordPureVideoArea() {
        var cfg = RecordingSessionConfig()
        cfg.audioMode = .system
        recordingCoordinator.beginAreaSelection(config: cfg)
    }

    @objc private func repeatLastRecordingArea() {
        var cfg = RecordingSessionConfig()
        cfg.audioMode = .system
        recordingCoordinator.startLastAreaOrPick(config: cfg)
    }

    @objc private func stopActiveRecording() {
        recordingCoordinator.stopAndSave()
    }

    private func menuItem(_ title: String, action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if !key.isEmpty, key != "q" {
            item.keyEquivalent = ""
            item.title = "\(title)  ⌃⌥\(key)"
        }
        return item
    }

    private func registerHotKeys() {
        let modifiers = UInt32(controlKey | optionKey)
        var failed: [String] = []
        func register(_ id: UInt32, _ keyCode: UInt32, _ title: String, handler: @escaping () -> Void) {
            guard !hotKeys.register(id: id, keyCode: keyCode, modifiers: modifiers, handler: handler) else { return }
            failed.append(title)
            if let item = statusItem?.menu?.items.first(where: { $0.title.hasPrefix(title) }) {
                item.title = "\(title)（快捷键注册失败，请使用菜单）"
            }
        }
        register(1, UInt32(kVK_ANSI_1), "区域截图") { [weak self] in self?.captureArea() }
        register(2, UInt32(kVK_ANSI_2), "全屏截图") { [weak self] in self?.captureFullscreen() }
        register(3, UInt32(kVK_ANSI_3), "窗口截图") { [weak self] in self?.captureWindow() }
        register(4, UInt32(kVK_ANSI_4), "打开剪贴板图片") { [weak self] in self?.openClipboard() }
        register(5, UInt32(kVK_ANSI_5), "剪贴板表格出分带图") { [weak self] in self?.tableFromClipboardBanded() }
        register(11, UInt32(kVK_ANSI_S), "区域截图") { [weak self] in self?.captureArea() }
        register(12, UInt32(kVK_ANSI_F), "全屏截图") { [weak self] in self?.captureFullscreen() }
        register(13, UInt32(kVK_ANSI_W), "窗口截图") { [weak self] in self?.captureWindow() }
        register(6, UInt32(kVK_ANSI_R), "录制视频…") { [weak self] in self?.recordingCoordinator.toggleFromHotKey() }
        if !failed.isEmpty {
            showError(CaptureError.captureFailed("这些全局快捷键未能注册：\(failed.joined(separator: "、"))。请改用菜单栏，或检查快捷键冲突。"))
        }
    }

    @objc private func captureArea() {
        notePreviousApp()
        quickAccess.close()
        captureService.captureArea()
    }
    @objc private func captureAreaForOCR() {
        notePreviousApp()
        quickAccess.close()
        captureService.captureArea(preferScrollCapture: false, preferredAction: .ocrText)
    }
    @objc private func togglePreviewCard() {
        let next = !UserDefaults.standard.bool(forKey: showPreviewCardDefaultsKey)
        UserDefaults.standard.set(next, forKey: showPreviewCardDefaultsKey)
        previewCardMenuItem?.state = next ? .on : .off
        if !next { quickAccess.close() }
    }
    @objc private func captureFullscreen() {
        notePreviousApp()
        quickAccess.close()
        captureService.captureFullscreen()
    }
    @objc private func captureWindow() {
        notePreviousApp()
        quickAccess.close()
        captureService.captureWindow()
    }
    @objc private func showHistoryAction() { showHistory() }
    @objc private func recordScreen() {
        quickAccess.close()
        recordingCoordinator.presentPicker()
    }

    @objc private func recordAdvancedSettings() {
        quickAccess.close()
        if let recording {
            recording.present()
            return
        }
        let controller = RecordingWindowController()
        controller.onClose = { [weak self] in self?.recording = nil }
        recording = controller
        controller.present()
    }

    @objc private func openExistingVideoTranscript() {
        quickAccess.close()
        recordingCoordinator.presentOpenPanelForExistingVideo()
    }

    @objc private func openTranscriptionSettings() {
        recordingCoordinator.presentTranscriptionSettings()
    }

    @objc private func openFeedback() {
        recordingCoordinator.presentFeedback()
    }

    func diagnosticMenuTitles() -> [String] {
        statusItem?.menu?.items.map(\.title) ?? []
    }

    func diagnosticShowPickerForSmoke(activate: Bool = false) -> RecordingPickerWindowController {
        recordingCoordinator.presentPicker(activate: activate)
        return NSApp.windows.compactMap { $0.windowController as? RecordingPickerWindowController }.first!
    }

    func diagnosticToggleRecordForSmoke() {
        recordingCoordinator.toggleFromHotKey()
    }

    func diagnosticCoordinatorForSmoke() -> RecordingSessionCoordinator {
        recordingCoordinator
    }
    @objc func captureScrolling() {
        startScrolling()
    }

    func captureScrollingForDiagnostic(region: CGRect, displayID: UInt32) {
        startScrolling(region: region, displayID: displayID)
    }

    private func startScrolling(region: CGRect? = nil, displayID: UInt32? = nil) {
        quickAccess.close()
        if scrolling != nil {
            return
        }
        let controller = ScrollCaptureController()
        controller.onComplete = { [weak self] image in
            guard let self else { return }
            self.scrolling = nil
            do {
                let item = try CaptureStore.shared.save(image: image, source: .scrolling)
                self.quickAccess.show(item: item)
            } catch {
                self.showError(error)
            }
        }
        controller.onCancel = { [weak self] in self?.scrolling = nil }
        controller.onFailure = { [weak self] error in
            guard let self else { return }
            self.scrolling = nil
            self.showError(error)
        }
        scrolling = controller
        controller.begin(region: region, displayID: displayID)
    }
    @objc private func openSampleAction() { openSample() }
    @objc private func showWelcomeAction() { showWelcome() }

    private func showWelcome() {
        if let welcome {
            welcome.present()
            return
        }
        let controller = WelcomeWindowController(
            onCapture: { [weak self] in
                self?.welcome?.close()
                self?.captureArea()
            },
            onSample: { [weak self] in
                self?.welcome?.close()
                self?.openSample()
            },
            onHistory: { [weak self] in
                self?.welcome?.close()
                self?.showHistory()
            },
            onCaptureOCR: { [weak self] in
                self?.welcome?.close()
                self?.captureAreaForOCR()
            },
            onRecord: { [weak self] in
                self?.welcome?.close()
                self?.recordScreen()
            },
            onTranscriptExisting: { [weak self] in
                self?.recordingCoordinator.presentOpenPanelForExistingVideo()
            },
            onSettings: { [weak self] in
                self?.recordingCoordinator.presentTranscriptionSettings()
            },
            onFeedback: { [weak self] in
                self?.recordingCoordinator.presentFeedback()
            }
        )
        welcome = controller
        controller.present()
    }

    @objc private func openClipboard() {
        if let images = NSPasteboard.general.readObjects(forClasses: [NSImage.self]) as? [NSImage], let image = images.first {
            importImage(image)
            return
        }
        if let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: nil) as? [NSURL],
           let url = urls.first as? URL,
           let image = NSImage(contentsOf: url) {
            importImage(image)
            return
        }
        if hasPotentialClipboardTable() {
            renderClipboardTable(layout: .banded)
            return
        }
        showError(CaptureError.captureFailed("剪贴板里没有可打开的图片，也没有识别到表格文本。"))
    }

    @objc private func tableFromClipboardBanded() {
        renderClipboardTable(layout: .banded)
    }

    @objc private func tableFromClipboardFull() {
        renderClipboardTable(layout: .full)
    }

    private func hasPotentialClipboardTable() -> Bool {
        let pb = NSPasteboard.general
        if let text = pb.string(forType: .string), TableGridParser.parseText(text) != nil {
            return true
        }
        if let html = pb.string(forType: .html), html.localizedCaseInsensitiveContains("<table") {
            return true
        }
        if let data = pb.data(forType: .html), let text = String(data: data, encoding: .utf8), text.localizedCaseInsensitiveContains("<table") {
            return true
        }
        return false
    }

    private func renderClipboardTable(layout: TableSnapshotLayout) {
        quickAccess.close()
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let model = try await ClipboardTableLoader().loadFromPasteboard()
                let renderer = TableSnapshotRenderer()
                let rendered = try await renderer.render(model: model, layout: layout)
                let item = try CaptureStore.shared.save(image: rendered.image, source: .clipboard)
                withExtendedLifetime(renderer) {}
                self.quickAccess.show(item: item)
            } catch {
                self.showError(error)
            }
        }
    }

    private func importImage(_ image: NSImage) {
        do {
            let item = try CaptureStore.shared.save(image: image, source: .clipboard)
            quickAccess.show(item: item)
        } catch {
            showError(error)
        }
    }

    @objc private func openFilePanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, UTType(filenameExtension: "snapflow") ?? .json, .mpeg4Movie, .quickTimeMovie]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url: url)
    }

    private func open(url: URL) {
        let lowerExt = url.pathExtension.lowercased()
        if lowerExt == "mp4" || lowerExt == "mov" || lowerExt == "m4v" {
            RecordingPlayerWindowController.present(url: url)
            return
        }
        do {
            if url.pathExtension.lowercased() == "snapflow" {
                let editor = try EditorWindowController(projectAt: url)
                editors.append(editor)
                editor.onClose = { [weak self, weak editor] in
                    guard let editor else { return }
                    self?.editors.removeAll { $0 === editor }
                }
                editor.present()
            } else if let loaded = NSImage(contentsOf: url),
                      let cgImage = loaded.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                let item = try CaptureStore.shared.save(image: image, source: .imported)
                openEditor(item: item)
            } else {
                throw CaptureError.captureFailed("无法打开这个文件。")
            }
        } catch {
            showError(error)
        }
    }

    @objc private func openCaptureSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }

    private func showError(_ error: Error) {
        RuntimeErrorLog.record(error)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "瞬图需要处理一个问题"
        alert.informativeText = error.localizedDescription
        if (error as? CaptureError) == .permissionRequired {
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "重试")
            alert.addButton(withTitle: "使用示例图")
            alert.addButton(withTitle: "取消")
            switch alert.runModal() {
            case .alertFirstButtonReturn: openCaptureSettings()
            case .alertSecondButtonReturn: captureService.retryLastOperation()
            case .alertThirdButtonReturn: openSample()
            default: break
            }
        } else {
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
