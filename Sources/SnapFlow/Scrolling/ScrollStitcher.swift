import AppKit

enum ScrollStitchStatus {
    case appended, duplicate, end
}

struct ScrollStitchUpdate {
    let status: ScrollStitchStatus
    let overlap: Int
    let confidence: Double
    let outputHeight: Int
}

enum ScrollStitchError: LocalizedError {
    case invalidImage
    case empty
    case widthMismatch
    case frameLimit
    case heightLimit
    case noReliableOverlap(confidence: Double)

    var errorDescription: String? {
        switch self {
        case .invalidImage: "无法读取这一屏的像素，请重新截取。"
        case .empty: "尚未截取任何画面。"
        case .widthMismatch: "这一屏与固定选区的宽度不同，请保持窗口缩放和显示器不变。已有内容仍保留。"
        case .frameLimit: "已达到 60 屏上限，请完成长图或取消。"
        case .heightLimit: "长图已达到高度或像素上限，请完成保存。已有内容仍保留。"
        case .noReliableOverlap(let confidence): "未找到可靠重叠（置信度 \(Int(confidence * 100))%）。请向上滚回约半屏再试；已有内容仍保留。"
        }
    }
}

struct ScrollStitcher {
    private struct RGB {
        let red: Double
        let green: Double
        let blue: Double
    }

    private struct Raster {
        let image: CGImage
        let width: Int
        let height: Int
        let rowBytes: Int
        let pixels: [UInt8]
        let background: RGB
    }

    private struct Candidate {
        let overlap: Int
        let score: Double
    }

    private struct Tile {
        var difference = 0.0
        var weight = 0.0
        var samples = 0
    }

    private let maximumHeight: Int
    private var segments: [CGImage] = []
    private var last: Raster?
    private var duplicateCount = 0
    private(set) var frameCount = 0
    private(set) var outputHeight = 0
    private(set) var reachedEnd = false

    init(maxHeight: Int = 32_768) {
        maximumHeight = min(32_768, max(1, maxHeight))
    }

    mutating func append(_ image: NSImage) throws -> ScrollStitchUpdate {
        guard frameCount < 60 else { throw ScrollStitchError.frameLimit }
        let next = try raster(image)
        if let previous = last {
            guard next.width == previous.width else { throw ScrollStitchError.widthMismatch }
            if next.pixels == previous.pixels {
                duplicateCount += 1
                if duplicateCount >= 2 { reachedEnd = true }
                return ScrollStitchUpdate(
                    status: reachedEnd ? .end : .duplicate,
                    overlap: next.height, confidence: 1, outputHeight: outputHeight
                )
            }
            guard let match = try bestOverlap(previous: previous, next: next) else {
                throw ScrollStitchError.noReliableOverlap(confidence: 0)
            }
            let addedHeight = next.height - match.overlap
            guard addedHeight > 0, outputHeight + addedHeight <= maximumHeight,
                  next.width * (outputHeight + addedHeight) <= 50_000_000 else {
                throw ScrollStitchError.heightLimit
            }
            guard let segment = next.image.cropping(to: CGRect(
                x: 0, y: match.overlap, width: next.width, height: addedHeight
            )) else { throw ScrollStitchError.invalidImage }
            segments.append(segment)
            outputHeight += addedHeight
            frameCount += 1
            last = next
            duplicateCount = 0
            reachedEnd = false
            return ScrollStitchUpdate(
                status: .appended, overlap: match.overlap,
                confidence: max(0, 1 - match.score * 2), outputHeight: outputHeight
            )
        }
        guard next.height <= maximumHeight, next.width * next.height <= 50_000_000 else {
            throw ScrollStitchError.heightLimit
        }
        segments = [next.image]
        last = next
        frameCount = 1
        outputHeight = next.height
        duplicateCount = 0
        return ScrollStitchUpdate(status: .appended, overlap: 0, confidence: 1, outputHeight: outputHeight)
    }

    func render() throws -> NSImage {
        guard !segments.isEmpty, let first = segments.first else { throw ScrollStitchError.empty }
        let width = first.width
        guard outputHeight <= maximumHeight, width * outputHeight <= 50_000_000 else {
            throw ScrollStitchError.heightLimit
        }
        return CaptureRenderer.makeBitmap(width: width, height: outputHeight) {
            var top = 0
            for segment in segments {
                let image = NSImage(cgImage: segment, size: NSSize(width: segment.width, height: segment.height))
                image.draw(
                    in: CGRect(x: 0, y: outputHeight - top - segment.height, width: segment.width, height: segment.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil
                )
                top += segment.height
            }
        }
    }

    private func bestOverlap(previous: Raster, next: Raster) throws -> Candidate? {
        let minimumOverlap = max(8, min(previous.height / 5, 96))
        guard previous.height > minimumOverlap else { throw ScrollStitchError.noReliableOverlap(confidence: 0) }
        var best: Candidate?
        var second: Candidate?
        for overlap in stride(from: previous.height - 1, through: minimumOverlap, by: -1) {
            let score = difference(previous: previous, next: next, overlap: overlap)
            let candidate = Candidate(overlap: overlap, score: score)
            if best == nil || score < best!.score {
                second = best
                best = candidate
            } else if second == nil || score < second!.score {
                second = candidate
            }
        }
        guard let best, best.score <= 0.24 else {
            throw ScrollStitchError.noReliableOverlap(confidence: max(0, 1 - (best?.score ?? 1) * 2))
        }
        if let second {
            guard second.score >= best.score * 1.8 + 0.015 else {
                throw ScrollStitchError.noReliableOverlap(confidence: max(0, 1 - best.score * 2))
            }
        }
        return best
    }

    private func difference(previous: Raster, next: Raster, overlap: Int) -> Double {
        let rowStep = max(1, overlap / 64)
        let columnStep = max(1, previous.width / 128)
        var tiles = [Tile](repeating: Tile(), count: 16)
        var row = 0
        while row < overlap {
            let previousRow = (previous.height - overlap + row) * previous.rowBytes
            let nextRow = row * next.rowBytes
            var column = 0
            while column < previous.width {
                let previousOffset = previousRow + column * 4
                let nextOffset = nextRow + column * 4
                let ar = Double(previous.pixels[previousOffset])
                let ag = Double(previous.pixels[previousOffset + 1])
                let ab = Double(previous.pixels[previousOffset + 2])
                let br = Double(next.pixels[nextOffset])
                let bg = Double(next.pixels[nextOffset + 1])
                let bb = Double(next.pixels[nextOffset + 2])
                let contrast = max(
                    abs(ar - previous.background.red), abs(ag - previous.background.green), abs(ab - previous.background.blue),
                    abs(br - next.background.red), abs(bg - next.background.green), abs(bb - next.background.blue)
                )
                let weight = contrast * contrast / 255
                let tileRow = min(3, row * 4 / overlap)
                let tileColumn = min(3, column * 4 / previous.width)
                let index = tileRow * 4 + tileColumn
                tiles[index].difference += weight * (abs(ar - br) + abs(ag - bg) + abs(ab - bb)) / 3
                tiles[index].weight += weight
                tiles[index].samples += 1
                column += columnStep
            }
            row += rowStep
        }
        let scores = tiles.compactMap { tile -> Double? in
            guard tile.samples > 0, tile.weight / Double(tile.samples) >= 4 else { return nil }
            return tile.difference / tile.weight / 255
        }.sorted()
        guard !scores.isEmpty else { return 1 }
        return scores[min(scores.count - 1, Int(Double(scores.count - 1) * 0.75))]
    }

    private func raster(_ image: NSImage) throws -> Raster {
        guard let image = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              image.width > 0, image.height > 0,
              image.width <= 32_768, image.height <= 32_768,
              image.width * image.height <= 50_000_000,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: image.width, height: image.height,
                  bitsPerComponent: 8, bytesPerRow: image.width * 4, space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let bytes = context.data else { throw ScrollStitchError.invalidImage }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let count = context.bytesPerRow * image.height
        let pixels = Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: count))
        let background = dominantBackground(pixels: pixels, width: image.width, height: image.height, rowBytes: context.bytesPerRow)
        return Raster(
            image: image, width: image.width, height: image.height,
            rowBytes: context.bytesPerRow, pixels: pixels, background: background
        )
    }

    private func dominantBackground(pixels: [UInt8], width: Int, height: Int, rowBytes: Int) -> RGB {
        typealias Bin = (count: Int, red: Int, green: Int, blue: Int)
        var bins: [Int: Bin] = [:]
        let rowStep = max(1, height / 32)
        let columnStep = max(1, width / 32)
        for row in stride(from: 0, to: height, by: rowStep) {
            for column in stride(from: 0, to: width, by: columnStep) {
                let offset = row * rowBytes + column * 4
                let red = Int(pixels[offset])
                let green = Int(pixels[offset + 1])
                let blue = Int(pixels[offset + 2])
                let key = (red / 16) << 8 | (green / 16) << 4 | (blue / 16)
                let bin = bins[key] ?? Bin(0, 0, 0, 0)
                bins[key] = Bin(bin.count + 1, bin.red + red, bin.green + green, bin.blue + blue)
            }
        }
        guard let dominant = bins.sorted(by: { lhs, rhs in
            lhs.value.count == rhs.value.count ? lhs.key < rhs.key : lhs.value.count > rhs.value.count
        }).first else { return RGB(red: 255, green: 255, blue: 255) }
        return RGB(
            red: Double(dominant.value.red) / Double(dominant.value.count),
            green: Double(dominant.value.green) / Double(dominant.value.count),
            blue: Double(dominant.value.blue) / Double(dominant.value.count)
        )
    }
}
