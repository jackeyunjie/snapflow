import AppKit
import SwiftUI

@MainActor
final class RecordingControlViewModel: ObservableObject {
    @Published var targetName: String
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var isStopping = false
    @Published var isCompact = false
    @Published var statusText = ""
    @Published var autoStopHintText = ""
    var onStopAndSave: () -> Void = {}
    var onCancel: () -> Void = {}
    var onToggleCompact: () -> Void = {}

    init(targetName: String) {
        self.targetName = targetName
    }

    var timeText: String {
        let whole = max(0, Int(elapsedSeconds))
        let h = whole / 3600
        let m = (whole % 3600) / 60
        let s = whole % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }
}

private final class DraggableHostingView: NSView {
    override func mouseDown(with event: NSEvent) {
        // 点空白区域直接拖动整个计时条（按钮子控件自行消费点击不会冒泡到这里）
        window?.performDrag(with: event)
    }
}

@MainActor
final class RecordingControlPanelWindow: NSPanel {
    let viewModelRef: RecordingControlViewModel
    private var moveObserver: Any?
    private var positionerLock = false

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private static let originDefaultsKey = "SnapFlowRecordingPanelOrigin"
    private var expandedSize = NSSize(width: 504, height: 118)
    private var compactSize = NSSize(width: 174, height: 42)

    init(viewModel: RecordingControlViewModel) {
        self.viewModelRef = viewModel
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 504, height: 118),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        isMovable = true
        isMovableByWindowBackground = false
        sharingType = .none

        viewModel.onToggleCompact = { [weak self] in self?.toggleCompact() }

        let host = DraggableHostingView(frame: NSRect(x: 0, y: 0, width: 504, height: 118))
        let hosting = NSHostingView(rootView: AnyView(RecordingControlCapsuleView(viewModel: viewModel).frame(maxWidth: .infinity, maxHeight: .infinity)))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: host.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        contentView = host

        moveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: self, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.positionerLock else { return }
                self.saveCurrentOrigin()
            }
        }
    }

    deinit {
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
        }
    }

    func toggleCompact() {
        guard !viewModelRef.isStopping else { return }
        viewModelRef.isCompact.toggle()
        applyCompactLayout()
        saveCurrentOrigin()
    }

    private func applyCompactLayout() {
        let targetSize = viewModelRef.isCompact ? compactSize : expandedSize
        let currentCenter = NSPoint(x: frame.midX, y: frame.midY)
        let newOrigin = NSPoint(x: currentCenter.x - targetSize.width / 2, y: currentCenter.y - targetSize.height / 2)
        positionerLock = true
        setContentSize(targetSize)
        setFrame(NSRect(origin: newOrigin, size: targetSize), display: true)
        positionerLock = false
    }

    private func saveCurrentOrigin() {
        UserDefaults.standard.set(NSStringFromPoint(frame.origin), forKey: Self.originDefaultsKey)
    }

    private func applySavedOriginIfPossible() -> Bool {
        guard let saved = UserDefaults.standard.string(forKey: Self.originDefaultsKey) else { return false }
        let origin = NSPointFromString(saved)
        let size = viewModelRef.isCompact ? compactSize : expandedSize
        let candidate = NSRect(origin: origin, size: size)
        for screen in NSScreen.screens where screen.visibleFrame.insetBy(dx: -40, dy: -40).intersects(candidate) {
            let vf = screen.visibleFrame
            let clampedX = min(max(vf.minX + 8, candidate.minX), vf.maxX - size.width - 8)
            let clampedY = min(max(vf.minY + 8, candidate.minY), vf.maxY - size.height - 8)
            positionerLock = true
            setFrameOrigin(NSPoint(x: clampedX, y: clampedY))
            positionerLock = false
            return true
        }
        return false
    }

    func positionInitial(on screen: NSScreen) {
        let size = viewModelRef.isCompact ? compactSize : expandedSize
        setContentSize(size)
        if applySavedOriginIfPossible() {
            return
        }
        let frame = screen.visibleFrame
        // 默认放在右上角（避开正上方视频标题/字幕与播放按钮），用户可拖到任意位置
        let origin = NSPoint(x: frame.maxX - size.width - 20, y: frame.maxY - size.height - 12)
        positionerLock = true
        setFrameOrigin(origin)
        positionerLock = false
    }

    func allowCaptureForShowcase() {
        sharingType = .readOnly
    }

    func setShowcaseOrigin(_ pt: NSPoint) {
        positionerLock = true
        setFrameOrigin(pt)
        positionerLock = false
    }

    func positionAtTopCenter(of screen: NSScreen) {
        positionInitial(on: screen)
    }
}

private struct RecordingControlCapsuleView: View {
    @ObservedObject var viewModel: RecordingControlViewModel

    var body: some View {
        Group {
            if viewModel.isCompact {
                compactBody
            } else {
                expandedBody
            }
        }
        .background(
            RoundedRectangle(cornerRadius: viewModel.isCompact ? 14 : 18, style: .continuous)
                .fill(Color(red: 0.11, green: 0.11, blue: 0.13))
        )
        .overlay(
            RoundedRectangle(cornerRadius: viewModel.isCompact ? 14 : 18, style: .continuous)
                .stroke(Color.red.opacity(0.45), lineWidth: 1.5)
        )
    }

    private var compactBody: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(viewModel.isStopping ? Color.orange : Color.red)
                .frame(width: 8, height: 8)
            Text(viewModel.timeText)
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .help("录制中（时间条可拖动）· 点 ■ 或按 ⌃⌥R 停止保存")
            Button(action: { viewModel.onStopAndSave() }) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(viewModel.isStopping ? Color.gray : Color.red))
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isStopping)
            .help("停止并保存（⌃⌥R）")

            Button(action: { viewModel.onToggleCompact() }) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .frame(width: 18, height: 24)
            }
            .buttonStyle(.plain)
            .help("展开完整控制条")
        }
        .padding(.horizontal, 9)
        .frame(width: 174, height: 42)
    }

    private var expandedBody: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(viewModel.isStopping ? Color.orange : Color.red)
                .frame(width: 11, height: 11)
            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.targetName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)
                Text(viewModel.isStopping && !viewModel.statusText.isEmpty ? viewModel.statusText : viewModel.timeText)
                    .font(.system(size: viewModel.isStopping ? 14 : 22, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(viewModel.autoStopHintText.isEmpty
                     ? "拖动此区域可移动 · ⌃⌥R 停止并保存"
                     : "\(viewModel.autoStopHintText) · 可拖动")
                    .font(.system(size: 10, weight: viewModel.autoStopHintText.isEmpty ? .regular : .medium))
                    .foregroundStyle(viewModel.autoStopHintText.isEmpty ? Color.white.opacity(0.62) : Color(red: 0.55, green: 0.85, blue: 1.0))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(spacing: 5) {
                Button(action: { viewModel.onStopAndSave() }) {
                    Text(viewModel.isStopping ? "保存中…" : "■ 停止并保存")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 118, height: 30)
                        .background(RoundedRectangle(cornerRadius: 8).fill(viewModel.isStopping ? Color.gray : Color.red))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isStopping)

                HStack(spacing: 8) {
                    Button(action: { viewModel.onCancel() }) {
                        Text("取消")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isStopping)

                    Button(action: { viewModel.onToggleCompact() }) {
                        Text("缩小成条")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(red: 1.0, green: 0.6, blue: 0.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isStopping)
                    .help("缩成角落迷你计时条，全屏看视频不挡画面")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(width: 504, height: 118)
    }
}
