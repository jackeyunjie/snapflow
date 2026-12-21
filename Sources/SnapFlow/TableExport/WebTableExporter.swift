import AppKit
import WebKit

@MainActor
final class WebTableExporter: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private let sourceURL: String
    private let timeout: TimeInterval
    private let webView: WKWebView
    private let connectorScript: String
    private var payload: TableExportPayload?
    private var continuation: CheckedContinuation<TableExportPayload, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var snapshotContinuation: CheckedContinuation<NSImage, Error>?
    private var snapshotTimeoutTask: Task<Void, Never>?
    private var phase = "initialized"

    init(sourceURL: String, timeout: TimeInterval = 120) {
        self.sourceURL = sourceURL
        self.timeout = timeout
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), configuration: configuration)
        if let resource = Bundle.module.url(forResource: "FeishuPublicTable", withExtension: "js"),
           let script = try? String(contentsOf: resource, encoding: .utf8) {
            connectorScript = script
        } else {
            connectorScript = ""
        }
        super.init()
        webView.navigationDelegate = self
        webView.configuration.userContentController.add(self, name: "snapflowTableTrace")
    }

    func extract() async throws -> TableExportPayload {
        _ = try TableExportSupport.shareToken(from: sourceURL)
        guard timeout > 0 else { throw CLIError.captureFailed("网页导出超时") }
        guard !connectorScript.isEmpty else { throw CLIError.captureFailed("飞书连接器资源缺失") }
        mark("loading")
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            timeoutTask = Task { [weak self] in
                guard let self else { return }
                try? await Task.sleep(nanoseconds: UInt64(self.timeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.finish(.failure(CLIError.captureFailed("网页导出超时，阶段：\(self.phase)")))
                }
            }
            guard let url = URL(string: sourceURL) else {
                finish(.failure(CLIError.invalidInput("无效的公开分享 URL")))
                return
            }
            webView.load(URLRequest(url: url))
        }
    }

    func snapshot() async throws -> NSImage {
        guard let payload else { throw CLIError.invalidInput("必须先完成表格提取") }
        mark("snapshot")
        webView.frame = CGRect(x: 0, y: 0, width: payload.width, height: payload.height)
        let configuration = WKSnapshotConfiguration()
        configuration.rect = webView.bounds
        configuration.snapshotWidth = NSNumber(value: payload.width)
        configuration.afterScreenUpdates = true
        guard timeout > 0 else { throw CLIError.captureFailed("整表快照超时") }
        return try await withCheckedThrowingContinuation { continuation in
            snapshotContinuation = continuation
            snapshotTimeoutTask = Task { [weak self] in
                guard let self else { return }
                try? await Task.sleep(nanoseconds: UInt64(self.timeout * 1_000_000_000))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.finishSnapshot(.failure(CLIError.captureFailed("整表快照超时")))
                }
            }
            webView.takeSnapshot(with: configuration) { [weak self] image, error in
                guard let self, self.snapshotContinuation != nil else { return }
                if let image {
                    let expectedWidth = Int(payload.width.rounded())
                    let expectedHeight = Int(payload.height.rounded())
                    if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                       cgImage.width != expectedWidth || cgImage.height != expectedHeight {
                        let scaled = CaptureRenderer.makeBitmap(width: expectedWidth, height: expectedHeight) {
                            NSGraphicsContext.current?.imageInterpolation = .high
                            image.draw(in: NSRect(x: 0, y: 0, width: expectedWidth, height: expectedHeight))
                        }
                        self.finishSnapshot(.success(scaled))
                    } else {
                        self.finishSnapshot(.success(image))
                    }
                } else {
                    self.finishSnapshot(.failure(CLIError.captureFailed("整表快照失败：\(error?.localizedDescription ?? "未知错误")")))
                }
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        mark("extracting")
        webView.callAsyncJavaScript(connectorScript, arguments: ["sourceURL": sourceURL], in: nil, in: .page) { [weak self] outcome in
            guard let self, continuation != nil else { return }
            self.mark("decoding")
            switch outcome {
            case .success(let result):
                do {
                    guard let dictionary = result as? [String: Any] else {
                        throw CLIError.captureFailed("连接器返回了不支持的数据格式")
                    }
                    let data = try JSONSerialization.data(withJSONObject: dictionary)
                    let payload = try JSONDecoder().decode(TableExportPayload.self, from: data)
                    self.payload = payload
                    finish(.success(payload))
                } catch {
                    finish(.failure(CLIError.captureFailed("连接器结果校验失败：\(error.localizedDescription)")))
                }
            case .failure(let error):
                finish(.failure(CLIError.captureFailed("飞书表格提取失败：\(error.localizedDescription)")))
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(CLIError.captureFailed("公开页面加载失败：\(error.localizedDescription)")))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(CLIError.captureFailed("公开页面加载失败：\(error.localizedDescription)")))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(CLIError.captureFailed("网页渲染进程已终止")))
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard ProcessInfo.processInfo.environment["SNAPFLOW_TABLE_EXPORT_DEBUG"] == "1" else { return }
        FileHandle.standardError.write("Connector phase: \(message.body)\n".data(using: .utf8)!)
    }

    private func mark(_ value: String) {
        phase = value
        guard ProcessInfo.processInfo.environment["SNAPFLOW_TABLE_EXPORT_DEBUG"] == "1" else { return }
        FileHandle.standardError.write("Table export phase: \(value)\n".data(using: .utf8)!)
    }

    private func finishSnapshot(_ result: Result<NSImage, Error>) {
        snapshotTimeoutTask?.cancel()
        snapshotTimeoutTask = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "snapflowTableTrace")
        webView.navigationDelegate = nil
        guard let continuation = snapshotContinuation else { return }
        snapshotContinuation = nil
        continuation.resume(with: result)
    }

    private func finish(_ result: Result<TableExportPayload, Error>) {
        mark("finishing")
        if ProcessInfo.processInfo.environment["SNAPFLOW_TABLE_EXPORT_DEBUG"] == "1", case .failure(let error) = result {
            let wrapped = CLIError.wrap(error)
            FileHandle.standardError.write("Table export error: \(wrapped.code) \(wrapped.message)\n".data(using: .utf8)!)
        }
        timeoutTask?.cancel()
        timeoutTask = nil
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "snapflowTableTrace")
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }
}
