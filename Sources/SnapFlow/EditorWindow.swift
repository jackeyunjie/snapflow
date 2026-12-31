import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    let captureDocument: CaptureDocument
    var onClose: (() -> Void)?
    var restoreFocusApp: NSRunningApplication?
    private var keyMonitor: Any?
    private let sourceName: String

    init(item: CaptureItem) throws {
        guard let image = CaptureStore.shared.image(for: item) else {
            throw CaptureError.captureFailed("无法读取这张历史截图。")
        }
        captureDocument = CaptureDocument(image: image)
        sourceName = item.id
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "瞬图 · \(item.id)"
        window.minSize = NSSize(width: 960, height: 620)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        installContent()
    }

    init(projectAt url: URL) throws {
        captureDocument = try ProjectDocument.open(from: url)
        sourceName = url.lastPathComponent
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "瞬图 · \(url.lastPathComponent)"
        window.minSize = NSSize(width: 960, height: 620)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        installContent()
    }

    required init?(coder: NSCoder) { nil }

    private func installContent() {
        window?.delegate = self
        let view = EditorView(
            document: captureDocument,
            onExport: { [weak self] type in self?.export(type) },
            onSaveProject: { [weak self] in self?.saveProject() },
            onCopy: { [weak self] in self?.copyImage() },
            onCopyAndClose: { [weak self] in self?.copyAndClose() },
            onOCR: { [weak self] in self?.performOCR(copyForAI: false) },
            onCopyForAI: { [weak self] in self?.performOCR(copyForAI: true) }
        )
        window?.contentView = NSHostingView(rootView: view)
    }

    func present() {
        CaptureStore.shared.copyImageToPasteboard(captureDocument.image)
        installKeyMonitorIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        let targetApp = restoreFocusApp
        restoreFocusApp = nil
        onClose?()
        if let targetApp, !targetApp.isTerminated {
            targetApp.activate(options: [])
        }
    }

    private func installKeyMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window, window.isVisible, window.isKeyWindow, event.window === window else {
                return event
            }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            let textEditing = self.isTextEditing(in: window)
            if event.keyCode == 36 || event.keyCode == 76 {
                if flags == .command, !textEditing {
                    self.copyAndClose()
                    return nil
                }
                if flags.isEmpty, !textEditing, self.captureDocument.pendingCrop == nil {
                    self.copyAndClose()
                    return nil
                }
            }
            if event.keyCode == 53, flags.isEmpty, self.captureDocument.pendingCrop == nil {
                window.close()
                return nil
            }
            if event.keyCode == 8, flags == .command, !textEditing {
                self.copyAndClose()
                return nil
            }
            return event
        }
    }

    private func isTextEditing(in window: NSWindow) -> Bool {
        guard let responder = window.firstResponder else { return false }
        return responder is NSTextView || responder is NSTextField
    }

    private func copyImage() {
        let output = CaptureRenderer.render(document: captureDocument)
        let copied = CaptureStore.shared.copyImageToPasteboard(output)
        captureDocument.status = copied ? "已复制当前效果图" : "复制失败，请重试"
    }

    private func copyAndClose() {
        copyImage()
        window?.close()
    }

    private func export(_ type: EditorExportType) {
        let output = CaptureRenderer.render(document: captureDocument)
        let data = type == .png ? CaptureRenderer.pngData(for: output) : CaptureRenderer.jpegData(for: output)
        guard let data else {
            captureDocument.status = "导出编码失败"
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = sourceName.replacingOccurrences(of: ".snapflow", with: "").replacingOccurrences(of: ".png", with: "") + ".\(type.fileExtension)"
        panel.allowedContentTypes = [type == .png ? .png : .jpeg]
        panel.canCreateDirectories = true
        if let override = ProcessInfo.processInfo.environment["SNAPFLOW_HOME"] {
            panel.directoryURL = URL(fileURLWithPath: override, isDirectory: true)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            captureDocument.status = "已导出 \(url.lastPathComponent)"
        } catch {
            captureDocument.status = error.localizedDescription
        }
    }

    private func saveProject() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = sourceName.replacingOccurrences(of: ".png", with: "").replacingOccurrences(of: ".snapflow", with: "") + ".snapflow"
        panel.allowedContentTypes = [UTType(filenameExtension: "snapflow") ?? .json]
        panel.canCreateDirectories = true
        if let override = ProcessInfo.processInfo.environment["SNAPFLOW_HOME"] {
            panel.directoryURL = URL(fileURLWithPath: override, isDirectory: true)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ProjectDocument.save(document: captureDocument, to: url)
            captureDocument.status = "可编辑项目已保存"
        } catch {
            captureDocument.status = error.localizedDescription
        }
    }

    private func performOCR(copyForAI: Bool) {
        let output = CaptureRenderer.render(document: captureDocument)
        captureDocument.status = "正在本机识别…"
        Task { @MainActor in
            do {
                let text = try await OCRService.recognize(image: output)
                if copyForAI {
                    captureDocument.status = OCRService.copyForAI(image: output, text: text)
                        ? "已复制图片与 OCR 文本，可直接交给 AI"
                        : "复制失败，请重试"
                } else {
                    captureDocument.status = OCRService.copyText(text)
                        ? "OCR 文本已复制"
                        : "复制失败，请重试"
                }
            } catch {
                captureDocument.status = error.localizedDescription
            }
        }
    }
}

enum EditorExportType {
    case png
    case jpeg

    var fileExtension: String { self == .png ? "png" : "jpg" }
}

private struct EditorView: View {
    @ObservedObject var document: CaptureDocument
    let onExport: (EditorExportType) -> Void
    let onSaveProject: () -> Void
    let onCopy: () -> Void
    let onCopyAndClose: () -> Void
    let onOCR: () -> Void
    let onCopyForAI: () -> Void

    @State private var tool: AnnotationKind = .arrow
    @State private var color = Color(red: 0.98, green: 0.22, blue: 0.28)
    @State private var lineWidth = 5.0
    @State private var editingAnnotation: Annotation?
    @FocusState private var canvasFocused: Bool

    private let tools: [AnnotationKind] = [.select, .arrow, .rectangle, .ellipse, .text, .counter, .highlighter, .pencil, .pixelate, .crop]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tools, id: \.self) { item in
                        Button(item.title) {
                            tool = item
                            if item != .crop { document.pendingCrop = nil }
                        }
                        .buttonStyle(.bordered)
                        .tint(tool == item ? .accentColor : .secondary)
                        .background(tool == item ? Color.accentColor.opacity(0.14) : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .accessibilityHint(item == .select ? "选中标注后用方向键移动，Shift 加速" : "切换到\(item.title)工具")
                    }
                    Divider().frame(height: 24)
                    Button("撤销") { document.undo() }.disabled(!document.canUndo)
                    Button("重做") { document.redo() }.disabled(!document.canRedo)
                    Button("删除") { document.deleteSelected() }.disabled(document.selectedAnnotationID == nil)
                }
                .padding(12)
            }
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            HStack(spacing: 0) {
                AnnotationCanvasRepresentable(
                    document: document,
                    tool: tool,
                    color: NSColor(color),
                    lineWidth: lineWidth,
                    onEditText: { id in
                        editingAnnotation = document.annotations.first(where: { $0.id == id })
                    }
                )
                .focusable()
                .focused($canvasFocused)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)

                Divider()

                inspector
                    .frame(width: 232)
                    .background(Color(nsColor: .controlBackgroundColor))
            }

            Divider()

            HStack(spacing: 10) {
                Text(document.status.isEmpty ? "原图已复制保底 · Return 复制并关闭 · Esc 关闭保留保底图" : document.status)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("完成并复制 (Return)", action: onCopyAndClose)
                    .buttonStyle(.borderedProminent)
                    .help("复制当前效果图并关闭编辑器（快捷键 Return / Cmd+Return；未选中文字时 Cmd+C 同效）")
                Button("OCR", action: onOCR)
                Button("复制给 AI", action: onCopyForAI)
                Button("保存项目", action: onSaveProject)
                Menu("导出") {
                    Button("PNG", action: { onExport(.png) })
                    Button("JPEG", action: { onExport(.jpeg) })
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(12)
        }
        .frame(minWidth: 960, minHeight: 620)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard tool == .select else { return .ignored }
            let step: Double = press.modifiers.contains(.shift) ? 10 : 1
            let delta: CGPoint
            switch press.key {
            case .leftArrow: delta = CGPoint(x: -step, y: 0)
            case .rightArrow: delta = CGPoint(x: step, y: 0)
            case .upArrow: delta = CGPoint(x: 0, y: step)
            case .downArrow: delta = CGPoint(x: 0, y: -step)
            default: return .ignored
            }
            return document.moveSelected(by: delta) ? .handled : .ignored
        }
        .sheet(item: $editingAnnotation) { annotation in
            TextEditSheet(annotation: annotation) { text in
                document.checkpoint()
                if let index = document.annotations.firstIndex(where: { $0.id == annotation.id }) {
                    document.annotations[index].text = text.isEmpty ? "文字" : text
                }
                editingAnnotation = nil
            }
        }
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("画面样式")
                    .font(.system(size: 17, weight: .bold))

                Picker("背景", selection: Binding(
                    get: { document.style.background },
                    set: { value in
                        document.checkpoint()
                        document.style.background = value
                    }
                )) {
                    ForEach(BackgroundPreset.allCases, id: \.self) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.menu)

                styleSlider("留白", value: \.padding, range: 0...160, unit: "px")
                styleSlider("圆角", value: \.cornerRadius, range: 0...48, unit: "px")
                styleSlider("阴影", value: \.shadow, range: 0...1, unit: "")

                Divider()

                ColorPicker("标注颜色", selection: $color, supportsOpacity: false)
                VStack(alignment: .leading) {
                    Text("线条 \(Int(lineWidth)) px")
                        .font(.caption)
                    Slider(value: $lineWidth, in: 2...14)
                }

                if let selected = document.annotations.first(where: { $0.id == document.selectedAnnotationID }) {
                    Divider()
                    Text("已选：\(selected.kind.title)")
                        .font(.system(size: 13, weight: .semibold))
                    Text("方向键移动 · Shift 加速")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if selected.kind == .text {
                        Button("编辑文字") { editingAnnotation = selected }
                        Picker("字体", selection: Binding(
                            get: { selected.fontName ?? "System" },
                            set: { value in updateAnnotation(selected.id) { $0.fontName = value } }
                        )) {
                            Text("系统").tag("System")
                            Text("圆体").tag("Rounded")
                            Text("衬线").tag("Serif")
                            Text("等宽").tag("Monospaced")
                        }
                        Toggle("粗体", isOn: Binding(
                            get: { selected.isBold ?? true },
                            set: { value in updateAnnotation(selected.id) { $0.isBold = value } }
                        ))
                        Text("字号 \(Int(selected.fontSize))")
                            .font(.caption)
                        Slider(value: Binding(
                            get: { selected.fontSize },
                            set: { value in updateAnnotation(selected.id) { $0.fontSize = value } }
                        ), in: 12...120)
                        Text("换行宽度 \(Int(selected.textWidth ?? 240))")
                            .font(.caption)
                        Slider(value: Binding(
                            get: { selected.textWidth ?? 240 },
                            set: { value in updateAnnotation(selected.id) { $0.textWidth = value } }
                        ), in: 80...1200)
                    }
                    Button("删除此标注", role: .destructive) { document.deleteSelected() }
                }

                if !document.annotations.isEmpty {
                    Divider()
                    Text("标注列表")
                        .font(.system(size: 13, weight: .semibold))
                    ForEach(document.annotations) { annotation in
                        Button {
                            tool = .select
                            document.selectedAnnotationID = annotation.id
                            canvasFocused = true
                        } label: {
                            Text(annotationAccessibilityLabel(annotation))
                                .font(.caption)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(annotation.id == document.selectedAnnotationID ? Color.accentColor : .primary)
                        .accessibilityHint("选中此标注后可用方向键移动")
                    }
                }

                if document.pendingCrop != nil {
                    Divider()
                    Text("裁切区域已建立")
                        .font(.caption)
                    Button("应用裁切") {
                        if let crop = document.pendingCrop {
                            document.checkpoint()
                            document.crop(to: crop)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Text("也可按 Enter 确认，Esc 取消")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(16)
        }
    }

    private func updateAnnotation(_ id: UUID, _ change: (inout Annotation) -> Void) {
        guard let index = document.annotations.firstIndex(where: { $0.id == id }) else { return }
        document.checkpoint()
        change(&document.annotations[index])
    }

    private func annotationAccessibilityLabel(_ annotation: Annotation) -> String {
        var label = annotation.kind.title
        if annotation.kind == .counter { label += " \(annotation.number)" }
        if annotation.kind == .text { label += "：\(annotation.text)" }
        label += "，宽 \(Int(annotation.bounds.width))，高 \(Int(annotation.bounds.height))"
        return label
    }

    private func styleSlider(_ title: String, value: WritableKeyPath<CanvasStyle, Double>, range: ClosedRange<Double>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text("\(Int(document.style[keyPath: value]))\(unit)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(
                get: { document.style[keyPath: value] },
                set: { document.style[keyPath: value] = $0 }
            ), in: range, onEditingChanged: { editing in
                if editing { document.checkpoint() }
            })
        }
    }
}

private struct TextEditSheet: View {
    let annotation: Annotation
    let onSave: (String) -> Void
    @State private var text: String
    @FocusState private var editorFocused: Bool

    init(annotation: Annotation, onSave: @escaping (String) -> Void) {
        self.annotation = annotation
        self.onSave = onSave
        _text = State(initialValue: annotation.text == "双击编辑文字" ? "" : annotation.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("标注文字")
                .font(.title3.bold())
            TextEditor(text: $text)
                .font(.system(size: 18))
                .frame(minHeight: 150)
                .focused($editorFocused)
                .onAppear { editorFocused = true }
            HStack {
                Spacer()
                Button("完成") { onSave(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "文字" : text) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return)
            }
        }
        .padding(24)
        .frame(width: 560, height: 340)
    }
}
