import AppKit
import SwiftUI

@MainActor
final class WelcomeWindowController: NSWindowController {
    init(
        onCapture: @escaping () -> Void,
        onSample: @escaping () -> Void,
        onHistory: @escaping () -> Void,
        onRecord: @escaping () -> Void = {},
        onTranscriptExisting: @escaping () -> Void = {},
        onSettings: @escaping () -> Void = {},
        onFeedback: @escaping () -> Void = {}
    ) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 650),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "欢迎使用瞬图"
        window.isReleasedWhenClosed = false
        let content = WelcomeView(
            onCapture: onCapture, onSample: onSample, onHistory: onHistory,
            onRecord: onRecord, onTranscriptExisting: onTranscriptExisting,
            onSettings: onSettings, onFeedback: onFeedback
        )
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
    let onRecord: () -> Void
    let onTranscriptExisting: () -> Void
    let onSettings: () -> Void
    let onFeedback: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 58, height: 58)
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text("瞬图 SnapFlow")
                        .font(.system(size: 26, weight: .bold))
                    Text("截图之后，不必再找文件；录屏像飞书共享一样点卡片")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 10) {
                featureRow("1", "截取", "区域、全屏或窗口；框选后点 ✓ 完成，或工具条「长截图」一键滚到底", shortcut: "⌃⌥1")
                featureRow("2", "录屏", "点卡片选屏幕或单窗口（遮挡也干净），不限分钟手动停止，导出 M4A / 文字稿", shortcut: "⌃⌥R")
                featureRow("3", "处理", "箭头、文字、序号、马赛克、留白、阴影和本机 OCR；剪贴板表格一键分带图", shortcut: "⌃⌥5")
                featureRow("4", "分享", "右下角悬浮卡直接复制、拖出、另存或钉图", shortcut: "")
            }

            HStack(spacing: 8) {
                Label("本机保存", systemImage: "lock.shield")
                Label("无需账号", systemImage: "person.crop.circle.badge.checkmark")
                Label("默认不上传", systemImage: "network.slash")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)

            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Button("录制视频 MP4", action: onRecord)
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .controlSize(.large)
                    Button("开始区域截图", action: onCapture)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    Button("先用示例图", action: onSample)
                        .controlSize(.large)
                    Button("截图历史", action: onHistory)
                        .controlSize(.large)
                }
                HStack(spacing: 16) {
                    Button("已有视频转文字稿", action: onTranscriptExisting)
                        .buttonStyle(.link)
                    Button("语音转写设置", action: onSettings)
                        .buttonStyle(.link)
                    Button("问题反馈", action: onFeedback)
                        .buttonStyle(.link)
                    Spacer()
                    Text("⌃⌥R 开始录制 / 停止并保存")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            Text("第一次截图/录屏时，macOS 会请求屏幕录制权限。纯录屏默认录系统声音；导出文字稿每次都会先弹确认框（按 0.78 元/小时估算），你确认后才上传到 DeepSeek。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development") (build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0")) · 截图、纯录屏与文字稿、滚动截图与本机 OCR")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(26)
        .frame(width: 640, height: 650, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func featureRow(_ number: String, _ title: String, _ detail: String, shortcut: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(shortcut)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.06)))
    }
}
