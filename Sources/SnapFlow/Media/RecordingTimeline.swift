import Foundation

struct RecordingArtifact: Codable, Equatable {
    let kind: String
    let path: String
    let duration: Double
    let sha256: String
}

struct RecordingCoverage: Encodable, Equatable {
    let requestedDurationSeconds: Int
    let capturedDurationSeconds: Double
    let complete: Bool
}

struct RecordingPartialOutput: Encodable, Equatable {
    let partial = true
    let timelinePath: String?
    let artifacts: [RecordingArtifact]
    let coverage: RecordingCoverage
    let warnings: [String]
}

struct RecordingTimeline: Codable {
    var schemaVersion = "1.0"
    var timeBasis = "capture"
    var outputPath: String
    var requestedDurationSeconds: Int
    var segmentDurationLimitSeconds: Int
    var capturedDurationSeconds = 0.0
    var actualDurationSeconds = 0.0
    var hasAudio = false
    var outputSHA256: String?
    var partial: Bool
    var stoppedEarly: Bool
    var experimental = false
    var exportMode: String?
    var warnings: [String] = []
    var artifacts: [RecordingArtifact] = []
    var segments: [RecordingSegmentInfo]

    init(
        outputPath: String, requestedDurationSeconds: Int, segmentDurationLimitSeconds: Int,
        partial: Bool, stoppedEarly: Bool, segments: [RecordingSegmentInfo]
    ) {
        self.outputPath = outputPath
        self.requestedDurationSeconds = requestedDurationSeconds
        self.segmentDurationLimitSeconds = segmentDurationLimitSeconds
        self.partial = partial
        self.stoppedEarly = stoppedEarly
        self.segments = segments
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, timeBasis, outputPath, requestedDurationSeconds, segmentDurationLimitSeconds
        case capturedDurationSeconds, actualDurationSeconds, hasAudio, outputSHA256
        case partial, stoppedEarly, experimental, exportMode, warnings, artifacts, segments
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decodeIfPresent(String.self, forKey: .schemaVersion) ?? "1.0"
        timeBasis = try values.decodeIfPresent(String.self, forKey: .timeBasis) ?? "capture"
        outputPath = try values.decode(String.self, forKey: .outputPath)
        requestedDurationSeconds = try values.decode(Int.self, forKey: .requestedDurationSeconds)
        segmentDurationLimitSeconds = try values.decode(Int.self, forKey: .segmentDurationLimitSeconds)
        capturedDurationSeconds = try values.decodeIfPresent(Double.self, forKey: .capturedDurationSeconds) ?? 0
        actualDurationSeconds = try values.decodeIfPresent(Double.self, forKey: .actualDurationSeconds) ?? 0
        hasAudio = try values.decodeIfPresent(Bool.self, forKey: .hasAudio) ?? false
        outputSHA256 = try values.decodeIfPresent(String.self, forKey: .outputSHA256)
        partial = try values.decode(Bool.self, forKey: .partial)
        stoppedEarly = try values.decodeIfPresent(Bool.self, forKey: .stoppedEarly) ?? false
        experimental = try values.decodeIfPresent(Bool.self, forKey: .experimental) ?? false
        exportMode = try values.decodeIfPresent(String.self, forKey: .exportMode)
        warnings = try values.decodeIfPresent([String].self, forKey: .warnings) ?? []
        artifacts = try values.decodeIfPresent([RecordingArtifact].self, forKey: .artifacts) ?? []
        segments = try values.decode([RecordingSegmentInfo].self, forKey: .segments)
    }
}

struct RecordingSegmentInfo: Codable {
    let index: Int
    var path: String?
    let duration: Double
    let pixelWidth: Int
    let pixelHeight: Int
    let frameCount: Int
    let droppedFrames: Int
    let audioFrameCount: Int
    let droppedAudioFrames: Int
    let completed: Bool
    var hasAudio: Bool?
    let sha256: String
    var startedAt: Date?
    var endedAt: Date?
    var gapBefore: Double?
    var firstSamplePTS: Double?
    var lastSampleEndPTS: Double?
}

private let timelineDateFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()

private let timelineLegacyDateFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    return formatter
}()

enum RecordingTimelineStore {
    static func path(for output: URL) -> URL {
        output.deletingPathExtension().appendingPathExtension("timeline.json")
    }

    static func load(_ path: URL) -> RecordingTimeline? {
        guard let data = try? Data(contentsOf: path) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            guard let date = timelineDateFormatter.date(from: value) ?? timelineLegacyDateFormatter.date(from: value) else {
                throw DecodingError.dataCorruptedError(in: try decoder.singleValueContainer(), debugDescription: "无效的 ISO8601 日期：\(value)")
            }
            return date
        }
        return try? decoder.decode(RecordingTimeline.self, from: data)
    }

    static func save(_ timeline: RecordingTimeline, to path: URL, overwrite: Bool = true) throws {
        let parent = path.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let data = try JSONEncoder.snapflow.encode(timeline)
        let temporary = parent.appendingPathComponent(".\(path.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try data.write(to: temporary, options: .withoutOverwriting)
            if FileManager.default.fileExists(atPath: path.path) {
                guard overwrite else { throw CLIError.outputExists("时间轴已存在：\(path.path)") }
                let backupName = ".\(path.lastPathComponent).backup-\(UUID().uuidString)"
                _ = try FileManager.default.replaceItemAt(path, withItemAt: temporary, backupItemName: backupName)
                try? FileManager.default.removeItem(at: parent.appendingPathComponent(backupName))
            } else {
                try FileManager.default.moveItem(at: temporary, to: path)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }
}

extension JSONEncoder {
    static var snapflow: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(timelineDateFormatter.string(from: date))
        }
        return encoder
    }
}
