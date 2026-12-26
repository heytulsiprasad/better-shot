import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

extension CardKey {
    init?(_ event: NSEvent) {
        self.init(keyCode: Int64(event.keyCode), flags: CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)),
                  letter: { event.characters(byApplyingModifiers: .command) })
    }
}

extension CaptureInfo {
    /// Reads the header of a picture or the track of a video. Nil when the file is neither.
    @MainActor
    static func load(from url: URL) async -> CaptureInfo? {
        let url = RecordingDeliverable.finishedFilm(for: url) ?? url
        let bytes = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        if let size = ScreenshotImageLoader.imageSize(at: url) {
            return CaptureInfo(width: Int(size.width), height: Int(size.height), fileExtension: url.pathExtension, byteCount: bytes)
        }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (naturalSize, transform) = try? await track.load(.naturalSize, .preferredTransform),
              let duration = try? await asset.load(.duration).seconds else { return nil }
        let size = naturalSize.applying(transform)
        return CaptureInfo(width: Int(abs(size.width)), height: Int(abs(size.height)), fileExtension: url.pathExtension,
                           byteCount: bytes, duration: duration)
    }
}

/// Runs what may open a dialog or a menu. Inside a task it would stop every other task of the app until it is closed.
func runOutsideTasks(_ work: @escaping @MainActor () -> Void) {
    RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { work() } }
}

/// A dialog of a card, a pin, or a recording needs the keyboard. Once it is closed, the app that had the keyboard gets it back.
struct KeyboardLoan {
    /// Not `NSApp.isActive`: that is true also while a pin or the bar of a recording has the keyboard and another app is in front.
    static var isInFront: Bool { NSWorkspace.shared.frontmostApplication == .current }

    /// The last other app that owned the menu bar, whether BetterShot was in front after it, and since when. A launcher owns no
    /// menu bar, and it goes away by itself.
    private static var before = NSWorkspace.shared.menuBarOwningApplication.flatMap { $0 == .current ? nil : $0 }
    private static var isAfter = false
    private static var since = 0.0
    /// When BetterShot has opened a window, and how often another Space has come.
    private static var opened = 0.0
    private static let old = ProcessInfo.processInfo.environment["OLD"] == "1"  // The probe compares.
    private static var space = 0

    /// macOS tells which app is in front, but not which one was.
    static func watchFront() {
        _ = before
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                space += 1
                // The capture bar is in every Space. The app before would bring its own Space back.
                guard isInFront, !old else { return }
                before = OnScreenWindow.all().first { $0.layer == 0 && $0.ownerPID != getpid() }
                    .flatMap { NSRunningApplication(processIdentifier: $0.ownerPID) }
            }
        }
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated {
                if app != .current {
                    guard app.activationPolicy == .regular else { return }
                    before = app
                } else if !isAfter {
                    let now = ProcessInfo.processInfo.systemUptime
                    since = now - opened < 0.5 ? 0 : now
                }
                isAfter = app == .current
            }
        }
    }

    /// BetterShot comes to the front for a window of its own. The next link must not send it back.
    static func openedWindow() { if !old { (since, opened) = (0, ProcessInfo.processInfo.systemUptime) } }

    /// Whoever works there gets the front back after a capture. Without a window, BetterShot is there only for a moment.
    static var appInFront: NSRunningApplication? {
        guard isInFront else { return NSWorkspace.shared.frontmostApplication }
        return NSApp.mainWindow == nil ? before : nil
    }

    /// The capture bar and a link bring BetterShot to the front without a window of its own. Then the app before gets the front back.
    @discardableResult
    static func endWithoutWindow() -> NSRunningApplication? {
        NSApp.mainWindow == nil ? end() : nil
    }

    private static func end() -> NSRunningApplication? {
        isInFront ? before.flatMap(give) : nil
    }

    /// macOS lets another app come to the front only when the active one makes way for it.
    static func give(to app: NSRunningApplication) -> NSRunningApplication? {
        NSApp.yieldActivation(to: app)
        return app.activate(from: .current) ? app : nil
    }

    /// Returns once the app before is in front again, so that a capture shows it as it was. macOS brings BetterShot to the
    /// front just before or after the link arrives. Whoever worked in one of its windows before stays there.
    static func endAfterLink() async {
        func cameWithLink() -> Bool { isInFront && ProcessInfo.processInfo.systemUptime - since < 1 }
        for _ in 0..<10 where !cameWithLink() { try? await Task.sleep(for: .milliseconds(20)) }
        await waitFor(cameWithLink() ? end() : endWithoutWindow())
    }

    /// An app says that it is active as soon as BetterShot makes way, but then it is not in front yet.
    static func waitFor(_ app: NSRunningApplication?) async {
        for _ in 0..<25 where app != nil && (isInFront || app?.isActive == false) { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private let owner = isInFront ? nil : NSWorkspace.shared.frontmostApplication
    private let space = Self.space

    init() { NSApp.activate(ignoringOtherApps: true) }

    /// Whoever went to a third app meanwhile stays there.
    @discardableResult
    func giveBack() -> NSRunningApplication? {
        Self.isInFront ? (Self.old || space == Self.space ? owner : Self.before).flatMap(Self.give) : nil
    }
}

/// The answer of a file panel. When macOS cannot start the panel it drops the handler without a call, and that is a Cancel.
/// Otherwise the card would wait for ever.
nonisolated final class PanelAnswer {
    private var continuation: CheckedContinuation<NSApplication.ModalResponse, Never>?

    init(_ continuation: CheckedContinuation<NSApplication.ModalResponse, Never>) { self.continuation = continuation }

    deinit { give(.cancel) }

    func give(_ response: NSApplication.ModalResponse) {
        continuation?.resume(returning: response)
        continuation = nil
    }
}

extension RecordingDeliverable {
    /// The film that shows the present edits, when it is rendered. A movie outside a package is its own film.
    static func finishedFilm(for mediaURL: URL) -> URL? {
        guard !needsRender(for: mediaURL) else { return nil }
        guard let session = session(for: mediaURL), VideoExportContainer(fileExtension: mediaURL.pathExtension) != nil else { return mediaURL }
        return session.existingFinalURL ?? mediaURL
    }

    /// What a drag can take at once: the film, or the footage of a recording that nobody edited. Nil while the film of
    /// an edited one is missing, because its footage would show what was cut away.
    static func draggableFile(for mediaURL: URL) -> URL? {
        finishedFilm(for: mediaURL) ?? (session(for: mediaURL)?.effectiveEditDocument() == nil ? mediaURL : nil)
    }

    /// The film for another app, under the name of the recording. The editor deletes its own film with the next change.
    /// A picture, or a movie from elsewhere, is given as it is.
    static func fileForOtherApps(of mediaURL: URL) async throws -> URL {
        let film = try await resolve(for: mediaURL)
        return session(for: mediaURL) == nil ? film : try ScreenshotFileActions.captureNamedFile(for: film, of: mediaURL)
    }
}

extension AnnotationEditorModel {
    private static let openModels = NSHashTable<AnnotationEditorModel>.weakObjects()

    func setOpen(_ isOpen: Bool) {
        if isOpen { Self.openModels.add(self) } else { Self.openModels.remove(self) }
    }

    /// Whether an image editor draws on this file. Its shapes keep the places that they have on the picture it loaded.
    static func isEditing(_ file: URL) -> Bool {
        openModels.allObjects.contains { [$0.sourceURL, $0.baseImageURL].contains { $0?.standardizedFileURL == file.standardizedFileURL } }
    }
}

/// The share menu of macOS. The keyboard goes back when nobody chooses a service, or when the chosen one is done.
private final class SharePicker: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    private static var current: SharePicker?
    private let keyWindow = NSApp.keyWindow
    private let keyboard = KeyboardLoan()

    static func show(_ file: URL, relativeTo frame: NSRect, of view: NSView, preferredEdge edge: NSRectEdge) {
        let picker = NSSharingServicePicker(items: [file])
        current = SharePicker()
        picker.delegate = current
        view.window?.makeKey()  // Without the keyboard, Escape would not reach the menu.
        picker.show(relativeTo: frame, of: view, preferredEdge: edge)
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        // Not every service says when it is done, so an editor gets the keyboard back before.
        if service == nil { finish() } else { keyWindow?.makeKey() }
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker,
                              delegateFor sharingService: NSSharingService) -> NSSharingServiceDelegate? { self }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) { finish() }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) { finish() }

    private func finish() {
        keyWindow?.makeKey()
        keyboard.giveBack()
        Self.current = nil
    }
}

extension ScreenshotFileActions {
    /// How many pixels of a capture make one point. Its original says so when it comes from macOS.
    /// One that does not say is as sharp as the screen, as far as anyone knows.
    static func pixelsPerPoint(of url: URL, otherwise screenScale: CGFloat) -> CGFloat {
        let original = DeckStaging.isStaged(url) ? DeckStaging.rawURL(for: url)
            : HistoryStore.shared.record(matching: url).map { HistoryStore.shared.urlForRecord($0) } ?? url
        guard let source = CGImageSourceCreateWithURL(original as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let resolution = properties[kCGImagePropertyDPIWidth] as? CGFloat, resolution > 0 else { return screenScale }
        return resolution / 72
    }

    /// Asks for a place and a name.
    static func savePanel(for url: URL) -> NSSavePanel {
        let isVideo = PreviewOverlay.isVideo(url)
        let panel = NSSavePanel()
        if isVideo {
            // QuickTime and MPEG-4 change into each other. Anything else, such as a GIF, keeps its format.
            let type = VideoExportContainer(fileExtension: url.pathExtension) == nil
                ? UTType(filenameExtension: url.pathExtension) ?? .movie : VideoFileActions.exportContentType
            panel.title = "Save Recording"
            panel.allowedContentTypes = [type]
            panel.nameFieldStringValue = captureFileName(for: url, extension: type.preferredFilenameExtension ?? url.pathExtension)
        } else {
            panel.title = "Save Screenshot"
            panel.allowedContentTypes = [exportContentType]
            panel.nameFieldStringValue = exportFileName(for: url)
        }
        panel.directoryURL = BetterShotPreferences.exportDirectory
        panel.canCreateDirectories = true
        return panel
    }

    /// False when nobody chose a place.
    static func save(_ url: URL, with panel: NSSavePanel) async throws -> Bool {
        let keyboard = KeyboardLoan()
        let response = await withCheckedContinuation { continuation in
            let answer = PanelAnswer(continuation)
            panel.begin { answer.give($0) }
        }
        keyboard.giveBack()
        guard response == .OK, let destination = panel.url else { return false }
        if PreviewOverlay.isVideo(url) {
            try await VideoFileActions.save(from: RecordingDeliverable.resolve(for: url), to: destination)
        } else {
            try save(from: url, to: destination)
        }
        return true
    }
}

/// What the keys and the right-click menu of a card do beyond its tools.
extension PreviewOverlay {
    func press(_ key: CardKey, for url: URL) {
        guard takes(key, for: url) else { return }
        switch key {
        case .copy: copy(url)
        case .save: save(url)
        case .edit: openAnnotateEditor(for: url)
        case .upload: share(url)
        case .pin: perform(.pin, for: url)
        case .close:
            // What lies in front closes first.
            if QuickLookPanel.isShowing(url) { QuickLookPanel.close(url) } else { close(url) }
        case .quickLook: quickLook(url)
        case .trash: askToTrash(url)
        }
    }

    private func quickLook(_ url: URL) {
        guard !QuickLookPanel.isShowing(url) else { return QuickLookPanel.close(url) }
        Task {
            let info = await CaptureInfo.load(from: url)
            if items.contains(url) { QuickLookPanel.show(url, info: info, on: currentScreen) }
        }
    }

    func saveAs(_ url: URL, inverted: Bool = false) {
        guard let file = retainedURL(for: url) else { return }
        let closes = closes(after: .save, inverted: inverted), panel = ScreenshotFileActions.savePanel(for: file)
        whileBusy(url, "Saving…", failure: "Couldn’t save capture") { [self] in
            if try await ScreenshotFileActions.save(file, with: panel), closes { remove(url) }
        }
    }

    /// What leaves the deck with a drag. An edited recording without its film stays, and gets the film for the next drag.
    func dragItem(of url: URL) -> NSItemProvider? {
        let file = DeckStaging.retain(url)
        guard !DeckStaging.isStaged(file) else { return nil }
        guard RecordingDeliverable.draggableFile(for: file) != nil else {
            whileBusy(url, "Preparing…", failure: "Couldn’t prepare recording") { _ = try await RecordingDeliverable.resolve(for: file) }
            // Nobody takes this type, so the drag that began ends without a file.
            return NSItemProvider(item: NSData(), typeIdentifier: "com.bettershot.preparing")
        }
        closeAfterDrag(url)
        return try? ScreenshotFileActions.dragItemProvider(for: file, of: url)
    }

    /// The apps that open this kind of file, the usual one first.
    static func apps(toOpen url: URL) -> [URL] {
        let usual = NSWorkspace.shared.urlForApplication(toOpen: url)
        let others = NSWorkspace.shared.urlsForApplications(toOpen: url).filter { $0 != usual }
        return ([usual].compactMap { $0 } + others).filter { Bundle(url: $0)?.bundleIdentifier != Bundle.main.bundleIdentifier }
    }

    func open(_ url: URL, with app: URL) {
        guard let file = retainedURL(for: url) else { return }
        whileBusy(url, "Opening…", failure: "Couldn’t open capture") {
            _ = try await NSWorkspace.shared.open([RecordingDeliverable.fileForOtherApps(of: file)], withApplicationAt: app,
                                                  configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Mail, Messages, AirDrop, and whatever else this Mac offers.
    func shareWithServices(_ url: URL) {
        guard let file = retainedURL(for: url) else { return }
        whileBusy(url, "Preparing…", failure: "Couldn’t share capture", keepsCard: true) { [self] in
            let named = try ScreenshotFileActions.captureNamedFile(for: await RecordingDeliverable.resolve(for: file), of: file)
            // The deck can be hidden, and the card closed, before the film of a recording is ready.
            if isHidden, items.contains(url) { toggleVisibility() }
            guard let panel, let view = panel.contentView, let frame = frame(of: url) else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "Its card is closed. Open the capture from History and share it again."])
            }
            let place = view.convert(panel.convertFromScreen(frame), from: nil), edge: NSRectEdge = position == .bottomLeft ? .maxX : .minX
            runOutsideTasks { SharePicker.show(named, relativeTo: place, of: view, preferredEdge: edge) }
        }
    }

    func recognizeText(in url: URL) {
        whileBusy(url, "Reading text…", failure: "Couldn’t recognize text") {
            CaptureOrchestrator.shared.completeTextCapture(try await ImageTextRecognizer.recognizeContent(at: url), action: .ocr)
        }
    }

    func printImage(_ url: URL) {
        cancelScheduledDismiss(for: url)
        ScreenshotFileActions.printImage(at: url)
        scheduleDismiss(for: url)
    }

    func revealInFinder(_ url: URL) {
        guard let file = retainedURL(for: url) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }

    // MARK: - Turning and Scaling

    /// Saved shapes and crops have their own place on the picture, so an edited capture turns only in the editor.
    func hasEdits(_ url: URL) -> Bool {
        let edits = ScreenshotHistoryStore.shared
        return edits.hasEditDocument(for: edits.annotationEditorURL(for: DeckStaging.retainedURL(for: url) ?? url))
    }

    /// Turns the picture, the untouched original, and every other copy that this capture has.
    func turn(_ url: URL, _ transform: AnnotationImageTransform) {
        whileBusy(url, "Updating…", failure: "Couldn’t change the image") { [self] in
            var files = DeckStaging.isStaged(url) ? [url, DeckStaging.rawURL(for: url)] : [url]
            if let record = HistoryStore.shared.record(matching: DeckStaging.retainedURL(for: url) ?? url) {
                files += MediaGalleryItem.item(for: record)?.ownFiles() ?? []
            }
            let refusal = hasEdits(url) ? "It has edits. Turn it in the editor instead."
                : files.contains(where: AnnotationEditorModel.isEditing) ? "It is open in the editor. Turn it there instead." : nil
            if let refusal { throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: refusal]) }
            let quality = BetterShotPreferences.compressionQuality
            let picture = HistoryStore.ThumbnailSource(url: url, kind: .screenshot)
            let size = max(cardSize.thumbnailSize.width, cardSize.thumbnailSize.height) * 2
            let thumbnail = try await Task.detached { [files] in
                try Self.turn(files, transform, compressionQuality: quality)
                return HistoryStore.decodeThumbnail(picture, maxSize: size)
            }.value
            reload(url, thumbnail)
        }
    }

    nonisolated private static func turn(_ files: [URL], _ transform: AnnotationImageTransform, compressionQuality: Double) throws {
        var turned: [(file: URL, result: URL)] = []
        defer { turned.forEach { try? FileManager.default.removeItem(at: $0.result) } }
        // All of them are turned before the first one is replaced, so a file that nobody can read changes nothing.
        for file in files where !turned.contains(where: { $0.file.standardizedFileURL == file.standardizedFileURL })
            && FileManager.default.fileExists(atPath: file.path)
            && UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true {
            guard let result = transform.apply(to: file)?.url else { throw CocoaError(.fileReadCorruptFile) }
            turned.append((file, result))
        }
        // The card's own file goes first. The save folder can refuse the change, and then nothing has changed yet.
        for (file, result) in turned {
            try ScreenshotFileActions.replaceExistingExport(from: result, at: file, compressionQuality: compressionQuality)
        }
    }

    /// One pixel for each point, for places that show a Retina capture at twice its size.
    func copyAt1x(_ url: URL, inverted: Bool = false) {
        // The card can close afterwards, and the clipboard has only the small picture.
        guard retainedURL(for: url) != nil else { return }
        let scale = ScreenshotFileActions.pixelsPerPoint(of: url, otherwise: currentScreen?.backingScaleFactor ?? 1)
        guard scale > 1 else { return copy(url, inverted: inverted) }
        let closes = closes(after: .copy, inverted: inverted)
        whileBusy(url, "Preparing…", failure: "Copy Failed") { [self] in
            let small = ScreenshotFileNaming.scratchURL("1x", extension: "png")
            defer { try? FileManager.default.removeItem(at: small) }
            try await Task.detached { try Self.writePNG(of: url, scaledBy: 1 / scale, to: small) }.value
            try ScreenshotFileActions.copyPNGToClipboard(from: small, of: url)
            finishCopy(of: url, closes: closes)
        }
    }

    nonisolated private static func writePNG(of url: URL, scaledBy scale: CGFloat, to destinationURL: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        let colorSpace = image.colorSpace?.model == .rgb ? image.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
        let small = try AnnotationScenePreviewRenderer.downscaled(image, scale: scale, colorSpace: colorSpace)
        guard let destination = CGImageDestinationCreateWithURL(destinationURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, small, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    // MARK: - Trash

    func askToTrash(_ url: URL) {
        cancelScheduledDismiss(for: url)
        let keyboard = KeyboardLoan()
        let isConfirmed = MediaGalleryItem.confirmsTrash(of: ScreenshotFileActions.captureFileName(for: url, extension: url.pathExtension))
        keyboard.giveBack()
        if isConfirmed { moveToTrash(url) }
        scheduleDismiss(for: url)
    }

    /// Takes the original, the saved copy, and the edit files along, the way Media Gallery does.
    func moveToTrash(_ url: URL, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        guard let file = retainedURL(for: url) else { return }
        do {
            if let item = HistoryStore.shared.record(matching: file).flatMap({ MediaGalleryItem.item(for: $0) }) {
                try item.deleteLocal(trash: trash)
            } else {
                // A picture of one's own that was edited or shared here. Its shared link stays in the gallery.
                let edits = ScreenshotHistoryStore.shared, entries = edits.items.filter { $0.url.standardizedFileURL == file.standardizedFileURL }
                for owned in MediaGalleryItem.localFiles(for: file, kind: CaptureKind.resolved(for: file))
                where FileManager.default.fileExists(atPath: owned.path) { try trash(owned) }
                try edits.forgetLocalItems(ids: Set(entries.map(\.id)))
            }
            forget(url)
        } catch {
            showFailure("Couldn’t move to Trash", error, on: currentScreen)
        }
    }
}
