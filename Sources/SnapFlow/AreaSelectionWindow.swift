import AppKit

struct AreaWindowHint: Equatable {
    let rect: CGRect
    let label: String
}

struct AreaSelectionResult {
    let image: NSImage
    let region: CGRect
    let actionKind: AreaActionKind

    init(image: NSImage, region: CGRect, actionKind: AreaActionKind = .copyImage) {
        self.image = image
        self.region = region
        self.actionKind = actionKind
    }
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
        preferredAction: AreaActionKind = .copyImage,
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
        let buildResult: (CGRect, ((NSImage, CGRect) -> NSImage)?, AreaActionKind) -> AreaSelectionResult? = { [weak self] rect, transform, actionKind in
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
            return AreaSelectionResult(image: transform?(croppedImage, rect) ?? croppedImage, region: rect, actionKind: actionKind)
        }
        selectionView.preferScrollOnConfirm = preferScrollCapture
        selectionView.preferredAction = preferredAction
        selectionView.onFinish = { [weak self] rect, actionKind, transform in
            self?.close()
            guard let rect, rect.width >= 4, rect.height >= 4 else {
                completion(nil)
                return
            }
            completion(buildResult(rect, transform, actionKind))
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
                completion(buildResult(rect, nil, .copyImage))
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

    func diagnosticToolbarButtons() -> [(id: String, rect: CGRect, title: String, fitsText: Bool)] {
        guard let sel = selectionView.selection else { return [] }
        return selectionView.toolbarButtons(for: sel).map {
            (id: $0.id, rect: $0.rect, title: $0.title, fitsText: selectionView.buttonTitleFits($0))
        }
    }

    var diagnosticActiveTool: AnnotationKind { selectionView.activeTool }
    var diagnosticAnnotationCount: Int { selectionView.annotations.count }
    func diagnosticPaletteSwatchCenter(_ index: Int) -> CGPoint? {
        guard let sel = selectionView.selection, index >= 0, index < selectionView.activeColorPalette.count else { return nil }
        let bar = selectionView.paletteBarRect(for: sel)
        let r = selectionView.paletteSwatchRect(index: index, in: bar)
        return CGPoint(x: r.midX, y: r.midY)
    }
    func diagnosticColorHexOfLastAnnotation() -> RGBAColor? { selectionView.annotations.last?.color }

    func diagnosticToolbarBarRect() -> CGRect? {
        selectionView.selection.map { selectionView.toolbarLayout(for: $0).rect }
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

    fileprivate enum ToolbarAction: Equatable {
        case tool(AnnotationKind)
        case ocrText
        case annotate
        case scrollCapture
        case cancel
        case confirm
    }

    fileprivate struct ToolbarButton {
        let id: String
        let action: ToolbarAction
        let rect: CGRect
        let title: String
        let tip: String
        let iconOnly: Bool
    }

    fileprivate enum ToolbarPlacement {
        case below
        case above
        case inside
    }

    private static let accent = NSColor(calibratedRed: 0.2, green: 0.439, blue: 1.0, alpha: 1)
    private static let buttonFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let primaryFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private let tools: [AnnotationKind] = [.select, .rectangle, .ellipse, .arrow, .pencil, .pixelate, .text, .counter]
    private let barHeight: CGFloat = 50
    fileprivate let activeColorPalette: [RGBAColor] = [
        .red,
        RGBAColor(red: 1.0, green: 0.55, blue: 0.10),
        .yellow,
        RGBAColor(red: 0.20, green: 0.78, blue: 0.35),
        RGBAColor(red: 0.20, green: 0.50, blue: 0.98),
        RGBAColor(red: 0.58, green: 0.32, blue: 0.95),
        RGBAColor(red: 0.15, green: 0.15, blue: 0.17),
        .white
    ]
    fileprivate var activeColor: RGBAColor = .red
    private var image: NSImage
    private let windowHints: [AreaWindowHint]
    private let onPickOtherWindow: (() -> Void)?
    private var hoveredWindowHint: AreaWindowHint?
    private var hintCycleIndex: Int = -1
    private var pendingWindowTapRect: CGRect?
    private var hintPillRect = CGRect.zero
    fileprivate var activeTool: AnnotationKind = .select
    fileprivate var annotations: [Annotation] = []
    private var activeDrawingID: UUID?
    private var nextCounter = 1
    private var hoveredButton: ToolbarAction?
    private var textField: NSTextField?
    private var isCommittingText = false
    private var toolTipTags: [NSView.ToolTipTag: String] = [:]

    private var dragOrigin = CGPoint.zero
    private var initialSelection = CGRect.zero
    private var operation = Operation.none
    private(set) var selection: CGRect?

    var onFinish: ((CGRect?, AreaActionKind, ((NSImage, CGRect) -> NSImage)?) -> Void)?
    var onScrollCapture: ((CGRect?) -> Void)?
    var preferScrollOnConfirm = false
    var preferredAction: AreaActionKind = .copyImage

    init(image: NSImage, initialSelection: CGRect? = nil, windowHints: [AreaWindowHint] = [], onPickOtherWindow: (() -> Void)? = nil) {
        self.image = image
        self.windowHints = windowHints
        self.onPickOtherWindow = onPickOtherWindow
        self.selection = initialSelection
        super.init(frame: .zero)
        setAccessibilityEnabled(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("区域截图选择层")
        setAccessibilityHelp("飞书式框选与原地标注：按 R 方框、O 圆圈、M 马赛克、A 箭头、P 画笔、空格原地画方框，上方色点换色；Enter 或 ✓ 复制带标注图片；按 T 提取文字；按 V 回选择；Esc 取消")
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
        activeTool = .select
        activeColor = .red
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

        let hint: String
        if preferredAction == .ocrText {
            hint = "拖拽框选 · Enter/✓ 提取文字 · 双击复制图片 · T 提取文字 · Esc 取消"
        } else if activeTool != .select {
            let colorTip = showsPalette ? "上方圆点换色 · " : ""
            hint = "拖动鼠标画「\(toolSmallLabel(activeTool))」 · \(colorTip)R方框 O圆圈 M马赛克 A箭头 · Enter/✓复制带标注图 · ⌫撤销 · Esc取消"
        } else {
            hint = "框好直接画：R方框 O圆圈 M马赛克 A箭头 P画笔 · 空格画方框 · Enter/✓复制 · T提文字"
        }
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
        drawPalette(for: selection)
    }

    private var showsPalette: Bool {
        switch activeTool {
        case .rectangle, .ellipse, .arrow, .pencil, .text, .counter:
            return true
        default:
            return false
        }
    }

    fileprivate func paletteBarRect(for selection: CGRect) -> CGRect {
        let width = CGFloat(activeColorPalette.count) * 24 + 16
        let bar = toolbarLayout(for: selection).rect
        var y = bar.minY - 32
        if y < 6 { y = bar.maxY + 4 }
        return CGRect(x: min(max(6, bar.minX + 8), max(6, bounds.width - width - 6)), y: y, width: width, height: 28).integral
    }

    fileprivate func paletteSwatchRect(index: Int, in bar: CGRect) -> CGRect {
        CGRect(x: bar.minX + 8 + CGFloat(index) * 24 + 3, y: bar.minY + 4, width: 20, height: 20)
    }

    private func drawPalette(for selection: CGRect) {
        guard showsPalette else { return }
        let bar = paletteBarRect(for: selection)
        NSColor.white.setFill()
        let shadowPath = NSBezierPath(roundedRect: bar, xRadius: 8, yRadius: 8)
        NSColor.black.withAlphaComponent(0.12).setStroke()
        shadowPath.lineWidth = 1
        shadowPath.fill()
        shadowPath.stroke()
        for (idx, color) in activeColorPalette.enumerated() {
            let r = paletteSwatchRect(index: idx, in: bar).insetBy(dx: 2, dy: 2)
            color.nsColor.setFill()
            NSBezierPath(ovalIn: r).fill()
            if color == activeColor {
                Self.accent.setStroke()
                let ring = NSBezierPath(ovalIn: r.insetBy(dx: -3, dy: -3))
                ring.lineWidth = 2
                ring.stroke()
            } else {
                NSColor.black.withAlphaComponent(0.18).setStroke()
                let ring = NSBezierPath(ovalIn: r)
                ring.lineWidth = 0.8
                ring.stroke()
            }
        }
    }

    private func toolSmallLabel(_ kind: AnnotationKind) -> String {
        switch kind {
        case .select: return "选择"
        case .rectangle: return "方框"
        case .ellipse: return "圆圈"
        case .arrow: return "箭头"
        case .pencil: return "画笔"
        case .pixelate: return "马赛克"
        case .text: return "文字"
        case .counter: return "序号"
        default: return kind.title
        }
    }

    private func toolTipText(for kind: AnnotationKind) -> String {
        switch kind {
        case .select: return "选择 / 移动选框（快捷键 V）"
        case .rectangle: return "方框：直接在选框内拖画矩形（快捷键 R）"
        case .ellipse: return "圆圈：直接在选框内拖画椭圆（快捷键 O）"
        case .arrow: return "箭头（快捷键 A）"
        case .pencil: return "画笔（快捷键 P）"
        case .pixelate: return "马赛克 / 打码（快捷键 M）"
        case .text: return "文字标注：在选框内点击输入文字"
        case .counter: return "序号：点击选框内放编号"
        default: return kind.title
        }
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

        let buttons = toolbarButtons(for: selection)
        if let ocr = buttons.first(where: { $0.action == .ocrText }) {
            NSColor(calibratedWhite: 0.88, alpha: 1).setFill()
            NSBezierPath(rect: CGRect(x: ocr.rect.minX - 7, y: bar.minY + 10, width: 1, height: bar.height - 20)).fill()
        }

        for button in buttons {
            switch button.action {
            case .confirm:
                Self.accent.setFill()
                NSBezierPath(roundedRect: button.rect, xRadius: 6, yRadius: 6).fill()
            case .ocrText:
                Self.accent.withAlphaComponent(hoveredButton == button.action ? 0.22 : 0.12).setFill()
                NSBezierPath(roundedRect: button.rect, xRadius: 6, yRadius: 6).fill()
            case .annotate, .scrollCapture:
                Self.accent.withAlphaComponent(hoveredButton == button.action ? 0.18 : 0.08).setFill()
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
            }

            if button.iconOnly {
                let iconColor: NSColor = (button.action == .tool(activeTool)) ? Self.accent : NSColor(calibratedWhite: 0.24, alpha: 1)
                drawToolbarIcon(button.action, in: button.rect, color: iconColor)
                if case .tool(let kind) = button.action {
                    let labelStr = NSAttributedString(string: toolSmallLabel(kind), attributes: [
                        .font: NSFont.systemFont(ofSize: 9.5, weight: button.action == .tool(activeTool) ? .semibold : .medium),
                        .foregroundColor: iconColor
                    ])
                    let ls = labelStr.size()
                    labelStr.draw(at: CGPoint(x: button.rect.midX - ls.width / 2, y: button.rect.maxY - ls.height - 2))
                }
            } else {
                let textColor: NSColor
                let font: NSFont
                switch button.action {
                case .confirm:
                    textColor = .white
                    font = Self.primaryFont
                case .ocrText:
                    textColor = Self.accent
                    font = Self.primaryFont
                case .annotate, .scrollCapture:
                    textColor = Self.accent
                    font = Self.buttonFont
                default:
                    textColor = NSColor(calibratedWhite: 0.24, alpha: 1)
                    font = Self.buttonFont
                }
                let str = NSAttributedString(string: button.title, attributes: [
                    .font: font,
                    .foregroundColor: textColor
                ])
                let size = str.size()
                str.draw(at: CGPoint(x: button.rect.midX - size.width / 2, y: button.rect.midY - size.height / 2 - 0.5))
            }
        }
    }

    private func drawToolbarIcon(_ action: ToolbarAction, in rect: CGRect, color: NSColor) {
        guard case .tool(let kind) = action else { return }
        let box = CGRect(x: rect.midX - 8, y: rect.minY + 3.5, width: 16, height: 16)
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        color.setFill()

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
            str.draw(at: CGPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2 - 0.5))
        case .counter:
            path.lineWidth = 1.6
            NSBezierPath(ovalIn: box.insetBy(dx: 0.8, dy: 0.8)).stroke()
            let str = NSAttributedString(string: "1", attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                .foregroundColor: color
            ])
            let size = str.size()
            str.draw(at: CGPoint(x: box.midX - size.width / 2, y: box.midY - size.height / 2 - 0.5))
        default:
            break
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
            if let cg = pixelatedPreviewCG(for: rect), let ctx = NSGraphicsContext.current?.cgContext {
                ctx.saveGState()
                ctx.interpolationQuality = .none
                ctx.setShouldAntialias(false)
                ctx.translateBy(x: rect.minX, y: rect.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
                ctx.restoreGState()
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

    private func pixelatedPreviewCG(for viewRect: CGRect) -> CGImage? {
        guard viewRect.width > 2, viewRect.height > 2,
              let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scaleX = image.size.width / bounds.width
        let scaleY = image.size.height / bounds.height
        let cocoaRect = CGRect(
            x: viewRect.minX * scaleX,
            y: (bounds.height - viewRect.maxY) * scaleY,
            width: viewRect.width * scaleX,
            height: viewRect.height * scaleY
        )
        return CaptureRenderer.makeMosaicCGImage(source: source, sourcePointSize: image.size, cocoaRect: cocoaRect)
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

    private func finishSelection(action explicitAction: AreaActionKind? = nil) {
        commitActiveText()
        if preferScrollOnConfirm {
            onScrollCapture?(selection)
            return
        }
        let action = explicitAction ?? preferredAction
        guard let selection, selection.width >= 4, selection.height >= 4 else {
            onFinish?(selection, action, nil)
            return
        }
        let snapshot = annotations
        onFinish?(selection, action, { cropped, region in
            Self.bakeAnnotations(snapshot, onto: cropped, selection: region)
        })
    }

    private func measuredTitleWidth(_ title: String, isPrimary: Bool = false) -> CGFloat {
        let font = isPrimary ? Self.primaryFont : Self.buttonFont
        return ceil((title as NSString).size(withAttributes: [.font: font]).width)
    }

    private func toolbarContent() -> (width: CGFloat, height: CGFloat, items: [(id: String, action: ToolbarAction, title: String, tip: String, iconOnly: Bool, x: CGFloat, width: CGFloat)]) {
        var items: [(String, ToolbarAction, String, String, Bool, CGFloat, CGFloat)] = []
        var cursor: CGFloat = 8
        for kind in tools {
            items.append(("tool.\(kind.rawValue)", .tool(kind), kind.title, toolTipText(for: kind), true, cursor, 42))
            cursor += 45
        }
        cursor += 6
        let ocrTitle = "提取文字"
        let ocrW = measuredTitleWidth(ocrTitle, isPrimary: true) + 18
        items.append(("ocrText", .ocrText, ocrTitle, "提取文字：本机离线识别并复制文字（快捷键 T）", false, cursor, ocrW))
        cursor += ocrW + 6

        let annTitle = "精修"
        let annW = measuredTitleWidth(annTitle) + 18
        items.append(("annotate", .annotate, annTitle, "进入精修编辑器做裁切/背景/阴影美化（日常画方框/圆圈/马赛克直接在选框画，不必进这里）", false, cursor, annW))
        cursor += annW + 6

        let scrollTitle = "长截图"
        let scrollW = measuredTitleWidth(scrollTitle) + 18
        items.append(("scrollCapture", .scrollCapture, scrollTitle, "长截图（自动滚动，快捷键 L）", false, cursor, scrollW))
        cursor += scrollW + 10

        let cancelTitle = "取消"
        let cancelW = measuredTitleWidth(cancelTitle) + 18
        items.append(("cancel", .cancel, cancelTitle, "取消 (Esc)", false, cursor, cancelW))
        cursor += cancelW + 6

        let confirmTitle = preferredAction == .ocrText ? "✓ 提取文字" : "✓ 完成"
        let confirmTip = preferredAction == .ocrText ? "提取文字 (Enter / 点✓) · 双击选框仍复制图片" : "完成并复制带标注的图片 (Enter / 双击)"
        let confirmW = measuredTitleWidth(confirmTitle, isPrimary: true) + 24
        items.append(("confirm", .confirm, confirmTitle, confirmTip, false, cursor, confirmW))
        cursor += confirmW + 8

        return (cursor, barHeight, items)
    }

    fileprivate func buttonTitleFits(_ button: ToolbarButton) -> Bool {
        guard !button.iconOnly else { return true }
        return measuredTitleWidth(button.title, isPrimary: button.action == .confirm || button.action == .ocrText) <= button.rect.width - 12
    }

    fileprivate func toolbarLayout(for selection: CGRect) -> (rect: CGRect, placement: ToolbarPlacement) {
        let margin: CGFloat = 8
        let gap: CGFloat = 8
        let barSize = CGSize(width: toolbarContent().width, height: barHeight)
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

    fileprivate func toolbarButtons(for selection: CGRect) -> [ToolbarButton] {
        let content = toolbarContent()
        let bar = toolbarLayout(for: selection).rect
        let height = bar.height - 12
        return content.items.map { item in
            ToolbarButton(
                id: item.id,
                action: item.action,
                rect: CGRect(x: bar.minX + item.x, y: bar.minY + 6, width: item.width, height: height),
                title: item.title,
                tip: item.tip,
                iconOnly: item.iconOnly
            )
        }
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
        if showsPalette, let sel = selection, paletteBarRect(for: sel).contains(point) {
            let bar = paletteBarRect(for: sel)
            for (idx, _) in activeColorPalette.enumerated() where paletteSwatchRect(index: idx, in: bar).insetBy(dx: -3, dy: -3).contains(point) {
                activeColor = activeColorPalette[idx]
                break
            }
            needsDisplay = true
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
                    onFinish?(nil, .copyImage, nil)
                case .confirm:
                    finishSelection(action: preferredAction)
                case .ocrText:
                    finishSelection(action: .ocrText)
                case .annotate:
                    finishSelection(action: .annotate)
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

        if event.clickCount == 2, activeTool == .select, selection.width >= 4, selection.height >= 4, selection.contains(point) {
            finishSelection(action: .copyImage)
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
                annotations.append(Annotation(kind: .counter, start: point, color: activeColor, lineWidth: 5 / scale, number: nextCounter))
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
                    color: activeColor,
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
        if textField == nil, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            let toolShortcuts: [UInt16: AnnotationKind] = [
                15: .rectangle, // R 方框
                31: .ellipse,   // O 圆圈
                14: .ellipse,   // E 椭圆（兼容飞书习惯）
                46: .pixelate,  // M 马赛克
                0: .arrow,      // A 箭头
                35: .pencil     // P 画笔
            ]
            if let kind = toolShortcuts[event.keyCode] {
                activeTool = kind
                refreshToolTips()
                updateAccessibility()
                needsDisplay = true
                return
            }
            if event.keyCode == 9 { // V 切回选择
                activeTool = .select
                refreshToolTips()
                updateAccessibility()
                needsDisplay = true
                return
            }
        }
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
            onFinish?(nil, .copyImage, nil)
            return
        case 51:
            undoLastAnnotation()
            return
        case 17:
            guard textField == nil, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else {
                super.keyDown(with: event)
                return
            }
            if let sel = selection, sel.width >= 4, sel.height >= 4 {
                finishSelection(action: .ocrText)
            }
            return
        case 49:
            guard textField == nil, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
                super.keyDown(with: event)
                return
            }
            if selection == nil {
                selection = defaultSelection()
            } else {
                // 飞书式原地标注：空格直接在选框内开画方框，不跳去别的编辑器窗口
                activeTool = .rectangle
                refreshToolTips()
                updateAccessibility()
                needsDisplay = true
                return
            }
        case 24:
            resizeSelection(by: 10)
        case 27:
            resizeSelection(by: -10)
        case 123, 124, 125, 126:
            if selection == nil { selection = defaultSelection() }
            moveSelection(event.keyCode, step: step)
        case 36, 76:
            if textField == nil {
                finishSelection()
            } else {
                super.keyDown(with: event)
            }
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
            annotations.append(Annotation(kind: .text, start: anchor, color: activeColor, lineWidth: 3, text: value, fontSize: fontSize))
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
