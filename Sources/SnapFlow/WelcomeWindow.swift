import AppKit
import SwiftUI

@MainActor
final class WelcomeWindowController: NSWindowController {
    init(onCapture: @escaping () -> Void, onSample: @escaping () -> Void, onHistory: @escaping () -> Void) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 550),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "欢迎使用瞬图"
        window.isReleasedWhenClosed = false
        let content = WelcomeView(onCapture: onCapture, onSample: onSample, onHistory: onHistory)
        window.contentView = NSHostingView(rootView: content)
        super.init(window: window)
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct WelcomeView: View {
    let onCapture: () -> Void
    let onSample: () -> Void
    let onHistory: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 64, height: 64)
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 32, weight: .medium))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("瞬图 SnapFlow")
                        .font(.system(size: 28, weight: .bold))
                    Text("截图之后，不必再找文件")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 12) {
                featureRow("1", "截取", "区域、全屏或窗口，鼠标在哪台显示器就在哪台截取", shortcut: "⌃⌥1")
                featureRow("2", "处理", "箭头、文字、序号、马赛克、留白、阴影和本机 OCR", shortcut: "")
                featureRow("3", "分享", "右下角悬浮卡直接复制、拖出、另存或钉图", shortcut: "")
            }

            HStack(spacing: 8) {
                Label("本机保存", systemImage: "lock.shield")
                Label("无需账号", systemImage: "person.crop.circle.badge.checkmark")
                Label("默认不上传", systemImage: "network.slash")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)

            Text("第一次截图时，macOS 会请求屏幕录制权限。拒绝后也可以从菜单栏打开权限设置，或先用示例图体验编辑器。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button("开始区域截图", action: onCapture)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                Button("先用示例图", action: onSample)
                    .controlSize(.large)
                Button("截图历史", action: onHistory)
                    .controlSize(.large)
            }

            Text("v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development") · 当前专注静态截图；录屏、滚动截图和云分享尚未提供")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(32)
        .frame(width: 600, height: 550)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func featureRow(_ number: String, _ title: String, _ detail: String, shortcut: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(shortcut)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.06)))
    }
}
