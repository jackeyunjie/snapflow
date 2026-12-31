import AppKit
import SwiftUI

@MainActor
final class HistoryViewModel: ObservableObject {
    @Published var items: [CaptureItem] = []
    @Published var status = ""

    func reload() {
        items = CaptureStore.shared.list()
    }

    func delete(_ item: CaptureItem) {
        do {
            try CaptureStore.shared.delete(item)
            status = "已移到废纸篓"
            reload()
        } catch {
            status = error.localizedDescription
        }
    }
}

@MainActor
final class HistoryWindowController: NSWindowController {
    var onEdit: ((CaptureItem) -> Void)?
    var onPin: ((CaptureItem) -> Void)?
    var onSample: (() -> Void)?
    private let model = HistoryViewModel()

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 560),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "瞬图 · 截图历史"
        window.minSize = NSSize(width: 640, height: 420)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        rebuildContent()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        model.reload()
        rebuildContent()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func rebuildContent() {
        let view = HistoryView(model: model, onEdit: { [weak self] in self?.onEdit?($0) }, onPin: { [weak self] in self?.onPin?($0) }, onSample: { [weak self] in self?.onSample?() })
        window?.contentView = NSHostingView(rootView: view)
    }
}

private struct HistoryView: View {
    @ObservedObject var model: HistoryViewModel
    let onEdit: (CaptureItem) -> Void
    let onPin: (CaptureItem) -> Void
    let onSample: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 210), spacing: 16)]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("截图历史")
                        .font(.system(size: 26, weight: .bold))
                    Text("只保存在这台 Mac · 删除时移入废纸篓")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(model.items.count) 张")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(24)

            Divider()

            if model.items.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                    Text("还没有截图")
                        .font(.title3)
                    Button("用示例图试试", action: onSample)
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(model.items) { item in
                            HistoryCard(item: item, onCopy: {
                                model.status = CaptureStore.shared.copyToPasteboard(item) ? "已复制图片，可直接粘贴" : "复制失败，请重试"
                            }, onEdit: { onEdit(item) }, onPin: { onPin(item) }, onDelete: { model.delete(item) })
                        }
                    }
                    .padding(24)
                }
            }

            if !model.status.isEmpty {
                Text(model.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
        }
        .frame(minWidth: 640, minHeight: 420)
    }
}

private struct HistoryCard: View {
    let item: CaptureItem
    let onCopy: () -> Void
    let onEdit: () -> Void
    let onPin: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let image = CaptureStore.shared.image(for: item) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 128)
                    .frame(maxWidth: .infinity)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            Text("\(Int(item.pixelSize.width)) × \(Int(item.pixelSize.height))")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
            HStack {
                Button("复制", action: onCopy)
                Button("编辑", action: onEdit)
                Button("钉图", action: onPin)
                Spacer()
                Button("删除", role: .destructive, action: onDelete)
            }
            .font(.system(size: 11))
            .buttonStyle(.borderless)
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(nsColor: .controlBackgroundColor))
        }
    }
}
