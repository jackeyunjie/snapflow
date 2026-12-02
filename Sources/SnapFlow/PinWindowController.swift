import AppKit

final class PinWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?

    init(item: CaptureItem) {
        let image = CaptureStore.shared.image(for: item) ?? NSImage()
        let ratio = image.size.width / max(1, image.size.height)
        let width = min(560, image.size.width)
        let height = width / max(0.1, ratio)
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height + 36),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.title = "钉图 · \(item.id)"
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces]
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.minSize = NSSize(width: 160, height: 120)
        window.isReleasedWhenClosed = false

        let imageView = NSImageView(image: image)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let slider = NSSlider(value: 1, minValue: 0.2, maxValue: 1, target: nil, action: nil)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.widthAnchor.constraint(equalToConstant: 120).isActive = true

        let label = NSTextField(labelWithString: "始终置顶 · 透明度")
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor

        let footer = NSStackView(views: [label, NSView(), slider])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)

        let content = NSStackView(views: [imageView, footer])
        content.orientation = .vertical
        content.spacing = 0
        content.distribution = .fill
        window.contentView = content
        super.init(window: window)
        window.delegate = self
        slider.target = self
        slider.action = #selector(changeOpacity(_:))
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        showWindow(nil)
        window?.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    @objc private func changeOpacity(_ sender: NSSlider) {
        window?.alphaValue = sender.doubleValue
    }
}
