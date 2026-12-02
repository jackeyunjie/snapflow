import AppKit
import ScreenCaptureKit

@MainActor
final class CaptureService: NSObject {
    var onCapture: ((CaptureResult) -> Void)?
    var onFailure: ((Error) -> Void)?
    var onCancel: (() -> Void)?

    private var selectionWindow: NSPanel?
    private var generation: UInt = 0
    private var lastOperation: (() -> Void)?

    func captureFullscreen() {
        let token = begin { [weak self] in self?.captureFullscreen() }
        Task { @MainActor in
            do {
                let screen = try currentScreen()
                let image = try await captureDisplay(screen: screen)
                guard token == generation else { return }
                onCapture?(CaptureResult(image: image, source: .fullscreen))
            } catch {
                guard token == generation else { return }
                onFailure?(mapped(error))
            }
        }
    }

    func captureArea() {
        let token = begin { [weak self] in self?.captureArea() }
        Task { @MainActor in
            do {
                let screen = try currentScreen()
                let background = try await captureDisplay(screen: screen)
                guard token == generation else { return }
                let window = AreaSelectionWindow(screen: screen, image: background) { [weak self] image in
                    guard let self, token == self.generation else { return }
                    self.selectionWindow = nil
                    if let image {
                        self.onCapture?(CaptureResult(image: image, source: .area))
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
        try await shareableContent().windows.filter {
            $0.windowLayer == 0 && $0.frame.width >= 60 && $0.frame.height >= 60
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
                let filter = SCContentFilter(desktopIndependentWindow: selected)
                let configuration = configuration(scale: screen.backingScaleFactor)
                configuration.width = max(64, Int(selected.frame.width * screen.backingScaleFactor))
                configuration.height = max(64, Int(selected.frame.height * screen.backingScaleFactor))
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                guard token == generation else { return }
                onCapture?(CaptureResult(image: Self.normalized(image), source: .window))
            } catch {
                guard token == generation else { return }
                onFailure?(mapped(error))
            }
        }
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

    private func currentScreen() throws -> NSScreen {
        let location = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(location, $0.frame, false) }) ?? NSScreen.main else {
            throw CaptureError.displayUnavailable
        }
        return screen
    }

    private func shareableContent() async throws -> SCShareableContent {
        if !CGPreflightScreenCaptureAccess() {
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
