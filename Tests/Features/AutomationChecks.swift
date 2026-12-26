import AppKit
import PDFKit
import SwiftUI
import WebKit
@testable import BetterShot

/// URL commands, opened files, text recognition, history rules, and share links.
@MainActor
func checkAutomation(image: CGImage, source: URL, directory: URL) async throws {
    let folder = directory.appendingPathComponent("automation")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let presenter = PreviewPanelPresenter.shared
    let handlers = (presenter.onAnnotate, presenter.onEditVideo)
    let appearance = NSApplication.shared.appearance
    let playSound = AppPreferences.playSound
    AppPreferences.playSound = false
    defer {
        (presenter.onAnnotate, presenter.onEditVideo) = handlers
        NSApplication.shared.appearance = appearance
        AppPreferences.playSound = playSound
        ToastWindow.shared.dismiss(animated: false)
    }
    try await checkOpenedFiles(image: image, source: source, folder: folder)
    try await checkPictureFromElsewhere(source: source, folder: folder)
    try checkLinkRequests(source: source)
    try await checkTextInFiles(folder: folder)
    try await checkServices(source: source, folder: folder)
    try checkLinkToast()
    try await checkUploads(image: image, source: source, folder: folder)
    try await checkNamesStayTaken(source: source, folder: folder)
    try await checkAgeLimit(source: source, folder: folder)
    try await checkProtectedPage(source: source, folder: folder)
    try drawAutomationViews(source: source)
}

@MainActor
private func visibleToast() -> NSWindow? {
    NSApp.windows.first { $0.identifier?.rawValue == "BetterShot.Toast" && $0.isVisible }
}

/// Waits for work that the app starts in a task of its own.
@MainActor
private func waitUntil(seconds: Int = 5, _ condition: () -> Bool) async throws {
    for _ in 0..<(seconds * 50) where !condition() { try await Task.sleep(for: .milliseconds(20)) }
}

/// The content of a window as an image, for toasts and alerts, which are more than one SwiftUI view. The picture of
/// a window has no background of its own, so an alert gets one.
@MainActor
private func snapshotWindow(_ window: NSWindow, _ name: String, on background: NSColor = .clear) throws {
    let view = window.contentView!
    window.layoutIfNeeded()
    window.displayIfNeeded()
    let content = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: content)
    let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
    window.effectiveAppearance.performAsCurrentDrawingAppearance {
        background.setFill()
        view.bounds.fill(using: .copy)
    }
    content.draw(in: view.bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
    NSGraphicsContext.restoreGraphicsState()
    try picture.representation(using: .png, properties: [:])!.write(to: snapshotURL(name))
}

// MARK: - Files and links

/// A display that somebody still holds after it was unplugged.
private final class GoneScreen: NSScreen {
    override var deviceDescription: [NSDeviceDescriptionKey: Any] { [NSDeviceDescriptionKey("NSScreenNumber"): NSNumber(value: 4_000_000_000 as UInt32)] }
}

/// Finder, other apps, and links hand over files. Each opens in its editor and stays as it is.
@MainActor
private func checkOpenedFiles(image: CGImage, source: URL, folder: URL) async throws {
    var pictures: [URL] = []
    var movies: [URL] = []
    PreviewPanelPresenter.shared.onAnnotate = { pictures.append($0) }
    PreviewPanelPresenter.shared.onEditVideo = { movies.append($0) }
    let library = ScreenshotHistoryStore.shared
    let known = Set(library.items.map(\.id))
    defer { for item in library.items where !known.contains(item.id) { library.delete(item) } }

    let movie = folder.appendingPathComponent("Clip.mov")
    try await ExportIntegration.makeMovie(
        at: movie, image: image.cropping(to: CGRect(x: 0, y: 0, width: 320, height: 180))!, duration: 0.5)
    let note = folder.appendingPathComponent("Note.txt")
    try Data("Not a picture".utf8).write(to: note)
    let originals = try [source, movie].map { try Data(contentsOf: $0) }

    await BetterShotDelegate.open([source, movie, note], on: nil)
    precondition(pictures == [source], "A picture opens in the image editor, got \(pictures)")
    precondition(movies.count == 1 && movies[0] != movie && library.items.contains { $0.url == movies[0] },
                 "A movie opens in the studio as a copy in the library, got \(movies)")
    precondition(visibleToast() != nil, "A file of another type gets an explanation")
    await OpenedFile.open(movies[0])
    precondition(movies == [movies[0], movies[0]], "A movie from the library opens without another copy")

    // A recording in a backup is somebody else's file, although it looks like one of the library.
    let fm = FileManager.default
    let backup = RecordingSession(directoryURL: folder.appendingPathComponent("Backup.bettershotrec", isDirectory: true))
    try fm.createDirectory(at: backup.directoryURL, withIntermediateDirectories: true)
    try fm.copyItem(at: movie, to: backup.screenURL)
    try backup.writeCaptureManifest(CaptureManifest())
    let parts = try fm.contentsOfDirectory(atPath: backup.directoryURL.path).sorted()
    await OpenedFile.open(backup.screenURL)
    precondition(movies.count == 3 && !movies[2].path.hasPrefix(folder.path) && library.items.contains { $0.url == movies[2] },
                 "A movie in a recording from elsewhere opens as a copy, got \(movies)")
    let sameParts = try fm.contentsOfDirectory(atPath: backup.directoryURL.path).sorted() == parts
    precondition(sameParts && fm.contentsEqual(atPath: backup.screenURL.path, andPath: movie.path), "The recording itself stays as it is")

    // Without a copy there is nothing to open, and the original is not a substitute.
    let stores = [ScreenshotHistoryStore.historyDirectory, RecordingSessionStore.recordingsDirectory]
    for store in stores {
        try fm.createDirectory(at: store, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: store.path)
    }
    ToastWindow.shared.dismiss(animated: false)
    await OpenedFile.open(movie)
    for store in stores { try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.path) }
    precondition(movies.count == 3 && visibleToast() != nil, "A movie that could not be copied stays closed, got \(movies)")

    // A name proves nothing.
    let pins = PinnedScreenshotController.shared
    pins.unpinAll()
    for name in ["Fake.png", "Fake.mov"] {
        let fake = folder.appendingPathComponent(name)
        try Data("Not a picture".utf8).write(to: fake)
        for isPin in [false, true] {
            ToastWindow.shared.dismiss(animated: false)
            if isPin { await OpenedFile.pin(fake, on: nil) } else { await OpenedFile.open(fake) }
            precondition(pictures.count == 1 && movies.count == 3 && pins.pinnedURLs.isEmpty && visibleToast() != nil,
                         "\(name) must be refused with a reason")
        }
    }
    for file in [source, movie] { await OpenedFile.pin(file, on: nil) }
    try await waitUntil { pins.pinnedURLs.count == 2 }
    precondition(Set(pins.pinnedURLs) == [source, movie], "Real files become pins, got \(pins.pinnedURLs)")
    pins.unpinAll()

    // Any web page can open a link, so a link with parameters does nothing until the user allows it.
    let path = source.path.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    let link = URL(string: "bettershot://annotate?filepath=\(path)")!
    UserDefaults.standard.removeObject(forKey: AppPreferences.allowsLinkControlKey)
    ToastWindow.shared.dismiss(animated: false)
    await BetterShotDelegate.open([link], on: nil)
    precondition(pictures.count == 1 && visibleToast() != nil, "Without permission a link opens no file and says so")

    UserDefaults.standard.set(true, forKey: AppPreferences.allowsLinkControlKey)
    defer { UserDefaults.standard.removeObject(forKey: AppPreferences.allowsLinkControlKey) }
    await BetterShotDelegate.open([link], on: nil)
    precondition(pictures.count == 2 && pictures[1].resolvingSymlinksInPath().path == source.resolvingSymlinksInPath().path,
                 "With permission a link opens the file, got \(pictures)")
    for refused in ["annotate?filepath=/etc/hosts", "annotate?filepath=\(path)&filepath=\(path)", "open?filepath=/", "erase", "record/stop?now=1"] {
        ToastWindow.shared.dismiss(animated: false)
        await BetterShotDelegate.open([URL(string: "bettershot://\(refused)")!], on: nil)
        precondition(pictures.count == 2 && movies.count == 3 && visibleToast() != nil, "\(refused) must be refused with a reason")
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects([source as NSURL])
    await BetterShotDelegate.open([URL(string: "bettershot://annotate/clipboard")!], on: nil)
    precondition(pictures.count == 3 && pictures[2].path == source.path, "A link opens the copied picture, got \(pictures)")
    let settings = SettingsWindowController.shared
    await BetterShotDelegate.open([URL(string: "bettershot://settings?tab=sharing")!], on: nil)
    let settingsPages = NSApp.windows.filter { $0.delegate === settings }.map(\.title)
    settings.close()
    precondition(settingsPages == [SettingsSection.sharing.title], "A link opens a page of Settings, got \(settingsPages)")
    for (link, isCovered) in [("show", false), ("hide", true), ("hide", true), ("show", false), ("toggle", true), ("toggle", false)] {
        await BetterShotDelegate.open([URL(string: "bettershot://desktop-icons/\(link)")!], on: nil)
        precondition(DesktopCover.shared.isShown(for: .user) == isCovered, "desktop-icons/\(link) must leave the icons \(isCovered ? "hidden" : "shown")")
    }

    // The last area can lie on a display that is no longer there. Nothing else may be captured in its place.
    let (last, lastCapture) = (AppPreferences.lastRegionRect, CaptureOrchestrator.shared.lastCaptureURL)
    defer { AppPreferences.lastRegionRect = last }
    AppPreferences.lastRegionRect = CGRect(x: 90_000, y: 0, width: 50, height: 50)
    for link in ["capture/previous", "capture/previous?display=1"] {
        ToastWindow.shared.dismiss(animated: false)
        await LinkCommands.run(URL(string: "bettershot://\(link)")!, on: nil)
        precondition(visibleToast() != nil && CaptureOrchestrator.shared.lastCaptureURL == lastCapture, "\(link) must be refused with a reason")
    }
    precondition(ActiveDisplayResolver.isConnected(NSScreen.screens[0]) && !ActiveDisplayResolver.isConnected(GoneScreen()))
    let unchanged = try [source, movie].map { try Data(contentsOf: $0) } == originals
    precondition(unchanged, "Opening a file never changes it")
    print("PASS opened pictures and movies, copies in the library, files that are none, links before and after permission, and what they open")
}

/// Someone opens a picture of their own, edits it, saves, and deletes the entry in Media Gallery. Only what BetterShot
/// made goes, and the folder of the picture is as it was.
@MainActor
private func checkPictureFromElsewhere(source: URL, folder: URL) async throws {
    let fm = FileManager.default
    let (elsewhere, saves, bin) = (folder.appendingPathComponent("elsewhere"), folder.appendingPathComponent("saves"), folder.appendingPathComponent("removed"))
    for directory in [elsewhere, saves, bin] { try fm.createDirectory(at: directory, withIntermediateDirectories: true) }
    let saveDirectory = AppPreferences.saveDirectory
    AppPreferences.saveDirectory = saves.path
    defer { AppPreferences.saveDirectory = saveDirectory }

    let original = elsewhere.appendingPathComponent("Holiday.png")
    try fm.copyItem(at: source, to: original)
    var opened: [URL] = []
    PreviewPanelPresenter.shared.onAnnotate = { opened.append($0) }
    await OpenedFile.open(original)
    precondition(opened == [original])

    let edits = ScreenshotHistoryStore.shared
    let editor = AnnotationEditorModel()
    defer { editor.releaseEditorResources() }
    editor.load(url: edits.annotationEditorURL(for: original))
    // Names that an edit of this picture could have, but these are files of the same person.
    for name in ["Holiday.base.png", "Holiday.png.bettershot", "Holiday.preview.png"] {
        try fm.copyItem(at: source, to: elsewhere.appendingPathComponent(name))
    }
    let names = try fm.contentsOfDirectory(atPath: elsewhere.path).sorted()

    editor.transformImage(.rotateRight)
    let rendered = folder.appendingPathComponent("Holiday rendered.png")
    try AnnotationRenderer.render(sourceURL: editor.baseImageURL!, shapes: editor.shapes,
        backgroundSettings: editor.backgroundSettings, destinationURL: rendered, contentType: .png)
    let edited = edits.commitAnnotations(displayURL: original, baseURL: editor.baseImageURL!, renderedURL: rendered,
        document: AnnotationDocument(shapes: editor.shapes, bindings: editor.bindings, background: editor.backgroundSettings))
    let saved = try ScreenshotFileActions.saveCapture(from: edited, for: original)
    precondition(saved.deletingLastPathComponent().lastPathComponent == "saves" && !fm.contentsEqual(atPath: edited.path, andPath: original.path))

    let entry = edits.items.first { $0.url == edited }!
    let item = MediaGalleryItem.collect(history: .shared, edits: edits.items, projects: []).first { $0.historyID == entry.id }!
    try item.deleteLocal { try fm.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent)) }
    precondition(!edits.items.contains { $0.id == entry.id } && !fm.fileExists(atPath: edited.path), "The entry and its files go")
    let left = try fm.contentsOfDirectory(atPath: elsewhere.path).sorted()
    precondition(left == names && names.count == 4 && names.allSatisfy { fm.contentsEqual(atPath: elsewhere.appendingPathComponent($0).path, andPath: source.path) },
                 "Nothing beside the opened picture may change, got \(left)")
    precondition(fm.fileExists(atPath: saved.path), "A saved file stays")
    print("PASS a picture from elsewhere opened, edited, saved, and its entry deleted, with its folder unchanged")
}

/// Every part of a link arrives in the request for the one capture path, and an upload always asks.
@MainActor
private func checkLinkRequests(source: URL) throws {
    let displays = NSScreen.screens.map(\.frame)
    let screen = NSScreen.screens[0]
    func request(_ link: String) throws -> CaptureRequest {
        LinkCommands.captureRequest(
            for: try CaptureURLCommand(url: URL(string: "bettershot://\(link)")!, displays: displays, settingsPages: []), on: screen)
    }

    let full = try request("capture/region?x=10&y=20&width=300&height=200&delay=3&cursor=true&action=copy,upload")
    precondition(full.action == .region && full.area == CGRect(x: 10, y: 20, width: 300, height: 200) && full.screen == screen)
    precondition(full.delay == 3 && full.includesCursor == true && full.afterCapture == [.copy, .upload])
    let short = try request("capture/window?action=save")
    precondition(short.action == .window && short.area == nil && short.delay == nil && short.includesCursor == nil,
                 "What a link leaves out follows Settings")
    precondition(short.afterCapture == [.save])
    let last = AppPreferences.lastRegionRect
    defer { AppPreferences.lastRegionRect = last }
    AppPreferences.lastRegionRect = CGRect(x: 5, y: 6, width: 70, height: 80)
    let captures = try ["region?delay=1", "fullscreen?delay=1", "window?delay=1", "previous", "scroll?delay=1"]
        .map { try request("capture/\($0)") }
    precondition(captures.map(\.action) == [.region, .fullscreen, .window, .previousRegion, .scrollCapture])
    precondition(captures[3].area == AppPreferences.lastRegionRect && captures.allSatisfy(\.confirmsUpload))
    let scrolls = try ["autoscroll=true", "autoscroll=false", "delay=1"].map { try request("capture/scroll?\($0)").autoScrolls }
    precondition(scrolls == [true, false, nil], "A link can start Auto Scroll, got \(scrolls)")
    precondition(CaptureURLCommand.Action.allCases.allSatisfy { AfterCaptureAction(rawValue: $0.rawValue) != nil },
                 "Every action of a link needs an action of the app")

    UserDefaults.standard.set(true, forKey: AppPreferences.ocrJoinsLinesKey)
    defer { AppPreferences.resetTextRecognition() }
    let texts = try ["linebreaks=true", "linebreaks=false", "x=0&y=0&width=50&height=50"].map { try request("ocr?\($0)") }
    precondition(texts.map(\.action) == [.ocr, .ocrSingleLine, .ocr])
    precondition(texts.map { $0.textRecognition?.joinsLines } == [false, true, true],
                 "A link can keep the line breaks, drop them all, or follow Settings")

    let question = LinkCommands.uploadQuestion(for: source)
    precondition(question.buttons.map(\.title) == ["Cancel", "Upload"] && question.buttons[1].keyEquivalent != "\r",
                 "The Return key must not upload anything")
    precondition(question.accessoryView.map { [$0.frame.width.rounded(), $0.frame.height.rounded()] } == [320, 180],
                 "The question shows what is uploaded")
    print("PASS link parameters in capture requests, line break choice, and the question before an upload")
}

/// macOS calls the methods that Info.plist names and passes files, or a picture, on a pasteboard.
@MainActor
private func checkServices(source: URL, folder: URL) async throws {
    let plist = try PropertyListSerialization.propertyList(
        from: Data(contentsOf: URL(fileURLWithPath: "Resources/Info.plist")), format: nil) as! [String: Any]
    let provider = ServicesProvider.shared
    let messages = (plist["NSServices"] as! [[String: Any]]).map { $0["NSMessage"] as! String }
    precondition(messages.count == 3 && messages.allSatisfy { provider.responds(to: NSSelectorFromString("\($0):userData:error:")) },
                 "Every service in Info.plist needs its method, got \(messages)")
    let documentTypes = plist["CFBundleDocumentTypes"] as! [[String: Any]]
    let isOwn = { (type: [String: Any]) in type["LSItemContentTypes"] as? [String] == [AnnotationProjectFile.contentType.identifier] }
    precondition(documentTypes.count == 3 && documentTypes.allSatisfy { $0["LSHandlerRank"] as? String == (isOwn($0) ? "Owner" : "Alternate") },
                 "BetterShot must not become the default app for any file but its own projects")

    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    let document = folder.appendingPathComponent("Empty.pdf")
    try Data("%PDF-1.4".utf8).write(to: document)
    pasteboard.clearContents()
    pasteboard.writeObjects([document as NSURL, source as NSURL])
    precondition(provider.files(in: pasteboard, types: [.image]).map(\.path) == [source.path])
    precondition(provider.files(in: pasteboard, types: FileTextRecognition.contentTypes).map(\.path) == [document.path, source.path])

    let picture = try Data(contentsOf: source)
    pasteboard.clearContents()
    pasteboard.setData(picture, forType: .png)
    var opened: [URL] = []
    PreviewPanelPresenter.shared.onAnnotate = { opened.append($0) }
    var problem: NSString = ""
    provider.annotate(pasteboard, userData: "", error: &problem)
    try await waitUntil { !opened.isEmpty }
    let pixels = opened.first.flatMap { NSImage(contentsOf: $0) }?.representations.first.map { [$0.pixelsWide, $0.pixelsHigh] }
    precondition(problem.length == 0 && opened.count == 1 && pixels == [1920, 1080], "A copied picture opens as a new file")
    for url in opened { try? FileManager.default.removeItem(at: url) }

    let windows = Set(NSApp.windows.map(ObjectIdentifier.init))
    func pins() -> [NSWindow] { NSApp.windows.filter { !windows.contains(ObjectIdentifier($0)) && $0.isVisible } }
    provider.pin(pasteboard, userData: "", error: &problem)
    try await waitUntil { !pins().isEmpty }
    precondition(problem.length == 0 && pins().count == 1, "A copied picture becomes a pin")
    PinnedScreenshotController.shared.unpinAll()

    func pictures() -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory())) ?? []).filter { $0.hasSuffix(".png") })
    }
    let before = pictures()
    provider.recognizeText(pasteboard, userData: "", error: &problem)
    precondition(problem.length == 0 && pictures().count == before.count + 1, "A copied picture becomes a file for recognition")
    try await waitUntil(seconds: 60) { pictures() == before }
    precondition(pictures() == before, "Nobody needs that file afterwards")

    pasteboard.clearContents()
    pasteboard.setString("Only text", forType: .string)
    provider.recognizeText(pasteboard, userData: "", error: &problem)
    precondition(problem.length > 0, "The other app hears that there was no picture")
    print("PASS service methods, files and copied pictures from other apps, and their error")
}

// MARK: - Text recognition

/// Pages and pictures in their order, upright and one after the other. A locked or damaged file has a clear reason.
@MainActor
private func checkTextInFiles(folder: URL) async throws {
    let upright = CGRect(x: 0, y: 0, width: 420, height: 200)
    let sideways = CGRect(x: 0, y: 0, width: 200, height: 420)
    func writeDocument(_ name: String, options: [CFString: Any] = [:]) -> URL {
        let url = folder.appendingPathComponent(name)
        var box = upright
        let context = CGContext(url as CFURL, mediaBox: &box, options as CFDictionary)!
        for (text, page) in [("First page 4711", upright), ("Second page 0815", sideways)] {
            var page = page
            context.beginPage(mediaBox: &page)
            if page == sideways {
                context.translateBy(x: 200, y: 0)
                context.rotate(by: .pi / 2)
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            (text as NSString).draw(at: CGPoint(x: 40, y: 90), withAttributes: [
                .font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black,
            ])
            NSGraphicsContext.restoreGraphicsState()
            context.endPage()
        }
        context.closePDF()
        return url
    }

    // The second page is stored on its side and turned back by its own setting, as scanners do it.
    let document = folder.appendingPathComponent("Scan.pdf")
    let scan = PDFDocument(url: writeDocument("Flat.pdf"))!
    scan.page(at: 1)!.rotation = 90
    precondition(scan.write(to: document))
    let picture = try await PDFPagePicture.write(page: 1, of: document)
    defer { try? FileManager.default.removeItem(at: picture) }
    let size = NSBitmapImageRep(data: try Data(contentsOf: picture)).map { [$0.pixelsWide, $0.pixelsHigh] }
    precondition(size == [1167, 556], "A page becomes a picture with 200 dots per inch, got \(size ?? [])")

    func pagePictures() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory()).filter { $0.hasPrefix("BetterShot-Page-") })
    }
    let before = try pagePictures()
    var steps: [String] = []
    let text = try await FileTextRecognition.text(of: [document, picture], options: .init()) { page, count in
        steps.append("\(page)/\(count)")
        return true
    }
    precondition(text == "First page 4711\n\nSecond page 0815\n\nFirst page 4711", "got \(text ?? "nothing")")
    precondition(steps == ["1/3", "2/3", "3/3", "3/3"], "got \(steps)")
    let stopped = try await FileTextRecognition.text(of: [document], options: .init()) { page, _ in page < 2 }
    precondition(stopped == nil, "Cancel gives no text at all")
    let after = try pagePictures()
    precondition(after == before, "The pictures of the pages are temporary")

    let locked = writeDocument("Locked.pdf", options: [kCGPDFContextUserPassword: "locked", kCGPDFContextOwnerPassword: "owner"])
    let damaged = folder.appendingPathComponent("Damaged.pdf")
    try Data("No document".utf8).write(to: damaged)
    for (url, reason) in [(locked, "needs a password"), (damaged, "not a readable PDF")] {
        do {
            _ = try await FileTextRecognition.text(of: [url], options: .init()) { _, _ in true }
            preconditionFailure("\(url.lastPathComponent) has no readable page")
        } catch {
            precondition(error.localizedDescription.contains(reason) && error.localizedDescription.contains(url.lastPathComponent),
                         "got \(error.localizedDescription)")
        }
    }
    print("PASS text of PDF pages and pictures in order, turned pages, progress, cancel, and locked or damaged documents")
}

/// A web link in the text adds a button that names its host. Other links are only text.
@MainActor
private func checkLinkToast() throws {
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    func toast(for text: String) -> NSWindow {
        CaptureOrchestrator.shared.completeTextCapture(text, action: .ocr, pasteboard: pasteboard)
        precondition(pasteboard.string(forType: .string) == text)
        return visibleToast()!
    }
    let plain = toast(for: "Nothing to open").frame.size
    precondition(toast(for: "file:///etc/hosts and bettershot://settings").frame.size == plain, "Only web and mail links are offered")
    for name in ["light", "dark"] {
        NSApp.appearance = NSAppearance(named: name == "light" ? .aqua : .darkAqua)
        let panel = toast(for: "Read https://docs.example.com/start?from=qr before you begin")
        precondition(panel.frame.width > plain.width && panel.frame.height > plain.height, "A web link gets its host and a button")
        try snapshotWindow(panel, "automation-toast-link-\(name)")
    }
    print("PASS link button in the text toast")
}

// MARK: - History

/// An entry that stays for its cloud link still owns its name, although its files are gone. A new capture gets
/// another one, and the limit by count never takes a file that a remaining entry names.
@MainActor
private func checkNamesStayTaken(source: URL, folder: URL) async throws {
    let fm = FileManager.default
    let library = folder.appendingPathComponent("names")
    let manifest = library.appendingPathComponent("history.json")
    defer { UserDefaults.standard.removeObject(forKey: "bs_historyRetentionLimit") }
    var history = HistoryStore(storageDirectory: library)
    func files(of record: CaptureRecord) -> [URL] {
        let raw = history.urlForRecord(record)
        return [raw, raw.deletingPathExtension().appendingPathExtension("preview.png")]
    }
    func addReport() throws -> CaptureRecord {
        let record = history.importCapture(from: source, named: "Report.png", deleteSource: false) {
            $0.deletingPathExtension().appendingPathExtension("preview.png")
        }!
        try fm.copyItem(at: source, to: files(of: record)[1])
        history.setBeautifiedPath(files(of: record)[1].path, for: record.id)
        return history.records.first { $0.id == record.id }!
    }
    func exist(_ record: CaptureRecord) -> [Bool] { files(of: record).map { fm.fileExists(atPath: $0.path) } }

    var shared = try addReport()
    for file in files(of: shared) { try fm.removeItem(at: file) }
    shared.shareURL = "https://cdn.example.com/s/kept"
    try JSONEncoder().encode([shared]).write(to: manifest)
    history = HistoryStore(storageDirectory: library)
    precondition(history.records.map(\.id) == [shared.id])

    AppPreferences.historyRetentionLimit = 1
    let next = try addReport()
    precondition(files(of: next) != files(of: shared) && next.displayName == "Report.png", "got \(next.filename)")
    precondition(history.records.map(\.id) == [next.id] && exist(next) == [true, true], "The new capture keeps both files")

    // Two entries of an earlier build with one file: the older entry goes, the file stays.
    let twin = CaptureRecord(filename: next.filename, pixelWidth: 1, pixelHeight: 1, beautifiedPath: next.beautifiedPath)
    try JSONEncoder().encode([next, twin]).write(to: manifest)
    history = HistoryStore(storageDirectory: library)
    precondition(history.records.map(\.id) == [next.id] && exist(next) == [true, true], "A file with an entry stays")
    let last = try addReport()
    precondition(exist(next) == [false, false] && exist(last) == [true, true], "Without an entry the files go as before")

    let edits = ScreenshotHistoryStore.shared
    let gone = edits.importScreenshot(from: source, named: "Shared.png")
    await edits.setCloudURL(for: gone, cloudURL: "https://cdn.example.com/s/kept")
    try fm.removeItem(at: gone)
    let other = edits.importScreenshot(from: source, named: "Shared.png")
    precondition(other != gone, "The name of a shared edit stays taken too")
    for url in [gone, other] { edits.delete(url: url) }
    print("PASS names of shared captures without files, and the count limit with files that others name")
}

/// The limit by age in a library of its own. Everything that is saved, shared, in use, or not finished stays.
@MainActor
private func checkAgeLimit(source: URL, folder: URL) async throws {
    let fm = FileManager.default
    let library = folder.appendingPathComponent("library")
    let bin = folder.appendingPathComponent("bin")
    let export = folder.appendingPathComponent("Saved.png")
    let base = CaptureOrchestrator.baseImageURL(for: export, in: library)
    for directory in [bin, base.deletingLastPathComponent()] { try fm.createDirectory(at: directory, withIntermediateDirectories: true) }
    for copy in [export, base] { try fm.copyItem(at: source, to: copy) }

    let ageKey = AppPreferences.historyMaximumAgeDaysKey
    defer { UserDefaults.standard.removeObject(forKey: ageKey) }
    func unwanted() -> HistoryStore { preconditionFailure("With Never the limit must not touch the library") }
    UserDefaults.standard.removeObject(forKey: ageKey)
    await HistoryStore.applyAgeLimit(to: unwanted())
    UserDefaults.standard.set(30, forKey: ageKey)

    var history = HistoryStore(storageDirectory: library)
    let captures = (0..<6).map { _ in history.importCapture(from: source, deleteSource: false)! }
    let (exported, shared, shown, pinned, touched, plain) = (captures[0], captures[1], captures[2], captures[3], captures[4], captures[5])
    history.setBeautifiedPath(export.path, for: exported.id)
    func addRecording(_ name: String, hasManifest: Bool = true) throws -> RecordingSession {
        let session = RecordingSession(directoryURL: library.appendingPathComponent("Recordings/\(name).bettershotrec", isDirectory: true))
        try fm.createDirectory(at: session.directoryURL, withIntermediateDirectories: true)
        try Data("movie".utf8).write(to: session.screenURL)
        if hasManifest { try session.writeCaptureManifest(CaptureManifest()) }
        return session
    }
    let finished = try addRecording("Finished")
    let edited = try addRecording("Edited")
    try edited.writeDraftDocument(RecordingEditDocument(style: RecordingStudioStyle(), zoomEnabled: true, zoomCues: []))
    let damagedDraft = try addRecording("Damaged draft")
    let damagedEdit = try addRecording("Damaged edit")
    for document in [damagedDraft.draftDocumentURL, damagedEdit.editDocumentURL] { try Data("{".utf8).write(to: document) }
    let unread = try addRecording("Unread", hasManifest: false)
    let recordings = [finished, edited, damagedDraft, damagedEdit, unread]
    for recording in recordings { history.referenceCapture(at: recording.screenURL, kind: .recording) }
    // The gallery shows this one too, although no list has it.
    let unlisted = try addRecording("Unlisted")

    // Older builds kept the link with the capture. Nothing sets it now, so it goes into the file.
    let manifest = library.appendingPathComponent("history.json")
    var records = try JSONDecoder().decode([CaptureRecord].self, from: Data(contentsOf: manifest))
    records[records.firstIndex { $0.id == shared.id }!].shareURL = "https://cdn.example.com/s/kept"
    try JSONEncoder().encode(records).write(to: manifest)
    history = HistoryStore(storageDirectory: library)
    let all = Set(history.records.map(\.id))
    precondition(all.count == captures.count + recordings.count)
    PreviewOverlay.shared.show(url: history.urlForRecord(shown), automaticallyDismiss: false)
    PinnedScreenshotController.shared.pin(url: history.urlForRecord(pinned))
    defer {
        PreviewOverlay.shared.dismiss()
        PinnedScreenshotController.shared.unpinAll()
    }
    precondition(PinnedScreenshotController.shared.pinnedURLs == [history.urlForRecord(pinned)])

    let later = Date().addingTimeInterval(40 * 86_400)
    func expired(_ days: Int, now: Date) async -> HistoryStore.Expired { await history.expired(after: days, edits: [], now: now) }
    for (days, now) in [(0, later), (30, Date()), (90, later)] {
        let none = await expired(days, now: now)
        precondition(none.captures.isEmpty, "Never means never, and a capture stays until it has the age")
    }
    let old = await expired(30, now: later)
    let originals = [exported, shared, touched, plain].map(history.urlForRecord)
    let gone = originals + [base, finished.directoryURL, unlisted.directoryURL]
    let removals = old.captures.flatMap(\.removals).map(\.lastPathComponent)
    precondition(old.captures.count == 6 && removals.sorted() == gone.map(\.lastPathComponent).sorted(), "got \(removals)")

    // The original goes last, so a failure on the way leaves an entry that the next try still knows.
    let failures = await history.remove(old) { file in
        guard file.lastPathComponent == base.lastPathComponent else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.moveItem(at: file, to: bin.appendingPathComponent(file.lastPathComponent))
    }
    precondition(failures == 6 && Set(history.records.map(\.id)) == all, "A capture that cannot move keeps its entry")
    history = HistoryStore(storageDirectory: library)
    precondition(Set(history.records.map(\.id)) == all && !fm.fileExists(atPath: base.path), "The entry is still there after a restart")

    // The list can be some minutes old when its turn comes.
    try fm.setAttributes([.modificationDate: later], ofItemAtPath: history.urlForRecord(touched).path)
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let editor = EditorCloseGuard()
    editor.attach(to: window)
    window.orderFrontRegardless()
    await history.remove(old) { _ in preconditionFailure("Nothing may move while an editor is open") }
    editor.detach()
    window.close()
    UserDefaults.standard.set(90, forKey: ageKey)
    await history.remove(old) { _ in preconditionFailure("Nothing may move for a limit that Settings no longer has") }
    UserDefaults.standard.set(30, forKey: ageKey)

    let toBin: @Sendable (URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent)) }
    let stopped = await history.remove(old) { file in
        try toBin(file)
        UserDefaults.standard.set(0, forKey: ageKey)
    }
    precondition(stopped == 0 && history.records.count == all.count - 1, "Never stops a round that is on its way, got \(history.records.count)")
    UserDefaults.standard.set(30, forKey: ageKey)

    let left = await history.remove(old, trash: toBin)
    let kept = Set([shown.id, pinned.id, shared.id, touched.id] + history.records.filter { $0.kind == .recording }.map(\.id))
    precondition(left == 0 && kept.count == 8 && Set(history.records.map(\.id)) == kept, "got \(history.records.map(\.displayName))")
    let moved = gone.filter { $0 != history.urlForRecord(touched) }
    precondition(moved.allSatisfy { !fm.fileExists(atPath: $0.path) && fm.fileExists(atPath: bin.appendingPathComponent($0.lastPathComponent).path) },
                 "Files go to the Trash as they are, a recording as one package")
    let staying = [export, source] + [shown, pinned, touched].map(history.urlForRecord) + [edited, damagedDraft, damagedEdit, unread].map(\.screenURL)
    precondition(staying.allSatisfy { fm.fileExists(atPath: $0.path) },
                 "Saved files, captures in use, files that changed, unsaved or damaged edits, and footage without details stay")
    precondition(Set(HistoryStore(storageDirectory: library).records.map(\.id)) == kept, "The list on disk says the same")
    let rest = await expired(30, now: later)
    precondition(rest.captures.isEmpty, "There is nothing left to remove, and the entry with the link stays")

    for count in [0, 1, 12] {
        let question = HistoryAgeSettingRow.question(count: count)
        precondition(question.contains(count == 0 ? "No capture" : "\(count) capture"), question)
    }
    print("PASS age limit: own files only, exports, captures in use, unsaved and damaged edits, cloud links, failures, open editors, and a changed choice")
}

// MARK: - Share links

/// Safari's engine opens the page as it is uploaded: first with a wrong password, then with the right one.
@MainActor
private func checkProtectedPage(source: URL, folder: URL) async throws {
    let page = folder.appendingPathComponent(ProtectedPage.fileName)
    let password = "Grüße 4711"
    try ProtectedPage.write(source, header: ProtectedPage.Header(name: "Report.png", type: "image/png", title: "Quarterly report"),
                            password: password, to: page)
    let html = try String(contentsOf: page, encoding: .utf8)

    let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 620))
    let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    window.orderFrontRegardless()
    defer { window.contentView = nil; window.close() }
    // Nothing is loaded from this address. It only gives the page the https origin that decryption needs.
    view.loadHTMLString(html, baseURL: URL(string: "https://example.com/")!)

    func value(_ script: String) async -> String {
        let result: Any? = try? await view.evaluateJavaScript("String(\(script))")
        return result as? String ?? ""
    }
    func waitForPage(_ condition: String) async throws {
        for _ in 0..<600 {
            if await value(condition) == "true" { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        let text = await value("document.body.innerText")
        preconditionFailure("The page never reached \(condition). It says: \(text)")
    }
    func open(with password: String) async {
        _ = await value("(document.getElementById('password').value = '\(password)', document.getElementById('open').click())")
    }
    try await waitForPage("document.readyState === 'complete' && !!document.getElementById('open')")
    await open(with: "wrong password")
    try await waitForPage("document.getElementById('status').className === 'problem'")
    let problem = await value("document.getElementById('status').textContent")
    precondition(problem.contains("not the password"), "got \(problem)")
    await open(with: password)
    try await waitForPage("document.querySelector('#capture img')?.naturalWidth === 1920")
    let details = await value("[document.title, document.querySelector('#capture a').download, !document.getElementById('form')].join('|')")
    precondition(details == "Quarterly report|Report.png|true", "got \(details)")

    let configuration = WKSnapshotConfiguration()
    configuration.afterScreenUpdates = false
    if let picture = try? await view.takeSnapshot(configuration: configuration), let data = picture.tiffRepresentation,
       let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
        try png.write(to: snapshotURL("automation-protected-page"))
    }
    print("PASS a share with a password opens in WebKit with the right password only")
}

/// Answers in place of the storage, so nothing leaves this Mac, and notes what was asked for.
private final class StorageStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var calls: [String] = []
    nonisolated(unsafe) static var refusesDeletion = false

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "acct.r2.cloudflarestorage.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let method = request.httpMethod ?? ""
        Self.calls.append("\(method) \(request.url!.path)")
        // No share has a manifest here, as for a file that was uploaded alone.
        let status = method == "GET" ? 404 : method == "DELETE" && Self.refusesDeletion ? 403 : 200
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// The two questions before an upload and what each answer does: a link that wants to upload, and a share with a
/// password while an open link is still there. Cancel stops a share before its transfer begins.
@MainActor
private func checkUploads(image: CGImage, source: URL, folder: URL) async throws {
    let fm = FileManager.default
    let (store, uploader, overlay) = (R2CredentialStore.shared, R2Uploader.shared, PreviewOverlay.shared)
    let (edits, history) = (ScreenshotHistoryStore.shared, HistoryStore.shared)
    let account = (store.accountID, store.bucket, store.privateBucket, store.publicBaseURL, store.accessKeyID, store.secretAccessKey, store.enabled)
    let (session, ask, keepsInDeck) = (uploader.session, UploadQuestion.ask, AppPreferences.keepInDeckUntilSaved)
    let known = Set(edits.items.map(\.id) + history.records.map(\.id))
    var questions = 0
    var answer = NSApplication.ModalResponse.alertFirstButtonReturn
    UploadQuestion.ask = { _ in
        questions += 1
        return answer
    }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StorageStub.self]
    uploader.session = URLSession(configuration: configuration)
    URLProtocol.registerClass(StorageStub.self)
    (store.accountID, store.bucket, store.privateBucket, store.publicBaseURL, store.accessKeyID, store.secretAccessKey, store.enabled)
        = ("acct", "captures", "captures-private", "https://share.example.com", "EXAMPLE", "EXAMPLE", true)
    defer {
        URLProtocol.unregisterClass(StorageStub.self)
        (uploader.session, UploadQuestion.ask, AppPreferences.keepInDeckUntilSaved) = (session, ask, keepsInDeck)
        (store.accountID, store.bucket, store.privateBucket, store.publicBaseURL, store.accessKeyID, store.secretAccessKey, store.enabled) = account
        store.forgetStoredKeys()
        overlay.dismiss()
        for item in edits.items where !known.contains(item.id) { edits.delete(item) }
        for record in history.records where !known.contains(record.id) { history.deleteRecord(record) }
    }

    // A LINK THAT WANTS TO UPLOAD, AND THE USER'S OWN SHORTCUT

    var opened: [URL] = []
    PreviewPanelPresenter.shared.onAnnotate = { opened.append($0) }
    AppPreferences.keepInDeckUntilSaved = false
    let orchestrator = CaptureOrchestrator.shared
    /// The actions of a link, or nil for "Capture Region & Upload".
    func capture(_ actions: Set<AfterCaptureAction>?) async throws -> URL {
        overlay.dismiss()
        ToastWindow.shared.dismiss(animated: false)
        (StorageStub.calls, questions, opened) = ([], 0, [])
        let shot = folder.appendingPathComponent("\(UUID().uuidString).png")
        try fm.copyItem(at: source, to: shot)
        await orchestrator.processCapturedImage(
            shot, action: actions == nil ? .regionUpload : .region, afterCapture: actions, confirmsUpload: actions != nil)
        return orchestrator.lastCaptureURL!
    }

    store.enabled = false
    answer = .alertSecondButtonReturn
    let off = try await capture([.upload])
    precondition(questions == 0 && overlay.transferStatus(for: off) == nil && visibleToast() != nil && StorageStub.calls.isEmpty,
                 "With sharing off a link starts nothing that Retry could upload without the question")
    ToastWindow.shared.dismiss(animated: false)
    await orchestrator.performCapture(.regionUpload)
    precondition(visibleToast() != nil && orchestrator.lastCaptureURL == off, "With sharing off the shortcut says so and takes no picture")
    store.enabled = true
    answer = .alertFirstButtonReturn
    let refused = try await capture([.upload])
    precondition(questions == 1 && overlay.transferStatus(for: refused) == nil && StorageStub.calls.isEmpty, "Cancel uploads nothing")
    answer = .alertSecondButtonReturn
    for actions: Set<AfterCaptureAction>? in [[.upload], [.upload, .annotate], nil] {
        let shot = try await capture(actions)
        func link() -> URL? {
            if case .linkReady(let url, _) = overlay.transferStatus(for: shot) { url } else { nil }
        }
        try await waitUntil(seconds: 30) { link() != nil }
        let files = StorageStub.calls.map { $0.split(separator: "/").last ?? "" }
        precondition(link() != nil && files.count == 3 && files.suffix(2) == ["poster.jpg", "meta.json"]
            && StorageStub.calls.allSatisfy { $0.hasPrefix("PUT /captures/s/") },
            "got \(StorageStub.calls), \(String(describing: overlay.transferStatus(for: shot)))")
        precondition(questions == (actions == nil ? 0 : 1), "A link asks, and the user's own shortcut does not")
        precondition(opened.count == (actions?.contains(.annotate) == true ? 1 : 0), "The editor opens, and the upload goes on")
        precondition(history.record(matching: shot) != nil, "An uploaded capture is in History")
    }

    // SHARING AGAIN WITH A PASSWORD

    let package = RecordingSession(directoryURL: folder.appendingPathComponent("Shared.bettershotrec", isDirectory: true))
    try fm.createDirectory(at: package.directoryURL, withIntermediateDirectories: true)
    try await ExportIntegration.makeMovie(
        at: package.screenURL, image: image.cropping(to: CGRect(x: 0, y: 0, width: 320, height: 180))!, duration: 1)
    var manifest = CaptureManifest()
    manifest.pointerSynthesized = true
    try package.writeCaptureManifest(manifest)
    try package.writePointerCapture(PointerCaptureFile(travel: [PointerTravelSample(time: 0, x: 0.5, y: 0.5)]))
    await edits.importRecordingSession(package)
    let editor = RecordingStudioModel(url: package.directoryURL)
    await editor.load()
    defer {
        editor.teardown()
        edits.deleteRecordingSession(package)
    }
    func share(_ options: CloudUploadOptions) async throws -> String? {
        (StorageStub.calls, questions) = ([], 0)
        editor.acknowledgeShareResult()
        editor.shareToCloud(options: options)
        precondition(editor.shareState.isBusy, "The recording must be ready to share")
        try await waitUntil(seconds: 120) { !editor.shareState.isBusy }
        if case .finished(let link) = editor.shareState { return link }
        return nil
    }
    func listed() -> String? { edits.cloudURL(for: package.directoryURL) }

    let first = try await share(CloudUploadOptions(title: "Clip"))
    precondition(first != nil && listed() == first && questions == 0, "The first share asks nothing, got \(editor.shareState)")
    let locked = CloudUploadOptions(title: "Clip", password: "abcd-efgh-jkmn-pqrs")
    answer = .alertFirstButtonReturn
    let canceled = try await share(locked)
    precondition(canceled == nil && editor.shareState == .idle && questions == 1 && StorageStub.calls.isEmpty && listed() == first, "Cancel changes nothing")

    answer = .alertSecondButtonReturn
    let beside = try await share(locked)
    precondition(beside?.hasSuffix("/capture.html") == true && StorageStub.calls.count == 1 && listed() == first,
                 "An open link that stays is still in the gallery, got \(StorageStub.calls)")

    answer = .alertThirdButtonReturn
    StorageStub.refusesDeletion = true
    let failed = try await share(locked)
    precondition(failed == nil && editor.shareState != .idle && !StorageStub.calls.contains { $0.hasPrefix("PUT") } && listed() == first,
                 "Nothing goes online while the open link cannot be removed, got \(StorageStub.calls)")
    StorageStub.refusesDeletion = false
    let instead = try await share(locked)
    let slug = R2Uploader.slug(fromShareLink: first!)!
    precondition(instead?.hasSuffix("/capture.html") == true && listed() == instead && StorageStub.calls.last?.hasPrefix("PUT") == true
        && StorageStub.calls.contains("DELETE /captures/s/\(slug)/meta.json"), "The open link goes first, got \(StorageStub.calls)")

    let past = Date().addingTimeInterval(-7_200)
    let ended = R2SigV4.presignedURL(host: "acct.r2.cloudflarestorage.com", canonicalURI: "/captures-private/s/a/Clip.mp4",
        accessKeyID: "EXAMPLE", secretAccessKey: "EXAMPLE", seconds: 3_600, date: past)!.absoluteString
    questions = 0
    let harmless: [(String?, CloudUploadOptions)] = [(nil, locked), (ended, locked), (first, CloudUploadOptions())]
    for (link, options) in harmless {
        let mayReplace = try await UploadQuestion.mayReplace(link, with: options)
        precondition(mayReplace && questions == 0, "Only a link that still opens the capture needs an answer")
    }

    // Cancel while the file is made smaller or encrypted. A slow Mac can miss that moment, so it gets some tries.
    func isPreparing() -> Bool {
        (try? fm.contentsOfDirectory(atPath: NSTemporaryDirectory()))?.contains { $0.hasPrefix("BetterShotShare-") } == true
    }
    answer = .alertSecondButtonReturn
    var wasInTime = false
    for _ in 0..<5 where !wasInTime {
        StorageStub.calls = []
        editor.acknowledgeShareResult()
        editor.shareToCloud(options: locked)
        try await waitUntil(seconds: 60) { isPreparing() }
        wasInTime = isPreparing() && uploader.uploadingItems.isEmpty && StorageStub.calls.isEmpty
        editor.cancelShare()
        try await waitUntil(seconds: 60) { !isPreparing() }
        try await Task.sleep(for: .milliseconds(200))
        precondition(editor.shareState == .idle && listed() == instead && (!wasInTime || StorageStub.calls.isEmpty),
                     "Cancel must stop the whole share, got \(editor.shareState) and \(StorageStub.calls)")
    }
    precondition(wasInTime, "This Mac was too slow to cancel in time")
    print("PASS the questions before an upload with every answer, the upload shortcut, sharing off, and Cancel before the transfer")
}

// MARK: - Snapshots

@MainActor
private func drawAutomationViews(source: URL) throws {
    let store = R2CredentialStore.shared
    let buckets = (store.bucket, store.privateBucket)
    defer {
        (store.bucket, store.privateBucket) = buckets
        AppPreferences.resetTextRecognition()
    }
    let page = URL(string: "https://share.example.com/s/k3v9x2mq7w4t/capture.html")!
    let signed = R2SigV4.presignedURL(
        host: "0123456789abcdef.r2.cloudflarestorage.com", canonicalURI: "/captures-private/s/k3v9x2mq7w4t/Report.png",
        accessKeyID: "EXAMPLE", secretAccessKey: "EXAMPLE", seconds: ShareLifetime.week.rawValue)!
    let tooLarge = ProtectedPage.Problem.tooLarge(240_000_000).localizedDescription

    for scheme in [ColorScheme.light, .dark] {
        let name = scheme == .light ? "light" : "dark"
        func draw(_ view: some View, _ title: String, width: CGFloat, height: CGFloat) throws {
            try snapshot(view, scheme: scheme, width: width, to: snapshotURL("automation-\(title)-\(name)"), height: height)
        }
        for isChosen in [false, true] {
            UserDefaults.standard.set(isChosen, forKey: AppPreferences.ocrJoinsLinesKey)
            UserDefaults.standard.set(isChosen ? "de-DE,en-US" : "", forKey: AppPreferences.ocrLanguagesKey)
            try draw(SettingsPage {
                SettingsGroup("Recent Captures") { HistoryAgeSettingRow() }
                LinkControlSettingsGroup()
                TextRecognitionSettingsGroup()
            }, "settings-\(isChosen ? "chosen" : "default")", width: 580, height: 560)
        }

        store.bucket = "captures"
        store.privateBucket = ""
        try draw(CloudUploadOptionsPopover(options: CloudUploadOptions(title: "Quarterly report"), onConfirm: { _ in }),
                 "share-options", width: 300, height: 330)
        try draw(CloudUploadOptionsPopover(options: CloudUploadOptions(title: "Quarterly report", password: "abcd-efgh-jkmn-pqrs"), onConfirm: { _ in }),
                 "share-options-password", width: 300, height: 420)
        store.privateBucket = "captures-private"
        try draw(CloudUploadOptionsPopover(options: CloudUploadOptions(title: "Quarterly report", lifetime: .week), onConfirm: { _ in }),
                 "share-options-end", width: 300, height: 330)
        try draw(SharingSettingsTab(), "sharing-settings", width: 580, height: 1300)
        store.privateBucket = "captures"
        try draw(SharingSettingsTab(), "sharing-settings-problem", width: 580, height: 1300)

        try draw(VStack(spacing: 12) {
            TransferStatusCard(status: .linkReady(url: page))
            TransferStatusCard(status: .linkReady(url: page, password: "abcd-efgh-jkmn-pqrs"))
            TransferStatusCard(status: .linkReady(url: signed))
            TransferStatusCard(status: .failed(headline: "Upload failed", message: tooLarge, canRetry: true))
            TransferStatusCard(status: .working(stage: TransferStage(label: "Recognizing page 2 of 3", icon: "doc.text.viewfinder"), progress: 0.33))
        }, "cards", width: 380, height: 560)

        let protected = CloudUploadOptions(lifetime: .week, password: "abcd-efgh-jkmn-pqrs")
        for (question, title) in [(LinkCommands.uploadQuestion(for: source), "upload"), (UploadQuestion.aboutEarlierLink(protected), "earlier-link")] {
            question.window.appearance = NSApp.appearance
            question.layout()
            try snapshotWindow(question.window, "automation-\(title)-question-\(name)", on: .windowBackgroundColor)
        }
    }
    print("PASS automation, recognition, history age, and sharing views in both appearances")
}
