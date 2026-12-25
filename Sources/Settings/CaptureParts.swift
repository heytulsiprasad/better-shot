import Foundation

/// One capture as both histories know it: an edit, the records of its originals, or both. Names alone tell what
/// belongs together, so this needs neither the disk nor the main actor.
nonisolated struct CaptureParts: Sendable {
    private(set) var edit: ScreenshotHistoryItem?
    private(set) var records: [CaptureRecord] = []

    static func group(_ records: [CaptureRecord], with edits: [ScreenshotHistoryItem], in library: URL) -> [Self] {
        var result: [Self] = []
        var owners: [String: Int] = [:]
        // A stored original is a capture of its own, even when it was saved under a file name that another one had before.
        var withOriginal: Set<Int> = []
        for edit in edits {
            for url in [file(of: edit)] + [edit.sourceCapturePath].compactMap(file) { owners[key(url)] = result.count }
            result.append(Self(edit: edit))
        }
        for record in records {
            let keys = ([record.url(in: library)] + [record.beautifiedPath].compactMap(file)).map(key)
            let owner = keys.compactMap { owners[$0] }.first { !record.isManaged || !withOriginal.contains($0) }
            let index = owner ?? result.count
            if owner == nil {
                for key in keys { owners[key] = index }
                result.append(Self())
            }
            if record.isManaged { withOriginal.insert(index) }
            result[index].records.append(record)
        }
        return result
    }

    /// When it was taken, saved, or shared last, as far as the histories know.
    var newestDate: Date {
        (records.map(\.createdAt) + [edit?.createdAt, edit?.updatedAt].compactMap { $0 }).max() ?? .distantPast
    }

    var cloudURL: URL? {
        ([edit?.cloudURL] + records.map(\.shareURL)).lazy.compactMap(MediaGalleryItem.cloudLink).first
    }

    /// The project of a recording.
    func package(in library: URL) -> URL? {
        (edit.map { [Self.file(of: $0)] } ?? records.map { $0.url(in: library) }).lazy.compactMap(Self.package).first
    }

    /// Everything that belongs to it, the original first. The source of an edit is only here when a record names it.
    /// Any other source is a file that somebody opened from elsewhere, and theirs to keep.
    func files(in library: URL) -> [URL] {
        var files = records.flatMap { MediaGalleryItem.localFiles(for: $0.url(in: library), kind: $0.kind, in: library) }
        if let edit {
            var kind = CaptureKind.screenshot
            if case .video = edit.kind { kind = .recording }
            files += MediaGalleryItem.localFiles(for: Self.file(of: edit), kind: kind, in: library)
        }
        for record in records {
            if let saved = Self.file(record.beautifiedPath) { files += MediaGalleryItem.localFiles(for: saved, kind: record.kind, in: library) }
        }
        return files
    }

    /// The recording package that `url` is, or lies in.
    static func package(around url: URL) -> URL? {
        [url, url.deletingLastPathComponent()].first { $0.pathExtension == RecordingSession.directoryExtension }
    }

    private static func file(of edit: ScreenshotHistoryItem) -> URL {
        edit.recordingSessionPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ScreenshotHistoryStore.historyDirectory.appendingPathComponent(edit.fileName, isDirectory: false)
    }

    /// Without `isDirectory` macOS would look at the disk for every path.
    private static func file(_ path: String?) -> URL? { path.map { URL(fileURLWithPath: $0, isDirectory: false) } }

    private static func key(_ url: URL) -> String { (package(around: url) ?? url).standardizedFileURL.path }
}
