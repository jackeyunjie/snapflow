import AppKit

private final class CopyToastPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class CopyToastController {
    static let shared = CopyToastController()

    private var panel: NSPanel?
    private var timer: Timer?

    private init() {}

    func show(_ message: String, duration: TimeInterval = 1.6) {
        close()

        let text = NSAttributedString(string: message, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white
        ])
        let textSize = text.size()
        let width = min(560, max(180, ceil(textSize.width) + 36))
        let height: CGFloat = 38
        let frame = CGRect(x: 0, y: 0, width: width, height: height)

        let panel = CopyToastPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        let container = NSView(frame: frame)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
        container.layer?.cornerRadius = 19
        container.layer?.masksToBounds = true

        let label = NSTextField(labelWithAttributedString: text)
        label.frame = CGRect(x: 18, y: (height - textSize.height) / 2 - 1, width: width - 36, height: textSize.height + 4)
        label.lineBreakMode = .byTruncatingMiddle
        label.alignment = .center
        container.addSubview(label)
        panel.contentView = container

        if let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            panel.setFrameOrigin(CGPoint(x: visible.maxX - width - 20, y: visible.maxY - height - 12))
        }

        self.panel = panel
        panel.orderFrontRegardless()

        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel?.close()
        panel = nil
    }
}
