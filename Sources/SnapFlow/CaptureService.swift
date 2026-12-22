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

    func captureArea(preferScrollCapture: Bool = false) {
        let token = begin { [weak self] in self?.captureArea(preferScrollCapture: preferScrollCapture) }
        Task { @MainActor in
            do {
                let screen = try currentScreen()
                let background = try await captureDisplay(screen: screen)
                guard token == generation else { return }
                let window = AreaSelectionWindow(
                    screen: screen,
                    image: background,
                    preferScrollCapture: preferScrollCapture,
                    onScrollCapture: { [weak self] rect in
                        guard let self else { return }
                        self.selectionWindow = nil
                        guard token == self.generation else { return }
                        let screenID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
                        if let callback = self.onScrollCapture, let screenID {
                            callback(rect, screenID)
                        } else if let screenID {
                            self.captureArea(rect: rect, displayID: screenID)
                        }
                    }
                ) { [weak self] selection in
                    guard let self, token == self.generation else { return }
                    self.selectionWindow = nil
                    if let selection {
                        self.onCapture?(CaptureResult(
                            image: selection.image, source: .area, region: selection.region,
                            displayID: screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
                        ))
                    } else {
                        self.onCancel?()
                    }
                }
                selectionWindow = window
                window.present()
            } catch {
                guard token == generation else { return }
                onFailure?(mapped(error))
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
                let screen = try currentScreen()
                let content = try await shareableContent()
                guard token == generation else { return }
                let background = try await captureDisplay(screen: screen, content: content)
                guard token == generation else { return }
                let window = WindowSelectionWindow(screen: screen, image: background, windows: content.windows) { [weak self] selected in
                    guard let self, token == self.generation else { return }
                    self.selectionWindow = nil
                    guard let selected else {
                        self.onCancel?()
                        return
                    }
                    if CommandLine.arguments.contains("--capture-window") {
                        print("Selected window: \(selected.owningApplication?.applicationName ?? "?") / \(selected.title ?? "") / \(selected.frame)")
                    }
                    Task { @MainActor in
                        do {
                            let filter = SCContentFilter(desktopIndependentWindow: selected)
                            let configuration = self.configuration(scale: screen.backingScaleFactor)
                            configuration.width = max(64, Int(selected.frame.width * screen.backingScaleFactor))
                            configuration.height = max(64, Int(selected.frame.height * screen.backingScaleFactor))
                            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                            guard token == self.generation else { return }
                            self.onCapture?(CaptureResult(image: Self.normalized(image), source: .window))
                        } catch {
                            guard token == self.generation else { return }
                            self.onFailure?(self.mapped(error))
                        }
                    }
                }
                selectionWindow = window
                window.present()
            } catch {
                guard token == generation else { return }
                onFailure?(mapped(error))
            }
        }
    }

    func listAvailableWindows() async throws -> [SCWindow] {
        let ownBundle = Bundle.main.bundleIdentifier
        return try await shareableContent().windows.filter {
            $0.windowLayer == 0 && $0.frame.width >= 60 && $0.frame.height >= 60 &&
            $0.owningApplication?.bundleIdentifier != ownBundle &&
            $0.owningApplication?.applicationName != "WindowManager" &&
            $0.title != "Gesture Blocking Overlay" && $0.title != "App Icon Window"
        }
    }

    func captureWindow(id: UInt32) {
        let token = begin { [weak self] in self?.captureWindow(id: id) }
        Task { @MainActor in
            do {
                let screen = try currentScreen()
                let content = try await shareableContent()
                guard let selected = content.windows.first(where: { $0.windowID == id }) else {
                    throw CaptureError.windowUnavailable
                }
                let targetScreen = self.screen(for: selected) ?? screen
                let filter = SCContentFilter(desktopIndependentWindow: selected)
                let configuration = configuration(scale: targetScreen.backingScaleFactor)
                configuration.width = max(64, Int(selected.frame.width * targetScreen.backingScaleFactor))
                configuration.height = max(64, Int(selected.frame.height * targetScreen.backingScaleFactor))
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                guard token == generation else { return }
                onCapture?(CaptureResult(image: Self.normalized(image), source: .window))
            } catch {
                guard token == generation else { return }
                onFailure?(mapped(error))
            }
        }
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

    private func shareableContent() async throws -> SCShareableContent {
        if !CGPreflightScreenCaptureAccess() {
            guard allowsPermissionPrompt else { throw CaptureError.permissionRequired }
            let granted = CGRequestScreenCaptureAccess()
            guard granted else { throw CaptureError.permissionRequired }
        }
        return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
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
