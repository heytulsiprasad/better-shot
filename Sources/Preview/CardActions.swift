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

/// A dialog of a card or a pin needs the keyboard. Once it is closed, the app that had the keyboard gets it back.
struct KeyboardLoan {
    private let owner = NSApp.isActive ? nil : NSWorkspace.shared.frontmostApplication

    init() { NSApp.activate(ignoringOtherApps: true) }

    func giveBack() { owner?.activate() }
}

/// The share menu of macOS. The keyboard goes back when nobody chooses a service. A chosen one may open its own window.
private final class SharePicker: NSObject, NSSharingServicePickerDelegate {
    private static var current: SharePicker?
    private let keyboard = KeyboardLoan()

    static func show(_ file: URL, relativeTo frame: NSRect, of view: NSView, preferredEdge edge: NSRectEdge) {
        let picker = NSSharingServicePicker(items: [file])
        current = SharePicker()
        picker.delegate = current
        picker.show(relativeTo: frame, of: view, preferredEdge: edge)
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service == nil { keyboard.giveBack() }
        Self.current = nil
    }
}

extension ScreenshotFileActions {
    /// Asks for a place and a name. False when nobody chose one.
    static func saveAs(_ url: URL) async throws -> Bool {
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
        let keyboard = KeyboardLoan()
        let response: NSApplication.ModalResponse = await withCheckedContinuation { continuation in
            panel.begin { continuation.resume(returning: $0) }
        }
        keyboard.giveBack()
        guard response == .OK, let destination = panel.url else { return false }
        if isVideo {
            try await VideoFileActions.save(from: RecordingDeliverable.resolve(for: url), to: destination)
        } else {
            try save(from: url, to: destination)
        }
        return true
    }
}

/// What the keys and the right-click menu of a card do beyond its tools.
extension PreviewOverlay {
    /// While a card shares or its file is in use, only Close works.
    func press(_ key: CardKey, for url: URL) {
        guard items.contains(url),
              key == .close || (transferStatus(for: url) == nil && busyItems[url] == nil) else { return }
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
        let closes = closes(after: .save, inverted: inverted)
        whileBusy(url, "Saving…", failure: "Couldn’t save capture") { [self] in
            if try await ScreenshotFileActions.saveAs(file), closes { remove(url) }
        }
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
            _ = try await NSWorkspace.shared.open([RecordingDeliverable.resolve(for: file)], withApplicationAt: app,
                                                  configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Mail, Messages, AirDrop, and whatever else this Mac offers.
    func shareWithServices(_ url: URL) {
        guard let file = retainedURL(for: url) else { return }
        whileBusy(url, "Preparing…", failure: "Couldn’t share capture", keepsCard: true) { [self] in
            let named = try ScreenshotFileActions.captureNamedFile(for: await RecordingDeliverable.resolve(for: file), of: file)
            guard let panel, let view = panel.contentView, let frame = frame(of: url) else { return }
            SharePicker.show(named, relativeTo: view.convert(panel.convertFromScreen(frame), from: nil),
                of: view, preferredEdge: position == .bottomLeft ? .maxX : .minX)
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
            guard !hasEdits(url) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "It has edits. Turn it in the editor instead."])
            }
            var files = DeckStaging.isStaged(url) ? [url, DeckStaging.rawURL(for: url)] : [url]
            if let record = HistoryStore.shared.record(matching: DeckStaging.retainedURL(for: url) ?? url) {
                files += MediaGalleryItem.item(for: record)?.ownFiles() ?? []
            }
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
                try ScreenshotFileActions.replaceExistingExport(from: result, at: file,
                                                                compressionQuality: BetterShotPreferences.compressionQuality)
            }
            reload(url)
        }
    }

    /// One pixel for each point, for places that show a Retina capture at twice its size.
    func copyAt1x(_ url: URL, inverted: Bool = false) {
        let scale = pixelsPerPoint(of: url)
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

    /// The original says so when it comes from a Retina display. Otherwise the screen of the card is the best guess.
    private func pixelsPerPoint(of url: URL) -> CGFloat {
        let original = DeckStaging.isStaged(url) ? DeckStaging.rawURL(for: url)
            : HistoryStore.shared.record(matching: url).map { HistoryStore.shared.urlForRecord($0) } ?? url
        if let source = CGImageSourceCreateWithURL(original as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let resolution = properties[kCGImagePropertyDPIWidth] as? CGFloat, resolution > 72 {
            return resolution / 72
        }
        return currentScreen?.backingScaleFactor ?? 1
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
                for owned in MediaGalleryItem.localFiles(for: file, kind: CaptureKind.resolved(for: file))
                where FileManager.default.fileExists(atPath: owned.path) { try trash(owned) }
            }
            forget(url)
        } catch {
            showFailure("Couldn’t move to Trash", error, on: currentScreen)
        }
    }
}
