import AppKit
import ScreenCaptureKit
import SwiftUI

@MainActor
final class RecordingPickerViewModel: ObservableObject {
    @Published var screens: [ScreenCardModel] = []
    @Published var windows: [WindowCardModel] = []
    @Published var searchText: String = ""
    @Published var selectedChoice: RecordingChoice?
    @Published var smartCandidates: [SmartRegionCandidate] = []
    @Published var selectedSmartID: String?
    @Published var recommendedChoice: RecordingChoice?
    @Published var audioMode: RecordingAudioMode = .system
    @Published var sizeCap: RecordingSizeCap = .original
    @Published var showsCursor: Bool = true
    @Published var autoStopMode: RecordingAutoStopMode = RecordingAutoStopPreferences.mode {
        didSet { RecordingAutoStopPreferences.mode = autoStopMode }
    }
    @Published var autoStopSeconds: Double = RecordingAutoStopPreferences.seconds {
        didSet { RecordingAutoStopPreferences.seconds = autoStopSeconds }
    }
    @Published var isLoading = true

    private var initialSelectionApplied = false
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    var currentConfig: RecordingSessionConfig {
        RecordingSessionConfig(
            audioMode: audioMode, sizeCap: sizeCap, showsCursor: showsCursor,
            autoStopMode: autoStopMode,
            autoStopSeconds: max(5, min(7200, autoStopSeconds))
        )
    }

    var autoStopSummaryText: String {
        switch autoStopMode {
        case .manual:
            return "不限分钟，手动停止保存"
        case .duration:
            let sec = max(5, Int(autoStopSeconds.rounded()))
            return "定时自动停（\(sec)秒后自动保存）"
        }
    }

    var filteredWindows: [WindowCardModel] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return windows }
        return windows.filter {
            $0.candidate.title.localizedCaseInsensitiveContains(q) ||
                $0.candidate.appName.localizedCaseInsensitiveContains(q)
        }
    }

    func restoreRecommendation() {
        selectedSmartID = nil
        selectedChoice = recommendedChoice
    }

    func applySmartCandidates(_ list: [SmartRegionCandidate]) {
        smartCandidates = list
    }

    func applySmartCandidate(_ c: SmartRegionCandidate) {
        selectedSmartID = c.id
        selectedChoice = c.choice
    }

    func applyScreenList(_ screenList: [NSScreen] = NSScreen.screens) {
        screens = screenList.enumerated().compactMap { index, screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return nil }
            let scale = screen.backingScaleFactor
            let pw = Int((screen.frame.width * scale).rounded())
            let ph = Int((screen.frame.height * scale).rounded())
            let title = index == 0 ? "主屏幕（屏幕 1）" : "屏幕 \(index + 1)"
            return ScreenCardModel(
                id: id,
                choice: .screen(displayID: id, title: title, pointSize: screen.frame.size),
                title: title,
                resolutionText: "分辨率 \(pw) × \(ph)",
                scaleText: String(format: "缩放 %.1fx", scale),
                thumbnail: nil
            )
        }
    }

    @discardableResult
    func applyCandidates(_ candidates: [CaptureWindowCandidate], frontmostPIDHint: Int32? = nil) -> CaptureWindowCandidate? {
        let onScreen = candidates.filter { $0.isOnScreen }
        windows = onScreen.map { cand in
            let title = cand.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "（无标题窗口）" : cand.title
            let displayID = Self.displayID(containingCGFrame: cand.cgFrame)
            return WindowCardModel(
                id: cand.windowID,
                candidate: cand,
                choice: .window(windowID: cand.windowID, displayID: displayID, title: cand.title, appName: cand.appName, pointSize: cand.cgFrame.size),
                displayTitle: title,
                appName: cand.appName,
                sizeText: "\(Int(cand.cgFrame.width.rounded())) × \(Int(cand.cgFrame.height.rounded()))",
                thumbnail: nil
            )
        }
        let effectiveFront: Int32?
        if let hint = frontmostPIDHint, hint != ownPID {
            effectiveFront = hint
        } else if let cur = NSWorkspace.shared.frontmostApplication?.processIdentifier, cur != ownPID {
            effectiveFront = cur
        } else {
            effectiveFront = NonSelfFrontmostTracker.shared.lastFrontmostPID
        }
        let rec = RecordingPickerFilter.recommend(from: onScreen, frontmostPID: effectiveFront, ownPID: ownPID)
        let screenChoice = mouseScreenChoice()
        if let rec, let model = windows.first(where: { $0.id == rec.windowID }) {
            recommendedChoice = model.choice
        } else {
            recommendedChoice = screenChoice
        }
        if !initialSelectionApplied || selectedChoice == nil {
            selectedChoice = recommendedChoice
            initialSelectionApplied = true
        }
        return rec
    }

    func load(frontmostPIDHint: Int32?) async {
        applyScreenList()
        isLoading = true
        defer { isLoading = false }
        let service = CaptureService()
        let candidates = (try? await service.candidateWindowsForSwitching()) ?? []
        applyCandidates(candidates, frontmostPIDHint: frontmostPIDHint)
        let candidateList = windows.map(\.candidate)
        let thumbs = await WindowThumbnailLoader.captureThumbnails(for: candidateList, maxPixelWidth: 300, maxPixelHeight: 190)
        for index in windows.indices {
            if let img = thumbs[windows[index].id] { windows[index].thumbnail = img }
        }
        let screenThumbs = await Self.captureScreenThumbnails()
        for index in screens.indices {
            if let img = screenThumbs[screens[index].id] { screens[index].thumbnail = img }
        }
    }

    static func displayID(containingCGFrame cgFrame: CGRect) -> UInt32 {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080
        let cocoa = WindowCandidateRules.appKitFrame(fromCG: cgFrame, primaryHeight: primaryHeight)
        var bestArea: CGFloat = -1
        var bestID: UInt32 = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 1
        for screen in NSScreen.screens {
            let inter = screen.frame.intersection(cocoa)
            let area = inter.isNull ? 0 : inter.width * inter.height
            if area > bestArea {
                bestArea = area
                bestID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? bestID
            }
        }
        return bestID
    }

    private func mouseScreenChoice() -> RecordingChoice? {
        if let card = screens.first(where: { $0.title.contains("主屏幕") }) {
            return card.choice
        }
        return screens.first?.choice
    }

    private static func captureScreenThumbnails() async -> [UInt32: NSImage] {
        var out: [UInt32: NSImage] = [:]
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return out }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                  let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let excluded = content.windows.filter { $0.owningApplication?.processID == ownPID }
            let filter = SCContentFilter(display: display, excludingWindows: excluded)
            let cfg = SCStreamConfiguration()
            cfg.width = 320
            cfg.height = max(180, Int((320 * screen.frame.height / max(1, screen.frame.width)).rounded()))
            cfg.showsCursor = false
            cfg.queueDepth = 1
            if let cg = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) {
                out[id] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
        }
        return out
    }
}

@MainActor
final class RecordingPickerWindowController: NSWindowController, NSWindowDelegate {
    let viewModel = RecordingPickerViewModel()
    var onStart: ((RecordingChoice, RecordingSessionConfig) -> Void)?
    var onPickArea: ((RecordingSessionConfig) -> Void)?
    var onRepeatLastArea: ((RecordingSessionConfig) -> Void)?
    var onCancel: (() -> Void)?
    let frontmostPIDHint: Int32?

    init(frontmostPIDHint: Int32? = nil) {
        self.frontmostPIDHint = frontmostPIDHint
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false
        )
        window.title = "录制视频 · 选择屏幕或窗口"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 860, height: 620)
        super.init(window: window)
        window.delegate = self
        let root = RecordingPickerView(
            viewModel: viewModel,
            onStart: { [weak self] choice, config in self?.onStart?(choice, config) },
            onPickArea: { [weak self] config in self?.onPickArea?(config) },
            onRepeatLastArea: { [weak self] config in self?.onRepeatLastArea?(config) },
            onCancel: { [weak self] in
                self?.close()
                self?.onCancel?()
            }
        )
        window.contentView = NSHostingView(rootView: root)
    }

    required init?(coder: NSCoder) { nil }

    func present(activate: Bool = true) {
        if activate { NSApp.activate(ignoringOtherApps: true) }
        showWindow(nil)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        Task { [weak self] in
            guard let self else { return }
            await self.viewModel.load(frontmostPIDHint: self.frontmostPIDHint)
        }
    }
}

private struct RecordingPickerView: View {
    @ObservedObject var viewModel: RecordingPickerViewModel
    let onStart: (RecordingChoice, RecordingSessionConfig) -> Void
    let onPickArea: (RecordingSessionConfig) -> Void
    var onRepeatLastArea: (RecordingSessionConfig) -> Void = { _ in }
    let onCancel: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 250, maximum: 310), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("录制视频").font(.system(size: 21, weight: .bold))
                    Text("和飞书会议『共享』一样：点卡片选屏幕或窗口")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索窗口标题或 App 名", text: $viewModel.searchText)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
                .frame(width: 240)
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 12)

            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(.blue)
                Text("智能推荐：\(viewModel.recommendedChoice?.displayName ?? "主屏幕")")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer()
                Button("恢复推荐") { viewModel.restoreRecommendation() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.blue.opacity(0.08)))
            .padding(.horizontal, 22)
            .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !viewModel.smartCandidates.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text("智能备选区域").font(.headline)
                                Text("看缩略图挑范围：单击选中，双击直接开录（避免录进侧栏/聊天列表）")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(viewModel.smartCandidates) { cand in
                                        smartRegionCard(cand)
                                    }
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("屏幕").font(.headline)
                            Text("录整个屏幕：上面显示什么录什么")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                            ForEach(viewModel.screens) { card in
                                screenCard(card)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("窗口").font(.headline)
                            Text("只录选中的窗口：被盖住也干净，别最小化")
                                .font(.caption)
                                .foregroundStyle(Color.red.opacity(0.85))
                            Spacer()
                            if !viewModel.searchText.isEmpty {
                                Text("匹配 \(viewModel.filteredWindows.count) 个")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if viewModel.filteredWindows.isEmpty {
                            Text(viewModel.isLoading ? "正在读取窗口列表…" : "没有匹配的窗口，换个关键词试试")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 24)
                                .frame(maxWidth: .infinity)
                        } else {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                                ForEach(viewModel.filteredWindows) { card in
                                    windowCard(card)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 16)
            }

            Divider()

            VStack(spacing: 10) {
                HStack(spacing: 18) {
                    HStack(spacing: 6) {
                        Text("声音").font(.system(size: 13))
                        Picker("", selection: $viewModel.audioMode) {
                            ForEach(RecordingAudioLabels.orderedModes, id: \.rawValue) { mode in
                                Text(RecordingAudioLabels.title(for: mode)).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 128)
                    }
                    HStack(spacing: 6) {
                        Text("大小").font(.system(size: 13))
                        Picker("", selection: $viewModel.sizeCap) {
                            ForEach(RecordingSizeCap.allCases, id: \.rawValue) { cap in
                                Text(cap.title).tag(cap)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 126)
                    }
                    Toggle("鼠标指针（默认显示）", isOn: $viewModel.showsCursor)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                    Spacer()
                }
                HStack(spacing: 12) {
                    Text("播完自动停").font(.system(size: 13))
                    HStack(spacing: 6) {
                        ForEach(RecordingAutoStopMode.allCases, id: \.self) { mode in
                            let active = viewModel.autoStopMode == mode
                            Button {
                                viewModel.autoStopMode = mode
                            } label: {
                                Text(mode.shortTitle)
                                    .font(.system(size: 12, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? Color.white : Color.primary)
                                    .frame(width: 88, height: 26)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7)
                                            .fill(active ? Color.blue : Color.secondary.opacity(0.16))
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if viewModel.autoStopMode == .duration {
                        HStack(spacing: 4) {
                            TextField("秒", value: $viewModel.autoStopSeconds, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 60)
                            Text("秒").font(.system(size: 12))
                        }
                        Menu("常用") {
                            ForEach([30, 45, 60, 90, 120, 180, 300], id: \.self) { sec in
                                Button("\(sec)秒") { viewModel.autoStopSeconds = Double(sec) }
                            }
                        }
                        .frame(width: 76)
                        .help("看这条视频号标的时长（如 01:23 就在框里填 83 秒），到点自动停止保存，不会录进下一条")
                        Text("按这条视频时长填秒数（如 01:23 填 83），到点自动停")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("手动停止不限时长；想只录一条可选「定时自动停」")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                HStack(spacing: 12) {
                    Text("保存位置：\(RecordingOutputNaming.saveDirectoryDescription) · \(viewModel.autoStopSummaryText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button("手动框选区域") { onPickArea(viewModel.currentConfig) }
                        .controlSize(.large)
                        .help("框住视频画面本身，不带微信列表和边框；会自动记住这次区域")
                    Button("重录上次区域") { onRepeatLastArea(viewModel.currentConfig) }
                        .controlSize(.large)
                        .help("一键按上次框好的画面区域直接开录，不用再框一遍；没框过则先进入框选")
                    Button("取消") { onCancel() }
                        .controlSize(.large)
                        .keyboardShortcut(.cancelAction)
                    Button("● 开始录制") {
                        if let choice = viewModel.selectedChoice {
                            onStart(choice, viewModel.currentConfig)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(viewModel.selectedChoice == nil)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 860, minHeight: 652)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func smartRegionCard(_ cand: SmartRegionCandidate) -> some View {
        let selected = viewModel.selectedSmartID == cand.id
        return Button {
            viewModel.applySmartCandidate(cand)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    Color.secondary.opacity(0.08)
                    if let t = cand.thumbnail {
                        Image(nsImage: t)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    }
                }
                .frame(width: 226, height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(selected ? Color.blue : Color.secondary.opacity(0.2), lineWidth: selected ? 2.5 : 1)
                )
                Text(cand.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(cand.subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color.blue.opacity(0.08) : Color.secondary.opacity(0.03)))
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            onStart(cand.choice, viewModel.currentConfig)
        })
        .help("单击选中此范围后点「● 开始录制」，或直接双击立即开录")
    }

    private func screenCard(_ card: ScreenCardModel) -> some View {
        let selected = viewModel.selectedSmartID == nil && viewModel.selectedChoice?.kind == .screen && viewModel.selectedChoice?.displayID == card.id
        return Button {
            viewModel.selectedSmartID = nil
            viewModel.selectedChoice = card.choice
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    thumbnailView(card.thumbnail, systemFallback: "display")
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.blue)
                            .padding(6)
                            .shadow(radius: 2)
                    }
                }
                Text(card.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary)
                Text(card.resolutionText).font(.system(size: 11)).foregroundStyle(.secondary)
                Text("录整个屏幕：上面显示什么录什么").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(selected ? Color.blue.opacity(0.1) : Color.secondary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.blue : Color.secondary.opacity(0.2), lineWidth: selected ? 2.5 : 1))
        }
        .buttonStyle(.plain)
    }

    private func windowCard(_ card: WindowCardModel) -> some View {
        let selected = viewModel.selectedSmartID == nil && viewModel.selectedChoice?.kind == .window && viewModel.selectedChoice?.windowID == card.id
        return Button {
            viewModel.selectedSmartID = nil
            viewModel.selectedChoice = card.choice
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    thumbnailView(card.thumbnail, systemFallback: "macwindow")
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.blue)
                            .padding(6)
                            .shadow(radius: 2)
                    }
                }
                Text(card.displayTitle).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(card.appName).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Text("尺寸 \(card.sizeText)").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(selected ? Color.blue.opacity(0.1) : Color.secondary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Color.blue : Color.secondary.opacity(0.2), lineWidth: selected ? 2.5 : 1))
        }
        .buttonStyle(.plain)
    }

    private func thumbnailView(_ image: NSImage?, systemFallback: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.06))
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).padding(4)
            } else {
                Image(systemName: systemFallback).font(.system(size: 32)).foregroundStyle(.secondary)
            }
        }
        .frame(height: 116)
    }
}
