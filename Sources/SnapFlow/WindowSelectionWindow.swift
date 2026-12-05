import AppKit
import ScreenCaptureKit

final class WindowSelectionWindow: NSPanel {
    private let pickerView: WindowSelectionView

    init(screen: NSScreen, image: NSImage, windows: [SCWindow], completion: @escaping (SCWindow?) -> Void) {
        let targets = WindowSelectionWindow.targets(windows: windows, screen: screen)
        pickerView = WindowSelectionView(image: image, targets: targets)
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
        contentView = pickerView
        pickerView.onFinish = { [weak self] target in
            self?.close()
            completion(target?.window)
        }
    }

    override var canBecomeKey: Bool { true }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(pickerView)
    }

    private static func targets(windows: [SCWindow], screen: NSScreen) -> [WindowTarget] {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        return windows.compactMap { window in
            let application = window.owningApplication
            guard window.windowLayer == 0,
                  window.frame.width >= 60,
                  window.frame.height >= 60,
                  application?.bundleIdentifier != Bundle.main.bundleIdentifier,
                  application?.applicationName != "WindowManager",
                  window.title != "Gesture Blocking Overlay",
                  window.title != "App Icon Window" else { return nil }
            let frame = window.frame
            let local = CGRect(
                x: frame.minX - screen.frame.minX,
                y: screen.frame.maxY - primaryHeight + frame.minY,
                width: frame.width,
                height: frame.height
            )
            guard local.intersects(CGRect(origin: .zero, size: screen.frame.size)) else { return nil }
            return WindowTarget(window: window, rect: local)
        }
    }
}

private struct WindowTarget {
    let window: SCWindow
    let rect: CGRect
}

private final class WindowSelectionView: NSView {
    private let image: NSImage
    private let targets: [WindowTarget]
    private var hovered: WindowTarget?
    private var selectedIndex: Int?
    private var isArmed = false
    var onFinish: ((WindowTarget?) -> Void)?

    init(image: NSImage, targets: [WindowTarget]) {
        self.image = image
        self.targets = targets
        self.hovered = targets.first
        self.selectedIndex = targets.isEmpty ? nil : 0
        super.init(frame: .zero)
        setAccessibilityEnabled(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("窗口截图选择层")
        setAccessibilityHelp("Tab 或 Shift-Tab 切换窗口，Enter 截取，Esc 取消")
        updateAccessibility()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.isArmed = true
        }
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
        NSColor.black.withAlphaComponent(0.52).setFill()
        bounds.fill()

        if let hovered {
            NSGraphicsContext.current?.saveGraphicsState()
            NSBezierPath(rect: hovered.rect).setClip()
            image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.current?.restoreGraphicsState()
            NSColor.systemBlue.setStroke()
            let path = NSBezierPath(rect: hovered.rect)
            path.lineWidth = 3
            path.stroke()
            let app = hovered.window.owningApplication?.applicationName ?? "窗口"
            let title = hovered.window.title?.isEmpty == false ? " · \(hovered.window.title!)" : ""
            drawLabel("\(app)\(title)", at: CGPoint(x: hovered.rect.minX + 8, y: max(8, hovered.rect.minY - 40)))
        }
        drawLabel("Tab 或点击选择窗口 · Enter 截取 · Esc 取消", at: CGPoint(x: 24, y: 24))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hovered = target(at: point)
        if let hovered {
            selectedIndex = targets.firstIndex(where: { $0.window.windowID == hovered.window.windowID })
        }
        updateAccessibility()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard isArmed else { return }
        let point = convert(event.locationInWindow, from: nil)
        onFinish?(target(at: point))
    }

    private func target(at point: CGPoint) -> WindowTarget? {
        targets
            .filter { $0.rect.contains(point) }
            .min { lhs, rhs in
                lhs.rect.width * lhs.rect.height < rhs.rect.width * rhs.rect.height
            }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53:
            onFinish?(nil)
        case 48:
            guard isArmed, !targets.isEmpty else { return }
            let direction = event.modifierFlags.contains(.shift) ? -1 : 1
            let current = selectedIndex ?? (direction > 0 ? -1 : 0)
            let next = (current + direction + targets.count) % targets.count
            selectedIndex = next
            hovered = targets[next]
            updateAccessibility()
            needsDisplay = true
        case 36, 76:
            guard isArmed, let hovered else { return }
            onFinish?(hovered)
        default:
            super.keyDown(with: event)
        }
    }

    private func updateAccessibility() {
        guard let hovered else {
            setAccessibilityValue("没有可选窗口")
            return
        }
        let application = hovered.window.owningApplication?.applicationName ?? "未知应用"
        let title = hovered.window.title?.isEmpty == false ? "，\(hovered.window.title!)" : ""
        setAccessibilityValue("当前窗口：\(application)\(title)，序号 \((selectedIndex ?? 0) + 1)/\(targets.count)")
    }

    private func drawLabel(_ string: String, at point: CGPoint) {
        let text = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium),
            .foregroundColor: NSColor.white
        ])
        let rect = CGRect(origin: point, size: CGSize(width: text.size().width + 24, height: 34))
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
        text.draw(at: CGPoint(x: rect.minX + 12, y: rect.minY + 8))
    }
}
