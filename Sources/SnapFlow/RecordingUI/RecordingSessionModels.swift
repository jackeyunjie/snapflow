import AppKit
import Foundation

enum RecordingAudioLabels {
    static let orderedModes: [RecordingAudioMode] = [.system, .microphone, .mix, .none]

    static func title(for mode: RecordingAudioMode) -> String {
        switch mode {
        case .system: return "系统声音"
        case .microphone: return "麦克风"
        case .mix: return "系统+麦克风"
        case .none: return "静音"
        }
    }

    static func completionLabel(for mode: RecordingAudioMode) -> String {
        mode == .none ? "静音" : "含声音（\(title(for: mode))）"
    }
}

enum RecordingAutoStopMode: String, CaseIterable, Equatable {
    case manual
    case duration

    var shortTitle: String {
        switch self {
        case .manual: return "手动停止"
        case .duration: return "定时自动停"
        }
    }

    var summaryText: String {
        switch self {
        case .manual: return "不限分钟，手动停止保存"
        case .duration: return "到设定秒数自动停止保存"
        }
    }
}

enum RecordingAutoStopPreferences {
    static let modeKey = "SnapFlowAutoStopMode"
    static let secondsKey = "SnapFlowAutoStopSeconds"

    static var mode: RecordingAutoStopMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: modeKey),
                  let m = RecordingAutoStopMode(rawValue: raw) else { return .manual }
            return m
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modeKey) }
    }

    static var seconds: Double {
        get {
            let v = UserDefaults.standard.double(forKey: secondsKey)
            return v >= 5 ? v : 90
        }
        set { UserDefaults.standard.set(max(5, min(7200, newValue)), forKey: secondsKey) }
    }
}

struct RecordingSessionConfig: Equatable {
    var audioMode: RecordingAudioMode = .system
    var sizeCap: RecordingSizeCap = .original
    var showsCursor: Bool = true
    var fps: Int = 15
    var autoStopMode: RecordingAutoStopMode = RecordingAutoStopPreferences.mode
    var autoStopSeconds: Double = RecordingAutoStopPreferences.seconds
}

struct RecordingChoice: Equatable {
    enum Kind: String { case screen, window, area }

    let kind: Kind
    let displayID: UInt32
    let windowID: UInt32?
    let localRect: CGRect?
    let title: String
    let appName: String
    let sizePoints: CGSize

    static func screen(displayID: UInt32, title: String, pointSize: CGSize) -> RecordingChoice {
        RecordingChoice(kind: .screen, displayID: displayID, windowID: nil, localRect: nil, title: title, appName: "", sizePoints: pointSize)
    }

    static func window(windowID: UInt32, displayID: UInt32, title: String, appName: String, pointSize: CGSize) -> RecordingChoice {
        RecordingChoice(kind: .window, displayID: displayID, windowID: windowID, localRect: nil, title: title, appName: appName, sizePoints: pointSize)
    }

    static func area(displayID: UInt32, localRect: CGRect) -> RecordingChoice {
        RecordingChoice(kind: .area, displayID: displayID, windowID: nil, localRect: localRect, title: "手动框选区域", appName: "", sizePoints: localRect.size)
    }

    var target: ScreenRecordingTarget {
        switch kind {
        case .screen: return .display(displayID: displayID)
        case .window: return .window(windowID: windowID ?? 0)
        case .area: return .area(displayID: displayID, localRect: localRect ?? .zero)
        }
    }

    var displayName: String {
        switch kind {
        case .window:
            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanTitle.isEmpty { return appName }
            return appName.isEmpty ? cleanTitle : "\(appName) · \(cleanTitle)"
        case .screen:
            return "\(title)（整屏）"
        case .area:
            return "框选区域 \(Int(sizePoints.width))×\(Int(sizePoints.height))"
        }
    }

    var subtitleText: String {
        switch kind {
        case .screen:
            return "录整个屏幕：上面显示什么录什么"
        case .window:
            return "\(appName) · \(Int(sizePoints.width))×\(Int(sizePoints.height))"
        case .area:
            return "只录框选区域：\(Int(sizePoints.width))×\(Int(sizePoints.height))"
        }
    }
}

struct ScreenCardModel: Identifiable, Equatable {
    let id: UInt32
    let choice: RecordingChoice
    let title: String
    let resolutionText: String
    let scaleText: String
    var thumbnail: NSImage?

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.choice == rhs.choice && lhs.resolutionText == rhs.resolutionText }
}

struct WindowCardModel: Identifiable, Equatable {
    let id: UInt32
    let candidate: CaptureWindowCandidate
    let choice: RecordingChoice
    let displayTitle: String
    let appName: String
    let sizeText: String
    var thumbnail: NSImage?

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.choice == rhs.choice }
}

enum RecordingPickerFilter {
    static func filterWindows(_ candidates: [CaptureWindowCandidate], query: String) -> [CaptureWindowCandidate] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return candidates }
        return candidates.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.appName.localizedCaseInsensitiveContains(q)
        }
    }

    static func recommend(
        from candidates: [CaptureWindowCandidate],
        frontmostPID: Int32?,
        ownPID: Int32 = ProcessInfo.processInfo.processIdentifier
    ) -> CaptureWindowCandidate? {
        guard let pid = frontmostPID, pid != ownPID, pid > 0 else { return nil }
        let matching = candidates.filter { $0.processID == pid && $0.isOnScreen }
        if let titled = matching.first(where: { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return titled
        }
        return matching.max { lhs, rhs in
            lhs.cgFrame.width * lhs.cgFrame.height < rhs.cgFrame.width * rhs.cgFrame.height
        }
    }
}

enum RecordingOutputNaming {
    static let saveDirectoryDescription = "~/Movies/SnapFlow/"

    static func moviesDirectory(fileManager: FileManager = .default) -> URL {
        if let movies = fileManager.urls(for: .moviesDirectory, in: .userDomainMask).first {
            return movies.appendingPathComponent("SnapFlow", isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies/SnapFlow", isDirectory: true)
    }

    static func ensureDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func uniqueVideoURL(in directory: URL, date: Date = Date(), fileManager: FileManager = .default) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = "屏幕录制-\(formatter.string(from: date))"
        var candidate = directory.appendingPathComponent("\(base).mp4")
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base)-\(counter).mp4")
            counter += 1
        }
        return candidate
    }
}

enum RecordingHotKeyAction: Equatable {
    case openPicker
    case stopAndSave
    case ignore
}

enum RecordingToggleLogic {
    static func action(isRecording: Bool, isStopping: Bool) -> RecordingHotKeyAction {
        if isStopping { return .ignore }
        if isRecording { return .stopAndSave }
        return .openPicker
    }
}

enum RecordingSessionFactory {
    static let safetyCapSeconds = 86_400

    static func makeOptions(
        choice: RecordingChoice,
        config: RecordingSessionConfig,
        outputURL: URL,
        overwrite: Bool = false,
        allowsPermissionPrompt: Bool = true
    ) -> SegmentedRecordingOptions {
        var options = SegmentedRecordingOptions(
            displayID: choice.displayID != 0 ? choice.displayID : (NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 1),
            totalDurationSeconds: safetyCapSeconds,
            segmentDurationLimitSeconds: 300,
            fps: config.fps,
            maxWidth: 1920,
            audioMode: config.audioMode,
            outputURL: outputURL,
            overwrite: overwrite,
            allowsPermissionPrompt: allowsPermissionPrompt
        )
        options.captureTarget = choice.target
        options.sizeCap = config.sizeCap
        options.showsCursor = config.showsCursor
        options.manualStopPublishesOutput = true
        options.writeTimelineSidecar = false
        options.verifyFullDecode = false
        options.legacyDisplayPointSize = false
        return options
    }
}

@MainActor
final class NonSelfFrontmostTracker {
    static let shared = NonSelfFrontmostTracker()
    private(set) var lastFrontmostPID: Int32?
    private var observer: NSObjectProtocol?

    private init() {}

    func start() {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastFrontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        }
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            Task { @MainActor in self?.lastFrontmostPID = app.processIdentifier }
        }
    }
}
