import AppKit

struct AreaSelectionResult {
    let image: NSImage
    let region: CGRect
}

final class AreaSelectionWindow: NSPanel {
    private let selectionView: AreaSelectionView

    init(screen: NSScreen, image: NSImage, completion: @escaping (AreaSelectionResult?) -> Void) {
        selectionView = AreaSelectionView(image: image)
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        setFrame(screen.frame, display: true)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        acceptsMouseMovedEvents = true
        contentView = selectionView
        selectionView.onFinish = { [weak self] rect in
            self?.close()
            guard let rect, rect.width >= 4, rect.height >= 4 else {
                completion(nil)
                return
            }
            let scaleX = image.size.width / screen.frame.width
            let scaleY = image.size.height / screen.frame.height
            let crop = CGRect(
                x: (rect.minX * scaleX).rounded(.down),
                y: (rect.minY * scaleY).rounded(.down),
                width: (rect.width * scaleX).rounded(),
                height: (rect.height * scaleY).rounded()
            ).integral
            guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                completion(nil)
                return
            }
            let boundedCrop = crop.intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
            guard !boundedCrop.isEmpty, let cropped = source.cropping(to: boundedCrop) else {
                completion(nil)
                return
            }
            completion(AreaSelectionResult(image: NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height)), region: rect))
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(selectionView)
    }
}

private final class AreaSelectionView: NSView {
    private enum Operation {
        case none
        case create
        case move
        case resize(Int)
    }

    private let image: NSImage
    private var dragOrigin = CGPoint.zero
    private var initialSelection = CGRect.zero
    private var operation = Operation.none
    private var selection: CGRect?

    var onFinish: ((CGRect?) -> Void)?

    init(image: NSImage) {
        self.image = image
        super.init(frame: .zero)
        setAccessibilityEnabled(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("区域截图选择层")
        setAccessibilityHelp("拖拽或空格创建选区；方向键移动，加减键调整大小，Enter 确认，Esc 取消")
        updateAccessibility()
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        NSColor.black.withAlphaComponent(0.48).setFill()
        bounds.fill()

        let hint = "拖拽或空格创建 · 方向键移动 · +/- 调整 · Enter 确认 · Esc 取消"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let text = NSAttributedString(string: hint, attributes: attributes)
        let pill = CGRect(x: (bounds.width - text.size().width - 36) / 2, y: 24, width: text.size().width + 36, height: 40)
        NSColor.black.withAlphaComponent(0.68).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 20, yRadius: 20).fill()
        text.draw(at: CGPoint(x: pill.minX + 18, y: pill.minY + 10))

        guard let selection else {
            NSCursor.crosshair.set()
            return
        }

        NSGraphicsContext.current?.saveGraphicsState()
        NSBezierPath(rect: selection).setClip()
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.current?.restoreGraphicsState()

        NSColor.systemBlue.setStroke()
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 2
        border.stroke()
        NSColor.white.setFill()
        for handle in handles(for: selection) {
            let path = NSBezierPath(roundedRect: handle, xRadius: 2, yRadius: 2)
            path.fill()
            NSColor.systemBlue.setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        let dimensions = "\(Int(selection.width)) × \(Int(selection.height))"
        let label = NSAttributedString(string: dimensions, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        let labelY = min(bounds.height - 38, selection.maxY + 8)
        let background = CGRect(x: selection.minX, y: labelY, width: label.size().width + 18, height: 28)
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: background, xRadius: 6, yRadius: 6).fill()
        label.draw(at: CGPoint(x: background.minX + 9, y: background.minY + 6))
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        dragOrigin = point
        if let selection {
            if let index = handles(for: selection).firstIndex(where: { $0.contains(point) }) {
                operation = .resize(index)
            } else if selection.contains(point) {
                operation = .move
            } else {
                operation = .create
                self.selection = nil
            }
        } else {
            operation = .create
        }
        initialSelection = selection ?? CGRect(origin: point, size: .zero)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = clamped(convert(event.locationInWindow, from: nil))
        switch operation {
        case .none:
            return
        case .create:
            selection = CGRect(
                x: min(dragOrigin.x, point.x),
                y: min(dragOrigin.y, point.y),
                width: abs(point.x - dragOrigin.x),
                height: abs(point.y - dragOrigin.y)
            )
        case .move:
            var rect = initialSelection
            rect.origin.x += point.x - dragOrigin.x
            rect.origin.y += point.y - dragOrigin.y
            rect.origin.x = min(max(0, rect.minX), bounds.width - rect.width)
            rect.origin.y = min(max(0, rect.minY), bounds.height - rect.height)
            selection = rect
        case .resize(let index):
            selection = resized(initialSelection, handle: index, to: point)
        }
        updateAccessibility()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        operation = .none
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let selection, handles(for: selection).contains(where: { $0.contains(point) }) {
            NSCursor.crosshair.set()
        } else if let selection, selection.contains(point) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    override func keyDown(with event: NSEvent) {
        let step = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
        switch event.keyCode {
        case 53:
            onFinish?(nil)
            return
        case 49:
            if selection == nil { selection = defaultSelection() }
        case 24:
            resizeSelection(by: 10)
        case 27:
            resizeSelection(by: -10)
        case 123, 124, 125, 126:
            if selection == nil { selection = defaultSelection() }
            moveSelection(event.keyCode, step: step)
        case 36, 76:
            if selection == nil { selection = defaultSelection() }
            onFinish?(selection)
            return
        default:
            super.keyDown(with: event)
            return
        }
        updateAccessibility()
        needsDisplay = true
    }

    private func updateAccessibility() {
        guard let selection else {
            setAccessibilityValue("尚未创建选区")
            return
        }
        setAccessibilityValue("选区 x \(Int(selection.minX))，y \(Int(selection.minY))，宽 \(Int(selection.width))，高 \(Int(selection.height))")
    }

    private func defaultSelection() -> CGRect {
        let width = max(40, bounds.width * 0.6)
        let height = max(40, bounds.height * 0.6)
        return CGRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height).integral
    }

    private func moveSelection(_ keyCode: UInt16, step: Double) {
        guard var rect = selection else { return }
        switch keyCode {
        case 123: rect.origin.x -= step
        case 124: rect.origin.x += step
        case 125: rect.origin.y -= step
        case 126: rect.origin.y += step
        default: return
        }
        rect.origin.x = min(max(0, rect.minX), bounds.width - rect.width)
        rect.origin.y = min(max(0, rect.minY), bounds.height - rect.height)
        selection = rect
    }

    private func resizeSelection(by amount: Double) {
        guard var rect = selection else {
            selection = defaultSelection()
            return
        }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        rect.size.width = min(bounds.width, max(20, rect.width + amount))
        rect.size.height = min(bounds.height, max(20, rect.height + amount))
        rect.origin = CGPoint(x: center.x - rect.width / 2, y: center.y - rect.height / 2)
        rect.origin.x = min(max(0, rect.minX), bounds.width - rect.width)
        rect.origin.y = min(max(0, rect.minY), bounds.height - rect.height)
        selection = rect
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(0, point.x), bounds.width), y: min(max(0, point.y), bounds.height))
    }

    private func handles(for rect: CGRect) -> [CGRect] {
        let points = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)
        ]
        return points.map { CGRect(x: $0.x - 5, y: $0.y - 5, width: 10, height: 10) }
    }

    private func resized(_ original: CGRect, handle: Int, to point: CGPoint) -> CGRect {
        var left = original.minX
        var right = original.maxX
        var top = original.minY
        var bottom = original.maxY
        if [0, 3, 5].contains(handle) { left = min(point.x, right - 4) }
        if [2, 4, 7].contains(handle) { right = max(point.x, left + 4) }
        if [0, 1, 2].contains(handle) { top = min(point.y, bottom - 4) }
        if [5, 6, 7].contains(handle) { bottom = max(point.y, top + 4) }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
