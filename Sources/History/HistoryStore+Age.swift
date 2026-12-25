import Foundation

/// The limit by age. `HistoryAgeRule` decides what goes; this moves it to the Trash.
extension HistoryStore {
    typealias ExpiredCapture = (item: MediaGalleryItem, files: [URL])
    private static var isRemovingExpired = false

    /// The captures that are older than `days`, each with the library files that go to the Trash.
    func expired(after days: Int, edits: [ScreenshotHistoryItem], projects: [RecordingProjectSummary],
                 now: Date = Date()) -> [ExpiredCapture] {
        let rule = HistoryAgeRule(days: days, library: storageDir)
        let limit = rule.limit(now: now)
        // The list below takes a moment in a big library, and most of the time nothing is old enough.
        guard (records.map(\.createdAt) + edits.map(\.createdAt) + projects.map(\.createdAt)).contains(where: { $0 < limit }) else { return [] }
        let shown = Set(PreviewOverlay.shared.items.map { url in
            let url = DeckStaging.libraryURL(for: url)
            return (RecordingSession.sessionDirectory(containing: url) ?? url).standardizedFileURL.path
        })
        let items = MediaGalleryItem.collect(history: self, edits: edits, projects: projects)
        let captures = items.map { item in
            let files = MediaGalleryItem.deletionTargets(item.deletionURLs)
            // Only an old capture is worth a look at each of its files.
            guard item.createdAt < limit else { return HistoryAgeRule.Capture(lastChange: item.createdAt, files: files) }
            return HistoryAgeRule.Capture(
                lastChange: ([item.createdAt, item.modifiedAt] + files.map(Self.lastChange)).compactMap { $0 }.max() ?? .distantPast,
                files: files,
                isInUse: files.contains { shown.contains($0.path) || Self.isUnfinishedRecording($0) },
                hasCloudLink: item.cloudURL != nil
            )
        }
        return zip(items, rule.removals(from: captures, now: now)).compactMap { item, files in files.map { (item, $0) } }
    }

    func expired(after days: Int) -> [ExpiredCapture] {
        guard days > 0 else { return [] }
        RecordingProjectStore.shared.reload()
        return expired(after: days, edits: ScreenshotHistoryStore.shared.items, projects: RecordingProjectStore.shared.projects)
    }

    /// Moves expired captures to the Trash and drops the entries of those that arrived there. Stops when an editor
    /// opens, since it may show any of these files. Returns how many captures could not move and wait for the next try.
    @discardableResult
    func remove(
        _ expired: [ExpiredCapture],
        trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) async -> Int {
        guard !Self.isRemovingExpired, !expired.isEmpty else { return 0 }
        Self.isRemovingExpired = true
        defer { Self.isRemovingExpired = false }

        var gone: [MediaGalleryItem] = []
        var failures = 0
        for (item, files) in expired {
            guard !EditorCloseGuard.isEditorOpen else { break }
            if await Self.move(files, using: trash) { gone.append(item) } else { failures += 1 }
        }
        do {
            try ScreenshotHistoryStore.shared.forgetLocalItems(ids: Set(gone.compactMap(\.historyID)))
            try forgetLocalRecords(ids: Set(gone.flatMap(\.captureIDs)))
        } catch {
            print("Failed to update the history after the age limit: \(error)")
        }
        RecordingProjectStore.shared.reload()
        return failures
    }

    /// Applies the age limit soon after launch and then a few times a day, because BetterShot can run for weeks.
    func keepRemovingExpired() async {
        var pause = Duration.seconds(60)
        while !Task.isCancelled {
            try? await Task.sleep(for: pause)
            pause = .seconds(6 * 3_600)
            guard !ScreenRecordingManager.shared.isActive else { continue }
            await remove(expired(after: AppPreferences.historyMaximumAgeDays))
        }
    }

    @concurrent
    nonisolated private static func move(_ files: [URL], using trash: @Sendable (URL) throws -> Void) async -> Bool {
        do {
            for file in files where FileManager.default.fileExists(atPath: file.path) { try trash(file) }
            return true
        } catch {
            print("Failed to move an old capture to the Trash: \(error)")
            return false
        }
    }

    /// When the file, or anything in a recording, changed last. A poster only shows that somebody looked at the recording.
    private static func lastChange(of url: URL) -> Date? {
        let files = RecordingSession.isSessionDirectory(url)
            ? ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
                .filter { $0.lastPathComponent != RecordingSession.posterFileName }
            : FileManager.default.fileExists(atPath: url.path) ? [url] : []
        return files.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }

    /// A recording with edits that are not saved, or footage that recovery could not read yet and that exists nowhere else.
    private static func isUnfinishedRecording(_ url: URL) -> Bool {
        guard RecordingSession.isSessionDirectory(url) else { return false }
        let session = RecordingSession(directoryURL: url)
        guard session.loadCaptureManifest() != nil else { return true }
        return session.hasUnsavedDraft
            || (session.loadDraftDocument() == nil && FileManager.default.fileExists(atPath: session.draftDocumentURL.path))
    }
}
