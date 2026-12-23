import AppKit
import CoreGraphics

struct CaptureWindowCandidate: Equatable {
    let windowID: UInt32
    let processID: Int32
    let appName: String
    let title: String
    let bundleID: String?
    let cgFrame: CGRect
    let isOnScreen: Bool
}

enum WindowCandidateRules {
    static let minimumWindowSize = CGSize(width: 240, height: 160)

    static func isExcludedOwner(_ appName: String, title: String) -> Bool {
        let exactBlocked = ["WindowManager", "CursorUIViewService", "loginwindow", "聚焦", "Dock", "NotificationCenter"]
        if exactBlocked.contains(appName) { return true }
        if appName.contains("自动填充") || appName.contains("AutoFill") || appName.contains("Open and Save Panel") {
            return true
        }
        if title == "Gesture Blocking Overlay" || title == "App Icon Window" {
            return true
        }
        return false
    }

    static func makeCandidate(
        windowID: UInt32,
        processID: Int32,
        appName: String,
        title: String,
        bundleID: String?,
        layer: Int,
        alpha: Double,
        cgFrame: CGRect,
        isOnScreen: Bool,
        ownBundleID: String?,
        ownProcessID: Int32
    ) -> CaptureWindowCandidate? {
        guard layer == 0 else { return nil }
        guard alpha > 0.05 else { return nil }
        guard cgFrame.width >= minimumWindowSize.width, cgFrame.height >= minimumWindowSize.height else { return nil }
        guard cgFrame.width.isFinite, cgFrame.height.isFinite else { return nil }
        if processID == ownProcessID { return nil }
        if let ownBundleID, bundleID == ownBundleID { return nil }
        if isExcludedOwner(appName, title: title) { return nil }
        if abs(cgFrame.width - 500) < 1, abs(cgFrame.height - 500) < 1, cgFrame.minY >= 500 { return nil }
        return CaptureWindowCandidate(
            windowID: windowID,
            processID: processID,
            appName: appName,
            title: title,
            bundleID: bundleID,
            cgFrame: cgFrame,
            isOnScreen: isOnScreen
        )
    }

    static func deduplicateAndSort(_ candidates: [(candidate: CaptureWindowCandidate, zIndex: Int)]) -> [CaptureWindowCandidate] {
        func hasTitle(_ c: CaptureWindowCandidate) -> Bool {
            !c.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let sorted = candidates.sorted { lhs, rhs in
            if hasTitle(lhs.candidate) != hasTitle(rhs.candidate) { return hasTitle(lhs.candidate) }
            if lhs.candidate.isOnScreen != rhs.candidate.isOnScreen { return lhs.candidate.isOnScreen }
            if lhs.zIndex != rhs.zIndex { return lhs.zIndex < rhs.zIndex }
            return lhs.candidate.windowID < rhs.candidate.windowID
        }
        var kept: [(candidate: CaptureWindowCandidate, zIndex: Int)] = []
        for item in sorted {
            let dominated = kept.contains { existing in
                guard existing.candidate.processID == item.candidate.processID else { return false }
                let a = existing.candidate.cgFrame
                let b = item.candidate.cgFrame
                let inter = a.intersection(b)
                guard !inter.isNull, inter.width > 0, inter.height > 0 else { return false }
                let minArea = min(a.width * a.height, b.width * b.height)
                let maxArea = max(a.width * a.height, b.width * b.height)
                guard minArea > 0, minArea / maxArea >= 0.8 else { return false }
                return (inter.width * inter.height) / minArea > 0.85
            }
            if !dominated {
                kept.append(item)
            }
        }
        return kept.map { $0.candidate }
    }

    static func localRectInScreen(cgFrame: CGRect, screenFrame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: cgFrame.minX - screenFrame.minX,
            y: screenFrame.maxY - primaryHeight + cgFrame.minY,
            width: cgFrame.width,
            height: cgFrame.height
        )
    }

    static func appKitFrame(fromCG cgFrame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: cgFrame.minX,
            y: primaryHeight - cgFrame.maxY,
            width: cgFrame.width,
            height: cgFrame.height
        )
    }

    static func screenFrame(forCG cgFrame: CGRect, screens: [CGRect], primaryHeight: CGFloat) -> CGRect? {
        let appKitRect = appKitFrame(fromCG: cgFrame, primaryHeight: primaryHeight)
        var best: CGRect?
        var bestArea: CGFloat = -1
        for rect in screens {
            let inter = rect.intersection(appKitRect)
            let area = inter.isNull ? 0 : inter.width * inter.height
            if area > bestArea {
                bestArea = area
                best = rect
            }
        }
        return bestArea > 0 ? best : nil
    }
}
