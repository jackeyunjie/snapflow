import AppKit
import ScreenCaptureKit

struct CLIFrame: Encodable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    init(_ frame: CGRect) {
        x = frame.origin.x
        y = frame.origin.y
        width = frame.width
        height = frame.height
    }
}

struct CLIWindowInfo: Encodable {
    let windowID: UInt32
    let application: String
    let title: String
    let frame: CLIFrame
    let displayID: UInt32?
}

struct CLIWindowsResult: Encodable {
    let coordinateSpace: String
    let items: [CLIWindowInfo]
}

struct CLICapturePlan: Encodable {
    let dryRun: Bool
    let mode: String
    let windowID: UInt32?
    let displayID: UInt32?
    let rect: CLIFrame?
    let outputPath: String
}

struct CLICaptureResult: Encodable {
    let dryRun: Bool
    let mode: String
    let output: OutputDescriptor
}

@MainActor
enum AgentCaptureCommands {
    static func windows(_ arguments: CLIArguments) async throws {
        guard arguments.positionals.count <= 2,
              arguments.positionals.count == 1 || arguments.positionals[1] == "list" else {
            throw CLIError.usage("用法：snapflow windows list --json")
        }
        let service = CaptureService()
        service.allowsPermissionPrompt = false
        let windows = try await service.listAvailableWindows()
        let items = windows.map { window in
            CLIWindowInfo(
                windowID: window.windowID,
                application: window.owningApplication?.applicationName ?? "未知应用",
                title: window.title ?? "",
                frame: CLIFrame(window.frame),
                displayID: bestDisplay(for: window.frame)
            )
        }.sorted {
            ($0.application, $0.title, $0.windowID) < ($1.application, $1.title, $1.windowID)
        }
        CLIOutput.success(
            command: "windows list",
            result: CLIWindowsResult(coordinateSpace: "points-top-left-global", items: items)
        )
    }

    static func capture(_ arguments: CLIArguments) async throws {
        let mode = try arguments.requireOption("--mode")
        guard ["fullscreen", "window", "area"].contains(mode) else {
            throw CLIError.invalidInput("--mode 只支持 fullscreen、window、area")
        }
        let outputURL = OutputWriter.url(for: try arguments.requireOption("--output"))
        try OutputWriter.preflight(outputURL, overwrite: arguments.overwrite)

        let windowID = try parseUIntOption(arguments, name: "--window-id")
        let displayID = try parseUIntOption(arguments, name: "--display")
        let rect = try parseRect(arguments.options["--rect"])
        switch mode {
        case "window": _ = try arguments.requireOption("--window-id")
        case "area":
            _ = try arguments.requireOption("--display")
            _ = try arguments.requireOption("--rect")
        default: break
        }
        if let rect, !valid(rect: rect) {
            throw CLIError.invalidInput("--rect 必须是有限的正尺寸 x,y,width,height")
        }

        if arguments.dryRun {
            CLIOutput.success(
                command: "capture",
                result: CLICapturePlan(
                    dryRun: true,
                    mode: mode,
                    windowID: windowID,
                    displayID: displayID,
                    rect: rect,
                    outputPath: outputURL.path
                )
            )
        }

        let service = CaptureService()
        service.allowsPermissionPrompt = false
        let image = try await capture(service: service, mode: mode, windowID: windowID, displayID: displayID, rect: rect)
        let descriptor = try OutputWriter.writeImage(image, to: outputURL, overwrite: arguments.overwrite)
        CLIOutput.success(
            command: "capture",
            result: CLICaptureResult(dryRun: false, mode: mode, output: descriptor)
        )
    }

    @MainActor
    private static func capture(service: CaptureService, mode: String, windowID: UInt32?, displayID: UInt32?, rect: CLIFrame?) async throws -> NSImage {
        try await withCheckedThrowingContinuation { continuation in
            service.onCapture = { result in
                withExtendedLifetime(service) {}
                continuation.resume(returning: result.image)
            }
            service.onFailure = { error in
                withExtendedLifetime(service) {}
                continuation.resume(throwing: error)
            }
            service.onCancel = {
                continuation.resume(throwing: CLIError.invalidInput("截图已取消"))
            }
            switch mode {
            case "fullscreen": service.captureFullscreen(displayID: displayID)
            case "window": service.captureWindow(id: windowID ?? 0)
            case "area":
                guard let rect else {
                    continuation.resume(throwing: CLIError.usage("区域截图需要 --rect"))
                    return
                }
                service.captureArea(rect: rect.cgRect, displayID: displayID)
            default:
                continuation.resume(throwing: CLIError.invalidInput("未知截图模式"))
            }
        }
    }

    private static func parseUIntOption(_ arguments: CLIArguments, name: String) throws -> UInt32? {
        guard let value = arguments.options[name] else { return nil }
        guard let number = UInt32(value), number > 0 else {
            throw CLIError.invalidInput("\(name) 必须是正整数：\(value)")
        }
        return number
    }

    private static func parseRect(_ value: String?) throws -> CLIFrame? {
        guard let value else { return nil }
        let parts = value.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let values = parts.compactMap { Double($0) }
        guard parts.count == 4, values.count == 4, values.allSatisfy({ $0.isFinite }) else {
            throw CLIError.invalidInput("--rect 格式应为 x,y,width,height，例如 120,80,1440,900")
        }
        return CLIFrame(CGRect(x: values[0], y: values[1], width: values[2], height: values[3]))
    }

    private static func valid(rect: CLIFrame) -> Bool {
        let values = [rect.x, rect.y, rect.width, rect.height]
        return values.allSatisfy { $0.isFinite && abs($0) <= 1_000_000 } && rect.width >= 1 && rect.height >= 1
    }

    private static func bestDisplay(for frame: CGRect) -> UInt32? {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let cocoaFrame = CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        let screen = NSScreen.screens.max { lhs, rhs in
            lhs.frame.intersection(cocoaFrame).width * lhs.frame.intersection(cocoaFrame).height <
            rhs.frame.intersection(cocoaFrame).width * rhs.frame.intersection(cocoaFrame).height
        }
        return screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
    }
}

extension CLIFrame {
    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}
