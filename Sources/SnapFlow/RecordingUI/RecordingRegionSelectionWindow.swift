import AppKit

final class RecordingRegionSelectionWindow: NSPanel {
    private let selectionView: RecordingRegionSelectionView

    init(screen: NSScreen, backgroundImage: NSImage, completion: @escaping (CGRect?) -> Void) {
        selectionView = RecordingRegionSelectionView(image: backgroundImage)
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        setFrame(screen.frame, display: true)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        contentView = selectionView
        selectionView.onFinish = { [weak self] rect in
            self?.close()
            completion(rect)
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func present(activate: Bool = true) {
        if activate { NSApp.activate(ignoringOtherApps: true) }
        makeKeyAndOrderFront(nil)
        makeFirstResponder(selectionView)
    }

    var selectionViewForTesting: NSView { selectionView }
}

final class RecordingRegionSelectionView: NSView {
    private static let accent = NSColor(calibratedRed: 0.2, green: 0.439, blue: 1.0, alpha: 1)
    private let image: NSImage
    private var selection: CGRect?
    private var dragOrigin = CGPoint.zero
    private var dragging = false
    private var hoveredConfirm = false
    private var hoveredCancel = false

    var onFinish: ((CGRect?) -> Void)?

    init(image: NSImage) {
        self.image = image
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private func toolbarRects(for rect: CGRect) -> (confirm: CGRect, cancel: CGRect) {
        let barWidth: CGFloat = 276
        let barHeight: CGFloat = 42
        let x = min(max(8, rect.minX), max(8, bounds.width - barWidth - 8))
        var y = rect.maxY + 10
        if y + barHeight > bounds.height - 8 {
            y = max(8, rect.minY - barHeight - 10)
        }
        let bar = CGRect(x: x, y: y, width: barWidth, height: barHeight)
        let confirm = CGRect(x: bar.maxX - 148, y: bar.minY + 5, width: 140, height: bar.height - 10)
        let cancel = CGRect(x: bar.minX + 8, y: bar.minY + 5, width: 110, height: bar.height - 10)
        return (confirm, cancel)
    }

    func confirmButtonRectForTesting() -> CGRect? {
        guard let selection else { return nil }
        return toolbarRects(for: selection).confirm
    }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        NSColor.black.withAlphaComponent(0.42).setFill()
        bounds.fill()

        let hint = "拖框只框住视频画面本身（避开微信列表/窗口边框/评论栏）· 松手后点「确认开始录制」或按 Enter · Esc 取消"
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white]
        let size = (hint as NSString).size(withAttributes: attrs)
        let pill = CGRect(x: (bounds.width - size.width - 32) / 2, y: 18, width: size.width + 32, height: 34)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 17, yRadius: 17).fill()
        (hint as NSString).draw(at: CGPoint(x: pill.minX + 16, y: pill.minY + 8), withAttributes: attrs)

        guard let selection else { return }
        NSGraphicsContext.current?.saveGraphicsState()
        NSBezierPath(rect: selection).setClip()
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.current?.restoreGraphicsState()
        Self.accent.setStroke()
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 2.5
        border.stroke()

        let rects = toolbarRects(for: selection)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: CGRect(x: rects.confirm.minX - 146, y: rects.confirm.minY - 5, width: 274, height: rects.confirm.height + 10), xRadius: 9, yRadius: 9).fill()

        NSColor(calibratedWhite: hoveredCancel ? 0.88 : 0.94, alpha: 1).setFill()
        NSBezierPath(roundedRect: rects.cancel, xRadius: 6, yRadius: 6).fill()
        ("取消 (Esc)" as NSString).draw(in: rects.cancel.insetBy(dx: 10, dy: 7), withAttributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.darkGray
        ])

        Self.accent.setFill()
        NSBezierPath(roundedRect: rects.confirm, xRadius: 6, yRadius: 6).fill()
        ("✓ 确认开始录制" as NSString).draw(in: rects.confirm.insetBy(dx: 12, dy: 7), withAttributes: [
            .font: NSFont.boldSystemFont(ofSize: 12), .foregroundColor: NSColor.white
        ])

        let dimText = "\(Int(selection.width)) × \(Int(selection.height))"
        let dimAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white]
        let dimSize = (dimText as NSString).size(withAttributes: dimAttrs)
        let tag = CGRect(x: selection.minX, y: selection.minY - 28, width: dimSize.width + 18, height: 24)
        Self.accent.setFill()
        NSBezierPath(roundedRect: tag, xRadius: 5, yRadius: 5).fill()
        (dimText as NSString).draw(at: CGPoint(x: tag.minX + 9, y: tag.minY + 4), withAttributes: dimAttrs)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let selection {
            let rects = toolbarRects(for: selection)
            if rects.confirm.insetBy(dx: -8, dy: -12).contains(point) {
                finishSelection()
                return
            }
            if rects.cancel.insetBy(dx: -8, dy: -12).contains(point) {
                onFinish?(nil)
                return
            }
        }
        dragging = true
        dragOrigin = point
        selection = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(
            x: min(dragOrigin.x, point.x), y: min(dragOrigin.y, point.y),
            width: abs(point.x - dragOrigin.x), height: abs(point.y - dragOrigin.y)
        )
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        // 松手不偷跑：只结束拖拽手势，不回调开录
        dragging = false
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53:
            onFinish?(nil)
        case 36, 76:
            finishSelection()
        default:
            super.keyDown(with: event)
        }
    }

    private func finishSelection() {
        guard let selection, selection.width >= 16, selection.height >= 16 else { return }
        onFinish?(selection)
    }
}
