import Foundation

/// Private working images and untouched source companions for capture cards.
enum DeckStaging {
    nonisolated static let directory: URL = {
        if ProcessInfo.processInfo.environment["BETTERSHOT_TESTING"] == "1" {
            return FileManager.default.temporaryDirectory.appendingPathComponent("BetterShotDeckTests-\(UUID().uuidString)")
        }
        return ScreenshotHistoryStore.applicationSupportDirectory.appendingPathComponent("deck", isDirectory: true)
    }()

    private static var savedCopies: [URL: URL] = [:]
    private static var retainedCopies: [URL: URL] = [:]
    private static var looks: [URL: BeautifierConfig] = [:]

    nonisolated static func isStaged(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path + "/")
    }

    /// The library or saved file behind a card, or the card's own file while there is none.
    static func libraryURL(for url: URL) -> URL { retainedCopies[url] ?? url }

    nonisolated static func rawURL(for stagedURL: URL) -> URL {
        stagedURL.deletingPathExtension().appendingPathExtension("raw.png")
    }

    nonisolated static func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// A folder for one capture, so its staged file carries exactly the
    /// capture's name even when another card in the deck has the same one.
    nonisolated static func makeCaptureDirectory() throws -> URL {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func savedURL(for url: URL) -> URL? { savedCopies[url] }
    /// The library's copy of a staged capture, when there is one already.
    static func retainedURL(for url: URL) -> URL? { retainedCopies[url].flatMap { isKept($0) ? $0 : nil } }

    /// History and the gallery can delete a capture while its card is still up. The staged files then make a new copy.
    private static func isKept(_ copy: URL) -> Bool {
        FileManager.default.fileExists(atPath: copy.path) || HistoryStore.shared.record(matching: copy) != nil
    }

    /// Keep the editable source and preview inside BetterShot for Edit, Pin, Share, or drag-out.
    static func retain(_ url: URL) -> URL {
        guard isStaged(url) else { return url }
        if let retained = retainedCopies[url], isKept(retained) { return retained }
        let previewURL = { (raw: URL) in raw.deletingPathExtension().appendingPathExtension("preview." + url.pathExtension) }
        guard let record = HistoryStore.shared.importCapture(
            from: rawURL(for: url), named: url.lastPathComponent, deleteSource: false, look: looks[url],
            companion: previewURL) else { return url }
        let preview = previewURL(HistoryStore.shared.urlForRecord(record))
        do {
            try FileManager.default.copyItem(at: url, to: preview)
        } catch {
            HistoryStore.shared.deleteRecord(record)
            return url
        }
        HistoryStore.shared.setBeautifiedPath(preview.path, for: record.id)
        retainedCopies[url] = preview
        return preview
    }

    /// Copies a staged capture into the save folder and the Library. Returns the saved file, or the input when nothing was staged.
    @discardableResult
    static func promote(_ url: URL) -> URL {
        guard isStaged(url) else { return url }
        if let saved = savedCopies[url], isKept(saved) { return saved }

        let retained = retain(url)
        guard !isStaged(retained) else { return url }
        do {
            let dest = try ScreenshotFileActions.saveToDefaultLocation(from: url)
            if let record = HistoryStore.shared.record(matching: retained) {
                HistoryStore.shared.setBeautifiedPath(dest.path, for: record.id)
            }
            savedCopies[url] = dest
            retainedCopies[url] = dest
            return dest
        } catch {
            print("Failed to save staged capture: \(error)")
            return url
        }
    }

    /// Remembers the background of a staged capture that got its own, for the record that `retain` makes.
    static func setLook(_ look: BeautifierConfig?, for url: URL) { looks[url] = look }

    static func discard(_ url: URL) {
        guard isStaged(url) else { return }
        savedCopies.removeValue(forKey: url)
        retainedCopies.removeValue(forKey: url)
        looks.removeValue(forKey: url)
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: rawURL(for: url))
        let folder = url.deletingLastPathComponent()
        if folder.standardizedFileURL != directory.standardizedFileURL {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    static func purge() {
        savedCopies.removeAll()
        retainedCopies.removeAll()
        looks.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }
}
