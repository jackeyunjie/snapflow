import AppKit
import SwiftUI

@MainActor
final class QuickAccessViewModel: ObservableObject {
    @Published var status = "已保存到本机历史"
}

@MainActor
final class QuickAccessController: NSObject {
    var onEdit: ((CaptureItem) -> Void)?
    var onPin: ((CaptureItem) -> Void)?
    var onOCR: ((CaptureItem) -> Void)?
    var onCopyForAI: ((CaptureItem) -> Void)?

    private var panel: NSPanel?
    private let model = QuickAccessViewModel()

    func show(item: CaptureItem) {
        close()
        guard let image = CaptureStore.shared.image(for: item) else { return }
        model.status = "已保存到本机历史"
        let view = QuickAccessView(item: item, image: image, model: model) { [weak self] action in
            self?.perform(action, item: item)
        }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 344, height: 236),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: view)
        position(panel)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func close() {
        panel?.close()
        panel = nil
    }

    private func recognize(_ item: CaptureItem, copyForAI: Bool) {
        guard let image = CaptureStore.shared.image(for: item) else { return }
        model.status = "正在本机识别…"
        Task { @MainActor in
            do {
                let text = try await OCRService.recognize(image: image)
                if copyForAI {
                    model.status = OCRService.copyForAI(image: image, text: text, sourceURL: item.url)
                        ? "图片与 OCR 文本已复制"
                        : "复制失败，请重试"
                } else {
                    model.status = OCRService.copyText(text) ? "OCR 文本已复制" : "复制失败，请重试"
                }
            } catch {
                model.status = error.localizedDescription
            }
        }
    }

    private func position(_ panel: NSPanel) {
        let location = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(location, $0.frame, false) }) ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrameOrigin(CGPoint(
            x: frame.maxX - panel.frame.width - 24,
            y: frame.minY + 24
        ))
    }

    private func perform(_ action: QuickAccessAction, item: CaptureItem) {
        switch action {
        case .copy:
            model.status = CaptureStore.shared.copyToPasteboard(item) ? "已复制图片，可直接粘贴" : "复制失败，请重试"
        case .save:
            let panel = NSSavePanel()
            panel.nameFieldStringValue = item.id
            panel.allowedContentTypes = [.png]
            panel.canCreateDirectories = true
            if let override = ProcessInfo.processInfo.environment["SNAPFLOW_HOME"] {
                panel.directoryURL = URL(fileURLWithPath: override, isDirectory: true)
            }
            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try CaptureStore.shared.saveAs(item, to: url)
                model.status = "已另存到 \(url.deletingLastPathComponent().lastPathComponent)"
            } catch {
                model.status = error.localizedDescription
            }
        case .edit:
            onEdit?(item)
        case .pin:
            onPin?(item)
            model.status = "已钉在屏幕上"
        case .ocr:
            recognize(item, copyForAI: false)
        case .copyForAI:
            recognize(item, copyForAI: true)
        case .close:
            close()
        }
    }
}

private enum QuickAccessAction {
    case copy, save, edit, pin, ocr, copyForAI, close
}

private struct QuickAccessView: View {
    let item: CaptureItem
    let image: NSImage
    @ObservedObject var model: QuickAccessViewModel
    let action: (QuickAccessAction) -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("截图已就绪")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("\(Int(item.pixelSize.width))×\(Int(item.pixelSize.height))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                Button(action: { action(.close) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("关闭；历史记录会保留")
            }

            DraggableImageView(image: image, url: item.url)
                .frame(maxWidth: .infinity)
                .frame(height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.primary.opacity(0.08))
                }
                .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
                .onDrag {
                    NSItemProvider(contentsOf: item.url) ?? NSItemProvider(object: item.url as NSURL)
                }
                .help("拖到 Finder、微信或其他应用")

            HStack(spacing: 8) {
                actionButton("复制", systemImage: "doc.on.doc", action: .copy)
                actionButton("另存", systemImage: "square.and.arrow.down", action: .save)
                actionButton("编辑", systemImage: "slider.horizontal.3", action: .edit)
                actionButton("钉图", systemImage: "pin", action: .pin)
            }
            .buttonStyle(.bordered)

            HStack {
                Text(model.status)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Menu {
                    Button("识别并复制文字") { action(.ocr) }
                    Button("复制给 AI（图片＋文字）") { action(.copyForAI) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Text("Drag me")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .frame(width: 344, height: 236)
        .background {
            RoundedRectangle(cornerRadius: 18)
                .fill(.regularMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(Color.white.opacity(0.28))
                }
        }
    }

    private func actionButton(_ title: String, systemImage: String, action: QuickAccessAction) -> some View {
        Button(action: { self.action(action) }) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
        }
    }
}

private struct DraggableImageView: NSViewRepresentable {
    let image: NSImage
    let url: URL

    func makeNSView(context: Context) -> DragImageView {
        let view = DragImageView(image: image)
        view.fileURL = url
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        return view
    }

    func updateNSView(_ nsView: DragImageView, context: Context) {
        nsView.image = image
        nsView.fileURL = url
    }
}

private final class DragImageView: NSImageView, NSDraggingSource {
    var fileURL: URL?

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let fileURL else { return }
        let item = NSDraggingItem(pasteboardWriter: fileURL as NSURL)
        let frame = CGRect(origin: .zero, size: bounds.size)
        item.setDraggingFrame(frame, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}
