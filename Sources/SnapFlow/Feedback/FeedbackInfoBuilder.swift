import AppKit
import Darwin
import Foundation

@MainActor
enum RuntimeErrorLog {
    static var lastMessage: String?

    static func record(_ error: Error) {
        let text = error.localizedDescription
        if !text.isEmpty { lastMessage = text }
    }
}

enum FeedbackInfoBuilder {
    static let maxFieldLength = 600

    private static let keyPattern = try! NSRegularExpression(pattern: #"sk-[A-Za-z0-9_\-]{6,}"#)
    private static let kvPattern = try! NSRegularExpression(
        pattern: #"(api[_ -]?key|token|password|authorization)\s*[:=]\s*[^\s,;，。]{4,}"#,
        options: [.caseInsensitive]
    )

    static func redactSecrets(_ text: String) -> String {
        var s = text
        s = keyPattern.stringByReplacingMatches(
            in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "sk-***"
        )
        s = kvPattern.stringByReplacingMatches(
            in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1=***"
        )
        return s
    }

    static func sanitizeField(_ text: String?, maxLength: Int = maxFieldLength) -> String {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return "" }
        let redacted = redactSecrets(raw)
        if redacted.count > maxLength {
            return String(redacted.prefix(maxLength)) + "…"
        }
        return redacted
    }

    static func buildReport(
        appVersionText: String,
        systemText: String,
        archText: String,
        memoryText: String,
        screenText: String,
        keyConfiguredText: String,
        lastError: String?,
        userNote: String
    ) -> String {
        let errorPart = sanitizeField(lastError)
        let notePart = sanitizeField(userNote)
        let lines = [
            "【SnapFlow 试用反馈】",
            "时间：" + timestamp(),
            "软件版本：" + sanitizeField(appVersionText, maxLength: 120),
            "系统：" + sanitizeField(systemText, maxLength: 120),
            "芯片架构：" + sanitizeField(archText, maxLength: 40),
            "内存：" + sanitizeField(memoryText, maxLength: 200),
            "主屏分辨率与缩放：" + sanitizeField(screenText, maxLength: 200),
            "DeepSeek Key 状态：" + (keyConfiguredText == "已配置" ? "已配置" : "未配置"),
            "最近一次程序报错：" + (errorPart.isEmpty ? "（无）" : errorPart),
            "用户补充描述：" + (notePart.isEmpty ? "（未填）" : notePart)
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    @MainActor
    static func makeLocalReport(keyConfigured: Bool, userNote: String, lastError: String? = nil) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "development"
        let build = info["CFBundleVersion"] as? String ?? "0"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osText = "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        let totalMem = ProcessInfo.processInfo.physicalMemory
        let availMem = availableMemoryBytes()
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB]
        formatter.countStyle = .binary
        formatter.isAdaptive = true
        let totalStr = formatter.string(fromByteCount: Int64(totalMem))
        let availStr = availMem.map { formatter.string(fromByteCount: Int64($0)) } ?? "读取受限"
        let memoryText = "总量约 \(totalStr)，当前可用约 \(availStr)"

        let screenText: String
        if let screen = NSScreen.main {
            let scale = screen.backingScaleFactor
            let pw = Int((screen.frame.width * scale).rounded())
            let ph = Int((screen.frame.height * scale).rounded())
            screenText = "\(pw) × \(ph) 像素（缩放 \(String(format: "%.1f", scale))x，逻辑点 \(Int(screen.frame.width))×\(Int(screen.frame.height))）"
        } else {
            screenText = "未读取到主屏"
        }
        let errorSource = lastError ?? RuntimeErrorLog.lastMessage
        return buildReport(
            appVersionText: "\(version) (build \(build))",
            systemText: osText,
            archText: arch,
            memoryText: memoryText,
            screenText: screenText,
            keyConfiguredText: keyConfigured ? "已配置" : "未配置",
            lastError: errorSource,
            userNote: userNote
        )
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: Date())
    }

    private static func availableMemoryBytes() -> UInt64? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else { return nil }
        let pages = UInt64(stats.free_count) + UInt64(stats.inactive_count)
        return pages * UInt64(pageSize)
    }
}
