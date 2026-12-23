import AppKit

struct AreaWindowHint: Equatable {
    let rect: CGRect
    let label: String
}

struct AreaSelectionResult {
    let image: NSImage
    let region: CGRect
}

final class AreaSelectionWindow: NSPanel {
    private let selectionView: AreaSelectionView
    private var currentImage: NSImage
    private let onRefreshBackground: (() async -> NSImage?)?
    private let onPickOtherWindow: (() -> Void)?
    private var spaceObserver: NSObjectProtocol?
    private var spaceRefreshTask: Task<Void, Never>?

    init(
        screen: NSScreen,
        image: NSImage,
        preferScrollCapture: Bool = false,
        initialSelection: CGRect? = nil,
        windowHints: [AreaWindowHint] = [],
        onScrollCapture: ((CGRect) -> Void)? = nil,
        onPickOtherWindow: (() -> Void)? = nil,
        onRefreshBackground: (() async -> NSImage?)? = nil,
        completion: @escaping (AreaSelectionResult?) -> Void
    ) {
        currentImage = image
        self.onRefreshBackground = onRefreshBackground
        self.onPickOtherWindow = onPickOtherWindow
        selectionView = AreaSelectionView(image: image, initialSelection: initialSelection, windowHints: windowHints, onPickOtherWindow: onPickOtherWindow)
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
        let buildResult: (CGRect, ((NSImage, CGRect) -> NSImage)?) -> AreaSelectionResult? = { [weak self] rect, transform in
            guard let current = self?.currentImage, let source = current.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            let scaleX = current.size.width / screen.frame.width
            let scaleY = current.size.height / screen.frame.height
            let crop = CGRect(
                x: (rect.minX * scaleX).rounded(.down),
                y: (rect.minY * scaleY).rounded(.down),
                width: (rect.width * scaleX).rounded(),
                height: (rect.height * scaleY).rounded()
            ).integral
            let boundedCrop = crop.intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
            guard !boundedCrop.isEmpty, let cropped = source.cropping(to: boundedCrop) else { return nil }
            let croppedImage = NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
            return AreaSelectionResult(image: transform?(croppedImage, rect) ?? croppedImage, region: rect)
        }
        selectionView.preferScrollOnConfirm = preferScrollCapture
        selectionView.onFinish = { [weak self] rect, transform in
            self?.close()
            guard let rect, rect.width >= 4, rect.height >= 4 else {
                completion(nil)
                return
            }
            completion(buildResult(rect, transform))
        }
        selectionView.onScrollCapture = { [weak self] rect in
            self?.close()
            guard let rect, rect.width >= 20, rect.height >= 20 else {
                completion(nil)
                return
            }
            if let onScrollCapture {
                onScrollCapture(rect)
            } else {
                completion(buildResult(rect, nil))
            }
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(selectionView)
        registerSpaceObserverIfNeeded()
    }

    override func close() {
        spaceRefreshTask?.cancel()
        spaceRefreshTask = nil
        if let obs = spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            spaceObserver = nil
        }
        super.close()
    }

    func updateBackgroundImage(_ newImage: NSImage) {
        currentImage = newImage
        selectionView.resetForNewDesktopBackground(newImage)
    }

    private func registerSpaceObserverIfNeeded() {
        guard onRefreshBackground != nil, spaceObserver == nil else { return }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.spaceRefreshTask?.cancel()
            self.spaceRefreshTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 550_000_000)
                guard let self, !Task.isCancelled, self.isVisible, let refresh = self.onRefreshBackground else { return }
                if let newImage = await refresh() {
                    guard !Task.isCancelled, self.isVisible else { return }
                    self.updateBackgroundImage(newImage)
                }
            }
        }
    }
}

private final class AreaSelectionView: NSView, NSTextFieldDelegate {
    private enum Operation {
        case none
        case create
        case move
        case resize(Int)
        case windowTap
    }

    private enum ToolbarAction: Equatable {
        case tool(AnnotationKind)
        case scrollCapture
        case cancel
        case confirm
    }

    private struct ToolbarButton {
        let action: ToolbarAction
        let rect: CGRect
        let tip: String
    }

    private enum ToolbarPlacement {
        case below
        case above
        case inside
    }

    private static let accent = NSColor(calibratedRed: 0.2, green: 0.439, blue: 1.0, alpha: 1)
    private let tools: [AnnotationKind] = [.select, .rectangle, .ellipse, .arrow, .pencil, .pixelate, .text, .counter]
    private let barSize = CGSize(width: 459, height: 42)
    private var image: NSImage
    private let windowHints: [AreaWindowHint]
    private let onPickOtherWindow: (() -> Void)?
    private var hoveredWindowHint: AreaWindowHint?
    private var hintCycleIndex: Int = -1
    private var pendingWindowTapRect: CGRect?
    private var hintPillRect = CGRect.zero
    private var activeTool: AnnotationKind = .select
    private var annotations: [Annotation] = []
    private var activeDrawingID: UUID?
    private var nextCounter = 1
    private var hoveredButton: ToolbarAction?
    private var textField: NSTextField?
    private var isCommittingText = false
    private var toolTipTags: [NSView.ToolTipTag: String] = [:]

    private var dragOrigin = CGPoint.zero
    private var initialSelection = CGRect.zero
    private var operation = Operation.none
    private var selection: CGRect?

    var onFinish: ((CGRect?, ((NSImage, CGRect) -> NSImage)?) -> Void)?
    var onScrollCapture: ((CGRect?) -> Void)?
    var preferScrollOnConfirm = false

    init(image: NSImage, initialSelection: CGRect? = nil, windowHints: [AreaWindowHint] = [], onPickOtherWindow: (() -> Void)? = nil) {
        self.image = image
        self.windowHints = windowHints
        self.onPickOtherWindow = onPickOtherWindow
        self.selection = initialSelection
        super.init(frame: .zero)
        setAccessibilityEnabled(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("区域截图选择层")
        setAccessibilityHelp("拖拽框选；鼠标悬停点击选窗口或按 Tab 切换窗口；按 W 选其他窗口；下方工具条可标注或点击长截图（快捷键 L）生成长图；点 ✓ 或 Enter 完成，Esc 取消")
        if initialSelection != nil {
            refreshToolTips()
        }
        updateAccessibility()
    }

    func resetForNewDesktopBackground(_ newImage: NSImage) {
        if let tf = textField {
            tf.removeFromSuperview()
            textField = nil
        }
        image = newImage
        selection = nil
        annotations.removeAll()
        hoveredButton = nil
        hoveredWindowHint = nil
        hintCycleIndex = -1
        pendingWindowTapRect = nil
        operation = .none
        refreshToolTips()
        updateAccessibility()
        needsDisplay = true
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var scaleFactorX: CGFloat {
        bounds.width > 0 ? image.size.width / bounds.width : 1
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
        refreshToolTips()
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        toolTipTags[tag] ?? ""
    }

    private func refreshToolTips() {
        removeAllToolTips()
        toolTipTags.removeAll()
        guard let selection else { return }
        for button in toolbarButtons(for: selection) {
            let tag = addToolTip(button.rect, owner: self, userData: nil)
            toolTipTags[tag] = button.tip
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        NSColor.black.withAlphaComponent(0.48).setFill()
        bounds.fill()

        let hint = onPickOtherWindow != nil
            ? "拖拽框选 · 悬停点击选窗口 · Tab 切换窗口 · 按 W 或点此处选其他窗口（含跨桌面微信） · Esc 取消"
            : "拖拽框选 · 选工具直接在图上标注 · 点 ✓ 或按 Enter 完成 · Esc 取消"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let text = NSAttributedString(string: hint, attributes: attributes)
        let pill = CGRect(x: max(8, (bounds.width - text.size().width - 36) / 2), y: 20, width: min(bounds.width - 16, text.size().width + 36), height: 38)
        hintPillRect = pill
        NSColor.black.withAlphaComponent(0.68).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 19, yRadius: 19).fill()
        text.draw(at: CGPoint(x: pill.minX + 18, y: pill.minY + 10))

        if selection == nil, let hintWin = hoveredWindowHint {
            Self.accent.setStroke()
            let p = NSBezierPath(rect: hintWin.rect)
            p.lineWidth = 2.5
            p.stroke()
            let tag = NSAttributedString(string: "\(hintWin.label) · 点击选中此窗口", attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white
            ])
            let tagRect = CGRect(x: max(4, hintWin.rect.minX), y: max(4, hintWin.rect.minY - 28), width: tag.size().width + 16, height: 24)
            Self.accent.setFill()
            NSBezierPath(roundedRect: tagRect, xRadius: 5, yRadius: 5).fill()
            tag.draw(at: CGPoint(x: tagRect.minX + 8, y: tagRect.minY + 4))
        }

        guard let selection else {
            return
        }

        NSGraphicsContext.current?.saveGraphicsState()
        NSBezierPath(rect: selection).setClip()
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        for annotation in annotations {
            drawInlineAnnotation(annotation)
        }
        NSGraphicsContext.current?.restoreGraphicsState()

        Self.accent.setStroke()
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 2
        border.stroke()

        for handle in handles(for: selection) {
            NSColor.white.setFill()
            let path = NSBezierPath(roundedRect: handle, xRadius: 2, yRadius: 2)
            path.fill()
            Self.accent.setStroke()
            path.lineWidth = 1.2
            path.stroke()
        }

        let placementInfo = toolbarLayout(for: selection)
        let dimensions = "\(Int(selection.width)) × \(Int(selection.height))"
        let label = NSAttributedString(string: dimensions, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        let labelY: CGFloat
        if placementInfo.placement == .above || selection.minY < 40 {
            labelY = selection.minY + 6
        } else {
            labelY = selection.minY - 34
        }
        let labelX = min(max(8, selection.minX), max(8, bounds.width - label.size().width - 26))
        let background = CGRect(x: labelX, y: labelY, width: label.size().width + 18, height: 26)
        Self.accent.setFill()
        NSBezierPath(roundedRect: background, xRadius: 5, yRadius: 5).fill()
        label.draw(at: CGPoint(x: background.minX + 9, y: background.minY + 5))

        drawToolbar(for: selection)
    }

    private func drawToolbar(for selection: CGRect) {
        let bar = toolbarLayout(for: selection).rect
        NSGraphicsContext.current?.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: bar, xRadius: 8, yRadius: 8).fill()
        NSGraphicsContext.current?.restoreGraphicsState()

        NSColor(calibratedWhite: 0.9, alpha: 1).setFill()
        NSBezierPath(rect: CGRect(x: bar.minX + 368, y: bar.minY + 10, width: 1, height: bar.height - 20)).fill()

        for button in toolbarButtons(for: selection) {
            switch button.action {
            case .confirm:
                Self.accent.setFill()
                NSBezierPath(roundedRect: button.rect, xRadius: 6, yRadius: 6).fill()
            case .cancel:
                let bg: NSColor = hoveredButton == button.action ? NSColor(calibratedWhite: 0.92, alpha: 1) : NSColor(calibratedWhite: 0.95, alpha: 1)
                bg.setFill()
                NSBezierPath(roundedRect: button.rect, xRadius: 6, yRadius: 6).fill()
            case .tool(let kind):
                if activeTool == kind {
                    Self.accent.withAlphaComponent(0.13).setFill()
                    NSBezierPath(roundedRect: button.rect, xRadius: 6, yRadius: 6).fill()
                } else if hoveredButton == button.action {
                    NSColor(calibratedWhite: 0.93, alpha: 1).setFill()
                    NSBezierPath(roundedRect: button.rect, xRadius: 6, yRadius: 6).fill()
                }
            case .scrollCapture:
                Self.accent.withAlphaComponent(hoveredButton == button.action ? 0.2 : 0.1).setFill()
                NSBezierPath(roundedRect: button.rect, xRadius: 6, yRadius: 6).fill()
            }

            let iconColor: NSColor
            switch button.action {
            case .confirm:
                iconColor = .white
            case .tool(let kind):
                iconColor = activeTool == kind ? Self.accent : NSColor(calibratedWhite: 0.24, alpha: 1)
            case .cancel:
                iconColor = NSColor(calibratedWhite: 0.24, alpha: 1)
            case .scrollCapture:
                iconColor = Self.accent
            }
            drawToolbarIcon(button.action, in: button.rect, color: iconColor)
        }
    }

    private func drawToolbarIcon(_ action: ToolbarAction, in rect: CGRect, color: NSColor) {
        let box = CGRect(x: rect.midX - 7, y: rect.midY - 7, width: 14, height: 14)
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        color.setFill()

        switch action {
        case .confirm:
            path.lineWidth = 2.8
            path.move(to: CGPoint(x: box.minX + 1.0, y: box.midY + 0.4))
            path.line(to: CGPoint(x: box.minX + 5.1, y: box.maxY - 2.0))
            path.line(to: CGPoint(x: box.maxX - 0.8, y: box.minY + 1.8))
            path.stroke()
        case .scrollCapture:
            path.lineWidth = 1.4
            let title = NSAttributedString(string: "长截图", attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: color
            ])
            let size = title.size()
            let groupWidth = 10 + 4 + size.width
            let startX = rect.midX - groupWidth / 2
            let iconBox = CGRect(x: startX, y: rect.midY - 6, width: 10, height: 12)
            NSBezierPath(roundedRect: iconBox, xRadius: 1.5, yRadius: 1.5).stroke()
            path.move(to: CGPoint(x: iconBox.midX, y: iconBox.minY + 2.2))
            path.line(to: CGPoint(x: iconBox.midX, y: iconBox.maxY - 2.2))
            path.move(to: CGPoint(x: iconBox.midX - 2.1, y: iconBox.maxY - 4.2))
            path.line(to: CGPoint(x: iconBox.midX, y: iconBox.maxY - 2.2))
            path.line(to: CGPoint(x: iconBox.midX + 2.1, y: iconBox.maxY - 4.2))
            path.stroke()
            title.draw(at: CGPoint(x: startX + 14, y: rect.midY - size.height / 2))
        case .cancel:
            path.lineWidth = 2.0
            path.move(to: CGPoint(x: box.minX + 2.4, y: box.minY + 2.4))
            path.line(to: CGPoint(x: box.maxX - 2.4, y: box.maxY - 2.4))
            path.move(to: CGPoint(x: box.minX + 2.4, y: box.maxY - 2.4))
            path.line(to: CGPoint(x: box.maxX - 2.4, y: box.minY + 2.4))
            path.stroke()
        case .tool(let kind):
            switch kind {
            case .select:
                let cursor = NSBezierPath()
                cursor.move(to: CGPoint(x: box.minX + 1.5, y: box.minY + 0.8))
                cursor.line(to: CGPoint(x: box.minX + 1.5, y: box.maxY - 2.0))
                cursor.line(to: CGPoint(x: box.minX + 4.5, y: box.maxY - 4.8))
                cursor.line(to: CGPoint(x: box.minX + 6.6, y: box.maxY - 1.2))
                cursor.line(to: CGPoint(x: box.minX + 8.4, y: box.maxY - 2.6))
                cursor.line(to: CGPoint(x: box.minX + 6.3, y: box.maxY - 6.2))
                cursor.line(to: CGPoint(x: box.minX + 11.0, y: box.maxY - 6.2))
                cursor.close()
                cursor.fill()
            case .rectangle:
                path.lineWidth = 1.8
                NSBezierPath(roundedRect: box.insetBy(dx: 1.0, dy: 2.2), xRadius: 1.5, yRadius: 1.5).stroke()
            case .ellipse:
                path.lineWidth = 1.8
                NSBezierPath(ovalIn: box.insetBy(dx: 0.8, dy: 1.8)).stroke()
            case .arrow:
                path.lineWidth = 1.9
                path.move(to: CGPoint(x: box.minX + 1.8, y: box.maxY - 1.8))
                path.line(to: CGPoint(x: box.maxX - 1.8, y: box.minY + 1.8))
                path.move(to: CGPoint(x: box.maxX - 7.2, y: box.minY + 1.8))
                path.line(to: CGPoint(x: box.maxX - 1.8, y: box.minY + 1.8))
                path.line(to: CGPoint(x: box.maxX - 1.8, y: box.minY + 7.2))
                path.stroke()
            case .pencil:
                path.lineWidth = 3.0
                path.move(to: CGPoint(x: box.minX + 4.8, y: box.maxY - 4.8))
                path.line(to: CGPoint(x: box.maxX - 2.4, y: box.minY + 2.4))
                path.stroke()
                let nib = NSBezierPath()
                nib.move(to: CGPoint(x: box.minX + 1.4, y: box.maxY - 1.4))
                nib.line(to: CGPoint(x: box.minX + 3.0, y: box.maxY - 5.8))
                nib.line(to: CGPoint(x: box.minX + 5.8, y: box.maxY - 3.0))
                nib.close()
                nib.fill()
            case .pixelate:
                let cell: CGFloat = 3.4
                let gap: CGFloat = 0.8
                for row in 0..<3 {
                    for col in 0..<3 {
                        let r = CGRect(x: box.minX + 0.5 + CGFloat(col) * (cell + gap), y: box.minY + 0.5 + CGFloat(row) * (cell + gap), width: cell, height: cell)
                        (row + col) % 2 == 0 ? color.setFill() : color.withAlphaComponent(0.35).setFill()
                        NSBezierPath(rect: r).fill()
                    }
                }
            case .text:
                let str = NSAttributedString(string: "T", attributes: [
                    .font: NSFont.systemFont(ofSize: 15, weight: .bold),
                    .foregroundColor: color
                ])
                let size = str.size()
                str.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2 - 0.5))
            case .counter:
                path.lineWidth = 1.6
                NSBezierPath(ovalIn: box.insetBy(dx: 0.8, dy: 0.8)).stroke()
                let str = NSAttributedString(string: "1", attributes: [
                    .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                    .foregroundColor: color
                ])
                let size = str.size()
                str.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2 - 0.5))
            default:
                break
            }
        }
    }

    private func drawInlineAnnotation(_ annotation: Annotation) {
        let color = annotation.color.nsColor
        color.setStroke()
        let scale = scaleFactorX
        NSGraphicsContext.current?.saveGraphicsState()
        defer { NSGraphicsContext.current?.restoreGraphicsState() }

        switch annotation.kind {
        case .arrow:
            let path = NSBezierPath()
            path.move(to: annotation.start)
            path.line(to: annotation.end)
            path.lineWidth = annotation.lineWidth
            path.lineCapStyle = .round
            path.stroke()
            let angle = atan2(annotation.end.y - annotation.start.y, annotation.end.x - annotation.start.x)
            let length = max(18 / scale, annotation.lineWidth * 4)
            let left = CGPoint(x: annotation.end.x - cos(angle - .pi / 6) * length, y: annotation.end.y - sin(angle - .pi / 6) * length)
            let right = CGPoint(x: annotation.end.x - cos(angle + .pi / 6) * length, y: annotation.end.y - sin(angle + .pi / 6) * length)
            let head = NSBezierPath()
            head.move(to: left)
            head.line(to: annotation.end)
            head.line(to: right)
            head.close()
            color.setFill()
            head.fill()
        case .rectangle:
            let path = NSBezierPath(rect: normalizedRect(annotation.start, annotation.end))
            path.lineWidth = annotation.lineWidth
            path.stroke()
        case .ellipse:
            let path = NSBezierPath(ovalIn: normalizedRect(annotation.start, annotation.end))
            path.lineWidth = annotation.lineWidth
            path.stroke()
        case .pencil:
            let points = annotation.points.isEmpty ? [annotation.start, annotation.end] : annotation.points
            if let first = points.first {
                let path = NSBezierPath()
                path.move(to: first)
                for point in points.dropFirst() { path.line(to: point) }
                path.lineWidth = annotation.lineWidth
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
            }
        case .pixelate:
            let rect = normalizedRect(annotation.start, annotation.end)
            if let pixelated = pixelatedPreview(for: rect) {
                pixelated.draw(in: rect, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            }
        case .text:
            if let context = NSGraphicsContext.current {
                context.cgContext.translateBy(x: annotation.start.x, y: annotation.start.y)
                context.cgContext.scaleBy(x: 1, y: -1)
                var local = annotation
                local.start = .zero
                TextLayout.draw(local, color: color)
            }
        case .counter:
            let radius = max(20 / scale, annotation.lineWidth * 4)
            let rect = CGRect(x: annotation.start.x - radius, y: annotation.start.y - radius, width: radius * 2, height: radius * 2)
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            let str = NSAttributedString(string: "\(annotation.number)", attributes: [
                .font: NSFont.boldSystemFont(ofSize: radius * 1.05),
                .foregroundColor: NSColor.white
            ])
            let size = str.size()
            str.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
        default:
            break
        }
    }

    private func pixelatedPreview(for viewRect: CGRect) -> NSImage? {
        guard viewRect.width > 2, viewRect.height > 2,
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scaleX = image.size.width / bounds.width
        let scaleY = image.size.height / bounds.height
        let cropPx = CGRect(
            x: (viewRect.minX * scaleX).rounded(.down),
            y: (viewRect.minY * scaleY).rounded(.down),
            width: (viewRect.width * scaleX).rounded(),
            height: (viewRect.height * scaleY).rounded()
        ).integral.intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard !cropPx.isNull, cropPx.width > 1, cropPx.height > 1, let sub = source.cropping(to: cropPx) else { return nil }
        let ciImage = CIImage(cgImage: sub)
        let filter = CIFilter(name: "CIPixellate")
        filter?.setValue(ciImage, forKey: kCIInputImageKey)
        filter?.setValue(CIVector(x: ciImage.extent.midX, y: ciImage.extent.midY), forKey: kCIInputCenterKey)
        filter?.setValue(max(8, min(cropPx.width, cropPx.height) / 9), forKey: kCIInputScaleKey)
        guard let output = filter?.outputImage, let rendered = CIContext().createCGImage(output, from: ciImage.extent) else { return nil }
        return NSImage(cgImage: rendered, size: viewRect.size)
    }

    private static func bakeAnnotations(_ viewAnnotations: [Annotation], onto cropped: NSImage, selection: CGRect) -> NSImage {
        guard !viewAnnotations.isEmpty else { return cropped }
        let scaleX = cropped.size.width / selection.width
        let scaleY = cropped.size.height / selection.height
        func mapPoint(_ point: CGPoint) -> CGPoint {
            CGPoint(
                x: (point.x - selection.minX) * scaleX,
                y: cropped.size.height - (point.y - selection.minY) * scaleY
            )
        }
        let mapped = viewAnnotations.map { annotation -> Annotation in
            Annotation(
                kind: annotation.kind,
                start: mapPoint(annotation.start),
                end: mapPoint(annotation.end),
                color: annotation.color,
                lineWidth: annotation.lineWidth * scaleX,
                text: annotation.text,
                fontSize: annotation.fontSize * scaleX,
                textWidth: nil,
                fontName: annotation.fontName,
                isBold: annotation.isBold,
                number: annotation.number,
                points: annotation.points.map(mapPoint)
            )
        }
        let document = CaptureDocument(image: cropped)
        document.style = CanvasStyle(background: .transparent, padding: 0, cornerRadius: 0, shadow: 0)
        document.annotations = mapped
        return CaptureRenderer.render(document: document)
    }

    private func finishSelection() {
        commitActiveText()
        if preferScrollOnConfirm {
            onScrollCapture?(selection)
            return
        }
        guard let selection, selection.width >= 4, selection.height >= 4 else {
            onFinish?(selection, nil)
            return
        }
        let snapshot = annotations
        onFinish?(selection, { cropped, region in
            Self.bakeAnnotations(snapshot, onto: cropped, selection: region)
        })
    }

    private func toolbarLayout(for selection: CGRect) -> (rect: CGRect, placement: ToolbarPlacement) {
        let margin: CGFloat = 8
        let gap: CGFloat = 8
        if selection.maxY + gap + barSize.height <= bounds.height - margin {
            let x = min(max(margin, selection.minX), max(margin, bounds.width - barSize.width - margin))
            return (CGRect(x: x, y: selection.maxY + gap, width: barSize.width, height: barSize.height).integral, .below)
        }
        if selection.minY - gap - barSize.height >= margin {
            let x = min(max(margin, selection.minX), max(margin, bounds.width - barSize.width - margin))
            return (CGRect(x: x, y: selection.minY - gap - barSize.height, width: barSize.width, height: barSize.height).integral, .above)
        }
        let x = min(max(margin, selection.minX), max(margin, bounds.width - barSize.width - margin))
        let y = max(margin, selection.maxY - barSize.height - 12)
        return (CGRect(x: x, y: y, width: barSize.width, height: barSize.height).integral, .inside)
    }

    private func toolbarButtons(for selection: CGRect) -> [ToolbarButton] {
        let bar = toolbarLayout(for: selection).rect
        let y = bar.minY + 6
        let height = bar.height - 12
        var buttons: [ToolbarButton] = []
        for (index, kind) in tools.enumerated() {
            let x = bar.minX + 6 + CGFloat(index) * 36
            buttons.append(ToolbarButton(action: .tool(kind), rect: CGRect(x: x, y: y, width: 32, height: height), tip: kind.title))
        }
        buttons.append(ToolbarButton(action: .scrollCapture, rect: CGRect(x: bar.minX + 296, y: y, width: 66, height: height), tip: "长截图（自动滚动，快捷键 L）"))
        let cancelX = bar.minX + 375
        buttons.append(ToolbarButton(action: .cancel, rect: CGRect(x: cancelX, y: y, width: 30, height: height), tip: "取消 (Esc)"))
        buttons.append(ToolbarButton(action: .confirm, rect: CGRect(x: cancelX + 34, y: y, width: 44, height: height), tip: "完成 (Enter)"))
        return buttons
    }

    override func mouseDown(with event: NSEvent) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
        window?.makeFirstResponder(self)
        commitActiveText()
        let point = convert(event.locationInWindow, from: nil)
        if let cb = onPickOtherWindow, hintPillRect.insetBy(dx: -4, dy: -4).contains(point) {
            cb()
            return
        }
        if let selection, toolbarLayout(for: selection).rect.contains(point) {
            if let button = toolbarButtons(for: selection).first(where: { $0.rect.contains(point) }) {
                switch button.action {
                case .tool(let kind):
                    activeTool = kind
                    refreshToolTips()
                    needsDisplay = true
                case .cancel:
                    onFinish?(nil, nil)
                case .confirm:
                    finishSelection()
                case .scrollCapture:
                    onScrollCapture?(selection)
                }
            }
            return
        }

        guard let selection else {
            if let hit = windowHints.first(where: { $0.rect.contains(point) }) {
                dragOrigin = point
                initialSelection = hit.rect
                pendingWindowTapRect = hit.rect
                operation = .windowTap
                return
            }
            startCreating(at: point)
            return
        }

        if let index = handles(for: selection).firstIndex(where: { $0.insetBy(dx: -2, dy: -2).contains(point) }) {
            operation = .resize(index)
            initialSelection = selection
            dragOrigin = point
            return
        }

        switch activeTool {
        case .select:
            if selection.contains(point) {
                operation = .move
                initialSelection = selection
                dragOrigin = point
            } else {
                startCreating(at: point)
            }
        case .text:
            if selection.contains(point) {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let current = self.selection, current.contains(point) else { return }
                    self.beginTextInput(at: point, in: current)
                }
            } else {
                startCreating(at: point)
            }
        case .counter:
            if selection.contains(point) {
                let scale = scaleFactorX
                annotations.append(Annotation(kind: .counter, start: point, color: .red, lineWidth: 5 / scale, number: nextCounter))
                nextCounter += 1
            } else {
                startCreating(at: point)
            }
        default:
            if selection.contains(point) {
                let scale = scaleFactorX
                let lineWidth = 3.0
                let annotation = Annotation(
                    kind: activeTool,
                    start: point,
                    end: point,
                    color: .red,
                    lineWidth: lineWidth,
                    fontSize: 30 / scale,
                    points: activeTool == .pencil ? [point] : []
                )
                annotations.append(annotation)
                activeDrawingID = annotation.id
            } else {
                startCreating(at: point)
            }
        }
        updateAccessibility()
        needsDisplay = true
    }

    private func startCreating(at point: CGPoint) {
        annotations.removeAll()
        activeDrawingID = nil
        nextCounter = 1
        dragOrigin = point
        operation = .create
        selection = nil
    }

    override func mouseDragged(with event: NSEvent) {
        let point = clamped(convert(event.locationInWindow, from: nil))
        if let activeDrawingID, let index = annotations.firstIndex(where: { $0.id == activeDrawingID }) {
            let target = selection.map { clamp($0, point: point) } ?? point
            annotations[index].end = target
            if annotations[index].kind == .pencil, let last = annotations[index].points.last,
               hypot(target.x - last.x, target.y - last.y) >= 1 {
                annotations[index].points.append(target)
            }
            needsDisplay = true
            return
        }

        switch operation {
        case .none:
            return
        case .windowTap:
            guard hypot(point.x - dragOrigin.x, point.y - dragOrigin.y) > 4 else { return }
            pendingWindowTapRect = nil
            annotations.removeAll()
            selection = CGRect(
                x: min(dragOrigin.x, point.x),
                y: min(dragOrigin.y, point.y),
                width: abs(point.x - dragOrigin.x),
                height: abs(point.y - dragOrigin.y)
            )
            operation = .create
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
        if case .windowTap = operation {
            if let r = pendingWindowTapRect {
                selection = r
                refreshToolTips()
            }
            pendingWindowTapRect = nil
            operation = .none
            updateAccessibility()
            needsDisplay = true
            return
        }
        if let activeDrawingID, let index = annotations.firstIndex(where: { $0.id == activeDrawingID }) {
            let annotation = annotations[index]
            if annotation.kind != .pencil,
               abs(annotation.end.x - annotation.start.x) < 3,
               abs(annotation.end.y - annotation.start.y) < 3 {
                annotations.remove(at: index)
            }
        }
        activeDrawingID = nil
        operation = .none
        refreshToolTips()
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let selection, toolbarLayout(for: selection).rect.contains(point) {
            hoveredButton = toolbarButtons(for: selection).first(where: { $0.rect.contains(point) })?.action
            NSCursor.pointingHand.set()
            needsDisplay = true
            return
        }
        if hoveredButton != nil {
            hoveredButton = nil
            needsDisplay = true
        }
        if selection == nil {
            let nextHint = windowHints.first(where: { $0.rect.contains(point) })
            if nextHint != hoveredWindowHint {
                hoveredWindowHint = nextHint
                needsDisplay = true
            }
        } else if hoveredWindowHint != nil {
            hoveredWindowHint = nil
            needsDisplay = true
        }
        if activeTool == .text {
            NSCursor.iBeam.set()
        } else if activeTool != .select {
            NSCursor.crosshair.set()
        } else if let selection, handles(for: selection).contains(where: { $0.contains(point) }) {
            NSCursor.crosshair.set()
        } else if let selection, selection.contains(point) {
            NSCursor.openHand.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), event.keyCode == 6 {
            undoLastAnnotation()
            return
        }
        let step = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
        switch event.keyCode {
        case 48:
            if textField == nil && !windowHints.isEmpty {
                let currentIdx = selection.flatMap { sel in windowHints.firstIndex(where: { $0.rect.equalTo(sel) }) } ?? hintCycleIndex
                let dir = event.modifierFlags.contains(.shift) ? -1 : 1
                let next = ((currentIdx + dir) % windowHints.count + windowHints.count) % windowHints.count
                hintCycleIndex = next
                selection = windowHints[next].rect
                hoveredWindowHint = windowHints[next]
                annotations.removeAll()
            } else {
                super.keyDown(with: event)
                return
            }
        case 13:
            if textField == nil,
               event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
               let cb = onPickOtherWindow {
                cb()
                return
            }
            super.keyDown(with: event)
            return
        case 53:
            commitActiveText()
            onFinish?(nil, nil)
            return
        case 51:
            undoLastAnnotation()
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
            finishSelection()
            return
        case 37:
            if textField == nil {
                onScrollCapture?(selection)
                return
            }
        default:
            super.keyDown(with: event)
            return
        }
        refreshToolTips()
        updateAccessibility()
        needsDisplay = true
    }

    private func undoLastAnnotation() {
        guard !annotations.isEmpty else { return }
        let removed = annotations.removeLast()
        if removed.kind == .counter {
            nextCounter = (annotations.compactMap { $0.kind == .counter ? $0.number : nil }.max() ?? 0) + 1
        }
        updateAccessibility()
        needsDisplay = true
    }

    private func beginTextInput(at point: CGPoint, in selection: CGRect) {
        let fontSize = 30 / scaleFactorX
        let width = min(220, max(100, selection.maxX - point.x))
        let originX = min(point.x, max(selection.minX, selection.maxX - width))
        let field = NSTextField(frame: CGRect(x: originX, y: point.y, width: width, height: 26))
        field.stringValue = ""
        field.placeholderString = "输入文字"
        field.font = NSFont.systemFont(ofSize: fontSize)
        field.textColor = RGBAColor.red.nsColor
        field.backgroundColor = NSColor.white.withAlphaComponent(0.94)
        field.drawsBackground = true
        field.isBezeled = true
        field.bezelStyle = .squareBezel
        field.isEditable = true
        field.isSelectable = true
        field.focusRingType = .none
        field.delegate = self
        field.target = self
        field.action = #selector(textFieldAction(_:))
        field.setAccessibilityLabel("标注文字输入")
        addSubview(field)
        textField = field
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKey()
        window?.makeFirstResponder(field)
    }

    @objc private func textFieldAction(_ sender: NSTextField) {
        guard sender === textField else { return }
        commitActiveText()
        window?.makeFirstResponder(self)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let ended = obj.object as? NSTextField, ended === textField else { return }
        commitActiveText()
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
    }

    private func commitActiveText() {
        guard !isCommittingText, let field = textField else { return }
        isCommittingText = true
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let origin = field.frame.origin
        textField = nil
        field.delegate = nil
        field.removeFromSuperview()
        if !value.isEmpty, let selection {
            let fontSize = 30 / scaleFactorX
            let anchor = CGPoint(x: origin.x, y: min(selection.maxY - 4, origin.y + fontSize + 6))
            annotations.append(Annotation(kind: .text, start: anchor, color: .red, lineWidth: 3, text: value, fontSize: fontSize))
        }
        isCommittingText = false
        updateAccessibility()
        needsDisplay = true
    }

    private func updateAccessibility() {
        guard let selection else {
            setAccessibilityValue("尚未创建选区")
            return
        }
        setAccessibilityValue("选区 x \(Int(selection.minX))，y \(Int(selection.minY))，宽 \(Int(selection.width))，高 \(Int(selection.height))；标注 \(annotations.count) 项")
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

    private func clamp(_ rect: CGRect, point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(rect.minX, point.x), rect.maxX), y: min(max(rect.minY, point.y), rect.maxY))
    }

    private func normalizedRect(_ start: CGPoint, _ end: CGPoint) -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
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
