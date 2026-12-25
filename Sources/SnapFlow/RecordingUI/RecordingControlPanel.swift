import AppKit
import SwiftUI

@MainActor
final class RecordingControlViewModel: ObservableObject {
    @Published var targetName: String
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var isStopping = false
    @Published var statusText = ""
    var onStopAndSave: () -> Void = {}
    var onCancel: () -> Void = {}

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

@MainActor
final class RecordingControlPanelWindow: NSPanel {
    let viewModelRef: RecordingControlViewModel
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(viewModel: RecordingControlViewModel) {
        self.viewModelRef = viewModel
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 486, height: 110),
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
        isMovableByWindowBackground = true
        contentView = NSHostingView(rootView: RecordingControlCapsuleView(viewModel: viewModel))
    }

    func positionAtTopCenter(of screen: NSScreen) {
        let frame = screen.visibleFrame
        let panelSize = NSSize(width: min(frame.width - 24, 486), height: 110)
        setContentSize(panelSize)
        setFrameOrigin(NSPoint(x: frame.midX - panelSize.width / 2, y: frame.maxY - panelSize.height - 10))
    }
}

private struct RecordingControlCapsuleView: View {
    @ObservedObject var viewModel: RecordingControlViewModel

    var body: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(viewModel.isStopping ? Color.orange : Color.red)
                .frame(width: 11, height: 11)
            VStack(alignment: .leading, spacing: 3) {
                Text(viewModel.targetName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)
                Text(viewModel.isStopping && !viewModel.statusText.isEmpty ? viewModel.statusText : viewModel.timeText)
                    .font(.system(size: viewModel.isStopping ? 14 : 23, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("快捷键 ⌃⌥R 停止并保存 · 全桌面可见")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.white.opacity(0.62))
            }
            Spacer(minLength: 6)
            VStack(spacing: 7) {
                Button(action: { viewModel.onStopAndSave() }) {
                    Text(viewModel.isStopping ? "保存中…" : "■ 停止并保存")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 118, height: 32)
                        .background(RoundedRectangle(cornerRadius: 8).fill(viewModel.isStopping ? Color.gray : Color.red))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isStopping)

                Button(action: { viewModel.onCancel() }) {
                    Text("取消")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .frame(width: 118, height: 25)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.15)))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isStopping)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .frame(width: 486, height: 110)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(red: 0.11, green: 0.11, blue: 0.13))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }
}
