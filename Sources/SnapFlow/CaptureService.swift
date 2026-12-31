import AppKit
import ScreenCaptureKit

@MainActor
final class CaptureService: NSObject {
    var onCapture: ((CaptureResult) -> Void)?
    var onFailure: ((Error) -> Void)?
    var onCancel: (() -> Void)?
    var onScrollCapture: ((CGRect, UInt32) -> Void)?

    var allowsPermissionPrompt = true

    private var selectionWindow: NSPanel?
    private var generation: UInt = 0
    private var lastOperation: (() -> Void)?

    func captureFullscreen() {
        captureFullscreen(displayID: nil)
    }

    func captureFullscreen(displayID: UInt32?) {
        let token = begin { [weak self] in self?.captureFullscreen(displayID: displayID) }
        Task { @MainActor in
            do {
                let screen = try currentScreen(displayID: displayID)
                let image = try await captureDisplay(screen: screen)
                guard token == generation else { return }
                onCapture?(CaptureResult(image: image, source: .fullscreen))
            } catch {
                guard token == generation else { return }
                onFailure?(mapped(error))
            }
        }
    }

    func captureArea(preferScrollCapture: Bool = false, preferredAction: AreaActionKind = .copyImage) {
        if let existing = selectionWindow, existing.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let token = begin { [weak self] in self?.captureArea(preferScrollCapture: preferScrollCapture, preferredAction: preferredAction) }
        Task { @MainActor in
            do {
                let screen = try currentScreen()
                try await self.showAreaWindow(screen: screen, presetLocalRect: nil, preferScrollCapture: preferScrollCapture, preferredAction: preferredAction, token: token)
            } catch {
                guard token == generation else { return }
                self.onFailure?(self.mapped(error))
            }
        }
    }

    func captureArea(rect: CGRect, displayID: UInt32?) {
        let token = begin { [weak self] in self?.captureArea(rect: rect, displayID: displayID) }
        Task { @MainActor in
            do {
                let screen = try currentScreen(displayID: displayID)
                let resolvedDisplayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? displayID
                let image = try await captureRegion(rect: rect, displayID: displayID)
                guard token == generation else { return }
                onCapture?(CaptureResult(
                    image: image, source: .area, region: rect.standardized, displayID: resolvedDisplayID
                ))
            } catch {
                guard token == generation else { return }
                onFailure?(mapped(error))
            }
        }
    }

    func captureRegion(rect: CGRect, displayID: UInt32? = nil) async throws -> NSImage {
        let screen = try currentScreen(displayID: displayID)
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        let requested = rect.standardized
        guard requested.width >= 1, requested.height >= 1, bounds.contains(requested) else {
            throw CaptureError.invalidSelection
        }
        let content = try await shareableContent()
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let display = content.displays.first(where: { $0.displayID == number }) else {
            throw CaptureError.displayUnavailable
        }
        let ownBundle = Bundle.main.bundleIdentifier
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        let excluded = content.windows.filter {
            $0.owningApplication?.processID == ownProcess ||
            ($0.owningApplication?.bundleIdentifier != nil && $0.owningApplication?.bundleIdentifier == ownBundle)
        }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let scale = screen.backingScaleFactor
        let expectedW = max(1, Int((requested.width * scale).rounded()))
        let expectedH = max(1, Int((requested.height * scale).rounded()))
        let directConfig = configuration(scale: scale)
        directConfig.sourceRect = requested
        directConfig.width = expectedW
        directConfig.height = expectedH
        if let direct = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: directConfig),
           abs(direct.width - expectedW) <= 2, abs(direct.height - expectedH) <= 2 {
            return Self.normalized(direct)
        }

        let background = try await captureDisplay(screen: screen, content: content)
        guard let source = background.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw CaptureError.invalidSelection
        }
        let scaleX = background.size.width / screen.frame.width
        let scaleY = background.size.height / screen.frame.height
        let crop = CGRect(
            x: (requested.minX * scaleX).rounded(.down),
            y: (requested.minY * scaleY).rounded(.down),
            width: (requested.width * scaleX).rounded(),
            height: (requested.height * scaleY).rounded()
        ).integral
        let bounded = crop.intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard !bounded.isEmpty, bounded.width >= 1, bounded.height >= 1,
              let cropped = source.cropping(to: bounded) else {
            throw CaptureError.invalidSelection
        }
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
    }

    func captureWindow() {
        let token = begin { [weak self] in self?.captureWindow() }
        Task { @MainActor in
            do {
                _ = try await shareableContent()
                let candidates = try await candidateWindowsForSwitching()
                guard token == generation else { return }
                presentWindowPicker(candidates: candidates, areaPreferScroll: nil, token: token)
            } catch {
                guard token == generation else { return }
                self.onFailure?(self.mapped(error))
            }
        }
    }

    func listAvailableWindows() async throws -> [SCWindow] {
        let candidates = try await candidateWindowsForSwitching()
        let ids = Set(candidates.map { $0.windowID })
        let content = try await shareableContent(onScreenOnly: false)
        return content.windows.filter { ids.contains($0.windowID) }
    }

    func captureWindow(id: UInt32) {
        let token = begin { [weak self] in self?.captureWindow(id: id) }
        Task { @MainActor in
            do {
                let image = try await captureWindowReliable(id: id)
                guard token == generation else { return }
                self.onCapture?(CaptureResult(image: image, source: .window))
            } catch {
                guard token == generation else { return }
                self.onFailure?(self.mapped(error))
            }
        }
    }

    func candidateWindowsForSwitching() async throws -> [CaptureWindowCandidate] {
        let content = try await shareableContent(onScreenOnly: false)
        let (meta, order) = Self.cgWindowMeta()
        var zMap: [UInt32: Int] = [:]
        for (idx, wid) in order.enumerated() where zMap[wid] == nil { zMap[wid] = idx }
        let ownBundle = Bundle.main.bundleIdentifier
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var raw: [(candidate: CaptureWindowCandidate, zIndex: Int)] = []
        for w in content.windows {
            let wid = w.windowID
            if let pidVal = w.owningApplication?.processID,
               let bundlePath = NSRunningApplication(processIdentifier: pidVal)?.bundleURL?.path,
               bundlePath.contains(".app/Contents/") {
                continue
            }
            let m = meta[wid]
            let alpha = m?.alpha ?? 1.0
            let onscreen = m?.onscreen ?? false
            let appName = w.owningApplication?.applicationName ?? "应用"
            if let cand = WindowCandidateRules.makeCandidate(
                windowID: wid,
                processID: w.owningApplication?.processID ?? 0,
                appName: appName,
                title: w.title ?? "",
                bundleID: w.owningApplication?.bundleIdentifier,
                layer: w.windowLayer,
                alpha: alpha,
                cgFrame: m?.frame ?? w.frame,
                isOnScreen: onscreen,
                ownBundleID: ownBundle,
                ownProcessID: ownPID
            ) {
                raw.append((cand, zMap[wid] ?? 99999))
            }
        }
        return WindowCandidateRules.deduplicateAndSort(raw)
    }

    private func presentWindowPicker(candidates: [CaptureWindowCandidate], areaPreferScroll: Bool?, token: UInt) {
        let picker = WindowSwitchPickerWindow(candidates: candidates)
        picker.onSwitchAndFrame = { [weak self] cand in
            guard let self else { return }
            self.selectionWindow = nil
            Task { @MainActor in
                let prefer = areaPreferScroll ?? false
                await self.enterWindowThenShowArea(candidate: cand, preferScroll: prefer, token: token)
            }
        }
        picker.onDirectCapture = { [weak self] cand in
            guard let self else { return }
            self.selectionWindow = nil
            self.captureWindow(id: cand.windowID)
        }
        picker.onCancelPicker = { [weak self] in
            guard let self, token == self.generation else { return }
            self.selectionWindow = nil
            self.onCancel?()
        }
        selectionWindow = picker
        picker.present()
    }

    private func enterWindowThenShowArea(candidate: CaptureWindowCandidate, preferScroll: Bool, token: UInt) async {
        guard token == generation else { return }
        do {
            let located = try await activateAndLocateWindow(id: candidate.windowID, pid: candidate.processID)
            guard token == generation else { return }
            try await showAreaWindow(screen: located.screen, presetLocalRect: located.localRect, preferScrollCapture: preferScroll, token: token)
        } catch {
            guard token == generation else { return }
            self.onFailure?(self.mapped(error))
        }
    }

    private func showAreaWindow(screen: NSScreen, presetLocalRect: CGRect?, preferScrollCapture: Bool, preferredAction: AreaActionKind = .copyImage, token: UInt) async throws {
        guard token == generation else { return }
        let background = try await captureDisplay(screen: screen)
        guard token == generation else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let candidates = (try? await candidateWindowsForSwitching()) ?? []
        let hints: [AreaWindowHint] = candidates.compactMap { cand in
            guard cand.isOnScreen else { return nil }
            let local = WindowCandidateRules.localRectInScreen(cgFrame: cand.cgFrame, screenFrame: screen.frame, primaryHeight: primaryHeight)
            guard local.width >= 40, local.height >= 40,
                  local.intersects(CGRect(origin: .zero, size: screen.frame.size)) else { return nil }
            return AreaWindowHint(rect: local.intersection(CGRect(origin: .zero, size: screen.frame.size)), label: cand.appName)
        }
        guard token == generation else { return }
        let window = AreaSelectionWindow(
            screen: screen,
            image: background,
            preferScrollCapture: preferScrollCapture,
            preferredAction: preferredAction,
            initialSelection: presetLocalRect,
            windowHints: hints,
            onScrollCapture: { [weak self] rect in
                guard let self, token == self.generation else { return }
                self.selectionWindow = nil
                let screenID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
                if let screenID, self.onScrollCapture != nil {
                    self.onScrollCapture?(rect, screenID)
                } else if let screenID {
                    self.captureArea(rect: rect, displayID: screenID)
                }
            },
            onPickOtherWindow: { [weak self] in
                guard let self, token == self.generation else { return }
                self.selectionWindow?.close()
                self.selectionWindow = nil
                Task { @MainActor [weak self] in
                    guard let self, token == self.generation else { return }
                    do {
                        let cands = try await self.candidateWindowsForSwitching()
                        guard token == self.generation else { return }
                        self.presentWindowPicker(candidates: cands, areaPreferScroll: preferScrollCapture, token: token)
                    } catch {
                        guard token == self.generation else { return }
                        self.onFailure?(self.mapped(error))
                    }
                }
            },
            onRefreshBackground: { [weak self] in
                guard let self else { return nil }
                return try? await self.captureDisplay(screen: screen)
            }
        ) { [weak self] selection in
            guard let self, token == self.generation else { return }
            self.selectionWindow = nil
            if let selection {
                self.onCapture?(CaptureResult(
                    image: selection.image, source: .area, region: selection.region,
                    displayID: screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                    actionKind: selection.actionKind
                ))
            } else {
                self.onCancel?()
            }
        }
        selectionWindow = window
        window.present()
    }

    private struct WindowMetaEntry {
        let alpha: Double
        let onscreen: Bool
        let frame: CGRect
        let pid: Int32
        let owner: String
        let title: String
    }

    private static func cgWindowMeta() -> (meta: [UInt32: WindowMetaEntry], order: [UInt32]) {
        let raw = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var meta: [UInt32: WindowMetaEntry] = [:]
        var order: [UInt32] = []
        for w in raw {
            let wid: UInt32
            if let n = w["kCGWindowNumber"] as? UInt32 { wid = n } else if let i = w["kCGWindowNumber"] as? Int { wid = UInt32(i) } else { continue }
            let alpha = (w["kCGWindowAlpha"] as? NSNumber)?.doubleValue ?? (w["kCGWindowAlpha"] as? Double ?? 1)
            let onscreen = (w["kCGWindowIsOnscreen"] as? Bool) ?? false
            var frame = CGRect.zero
            if let dict = w["kCGWindowBounds"] as? [String: Any] {
                frame = CGRect(dictionaryRepresentation: dict as CFDictionary) ?? .zero
            }
            let pid: Int32
            if let p = w["kCGWindowOwnerPID"] as? Int32 { pid = p } else if let pi = w["kCGWindowOwnerPID"] as? Int { pid = Int32(pi) } else { pid = 0 }
            let title = (w["kCGWindowName"] as? String) ?? ""
            let owner = (w["kCGWindowOwnerName"] as? String) ?? ""
            meta[wid] = WindowMetaEntry(alpha: alpha, onscreen: onscreen, frame: frame, pid: pid, owner: owner, title: title)
            order.append(wid)
        }
        return (meta, order)
    }

    func activateAndLocateWindow(id: UInt32, pid: pid_t, ownerName: String = "") async throws -> (localRect: CGRect, screen: NSScreen, cgFrame: CGRect) {
        selectionWindow?.close()
        selectionWindow = nil
        guard let app = NSRunningApplication(processIdentifier: pid) else {
            throw CaptureError.windowUnavailable
        }
        app.activate(options: [.activateIgnoringOtherApps])

        var effectiveID = id
        var foundFrame: CGRect?
        var appeared = false
        let startTime = Date()
        let fallbackAfter = startTime.addingTimeInterval(1.5)
        let deadline = startTime.addingTimeInterval(3.5)
        while Date() < deadline {
            let (meta, _) = Self.cgWindowMeta()
            if Date() >= fallbackAfter, meta[effectiveID]?.onscreen != true {
                let pool = meta.filter { _, m in
                    (m.pid == pid || (!ownerName.isEmpty && m.owner == ownerName)) &&
                    m.onscreen && m.alpha > 0.05 &&
                    m.frame.width >= 240 && m.frame.height >= 160
                }
                let titled = pool.filter { !$0.value.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let chosenPool = titled.isEmpty ? pool : titled
                let alt = chosenPool.max { $0.value.frame.width * $0.value.frame.height < $1.value.frame.width * $1.value.frame.height }
                if let altID = alt?.key {
                    effectiveID = altID
                    foundFrame = nil
                }
            }
            if let m = meta[effectiveID], m.onscreen, m.alpha > 0.05, m.frame.width >= 40, m.frame.height >= 40 {
                if let prev = foundFrame, abs(prev.minX - m.frame.minX) < 2, abs(prev.minY - m.frame.minY) < 2 {
                    appeared = true
                    foundFrame = m.frame
                    break
                }
                foundFrame = m.frame
            }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        guard appeared, let frame = foundFrame else {
            throw CaptureError.captureFailed("目标窗口未能在前台显示（可能已最小化或被系统隐藏）。请先在 Dock 点一下该应用窗口再截图。")
        }
        try? await Task.sleep(nanoseconds: 350_000_000)

        let (metaAfter, _) = Self.cgWindowMeta()
        let finalCG = metaAfter[effectiveID]?.frame ?? frame
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let screenFrames = NSScreen.screens.map { $0.frame }
        guard let targetSF = WindowCandidateRules.screenFrame(forCG: finalCG, screens: screenFrames, primaryHeight: primaryHeight),
              let screen = NSScreen.screens.first(where: { $0.frame == targetSF }) ?? NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) else {
            throw CaptureError.displayUnavailable
        }
        let local = WindowCandidateRules.localRectInScreen(cgFrame: finalCG, screenFrame: screen.frame, primaryHeight: primaryHeight)
        let screenLocalBounds = CGRect(origin: .zero, size: screen.frame.size)
        let bounded = local.intersection(screenLocalBounds)
        guard bounded.width >= 20, bounded.height >= 20 else {
            throw CaptureError.invalidSelection
        }
        return (bounded, screen, finalCG)
    }

    private func captureWindowReliable(id: UInt32) async throws -> NSImage {
        let content = try await shareableContent(onScreenOnly: false)
        guard let scWin = content.windows.first(where: { $0.windowID == id }) else {
            throw CaptureError.windowUnavailable
        }
        let pid = scWin.owningApplication?.processID ?? 0
        let ownerName = scWin.owningApplication?.applicationName ?? ""
        let located = try await activateAndLocateWindow(id: id, pid: pid, ownerName: ownerName)
        let screen = located.screen
        let localRect = located.localRect
        let image = try await captureDisplay(screen: screen)
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw CaptureError.invalidSelection
        }
        let scaleX = image.size.width / screen.frame.width
        let scaleY = image.size.height / screen.frame.height
        let crop = CGRect(
            x: (localRect.minX * scaleX).rounded(.down),
            y: (localRect.minY * scaleY).rounded(.down),
            width: (localRect.width * scaleX).rounded(),
            height: (localRect.height * scaleY).rounded()
        ).integral.intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard crop.width >= 8, crop.height >= 8, let cropped = source.cropping(to: crop) else {
            throw CaptureError.invalidSelection
        }
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
    }

    func cancel() {
        generation &+= 1
        lastOperation = nil
        selectionWindow?.close()
        selectionWindow = nil
    }

    func retryLastOperation() {
        lastOperation?()
    }

    private func begin(_ operation: @escaping () -> Void) -> UInt {
        generation &+= 1
        lastOperation = operation
        selectionWindow?.close()
        selectionWindow = nil
        return generation
    }

    private func currentScreen(displayID: UInt32? = nil) throws -> NSScreen {
        if let displayID {
            guard let screen = NSScreen.screens.first(where: {
                $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 == displayID
            }) else {
                throw CaptureError.displayUnavailable
            }
            return screen
        }
        let location = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(location, $0.frame, false) }) ?? NSScreen.main else {
            throw CaptureError.displayUnavailable
        }
        return screen
    }

    private func screen(for window: SCWindow) -> NSScreen? {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let cocoaFrame = CGRect(
            x: window.frame.minX,
            y: primaryHeight - window.frame.maxY,
            width: window.frame.width,
            height: window.frame.height
        )
        return NSScreen.screens.max { lhs, rhs in
            let lhsArea = lhs.frame.intersection(cocoaFrame).width * lhs.frame.intersection(cocoaFrame).height
            let rhsArea = rhs.frame.intersection(cocoaFrame).width * rhs.frame.intersection(cocoaFrame).height
            return lhsArea < rhsArea
        }
    }

    private func shareableContent(onScreenOnly: Bool = true) async throws -> SCShareableContent {
        if !CGPreflightScreenCaptureAccess() {
            guard allowsPermissionPrompt else { throw CaptureError.permissionRequired }
            let granted = CGRequestScreenCaptureAccess()
            guard granted else { throw CaptureError.permissionRequired }
        }
        return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: onScreenOnly)
    }

    private func captureDisplay(screen: NSScreen, content: SCShareableContent? = nil) async throws -> NSImage {
        let resolvedContent: SCShareableContent
        if let content {
            resolvedContent = content
        } else {
            resolvedContent = try await shareableContent()
        }
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let display = resolvedContent.displays.first(where: { $0.displayID == number }) else {
            throw CaptureError.displayUnavailable
        }
        let ownBundle = Bundle.main.bundleIdentifier
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        let excluded = resolvedContent.windows.filter {
            $0.owningApplication?.processID == ownProcess ||
            ($0.owningApplication?.bundleIdentifier != nil && $0.owningApplication?.bundleIdentifier == ownBundle)
        }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let configuration = configuration(scale: screen.backingScaleFactor)
        configuration.width = max(64, Int(screen.frame.width * screen.backingScaleFactor))
        configuration.height = max(64, Int(screen.frame.height * screen.backingScaleFactor))
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return Self.normalized(image)
    }

    private func configuration(scale: CGFloat) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.showsCursor = false
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.queueDepth = 1
        return configuration
    }

    private static func normalized(_ image: CGImage) -> NSImage {
        NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    private func mapped(_ error: Error) -> Error {
        if let captureError = error as? CaptureError { return captureError }
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain && [-3801, -3803].contains(nsError.code) {
            return CaptureError.permissionRequired
        }
        let description = error.localizedDescription
        if description.localizedCaseInsensitiveContains("permission") ||
            description.localizedCaseInsensitiveContains("declined") ||
            description.localizedCaseInsensitiveContains("not authorized") ||
            description.contains("权限") || description.contains("授权") || description.contains("拒绝") {
            return CaptureError.permissionRequired
        }
        return CaptureError.captureFailed("截图失败：\(description)")
    }
}
