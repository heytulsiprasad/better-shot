import Foundation

@MainActor
struct RecordingSession {
    let directoryURL: URL
    static var metadata: [URL: RecordingProjectMetadata] = [:]
    static func isSessionDirectory(_ url: URL) -> Bool { url.pathExtension == "bettershotrec" }
    func effectiveEditDocument() -> Int? { nil }
    func freshFinalURL(matching document: Int?) -> URL? { nil }
    static var hasFreshGIF = true
    var freshGIFURL: URL? { Self.hasFreshGIF ? directoryURL.appendingPathComponent("Test.gif") : nil }
    func loadProjectMetadata() -> RecordingProjectMetadata? { Self.metadata[directoryURL] }
    func updateProjectMetadata(_ mutate: (inout RecordingProjectMetadata) -> Void) {
        var metadata = Self.metadata[directoryURL] ?? RecordingProjectMetadata()
        mutate(&metadata)
        Self.metadata[directoryURL] = metadata
    }
}

@MainActor
enum RecordingSessionRenderer {
    static var calls = 0
    static var shouldFail = false
    static func ensureDeliverable(
        for session: RecordingSession,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        calls += 1
        try await Task.sleep(for: .milliseconds(10))
        if shouldFail { throw CocoaError(.fileReadCorruptFile) }
        onProgress?(1)
        return session.directoryURL.appendingPathComponent("final.mp4")
    }
    static func ensureGIF(for session: RecordingSession, onProgress: (Double) -> Void) async throws -> URL {
        let gif = session.directoryURL.appendingPathComponent("Test.gif")
        try Data("after the edit".utf8).write(to: gif)
        return gif
    }
}

@MainActor
final class DockExportProgressCoordinator {
    static let shared = DockExportProgressCoordinator()
    func start() -> UUID { UUID() }
    func finish(_ id: UUID) {}
    func update(_ id: UUID, progress: Double) {}
}

@MainActor
enum VideoFileActions {
    static var directory = FileManager.default.temporaryDirectory
    static var calls = 0
    static var lastSuggestedFileName: String?
    static func saveToDefaultLocation(from source: URL, suggestedFileName: String? = nil) async throws -> URL {
        calls += 1
        lastSuggestedFileName = suggestedFileName
        let destination = directory.appendingPathComponent("saved-\(calls)-\(suggestedFileName ?? "unnamed.mp4")")
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }
    static var replaced: [URL] = []
    static func save(from source: URL, to destination: URL) async throws {
        replaced.append(destination)
        try Data(contentsOf: source).write(to: destination, options: .atomic)
    }
}

@main
struct RecordingSaveCheck {
    @MainActor
    static func main() async throws {
        // Start from empty settings: a run that crashed mid-check must not hand
        // its template or counter to the next run.
        UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = root.appendingPathComponent("Test.bettershotrec")
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        VideoFileActions.directory = root
        let raw = session.appendingPathComponent("screen.mov")
        let final = session.appendingPathComponent("final.mp4")
        try Data("raw".utf8).write(to: raw)
        try Data("flattened".utf8).write(to: final)
        async let automatic = RecordingDeliverable.saveToDefaultLocation(for: raw)
        async let manual = RecordingDeliverable.saveToDefaultLocation(for: final)
        let (first, second) = try await (automatic, manual)
        assert(first == second)
        assert(RecordingSessionRenderer.calls == 1 && VideoFileActions.calls == 1)
        assert((try? Data(contentsOf: first)) == Data("flattened".utf8))
        assert((try? Data(contentsOf: raw)) == Data("raw".utf8))
        RecordingSessionRenderer.shouldFail = true
        do {
            _ = try await RecordingDeliverable.saveToDefaultLocation(for: raw)
            assertionFailure("Expected rendering to fail")
        } catch {}
        assert(VideoFileActions.calls == 1)
        RecordingSessionRenderer.shouldFail = false
        try Data("stale".utf8).write(to: first)
        let resaved = try await RecordingDeliverable.saveToDefaultLocation(for: raw)
        assert(resaved == first && VideoFileActions.calls == 1 && VideoFileActions.replaced == [first],
               "saving a recording again replaces the file it was saved to instead of adding a copy")
        assert((try? Data(contentsOf: first)) == Data("flattened".utf8))
        try FileManager.default.removeItem(at: first)
        let afterMove = try await RecordingDeliverable.saveToDefaultLocation(for: raw)
        assert(afterMove != first && VideoFileActions.calls == 2, "a saved file that was moved away is written again as a new file")
        // A recording that became a GIF is saved beside its video, and nothing is rendered for it.
        let gif = session.appendingPathComponent("Test.gif")
        try Data("animation".utf8).write(to: gif)
        let renders = RecordingSessionRenderer.calls
        let savedGIF = try await RecordingDeliverable.saveToDefaultLocation(for: gif)
        let savedAgain = try await RecordingDeliverable.saveToDefaultLocation(for: gif)
        assert(savedGIF.pathExtension == "gif" && savedAgain == savedGIF, "saving a GIF again replaces that file")
        assert((try? Data(contentsOf: savedGIF)) == Data("animation".utf8))
        assert(RecordingSessionRenderer.calls == renders && !RecordingDeliverable.needsRender(for: gif))
        RecordingSession.hasFreshGIF = false
        assert(RecordingDeliverable.needsRender(for: gif), "a GIF from before an edit is made again")
        let savedAfterEdit = try await RecordingDeliverable.saveToDefaultLocation(for: gif)
        assert(savedAfterEdit == savedGIF && (try? Data(contentsOf: savedGIF)) == Data("after the edit".utf8))
        assert(RecordingDeliverable.exportURL(for: RecordingDeliverable.session(for: gif)!)?.path == afterMove.path
               && (try? Data(contentsOf: afterMove)) == Data("flattened".utf8), "the saved video stays as it is")
        let standalone = root.appendingPathComponent("standalone.mp4")
        try Data("standalone".utf8).write(to: standalone)
        let copied = try await RecordingDeliverable.saveToDefaultLocation(for: standalone)
        assert((try? Data(contentsOf: copied)) == Data("standalone".utf8))
        // A recording leaving for the save folder is named from the template,
        // not from its package, which stays `Test.bettershotrec` in the gallery.
        let suggested = VideoFileActions.lastSuggestedFileName
        assert(suggested?.hasPrefix("BetterShot_") == true, "expected a template name, got \(suggested ?? "nil")")
        assert(suggested?.hasSuffix(".mp4") == true, "the deliverable's container must survive, got \(suggested ?? "nil")")
        assert(suggested?.contains("Test") == false, "the package name must not leak into the save folder")

        // A recording is named once. Saving it again, even after the template
        // changes, keeps that name and spends no further number.
        let defaults = UserDefaults.standard
        defaults.set("rec-{counter:3}", forKey: ScreenshotFileNaming.templateKey)
        defaults.removeObject(forKey: ScreenshotFileNaming.counterKey)
        defer {
            defaults.removeObject(forKey: ScreenshotFileNaming.templateKey)
            defaults.removeObject(forKey: ScreenshotFileNaming.counterKey)
        }
        let named = root.appendingPathComponent("Named.bettershotrec")
        try FileManager.default.createDirectory(at: named, withIntermediateDirectories: true)
        let namedRaw = named.appendingPathComponent("screen.mov")
        try Data("raw".utf8).write(to: namedRaw)
        try Data("flattened".utf8).write(to: named.appendingPathComponent("final.mp4"))
        _ = try await RecordingDeliverable.saveToDefaultLocation(for: namedRaw)
        let firstName = VideoFileActions.lastSuggestedFileName
        assert(firstName == "rec-001.mp4", "a recording takes its name from the template, got \(firstName ?? "nil")")
        defaults.set("later-{counter}", forKey: ScreenshotFileNaming.templateKey)
        try FileManager.default.removeItem(atPath: RecordingDeliverable.session(for: namedRaw)!.loadProjectMetadata()!.exportPath!)
        _ = try await RecordingDeliverable.saveToDefaultLocation(for: namedRaw)
        assert(VideoFileActions.lastSuggestedFileName == firstName,
               "saving again keeps the recording's name, got \(VideoFileActions.lastSuggestedFileName ?? "nil")")
        assert(ScreenshotFileNaming.counter() == 2, "one recording spends one number, counter is \(ScreenshotFileNaming.counter())")

        // Share, drag-out, and the tooltip use the name without an extension;
        // a dot inside the name is part of it, not an extension.
        defaults.set("launch v2.1", forKey: ScreenshotFileNaming.templateKey)
        let dotted = RecordingSession(directoryURL: root.appendingPathComponent("Dotted.bettershotrec"))
        assert(RecordingDeliverable.name(for: dotted) == "launch v2.1",
               "a dotted name must survive, got \(RecordingDeliverable.name(for: dotted))")
        assert(RecordingDeliverable.fileName(for: dotted, extension: "mov") == "launch v2.1.mov")

        // What was recorded counts when the recording starts, and never again.
        defaults.set("{app} - {window}", forKey: ScreenshotFileNaming.templateKey)
        let window = RecordingSession(directoryURL: root.appendingPathComponent("Window.bettershotrec"))
        let atStart = RecordingDeliverable.fileName(for: window, extension: "mp4", subject: .init(app: "Notes", window: "Plan"))
        assert(atStart == "Notes - Plan.mp4", "got \(atStart)")
        assert(RecordingDeliverable.name(for: window) == "Notes - Plan")
        print("RecordingSaveCheck: flattened output, concurrent saves, failure retry, in-place resave, template naming, one name per recording, and source preservation verified")
    }
}
