//
//  VideoCompressionModels.swift
//  BetterShot
//

import CoreGraphics
import Foundation

enum VideoCompressionQuality: String, CaseIterable, Identifiable, Codable, Sendable {
    case high = "High"
    case medium = "Medium"
    case low = "Low"

    var id: String { rawValue }

    var crf: Int {
        switch self {
        case .high:
            20
        case .medium:
            26
        case .low:
            32
        }
    }

    var audioBitrate: String {
        switch self {
        case .high:
            "192k"
        case .medium:
            "128k"
        case .low:
            "96k"
        }
    }
}

enum VideoCompressionSpeed: String, CaseIterable, Identifiable, Codable, Sendable {
    case ultrafast = "Ultrafast"
    case fast = "Fast"
    case medium = "Medium"
    case slow = "Slow"

    var id: String { rawValue }

    var ffmpegPreset: String {
        rawValue.lowercased()
    }

    /// Only the temporal blur sampling budget changes; cadence is set separately.
    var motionBlurSamples: Int {
        switch self {
        case .ultrafast: 1
        case .fast: 4
        case .medium: 12
        case .slow: 24
        }
    }
}

enum VideoExportFrameRate: String, CaseIterable, Identifiable, Codable, Sendable {
    case fps30 = "30 fps"
    case fps60 = "60 fps"

    var id: String { rawValue }
    var framesPerSecond: Int { self == .fps30 ? 30 : 60 }
}

enum VideoCompressionCodec: String, CaseIterable, Identifiable, Codable, Sendable {
    case h264 = "H.264"
    case hevc = "HEVC"

    var id: String { rawValue }

    var encoder: String {
        switch self {
        case .h264:
            "libx264"
        case .hevc:
            "libx265"
        }
    }
}

enum VideoCompressionResolution: String, CaseIterable, Identifiable, Codable, Sendable {
    case original = "Original"
    case p2160 = "4K"
    case p1440 = "1440p"
    case p1080 = "1080p"
    case p720 = "720p"
    case p480 = "480p"

    var id: String { rawValue }

    private var height: CGFloat? {
        switch self {
        case .original: nil
        case .p2160: 2160
        case .p1440: 1440
        case .p1080: 1080
        case .p720: 720
        case .p480: 480
        }
    }

    var scaleFilter: String? { height.map { "-2:\(Int($0))" } }

    /// The size of the exported picture. A smaller recording keeps its size: enlarging adds no detail.
    func outputSize(for source: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else {
            return CGSize(width: 1920, height: 1080)
        }
        guard let height, source.height > height else { return source }
        return CGSize(width: source.width * height / source.height, height: height)
    }
}

/// Delivery container for exported recordings. The encoded video and audio
/// are identical either way - only the wrapper differs.
enum VideoExportContainer: String, CaseIterable, Identifiable, Codable, Sendable {
    /// What capture already writes, so exporting one is a copy-on-write
    /// clone with no rewrite at all.
    case mov = "MOV"
    /// Plays everywhere - Slack, Discord, browsers, Windows - which is why
    /// it is the default even though a QuickTime master costs a container
    /// rewrite on the way out.
    case mp4 = "MP4"

    static let `default` = VideoExportContainer.mp4

    var id: String { rawValue }

    var fileExtension: String { rawValue.lowercased() }

    init?(fileExtension: String) {
        guard let match = Self.allCases.first(where: {
            $0.fileExtension == fileExtension.lowercased()
        }) else { return nil }
        self = match
    }
}

struct VideoCompressionSettings: Codable, Equatable, Sendable {
    var quality: VideoCompressionQuality = .medium
    var speed: VideoCompressionSpeed = .fast
    var codec: VideoCompressionCodec = .h264
    var resolution: VideoCompressionResolution {
        get { largeResolution ?? knownResolution }
        set {
            let isLarge = newValue == .p2160 || newValue == .p1440
            largeResolution = isLarge ? newValue : nil
            knownResolution = isLarge ? .original : newValue
        }
    }
    /// Versions before 4K and 1440p take an unknown name for a damaged project and start over. They read
    /// "Original" here, and the size is in a field of its own.
    private var knownResolution = VideoCompressionResolution.original
    private var largeResolution: VideoCompressionResolution?
    var removeAudio = false
    /// Optional so projects saved before the format picker keep decoding.
    /// A synthesized `Codable` decoder ignores property defaults and throws
    /// on a missing key, and `loadEditDocument` swallows that with `try?` -
    /// a non-optional field here would silently discard the whole project.
    var container: VideoExportContainer?
    /// Missing in older projects, whose output cadence stays at 60 fps.
    var frameRate: VideoExportFrameRate?

    var effectiveFrameRate: VideoExportFrameRate { frameRate ?? .fps60 }

    var effectiveContainer: VideoExportContainer { container ?? .default }

    private enum CodingKeys: String, CodingKey {
        case quality, speed, codec, removeAudio, container, frameRate, largeResolution
        case knownResolution = "resolution"
    }
}

struct VideoCompressionResult: Sendable {
    let outputURL: URL
    let inputSize: Int64
    let outputSize: Int64

    var reduction: Double? {
        guard inputSize > 0 else { return nil }
        return 1 - Double(outputSize) / Double(inputSize)
    }
}
