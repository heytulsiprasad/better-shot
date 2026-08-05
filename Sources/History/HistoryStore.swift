import Foundation
import AppKit
import AVFoundation

/// Persists capture history as a JSON file in Application Support.
@MainActor
@Observable
final class HistoryStore {
    static let shared = HistoryStore()

    private(set) var records: [CaptureRecord] = []
    private let storageDir: URL
    private let manifestURL: URL
    private var thumbnailCache: [String: NSImage] = [:]

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        storageDir = appSupport.appendingPathComponent("BetterShot", isDirectory: true)
        manifestURL = storageDir.appendingPathComponent("history.json")

        try? FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        loadRecords()
    }

    // MARK: - Import

    func importCapture(from tempURL: URL, deleteSource: Bool = true, kind: CaptureKind = .screenshot) -> CaptureRecord? {
        let ext = tempURL.pathExtension.isEmpty ? "png" : tempURL.pathExtension
        var filename = "bettershot_\(Int(Date().timeIntervalSince1970 * 1000)).\(ext)"
        var destURL = storageDir.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: destURL.path) {
            filename = "bettershot_\(Int(Date().timeIntervalSince1970 * 1000))_\(UUID().uuidString.prefix(6)).\(ext)"
            destURL = storageDir.appendingPathComponent(filename)
        }

        do {
            try FileManager.default.copyItem(at: tempURL, to: destURL)
        } catch {
            print("Failed to import capture: \(error)")
            return nil
        }

        var width = 0, height = 0
        if kind == .recording {
            let asset = AVURLAsset(url: destURL)
            if let track = asset.tracks(withMediaType: .video).first {
                let size = track.naturalSize.applying(track.preferredTransform)
                width = Int(abs(size.width))
                height = Int(abs(size.height))
            }
        } else if let source = CGImageSourceCreateWithURL(destURL as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            width = props[kCGImagePropertyPixelWidth] as? Int ?? 0
            height = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        }

        let record = CaptureRecord(
            filename: filename,
            pixelWidth: width,
            pixelHeight: height,
            kind: kind
        )
        records.insert(record, at: 0)
        saveRecords()

        if deleteSource {
            try? FileManager.default.removeItem(at: tempURL)
        }

        return record
    }

    // MARK: - Update

    func setBeautifiedPath(_ path: String, for recordID: UUID) {
        guard let index = records.firstIndex(where: { $0.id == recordID }) else { return }
        records[index].beautifiedPath = path
        saveRecords()
    }

    // MARK: - Access

    func urlForRecord(_ record: CaptureRecord) -> URL {
        storageDir.appendingPathComponent(record.filename)
    }

    func displayURLForRecord(_ record: CaptureRecord) -> URL {
        if let path = record.beautifiedPath {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return urlForRecord(record)
    }

    /// Decodes off the main actor and memoises the result. Decoding inline blocks
    /// the main thread long enough to stall the history HUD's open/close animation
    /// and swallow a hotkey press while a screenful of thumbnails is loading.
    func thumbnail(for record: CaptureRecord, maxSize: CGFloat = 120) async -> NSImage? {
        let key = Self.cacheKey(record.id, maxSize)
        if let cached = thumbnailCache[key] { return cached }

        let url = displayURLForRecord(record)
        let kind = record.kind
        let decoded = await Task.detached(priority: .userInitiated) {
            Self.decodeThumbnail(url: url, kind: kind, maxSize: maxSize)
        }.value

        guard let decoded else { return nil }
        let image = NSImage(cgImage: decoded, size: NSSize(width: decoded.width, height: decoded.height))
        thumbnailCache[key] = image
        return image
    }

    nonisolated static func decodeThumbnail(url: URL, kind: CaptureKind, maxSize: CGFloat) -> CGImage? {
        if kind == .recording {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxSize, height: maxSize)
            return try? generator.copyCGImage(at: .zero, actualTime: nil)
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func cacheKey(_ id: UUID, _ maxSize: CGFloat) -> String {
        "\(id.uuidString)-\(Int(maxSize))"
    }

    private func dropCachedThumbnails(for id: UUID) {
        thumbnailCache = thumbnailCache.filter { !$0.key.hasPrefix(id.uuidString) }
    }

    // MARK: - Delete

    func deleteRecord(_ record: CaptureRecord) {
        let url = urlForRecord(record)
        try? FileManager.default.removeItem(at: url)
        if let beautifiedPath = record.beautifiedPath {
            let beautifiedURL = URL(fileURLWithPath: beautifiedPath)
            try? FileManager.default.removeItem(at: beautifiedURL)
            let baseURL = CaptureOrchestrator.baseImageURL(for: beautifiedURL)
            try? FileManager.default.removeItem(at: baseURL)
        }
        records.removeAll { $0.id == record.id }
        dropCachedThumbnails(for: record.id)
        saveRecords()
    }

    func deleteAllRecords() {
        for record in records {
            let url = urlForRecord(record)
            try? FileManager.default.removeItem(at: url)
            if let beautifiedPath = record.beautifiedPath {
                let beautifiedURL = URL(fileURLWithPath: beautifiedPath)
                try? FileManager.default.removeItem(at: beautifiedURL)
                let baseURL = CaptureOrchestrator.baseImageURL(for: beautifiedURL)
                try? FileManager.default.removeItem(at: baseURL)
            }
        }
        records.removeAll()
        thumbnailCache.removeAll()
        saveRecords()
    }

    // MARK: - Persistence

    private func loadRecords() {
        guard let data = try? Data(contentsOf: manifestURL) else { return }
        let decoded = (try? JSONDecoder().decode([CaptureRecord].self, from: data)) ?? []
        // Filter out records whose files no longer exist
        records = decoded.filter { FileManager.default.fileExists(atPath: urlForRecord($0).path) }
    }

    private func saveRecords() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }
}
