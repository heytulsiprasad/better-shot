import Foundation

/// The limit by age. `HistoryAgeRule` decides what goes; this moves it to the Trash.
extension HistoryStore {
    /// The captures that a limit takes, as they were at one moment.
    nonisolated struct Expired: Sendable {
        nonisolated struct Capture: Sendable {
            let captureIDs: [UUID]
            let historyID: UUID?
            /// All its files, wherever they are.
            let files: [URL]
            /// Those that go to the Trash, the original first.
            let removals: [URL]
        }

        let days: Int
        /// What changed after this moment stays.
        let limit: Date
        var captures: [Capture] = []
    }

    private static var isRemovingExpired = false

    /// The captures that are older than `days`. Only these cost a look at the disk, and never on the main actor.
    func expired(after days: Int, edits: [ScreenshotHistoryItem]? = nil, now: Date = Date()) async -> Expired {
        let rule = HistoryAgeRule(days: days, library: storageDir, saveFolder: URL(fileURLWithPath: AppPreferences.saveDirectory, isDirectory: true))
        guard days > 0 else { return Expired(days: days, limit: rule.limit(now: now)) }
        return await Self.find(rule, records: records, edits: edits ?? ScreenshotHistoryStore.shared.items, shown: Self.shownPaths, now: now)
    }

    /// Moves expired captures to the Trash and drops the entries of those that arrived there. Stops when an editor
    /// opens, since it may show any of these files, and when Settings no longer has this limit. Returns how many
    /// captures could not move and wait for the next try.
    @discardableResult
    func remove(
        _ expired: Expired,
        trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) async -> Int {
        // An earlier round with another limit ends at its next capture.
        while Self.isRemovingExpired {
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return 0 }
        }
        Self.isRemovingExpired = true
        defer { Self.isRemovingExpired = false }

        var gone: [Expired.Capture] = []
        var failures = 0
        for capture in expired.captures {
            guard AppPreferences.historyMaximumAgeDays == expired.days, !EditorCloseGuard.isEditorOpen else { break }
            guard Self.shownPaths.isDisjoint(with: capture.files.map(\.path)) else { continue }
            switch await Self.move(capture, limit: expired.limit, using: trash) {
            case .moved: gone.append(capture)
            case .kept: break
            case .failed: failures += 1
            }
        }
        guard !gone.isEmpty else { return failures }
        do {
            try ScreenshotHistoryStore.shared.forgetLocalItems(ids: Set(gone.compactMap(\.historyID)))
            try forgetLocalRecords(ids: Set(gone.flatMap(\.captureIDs)))
        } catch {
            print("Failed to update the history after the age limit: \(error)")
        }
        RecordingProjectStore.shared.forget(gone.flatMap(\.removals))
        return failures
    }

    /// Applies the age limit soon after launch and then a few times a day, because BetterShot can run for weeks.
    static func keepRemovingExpired() async {
        var pause = Duration.seconds(60)
        while !Task.isCancelled {
            try? await Task.sleep(for: pause)
            pause = .seconds(6 * 3_600)
            await applyAgeLimit(to: .shared)
        }
    }

    /// Without a limit this does not even ask for the store, because the first use of it reads and tidies the list of captures.
    static func applyAgeLimit(to store: @autoclosure () -> HistoryStore) async {
        let days = AppPreferences.historyMaximumAgeDays
        guard days > 0, !ScreenRecordingManager.shared.isActive else { return }
        let store = store()
        await store.remove(store.expired(after: days))
    }

    /// The captures on a preview card or a pin, a recording as a whole.
    private static var shownPaths: Set<String> {
        let urls = PreviewOverlay.shared.items.map { DeckStaging.retainedURL(for: $0) ?? $0 } + PinnedScreenshotController.shared.pinnedURLs
        return Set(urls.map { (CaptureParts.package(around: $0) ?? $0).standardizedFileURL.path })
    }

    // MARK: - Off the main actor

    @concurrent
    nonisolated private static func find(_ rule: HistoryAgeRule, records: [CaptureRecord], edits: [ScreenshotHistoryItem],
                                         shown: Set<String>, now: Date) async -> Expired {
        let library = rule.library
        let limit = rule.limit(now: now)
        var expired = Expired(days: rule.days, limit: limit)

        let listed = CaptureParts.group(records, with: edits, in: library)
        let packages = Set(listed.compactMap { $0.package(in: library)?.standardizedFileURL.path })
        // The gallery also shows recordings that no list has any more.
        let folder = library.appendingPathComponent("Recordings", isDirectory: true)
        let unlisted = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { !packages.contains($0.standardizedFileURL.path) && RecordingSession.isSessionDirectory($0) }
        // Most of the time nothing is old enough.
        guard !unlisted.isEmpty || listed.contains(where: { $0.newestDate < limit }) else { return expired }

        let parts: [CaptureParts?] = listed + unlisted.map { _ in nil }
        let files = listed.map { MediaGalleryItem.deletionTargets($0.files(in: library)) } + unlisted.map { [$0.standardizedFileURL] }
        let captures = zip(parts, files).map { parts, files in
            let date = parts?.newestDate ?? .distantPast
            // A newer capture only counts because an old one may share a file with it.
            guard date < limit else { return HistoryAgeRule.Capture(lastChange: date, files: files) }
            return HistoryAgeRule.Capture(
                lastChange: ([date] + files.compactMap(lastChange)).max() ?? date,
                files: files,
                isInUse: files.contains { shown.contains($0.path) || isUnfinishedRecording($0) },
                hasCloudLink: parts?.cloudURL != nil)
        }
        for (index, removals) in rule.removals(from: captures, now: now).enumerated() {
            guard let removals else { continue }
            expired.captures.append(Expired.Capture(captureIDs: parts[index]?.records.map(\.id) ?? [], historyID: parts[index]?.edit?.id,
                                                    files: files[index], removals: removals))
        }
        return expired
    }

    nonisolated private enum Outcome { case moved, kept, failed }

    @concurrent
    nonisolated private static func move(_ capture: Expired.Capture, limit: Date, using trash: @Sendable (URL) throws -> Void) async -> Outcome {
        // The list can be some minutes old. What changed since then stays.
        guard !capture.files.contains(where: { lastChange(of: $0) ?? .distantPast >= limit || isUnfinishedRecording($0) }) else { return .kept }
        do {
            // The original goes last. Without it the entry would be gone after a restart, and with it the way to the other files.
            for file in capture.removals.reversed() where FileManager.default.fileExists(atPath: file.path) { try trash(file) }
            return .moved
        } catch {
            print("Failed to move an old capture to the Trash: \(error)")
            return .failed
        }
    }

    /// When the file, or anything in a recording, changed last. A poster only shows that somebody looked at the recording.
    nonisolated private static func lastChange(of url: URL) -> Date? {
        let key = URLResourceKey.contentModificationDateKey
        guard url.pathExtension == RecordingSession.directoryExtension else {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            var url = url
            url.removeAllCachedResourceValues()
            return try? url.resourceValues(forKeys: [key]).contentModificationDate
        }
        return ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [key])) ?? [])
            .filter { $0.lastPathComponent != RecordingSession.posterFileName }
            .compactMap { try? $0.resourceValues(forKeys: [key]).contentModificationDate }.max()
    }

    /// A recording with edits that are not saved, with a document that BetterShot cannot read, or with footage that
    /// recovery could not read yet. It may exist nowhere else.
    nonisolated private static func isUnfinishedRecording(_ url: URL) -> Bool {
        guard url.pathExtension == RecordingSession.directoryExtension, FileManager.default.fileExists(atPath: url.path) else { return false }
        let session = RecordingSession(directoryURL: url)
        guard RecordingSession.isSessionDirectory(url), session.loadCaptureManifest() != nil else { return true }
        let isUnreadable = { (file: URL, document: RecordingEditDocument?) in
            document == nil && FileManager.default.fileExists(atPath: file.path)
        }
        return session.hasUnsavedDraft || isUnreadable(session.draftDocumentURL, session.loadDraftDocument())
            || isUnreadable(session.editDocumentURL, session.loadEditDocument())
    }
}
