import AppKit

struct EditOperationFile: Decodable {
    let style: EditStylePatch?
    let operations: [EditOperation]
}

struct EditStylePatch: Decodable {
    let background: BackgroundPreset?
    let padding: Double?
    let cornerRadius: Double?
    let shadow: Double?
}

struct EditOperation: Decodable {
    let type: AnnotationKind
    let rect: [Double]?
    let from: [Double]?
    let to: [Double]?
    let at: [Double]?
    let points: [[Double]]?
    let text: String?
    let number: Int?
    let color: String?
    let lineWidth: Double?
    let fontSize: Double?
    let textWidth: Double?
    let fontName: String?
    let bold: Bool?
}

struct EditApplySummary {
    let annotationsAdded: Int
    let cropsApplied: Int
}

enum EditOperationEngine {
    static func load(from url: URL) throws -> EditOperationFile {
        let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard fileSize > 0, fileSize <= 2 * 1024 * 1024 else {
            throw CLIError.invalidInput("操作文件为空或超过 2 MiB：\(url.path)")
        }
        let data = try Data(contentsOf: url)
        guard data.count <= 2 * 1024 * 1024 else {
            throw CLIError.invalidInput("操作文件超过 2 MiB：\(url.path)")
        }
        do {
            let file = try JSONDecoder().decode(EditOperationFile.self, from: data)
            guard file.operations.count <= 1_000 else {
                throw CLIError.invalidInput("一次最多允许 1000 个编辑操作")
            }
            guard !file.operations.isEmpty || file.style != nil else {
                throw CLIError.invalidInput("操作文件至少需要一项样式或编辑操作")
            }
            return file
        } catch let error as CLIError {
            throw error
        } catch {
            throw CLIError.invalidInput("操作文件 JSON 或类型无效：\(error.localizedDescription)")
        }
    }

    static func apply(_ file: EditOperationFile, to document: CaptureDocument) throws -> EditApplySummary {
        if let patch = file.style {
            var style = document.style
            if let background = patch.background { style.background = background }
            if let padding = patch.padding { style.padding = padding }
            if let cornerRadius = patch.cornerRadius { style.cornerRadius = cornerRadius }
            if let shadow = patch.shadow { style.shadow = shadow }
            guard ProjectDocument.valid(style: style) else {
                throw CLIError.invalidInput("样式值超出允许范围：padding 0...160、cornerRadius 0...48、shadow 0...1")
            }
            document.style = style
        }

        var annotationsAdded = 0
        var cropsApplied = 0
        for operation in file.operations {
            if operation.type == .crop {
                let rect = try rectValues(operation.rect, document: document)
                let converted = CGRect(
                    x: rect.minX,
                    y: document.image.size.height - rect.maxY,
                    width: rect.width,
                    height: rect.height
                )
                guard document.crop(to: converted) else {
                    throw CLIError.invalidInput("裁切必须完全位于当前图像内，且宽高至少为 2 像素")
                }
                cropsApplied += 1
                continue
            }
            if operation.type == .select {
                throw CLIError.invalidInput("select 不是有效的写入操作")
            }
            let annotation = try makeAnnotation(from: operation, document: document)
            guard ProjectDocument.valid(annotation: annotation) else {
                throw CLIError.invalidInput("标注包含无效颜色、尺寸或坐标")
            }
            document.annotations.append(annotation)
            annotationsAdded += 1
            if annotation.kind == .counter {
                document.nextCounter = max(document.nextCounter, annotation.number + 1)
            }
        }
        return EditApplySummary(annotationsAdded: annotationsAdded, cropsApplied: cropsApplied)
    }

    private static func makeAnnotation(from operation: EditOperation, document: CaptureDocument) throws -> Annotation {
        let color = try operation.color.map(parseColor) ?? .red
        let lineWidth = operation.lineWidth ?? 5
        let fontSize = operation.fontSize ?? 30
        switch operation.type {
        case .arrow:
            return Annotation(
                kind: .arrow,
                start: try point(operation.from, document: document),
                end: try point(operation.to, document: document),
                color: color,
                lineWidth: lineWidth
            )
        case .text:
            guard let text = operation.text, !text.isEmpty else {
                throw CLIError.invalidInput("text 操作需要非空 text")
            }
            return Annotation(
                kind: .text,
                start: try point(operation.at, document: document),
                color: color,
                lineWidth: lineWidth,
                text: text,
                fontSize: fontSize,
                textWidth: operation.textWidth,
                fontName: operation.fontName,
                isBold: operation.bold
            )
        case .counter:
            return Annotation(
                kind: .counter,
                start: try point(operation.at, document: document),
                color: color,
                lineWidth: lineWidth,
                number: operation.number ?? document.nextCounter
            )
        case .pencil:
            guard let values = operation.points, values.count >= 2 else {
                throw CLIError.invalidInput("pencil 操作至少需要两个 points")
            }
            let converted = try values.map { try point($0, document: document) }
            return Annotation(
                kind: .pencil,
                start: converted[0],
                end: converted[converted.count - 1],
                color: color,
                lineWidth: lineWidth,
                points: converted
            )
        case .rectangle, .ellipse, .highlighter, .pixelate:
            let rect = try rectValues(operation.rect, document: document)
            let start = CGPoint(x: rect.minX, y: document.image.size.height - rect.maxY)
            let end = CGPoint(x: rect.maxX, y: document.image.size.height - rect.minY)
            return Annotation(kind: operation.type, start: start, end: end, color: color, lineWidth: lineWidth)
        case .crop, .select:
            throw CLIError.invalidInput("操作 \(operation.type.rawValue) 不能转换为标注")
        }
    }

    private static func rectValues(_ values: [Double]?, document: CaptureDocument) throws -> CGRect {
        guard let values, values.count == 4 else {
            throw CLIError.invalidInput("该操作需要 rect: [x,y,width,height]")
        }
        return try rectValues(values, document: document)
    }

    private static func rectValues(_ values: [Double], document: CaptureDocument) throws -> CGRect {
        guard values.allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }),
              values[2] >= 1,
              values[3] >= 1 else {
            throw CLIError.invalidInput("rect 必须是有限的正尺寸 [x,y,width,height]")
        }
        let rect = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
        let bounds = CGRect(origin: .zero, size: document.image.size)
        guard bounds.contains(rect) else {
            throw CLIError.invalidInput("操作超出当前图像边界：\(rect)")
        }
        return rect
    }

    private static func point(_ values: [Double]?, document: CaptureDocument) throws -> CGPoint {
        guard let values, values.count == 2,
              values.allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }) else {
            throw CLIError.invalidInput("坐标必须是 [x,y] 有限数值")
        }
        let x = values[0]
        let y = values[1]
        guard x >= 0, y >= 0, x <= document.image.size.width, y <= document.image.size.height else {
            throw CLIError.invalidInput("坐标超出当前图像边界：[\(x), \(y)]")
        }
        return CGPoint(x: x, y: document.image.size.height - y)
    }

    private static func parseColor(_ value: String) throws -> RGBAColor {
        let hex = value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard [6, 8].contains(hex.count), let number = UInt64(hex, radix: 16) else {
            throw CLIError.invalidInput("颜色只支持 #RRGGBB 或 #RRGGBBAA")
        }
        let red = Double((number >> (hex.count == 6 ? 16 : 24)) & 0xFF) / 255
        let green = Double((number >> (hex.count == 6 ? 8 : 16)) & 0xFF) / 255
        let blue = Double((number >> (hex.count == 6 ? 0 : 8)) & 0xFF) / 255
        let alpha = hex.count == 6 ? 1 : Double(number & 0xFF) / 255
        return RGBAColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}
