import Foundation
import AppKit
import AVFoundation

/// Persists capture history as a JSON file in Application Support.
@MainActor
@Observable
final class HistoryStore {
    static let shared = HistoryStore()

    private(set) var records: [CaptureRecord] = []
    let storageDir: URL
    private let manifestURL: URL
    /// The manifest on disk has entries that are neither loaded nor backed up, so replacing it would lose them.
    private var isManifestAtRisk = false

    init(storageDirectory: URL? = nil) {
        storageDir = storageDirectory ?? ScreenshotHistoryStore.applicationSupportDirectory
        manifestURL = storageDir.appendingPathComponent("history.json")

        try? FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        // Early editor builds kept their own list in this file. Let the editor take it over before this store saves here.
        if storageDirectory == nil { _ = ScreenshotHistoryStore.shared }
        loadRecords()
    }

    // MARK: - Import

    /// Copies a capture into the library as `fileName`, the name the capture
    /// was given when it was taken; defaults to the source file's own name.
    /// The stored copy keeps the source's extension, since that is its format.
    /// `companion` maps a storage URL to a file that will be written beside it;
    /// the chosen name leaves that path free too. `look` is what the editor opens the capture with.
    func importCapture(from tempURL: URL, named fileName: String? = nil, deleteSource: Bool = true,
                       kind: CaptureKind = .screenshot, look: BeautifierConfig? = nil,
                       companion: ((URL) -> URL)? = nil) -> CaptureRecord? {
        let kind = CaptureKind.resolved(for: tempURL, fallback: kind)
        let name = fileName ?? tempURL.lastPathComponent
        let storedName = ScreenshotFileNaming.fileName(of: URL(fileURLWithPath: name), extension: tempURL.pathExtension)
        // An entry that stays for its cloud link still owns its name when its file is gone, and so does the original of an edit.
        let named = paths(of: records).union(ScreenshotHistoryStore.shared.items.compactMap { $0.sourceCapturePath?.lowercased() })
        let isTaken = { (url: URL) in named.contains(url.path.lowercased()) || FileManager.default.fileExists(atPath: url.path) }
        let destURL = ScreenshotFileNaming.uniqueURL(for: storedName, in: storageDir, separator: "-") { url in
            isTaken(url) || companion.map { isTaken($0(url)) } == true
        }

        do {
            try FileManager.default.copyItem(at: tempURL, to: destURL)
        } catch {
            print("Failed to import capture: \(error)")
            return nil
        }

        let size = Self.pixelSize(of: destURL, kind: kind)
        var record = CaptureRecord(
            filename: destURL.lastPathComponent,
            name: name,
            pixelWidth: size.width,
            pixelHeight: size.height,
            kind: kind
        )
        record.look = look
        insert(record)

        if deleteSource {
            try? FileManager.default.removeItem(at: tempURL)
        }

        return record
    }

    /// Adds a capture that already lives in its final location, without copying it into Application Support.
    @discardableResult
    func referenceCapture(at url: URL, kind: CaptureKind = .screenshot, filename: String? = nil) -> CaptureRecord? {
        let url = url.standardizedFileURL
        let kind = CaptureKind.resolved(for: url, fallback: kind)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let existing = records.first(where: { $0.sourcePath.map { URL(fileURLWithPath: $0).standardizedFileURL.path } == url.path }) {
            return existing
        }

        let size = Self.pixelSize(of: url, kind: kind)
        let record = CaptureRecord(
            filename: filename ?? url.lastPathComponent,
            pixelWidth: size.width,
            pixelHeight: size.height,
            kind: kind,
            sourcePath: url.path
        )
        insert(record)
        return record
    }

    func syncRecordingsFromDisk() {
        RecordingProjectStore.shared.reload()
        for project in RecordingProjectStore.shared.projects.reversed() {
            referenceCapture(
                at: project.session.screenURL,
                kind: .recording,
                filename: project.displayName
            )
        }
    }

    private func insert(_ record: CaptureRecord) {
        if isManifestAtRisk { loadRecords() }
        records.insert(record, at: 0)
        trimToRetentionLimit()
        saveRecords()
    }

    private static func pixelSize(of url: URL, kind: CaptureKind) -> (width: Int, height: Int) {
        if kind == .recording {
            let asset = AVURLAsset(url: url)
            guard let track = asset.tracks(withMediaType: .video).first else { return (0, 0) }
            let size = track.naturalSize.applying(track.preferredTransform)
            return (Int(abs(size.width)), Int(abs(size.height)))
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return (0, 0)
        }
        return (props[kCGImagePropertyPixelWidth] as? Int ?? 0, props[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }

    // MARK: - Update

    @discardableResult
    func setBeautifiedPath(_ path: String, for recordID: UUID) -> Bool {
        guard let index = records.firstIndex(where: { $0.id == recordID }) else { return false }
        if let superseded = records[index].beautifiedPath, superseded != path, isInLibrary(superseded) {
            try? FileManager.default.removeItem(atPath: superseded)
        }
        records[index].beautifiedPath = path
        saveRecords()
        return true
    }

    // MARK: - Access

    func annotationExportURL(for url: URL) -> URL? {
        guard let record = record(matching: url), record.kind == .screenshot,
              let path = record.beautifiedPath else { return nil }
        let exportURL = URL(fileURLWithPath: path).standardizedFileURL
        guard !isInLibrary(path), exportURL != urlForRecord(record).standardizedFileURL else { return nil }
        return exportURL
    }

    func urlForRecord(_ record: CaptureRecord) -> URL { record.url(in: storageDir) }

    /// Matches the raw capture, its beautified output, the edited copy the preview card shows,
    /// or any flattened deliverable inside a recording's project package.
    func record(matching url: URL) -> CaptureRecord? {
        let path = url.standardizedFileURL.path
        let packagePath = url.standardizedFileURL.deletingLastPathComponent().path
        return records.first { record in
            urlForRecord(record).standardizedFileURL.path == path
                || record.beautifiedPath.map { URL(fileURLWithPath: $0).standardizedFileURL.path == path } == true
                || displayURLForRecord(record).standardizedFileURL.path == path
                || (record.kind == .recording
                    && urlForRecord(record).standardizedFileURL.deletingLastPathComponent().path == packagePath
                    && RecordingSession.isSessionDirectory(URL(fileURLWithPath: packagePath, isDirectory: true)))
        }
    }

    /// The background that the untouched capture at `url` got for itself. Few captures have one, so this is quick
    /// in a large library.
    func look(ofCaptureAt url: URL) -> BeautifierConfig? {
        let path = url.standardizedFileURL.path
        return records.first { $0.look != nil && urlForRecord($0).standardizedFileURL.path == path }?.look
    }

    func displayURLForRecord(_ record: CaptureRecord) -> URL {
        var capturePaths = [urlForRecord(record).standardizedFileURL.path]
        if let beautifiedPath = record.beautifiedPath {
            capturePaths.append(URL(fileURLWithPath: beautifiedPath).standardizedFileURL.path)
        }
        if let editedURL = ScreenshotHistoryStore.shared.editedHistoryURL(forCapturePaths: capturePaths) {
            return editedURL
        }
        if let path = record.beautifiedPath {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return urlForRecord(record)
    }

    /// What `decodeThumbnail` needs, resolved on the main actor before the decode is handed off.
    struct ThumbnailSource: Sendable {
        let url: URL
        let kind: CaptureKind
    }

    func thumbnailSource(for record: CaptureRecord) -> ThumbnailSource {
        ThumbnailSource(url: displayURLForRecord(record), kind: record.kind)
    }

    nonisolated static func decodeThumbnail(_ source: ThumbnailSource, maxSize: CGFloat = 120) -> NSImage? {
        if CaptureKind.resolved(for: source.url, fallback: source.kind) == .recording {
            let directory = source.url.deletingLastPathComponent()
            if RecordingSession.isSessionDirectory(directory),
               FileManager.default.fileExists(atPath: directory.appendingPathComponent(RecordingSession.posterFileName).path),
               let poster = decodeThumbnail(ThumbnailSource(
                    url: directory.appendingPathComponent(RecordingSession.posterFileName),
                    kind: .screenshot), maxSize: maxSize) {
                return poster
            }
            if let thumbnail = videoThumbnail(url: source.url, maxSize: maxSize) { return thumbnail }
        }

        // Also the way to the first picture of a recording's GIF.
        guard let imageSource = CGImageSourceCreateWithURL(source.url as CFURL, nil) else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: maxSize,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]

        guard let thumb = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: thumb, size: NSSize(width: thumb.width, height: thumb.height))
    }

    nonisolated static func videoThumbnail(url: URL, maxSize: CGFloat = 120) -> NSImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSize, height: maxSize)
        guard let cgImage = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    // MARK: - Delete

    func forgetLocalRecords(ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        let remaining = records.filter { !ids.contains($0.id) || $0.shareURL != nil }
        try writeManifest(remaining)
        records = remaining
    }

    func forgetCloudLink(_ link: String) throws {
        guard records.contains(where: { $0.shareURL == link }) else { return }
        var remaining = records
        for index in remaining.indices where remaining[index].shareURL == link {
            remaining[index].shareURL = nil
        }
        remaining.removeAll { $0.shareURL == nil && !FileManager.default.fileExists(atPath: urlForRecord($0).path) }
        try writeManifest(remaining)
        records = remaining
    }

    func deleteRecord(_ record: CaptureRecord) {
        let url = urlForRecord(record)

        if record.kind == .recording, record.sourcePath != nil {
            let packageURL = url.deletingLastPathComponent()
            if RecordingSession.isSessionDirectory(packageURL) {
                let packagePath = packageURL.standardizedFileURL.path
                if let item = ScreenshotHistoryStore.shared.items.first(where: { $0.recordingSessionPath == packagePath }) {
                    ScreenshotHistoryStore.shared.delete(item)
                } else {
                    try? FileManager.default.removeItem(at: packageURL)
                    RecordingProjectStore.shared.reload()
                }
                records.removeAll { $0.id == record.id }
                saveRecords()
                return
            }
        }

        try? FileManager.default.removeItem(at: url)
        if let beautifiedPath = record.beautifiedPath {
            let beautifiedURL = URL(fileURLWithPath: beautifiedPath)
            try? FileManager.default.removeItem(at: beautifiedURL)
            let baseURL = CaptureOrchestrator.baseImageURL(for: beautifiedURL)
            try? FileManager.default.removeItem(at: baseURL)
        }
        records.removeAll { $0.id == record.id }
        saveRecords()
    }

    /// Drops records that live inside a deleted recording package, without
    /// touching files: the package owner has already removed them.
    func removeRecords(underDirectory directoryURL: URL) {
        let prefix = directoryURL.standardizedFileURL.path + "/"
        let survivors = records.filter { record in
            guard let sourcePath = record.sourcePath else { return true }
            return !URL(fileURLWithPath: sourcePath).standardizedFileURL.path.hasPrefix(prefix)
        }
        guard survivors.count != records.count else { return }
        records = survivors
        saveRecords()
    }

    // MARK: - Persistence

    /// A history entry that may be damaged, so one bad record does not take the others with it.
    private struct StoredRecord: Decodable {
        let record: CaptureRecord?
        init(from decoder: Decoder) { record = try? CaptureRecord(from: decoder) }
    }

    /// Also runs again after a load that failed, so it adds to the captures taken since then.
    private func loadRecords() {
        isManifestAtRisk = false
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { return }
        guard let data = try? Data(contentsOf: manifestURL) else {
            isManifestAtRisk = true
            return
        }
        let stored = try? JSONDecoder().decode([StoredRecord].self, from: data)
        let decoded = stored?.compactMap(\.record) ?? []
        let isDamaged = stored?.count != decoded.count
        if isDamaged {
            // The next save replaces the manifest, and with it the only list of the files
            // behind the entries that did not decode. Keep a copy of the original first.
            let copy = ScreenshotFileNaming.uniqueURL(for: "history-unreadable.json", in: storageDir, separator: "-")
            do { try data.write(to: copy, options: .atomic) } catch { isManifestAtRisk = true }
        }
        let known = Set(records.map(\.id))
        // Filter out records whose files no longer exist
        records += decoded.filter { !known.contains($0.id) }.map { record in
            var record = record
            record.kind = CaptureKind.resolved(for: urlForRecord(record), fallback: record.kind)
            return record
        }.filter {
            FileManager.default.fileExists(atPath: urlForRecord($0).path) || $0.shareURL != nil
        }
        trimToRetentionLimit()
        if isDamaged || records.count != decoded.count { saveRecords() }
    }

    /// Drops the oldest records past the retention limit, deleting only files BetterShot owns
    /// and no remaining record names.
    func trimToRetentionLimit() {
        let limit = AppPreferences.historyRetentionLimit
        guard limit > 0, records.count > limit else { return }

        let needed = paths(of: records[..<limit])
        let remove = { (url: URL) in
            guard !needed.contains(url.path.lowercased()) else { return }
            try? FileManager.default.removeItem(at: url)
        }
        for record in records[limit...] where record.isManaged {
            remove(urlForRecord(record))
            // The deck preview companion is library-owned too; leaving it behind
            // would block the next capture that reuses this name.
            if let companion = record.beautifiedPath.map(URL.init(fileURLWithPath:)),
               companion.deletingLastPathComponent().standardizedFileURL == storageDir.standardizedFileURL {
                remove(companion)
            }
        }
        records.removeSubrange(limit...)
        saveRecords()
    }

    /// The files that `records` name. In lower case, because the file system reads `Shot.PNG` and `shot.png` as one file.
    private func paths(of records: some Sequence<CaptureRecord>) -> Set<String> {
        Set(records.flatMap { [urlForRecord($0).path, $0.beautifiedPath] }.compactMap { $0?.lowercased() })
    }

    /// Whether `path` is a file BetterShot owns inside the library folder,
    /// as opposed to an export the user keeps elsewhere.
    private func isInLibrary(_ path: String) -> Bool {
        URL(fileURLWithPath: path).standardizedFileURL.path.hasPrefix(storageDir.standardizedFileURL.path + "/")
    }

    private func saveRecords() { try? writeManifest(records) }

    private func writeManifest(_ list: [CaptureRecord]) throws {
        guard !isManifestAtRisk else { throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: manifestURL.path]) }
        try JSONEncoder().encode(list).write(to: manifestURL, options: .atomic)
    }
}
