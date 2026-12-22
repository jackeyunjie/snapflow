import AppKit
import WebKit

struct TableGridModel: Equatable {
    let headers: [String]
    let rows: [[String]]

    var columnCount: Int { headers.count }
    var rowCount: Int { rows.count }
}

enum TableSnapshotLayout: String, CaseIterable {
    case banded
    case full
}

enum TableSnapshotError: Error, LocalizedError {
    case noTableInClipboard
    case invalidTable(String)
    case renderFailed(String)

    var errorDescription: String? {
        switch self {
        case .noTableInClipboard:
            return "剪贴板里没有识别到表格。支持：网页/文档里复制的表格（HTML）、Markdown 表格、Excel 或飞书单元格区域复制的制表符文本、CSV 文本。"
        case .invalidTable(let message):
            return message
        case .renderFailed(let message):
            return "表格渲染失败：\(message)"
        }
    }
}

enum TableGridParser {
    static let maxColumns = 100
    static let maxRows = 5000

    static func parseText(_ raw: String) -> TableGridModel? {
        if let md = parseMarkdown(raw) { return md }
        if let tsv = parseTSV(raw) { return tsv }
        if let csv = parseCSV(raw) { return csv }
        return nil
    }

    private static func cleanCell(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func makeModel(headers: [String], rows: [[String]]) -> TableGridModel? {
        let cleanHeaders = headers.map(cleanCell)
        guard cleanHeaders.count >= 2, cleanHeaders.count <= maxColumns else { return nil }
        guard !cleanHeaders.allSatisfy({ $0.isEmpty }) else { return nil }
        var cleanRows = rows.map { row -> [String] in
            let mapped = row.map(cleanCell)
            if mapped.count >= cleanHeaders.count {
                return Array(mapped.prefix(cleanHeaders.count))
            }
            return mapped + Array(repeating: "", count: cleanHeaders.count - mapped.count)
        }.filter { row in
            row.contains { !$0.isEmpty }
        }
        if cleanRows.count > maxRows { cleanRows = Array(cleanRows.prefix(maxRows)) }
        guard !cleanRows.isEmpty else { return nil }
        return TableGridModel(headers: cleanHeaders, rows: cleanRows)
    }

    static func splitPipeLine(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        for ch in s {
            if escaped {
                if ch != "|" { current.append("\\") }
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current)
        return cells
    }

    private static func isMarkdownSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.contains("-") else { return false }
        return t.allSatisfy { $0 == "|" || $0 == "-" || $0 == ":" || $0.isWhitespace }
    }

    static func parseMarkdown(_ raw: String) -> TableGridModel? {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let t = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if t.contains("|") {
                if i + 1 < lines.count, isMarkdownSeparator(lines[i + 1]) {
                    let headers = splitPipeLine(lines[i])
                    var rows: [[String]] = []
                    var j = i + 2
                    while j < lines.count {
                        let rowLine = lines[j].trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !rowLine.isEmpty, rowLine.contains("|") else { break }
                        rows.append(splitPipeLine(rowLine))
                        j += 1
                    }
                    if let model = makeModel(headers: headers, rows: rows) { return model }
                }
                var block: [[String]] = []
                var j = i
                while j < lines.count {
                    let rowLine = lines[j].trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !rowLine.isEmpty, rowLine.contains("|"), !isMarkdownSeparator(lines[j]) else { break }
                    block.append(splitPipeLine(rowLine))
                    j += 1
                }
                if block.count >= 2, let model = makeModel(headers: block[0], rows: Array(block.dropFirst())) {
                    return model
                }
                i = max(j, i + 1)
            } else {
                i += 1
            }
        }
        return nil
    }

    static func parseTSV(_ raw: String) -> TableGridModel? {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { line in line.hasSuffix("\r") ? String(line.dropLast()) : line }
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 2 else { return nil }
        let grid = lines.map { $0.components(separatedBy: "\t") }
        guard let firstCount = grid.first?.count, firstCount >= 2, firstCount <= maxColumns else { return nil }
        let matching = grid.filter { $0.count == firstCount }
        guard matching.count >= 2, Double(matching.count) >= Double(grid.count) * 0.8 else { return nil }
        return makeModel(headers: matching[0], rows: Array(matching.dropFirst()))
    }

    static func parseCSV(_ raw: String) -> TableGridModel? {
        if !raw.contains(",") { return nil }
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(raw)
        var index = 0
        while index < chars.count {
            let ch = chars[index]
            if inQuotes {
                if ch == "\"" {
                    if index + 1 < chars.count, chars[index + 1] == "\"" {
                        field.append("\"")
                        index += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "," {
                    row.append(field)
                    field = ""
                } else if ch == "\n" || ch == "\r" {
                    if ch == "\r", index + 1 < chars.count, chars[index + 1] == "\n" { index += 1 }
                    row.append(field)
                    field = ""
                    if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
                    row = []
                } else {
                    field.append(ch)
                }
            }
            index += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
        }
        guard rows.count >= 2, rows[0].count >= 2 else { return nil }
        let headerCount = rows[0].count
        guard rows.allSatisfy({ $0.count == headerCount }) else { return nil }
        return makeModel(headers: rows[0], rows: Array(rows.dropFirst()))
    }
}

@MainActor
final class ClipboardTableLoader: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<TableGridModel?, Error>?
    private var timeoutTask: Task<Void, Never>?

    func loadFromPasteboard() async throws -> TableGridModel {
        let pb = NSPasteboard.general
        var htmlString: String?
        if let data = pb.data(forType: .html), let text = String(data: data, encoding: .utf8) {
            htmlString = text
        } else if let text = pb.string(forType: .html) {
            htmlString = text
        }
        if let html = htmlString, html.contains("<table") || html.contains("<TABLE") {
            if let model = try await extractFromHTML(html) {
                return model
            }
        }
        if let text = pb.string(forType: .string), let model = TableGridParser.parseText(text) {
            return model
        }
        throw TableSnapshotError.noTableInClipboard
    }

    func extractFromHTML(_ html: String) async throws -> TableGridModel? {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 900), configuration: config)
        self.webView = webView
        webView.navigationDelegate = self
        defer {
            webView.stopLoading()
            webView.navigationDelegate = nil
            self.webView = nil
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run { self?.finish(.success(nil)) }
            }
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let script = """
        (() => {
          const isHidden = (el) => {
            if (!el) return false;
            if (el.hidden || el.getAttribute('aria-hidden') === 'true') return true;
            const cs = window.getComputedStyle(el);
            return cs.display === 'none' || cs.visibility === 'hidden';
          };
          const buildGrid = (t) => {
            const rows = Array.from(t.rows).filter(tr => {
              if (isHidden(tr)) return false;
              const r = tr.getBoundingClientRect();
              return r.width >= 1 && r.height >= 1;
            });
            if (rows.length < 2) return [];
            const raw = [];
            const lefts = [];
            for (const tr of rows) {
              const cells = [];
              for (const c of Array.from(tr.cells)) {
                if (isHidden(c)) continue;
                const r = c.getBoundingClientRect();
                if (r.width < 1 || r.height < 1) continue;
                const x = Math.round(r.left);
                cells.push({ x: x, text: (c.innerText || '').trim() });
                lefts.push(x);
              }
              raw.push(cells);
            }
            lefts.sort((a, b) => a - b);
            const anchors = [];
            for (const x of lefts) {
              if (!anchors.length || x - anchors[anchors.length - 1] > 4) anchors.push(x);
            }
            if (anchors.length < 2 || anchors.length > 500) return [];
            const indexFor = (x) => {
              let best = 0, bestDist = Infinity;
              for (let i = 0; i < anchors.length; i++) {
                const d = Math.abs(anchors[i] - x);
                if (d < bestDist) { bestDist = d; best = i; }
              }
              return best;
            };
            const grid = raw.map(cells => {
              const row = new Array(anchors.length).fill('');
              for (const cell of cells) {
                const ci = indexFor(cell.x);
                if (row[ci]) row[ci] = row[ci] + '\\n' + cell.text;
                else row[ci] = cell.text;
              }
              return row;
            });
            return grid.filter(r => r.some(v => v.length > 0));
          };
          const allTables = Array.from(document.querySelectorAll('table')).filter(t => !isHidden(t));
          const topTables = allTables.filter(t => !(t.parentElement && t.parentElement.closest('table')));
          const candidates = [];
          const collect = (list) => {
            for (const t of list) {
              const grid = buildGrid(t);
              if (grid.length < 2 || grid[0].length < 2) continue;
              const cols = Math.min(...grid.map(r => r.length));
              if (cols < 2) continue;
              candidates.push({ headers: grid[0], rows: grid.slice(1), area: grid.length * cols });
            }
          };
          collect(topTables.length ? topTables : allTables);
          if (!candidates.length) return null;
          candidates.sort((a, b) => b.area - a.area);
          return { headers: candidates[0].headers, rows: candidates[0].rows };
        })()
        """
        webView.evaluateJavaScript(script) { [weak self] result, _ in
            guard let self else { return }
            if let dict = result as? [String: Any],
               let headers = dict["headers"] as? [String],
               let rawRows = dict["rows"] as? [[String]] {
                self.finish(.success(TableGridParser.makeModel(headers: headers, rows: rawRows)))
            } else {
                self.finish(.success(nil))
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.success(nil))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.success(nil))
    }

    private func finish(_ result: Result<TableGridModel?, Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        webView?.navigationDelegate = nil
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }
}

@MainActor
final class TableSnapshotRenderer: NSObject, WKNavigationDelegate {
    nonisolated static let defaultBandWidth = 1160

    struct RenderPlan {
        let layout: TableSnapshotLayout
        let bandWidth: Int
        let bandCount: Int
        let columnCount: Int
        let rowCount: Int
        let html: String
    }

    struct RenderResult {
        let image: NSImage
        let bandCount: Int
        let logicalWidth: Int
        let logicalHeight: Int
    }

    private var webView: WKWebView?
    private var navContinuation: CheckedContinuation<Void, Error>?
    private var navTimeoutTask: Task<Void, Never>?

    nonisolated static func makePlan(model: TableGridModel, layout: TableSnapshotLayout, bandWidth: Int = defaultBandWidth) -> RenderPlan {
        let limit = min(2400, max(560, bandWidth))
        let widths = columnWidths(headers: model.headers, rows: model.rows)
        let naturalWidth = max(200, Int(widths.reduce(0, +).rounded()))

        func tableHTML(_ indices: [Int], targetWidth: Int) -> String {
            let sumW = indices.reduce(0.0) { $0 + widths[$1] }
            let cols = indices.map { idx -> String in
                let w = widths[idx] / max(1, sumW) * Double(targetWidth)
                return "<col style=\"width:\(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), w))px\">"
            }.joined()
            let head = indices.map { "<th>\(escapeHTML(model.headers[$0]))</th>" }.joined()
            let body = model.rows.map { row -> String in
                let tds = indices.enumerated().map { pos, idx -> String in
                    let value = pos < row.count ? row[idx] : ""
                    return "<td class=\"\(pos == 0 ? "c0" : "")\">\(escapeHTML(value))</td>"
                }.joined()
                return "<tr>\(tds)</tr>"
            }.joined()
            return "<table style=\"width:\(targetWidth)px\"><colgroup>\(cols)</colgroup><thead><tr>\(head)</tr></thead><tbody>\(body)</tbody></table>"
        }

        var bandsHTML: [String] = []
        var bandCount = 0
        if layout == .full {
            bandCount = 1
            let title = "完整整宽表（\(model.columnCount) 列全展开 · 逻辑宽 \(naturalWidth)px）"
            bandsHTML.append("<div class=\"band f\" style=\"width:\(naturalWidth + 2)px\"><div class=\"band-title\">\(escapeHTML(title))</div>\(tableHTML(Array(0..<model.columnCount), targetWidth: naturalWidth))</div>")
        } else {
            var groups: [[Int]] = []
            if model.columnCount == 1 {
                groups = [[0]]
            } else {
                let anchorW = min(widths[0], 200)
                var current: [Int] = [0]
                var currentWidth = anchorW
                for i in 1..<model.columnCount {
                    let w = min(widths[i], 260)
                    if current.count > 1, currentWidth + w > Double(limit) {
                        groups.append(current)
                        current = [0]
                        currentWidth = anchorW
                    }
                    current.append(i)
                    currentWidth += w
                }
                if !current.isEmpty { groups.append(current) }
            }
            bandCount = groups.count
            for (index, group) in groups.enumerated() {
                let anchorTitle = model.headers.first ?? ""
                let label = groups.count == 1 ? "表格（共 \(group.count) 列）" : "分带 \(index + 1)/\(groups.count)（含锚点列「\(anchorTitle)」，共 \(group.count) 列）"
                bandsHTML.append("<div class=\"band b\" style=\"width:\(limit + 2)px\"><div class=\"band-title\">\(escapeHTML(label))</div>\(tableHTML(group, targetWidth: limit))</div>")
            }
        }

        let html = """
        <!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><style>
        html,body{margin:0;padding:0;background:#f4f7fb;color:#1e293b;font-family:"PingFang SC","Hiragino Sans GB","Microsoft YaHei",sans-serif}
        #shot-card{display:inline-block;padding:26px 28px;background:#f4f7fb}
        .band{background:#fff;border:1px solid #dbe4f0;border-radius:12px;overflow:hidden;margin-bottom:20px;box-shadow:0 2px 8px rgba(15,23,42,.05)}
        .band:last-child{margin-bottom:0}
        .band-title{background:#1d4ed8;color:#fff;font-size:14px;font-weight:700;padding:9px 14px}
        .band.b + .band.b .band-title{background:#0d9488}
        .band.f .band-title{background:#334155}
        table{border-collapse:collapse;table-layout:fixed;background:#fff}
        th,td{border:1px solid #e2e8f0;text-align:left;vertical-align:top;padding:10px;font-size:13.5px;line-height:1.5;white-space:pre-wrap;overflow-wrap:anywhere;word-break:break-word}
        th{background:#eef4fc;color:#0f172a;font-weight:700;font-size:13.5px}
        td.c0{font-weight:700;color:#1d4ed8;background:#f8fbff}
        </style></head><body><div id="shot-card">\(bandsHTML.joined(separator: "\n"))</div></body></html>
        """
        return RenderPlan(layout: layout, bandWidth: limit, bandCount: bandCount, columnCount: model.columnCount, rowCount: model.rowCount, html: html)
    }

    func render(model: TableGridModel, layout: TableSnapshotLayout, bandWidth: Int = defaultBandWidth) async throws -> RenderResult {
        let plan = Self.makePlan(model: model, layout: layout, bandWidth: bandWidth)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 900), configuration: config)
        self.webView = webView
        webView.navigationDelegate = self
        defer {
            webView.stopLoading()
            webView.navigationDelegate = nil
            self.webView = nil
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.navContinuation = continuation
            self.navTimeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run { self?.finishNavigation(.failure(TableSnapshotError.renderFailed("HTML 加载超时"))) }
            }
            webView.loadHTMLString(plan.html, baseURL: nil)
        }

        let measureScript = "(() => { const c = document.getElementById('shot-card'); return { w: c.offsetWidth, h: c.offsetHeight }; })()"
        let measured = try await webView.evaluateJavaScript(measureScript)
        guard let dict = measured as? [String: Any],
              let w = (dict["w"] as? NSNumber)?.intValue,
              let h = (dict["h"] as? NSNumber)?.intValue,
              w >= 80, h >= 40, w <= 16000, h <= 32000 else {
            throw TableSnapshotError.renderFailed("渲染后的表格尺寸超出支持范围（宽 80–16000、高 40–32000 逻辑像素）。")
        }

        webView.frame = CGRect(x: 0, y: 0, width: w, height: h)
        webView.layoutSubtreeIfNeeded()

        let rawPixels = Double(w) * Double(h) * 4
        let scale = rawPixels <= 120_000_000 ? 2.0 : max(0.5, (120_000_000 / (Double(w) * Double(h))).squareRoot())
        let expectedW = max(1, Int((Double(w) * scale).rounded()))
        let expectedH = max(1, Int((Double(h) * scale).rounded()))

        let snapshotConfig = WKSnapshotConfiguration()
        snapshotConfig.rect = webView.bounds
        snapshotConfig.snapshotWidth = NSNumber(value: Int((Double(w) * scale).rounded()))
        snapshotConfig.afterScreenUpdates = true

        final class ResumeState { var finished = false }
        let state = ResumeState()
        let rawImage: NSImage = try await withCheckedThrowingContinuation { continuation in
            let timeout = Task { @MainActor [weak webView] in
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled, !state.finished else { return }
                state.finished = true
                webView?.stopLoading()
                continuation.resume(throwing: TableSnapshotError.renderFailed("快照超时"))
            }
            webView.takeSnapshot(with: snapshotConfig) { image, error in
                Task { @MainActor in
                    guard !state.finished else { return }
                    state.finished = true
                    timeout.cancel()
                    if let image {
                        continuation.resume(returning: image)
                    } else {
                        continuation.resume(throwing: TableSnapshotError.renderFailed(error?.localizedDescription ?? "系统未返回图像"))
                    }
                }
            }
        }

        guard let cgImage = rawImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw TableSnapshotError.renderFailed("无法读取快照图像像素。")
        }
        let finalImage: NSImage
        if cgImage.width != expectedW || cgImage.height != expectedH {
            finalImage = CaptureRenderer.makeBitmap(width: expectedW, height: expectedH) {
                NSGraphicsContext.current?.imageInterpolation = .high
                rawImage.draw(in: NSRect(x: 0, y: 0, width: expectedW, height: expectedH), from: .zero, operation: .copy, fraction: 1)
            }
        } else {
            finalImage = rawImage
        }
        return RenderResult(image: finalImage, bandCount: plan.bandCount, logicalWidth: w, logicalHeight: h)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishNavigation(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishNavigation(.failure(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishNavigation(.failure(error))
    }

    private func finishNavigation(_ result: Result<Void, Error>) {
        navTimeoutTask?.cancel()
        navTimeoutTask = nil
        guard let continuation = navContinuation else { return }
        navContinuation = nil
        continuation.resume(with: result)
    }

    nonisolated private static func escapeHTML(_ string: String) -> String {
        string.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    nonisolated private static func columnWidths(headers: [String], rows: [[String]]) -> [Double] {
        headers.indices.map { col in
            let samples = [headers[col]] + rows.map { $0[col] }
            var maxVisual = 0.0
            for s in samples {
                for line in s.components(separatedBy: "\n").prefix(6) {
                    var visual = 0.0
                    for scalar in line.unicodeScalars.prefix(60) {
                        visual += scalar.value > 255 ? 1.75 : 1.0
                    }
                    if visual > maxVisual { maxVisual = visual }
                }
            }
            let px = (maxVisual * 8.5 + 34).rounded()
            return min(320, max(96, px))
        }
    }
}

enum TableSnapshotDiagnostics {
    static func runSmoke() throws {
        let md = """
        | 名称 | 说明 | 状态 |
        |---|---|---|
        | 项目A | 含竖线 A \\| B 说明 | 正常 |
        | 项目B | 第二行说明 | 待办 |
        """
        guard let mdModel = TableGridParser.parseText(md), mdModel.columnCount == 3, mdModel.rowCount == 2, mdModel.rows[0][1] == "含竖线 A | B 说明" else {
            throw CLIError.captureFailed("Markdown 表格解析校验失败")
        }
        let tsv = "名称\t数量\t备注\n苹果,红\t12\t含\"引号\"\n梨\t5\t普通\n"
        guard let tsvModel = TableGridParser.parseText(tsv), tsvModel.columnCount == 3, tsvModel.rowCount == 2, tsvModel.rows[0][0] == "苹果,红" else {
            throw CLIError.captureFailed("TSV 表格解析校验失败")
        }
        let csv = "名称,价格,备注\n\"苹果,红\",12,\"含\"\"引号\"\"\"\n香蕉,3,普通\n"
        guard let csvModel = TableGridParser.parseText(csv), csvModel.columnCount == 3, csvModel.rowCount == 2, csvModel.rows[0][2] == "含\"引号\"" else {
            throw CLIError.captureFailed("CSV 引号解析校验失败")
        }
        if TableGridParser.parseText("只是一段普通中文话，没有表格结构。") != nil {
            throw CLIError.captureFailed("普通文本被误判为表格")
        }

        let headers = ["序号"] + (1...18).map { "第\($0)列" }
        let rows = (1...10).map { r in (0..<19).map { c in "第\(r)行第\(c)列内容" } }
        let bigModel = TableGridModel(headers: headers, rows: rows)
        let bandedPlan = TableSnapshotRenderer.makePlan(model: bigModel, layout: .banded, bandWidth: 1160)
        guard bandedPlan.bandCount >= 2, bandedPlan.columnCount == 19, bandedPlan.rowCount == 10 else {
            throw CLIError.captureFailed("分带计划生成失败")
        }
        Task { @MainActor in
            do {
                let htmlFixture = """
                <html><body>
                <table style="display:none"><tr><th>隐藏整表甲</th><th>隐藏整表乙</th></tr><tr><td>不应出现A</td><td>不应出现B</td></tr></table>
                <table>
                  <tr><th>项目</th><th style="display:none">COL_HIDDEN_X</th><th>分组</th><th>数值</th></tr>
                  <tr style="display:none"><td>ROW_HIDDEN_1</td><td>x</td><td>y</td><td>z</td></tr>
                  <tr><td rowspan="2">Alpha</td><td style="display:none">CELL_HIDDEN_X</td><td>甲组</td><td>10</td></tr>
                  <tr><td>乙组<br>换行</td><td>20</td></tr>
                </table>
                </body></html>
                """
                let htmlModelOpt = try await ClipboardTableLoader().extractFromHTML(htmlFixture)
                guard let htmlModel = htmlModelOpt,
                      htmlModel.columnCount == 3,
                      htmlModel.headers == ["项目", "分组", "数值"],
                      htmlModel.rowCount == 2,
                      htmlModel.rows[0] == ["Alpha", "甲组", "10"],
                      htmlModel.rows[1] == ["", "乙组\n换行", "20"],
                      !htmlModel.rows.flatMap({ $0 }).joined().contains("HIDDEN"),
                      !htmlModel.rows.flatMap({ $0 }).joined().contains("隐藏整表") else {
                    throw CLIError.captureFailed("HTML 隐藏行列/rowspan/换行提取校验失败: \(String(describing: htmlModelOpt))")
                }
                let spanFixture = """
                <table><tr><th>A</th><th>B</th><th>C</th></tr><tr><td colspan="2">合并AB</td><td>3</td></tr></table>
                """
                guard let spanModel = try await ClipboardTableLoader().extractFromHTML(spanFixture),
                      spanModel.headers == ["A", "B", "C"],
                      spanModel.rows == [["合并AB", "", "3"]] else {
                    throw CLIError.captureFailed("HTML colspan 对齐校验失败")
                }
                let renderer = TableSnapshotRenderer()
                let banded = try await renderer.render(model: bigModel, layout: .banded, bandWidth: 1160)
                let full = try await renderer.render(model: bigModel, layout: .full)
                guard let bCG = banded.image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                      let fCG = full.image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                      bCG.width > 1000, bCG.height > 500, fCG.width > bCG.width * 2, fCG.height < bCG.height else {
                    throw CLIError.captureFailed("快照尺寸校验失败")
                }
                print("table-shot smoke OK: banded \(bCG.width)x\(bCG.height) (\(banded.bandCount) bands), full \(fCG.width)x\(fCG.height)")
                exit(0)
            } catch {
                let msg = (error as? CLIError)?.message ?? String(describing: error)
                FileHandle.standardError.write("table-shot smoke failed: \(msg)\n".data(using: .utf8)!)
                exit(2)
            }
        }
    }
}
