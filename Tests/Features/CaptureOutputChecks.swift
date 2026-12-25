import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
@testable import BetterShot

/// What a capture contains, and the file it becomes.
@MainActor
func checkCaptureOutput(image: CGImage, source: URL, directory: URL) async throws {
    let defaults = UserDefaults.standard
    let domain = ProcessInfo.processInfo.processName
    let settings = defaults.persistentDomain(forName: domain) ?? [:]
    let records = Set(HistoryStore.shared.records.map(\.id))
    let policy = NSApp.activationPolicy()
    defer {
        PreviewOverlay.shared.clearAll()
        DeckStaging.purge()
        for record in HistoryStore.shared.records where !records.contains(record.id) { HistoryStore.shared.deleteRecord(record) }
        defaults.setPersistentDomain(settings, forName: domain)
        NSApp.setActivationPolicy(policy)
    }
    let checks: [@MainActor (URL) async throws -> Void] = [
        checkFormats, checkFinish, checkWindowLook, checkNamePanel, checkLiveCaptures, checkOutputSettings,
    ]
    for check in checks {
        // Each one starts from a new install that saves, copies, and plays nothing by itself.
        defaults.removePersistentDomain(forName: domain)
        AppPreferences.saveDirectory = directory.appendingPathComponent("output").path
        AppPreferences.copyAfterSave = false
        AppPreferences.playSound = false
        defaults.set(false, forKey: AfterCaptureAction.save.storageKey(for: .screenshot))
        try await check(directory)
        PreviewOverlay.shared.clearAll()
    }
}

// MARK: - Formats

/// Every format through a capture, the clipboard, a save, the editor, and an upload.
@MainActor
private func checkFormats(directory: URL) async throws {
    precondition(ExportFormat.available.contains(.webp), "The app must come with its WebP encoder")
    let original = directory.appendingPathComponent("formats.png")
    try writeCapture(320, 200, to: original)
    let originalData = try Data(contentsOf: original), originalImage = try readPicture(original).image
    for format in ExportFormat.available {
        AppPreferences.exportFormat = format
        func expect(_ url: URL, _ step: String) throws {
            let file = try readPicture(url)
            precondition(url.pathExtension == format.fileExtension && file.type == format.contentType.identifier
                         && file.image.width == 320 && file.image.height == 200,
                         "\(format.title), \(step): \(url.lastPathComponent) is \(file.type), \(file.image.width) x \(file.image.height)")
            let difference = meanDifference(file.image, originalImage)
            precondition(difference < 5, "\(format.title), \(step): the colors changed by \(difference)")
        }
        let card = try await capture(original)
        try expect(card, "card")

        PreviewOverlay.shared.copy(card)
        try expect(URL(string: NSPasteboard.general.string(forType: .fileURL)!)!, "clipboard file")
        precondition(NSBitmapImageRep(data: NSPasteboard.general.data(forType: .tiff)!)!.pixelsWide == 320,
                     "\(format.title): an app that cannot paste this format needs the TIFF")

        let raw = ScreenshotHistoryStore.shared.annotationEditorURL(for: card)
        let rawData = try Data(contentsOf: raw)
        precondition(rawData == originalData, "\(format.title): the editor must open the untouched capture")
        let saved = try ScreenshotFileActions.saveCapture(from: card)
        try expect(saved, "saved file")
        let edited = directory.appendingPathComponent("edited.png")
        try AnnotationRenderer.render(sourceURL: raw, shapes: [], destinationURL: edited, contentType: .png)
        let updated = try await ScreenshotFileActions.saveCaptureInBackground(from: edited, for: raw, replacing: nil)
        precondition(updated == saved, "\(format.title): the editor must update the saved file")
        try expect(updated, "editor Save")
        let exported = directory.appendingPathComponent("exported.\(format.fileExtension)")
        try AnnotationRenderer.render(sourceURL: raw, shapes: [], destinationURL: exported, contentType: format.contentType)
        try expect(exported, "editor Export")

        let uploads = directory.appendingPathComponent("uploads-\(format.rawValue)")
        try FileManager.default.createDirectory(at: uploads, withIntermediateDirectories: true)
        let upload = await CloudUploader.prepareUpload(of: saved, named: "upload", into: uploads)
        precondition(["image/png", "image/jpeg", "image/webp", "image/avif"].contains(ShareBundle.mimeType(for: upload)),
                     "\(format.title): browsers cannot show \(upload.lastPathComponent)")
    }

    AppPreferences.exportFormat = .webp
    AppPreferences.exportQuality = 1
    let lossless = try readPicture(try await capture(original)).image
    precondition(meanDifference(lossless, originalImage) == 0, "WebP keeps every pixel at 100%")
    try checkTransparentWebP(directory: directory)

    let long = directory.appendingPathComponent("long.png"), short = directory.appendingPathComponent("short.png")
    try writeCapture(2, 16_400, to: long)
    try writeCapture(2, 16_300, to: short)
    let longCard = try await capture(long)
    let longSave = try ScreenshotFileActions.saveCapture(from: longCard)
    precondition(longCard.pathExtension == "png" && longSave.pathExtension == "png",
                 "A picture that is too long for WebP becomes a PNG, got \(longCard.lastPathComponent) and \(longSave.lastPathComponent)")
    let shortCard = try await capture(short), shortRaw = ScreenshotHistoryStore.shared.annotationEditorURL(for: shortCard)
    let shortSave = try ScreenshotFileActions.saveCapture(from: shortCard), shortData = try Data(contentsOf: shortSave)
    let grown = try await ScreenshotFileActions.saveCaptureInBackground(from: long, for: shortRaw, replacing: shortSave)
    let keptData = try? Data(contentsOf: shortSave)
    precondition(shortSave.pathExtension == "webp" && keptData == shortData && grown.pathExtension == "png"
                 && grown.deletingLastPathComponent() == shortSave.deletingLastPathComponent()
                 && HistoryStore.shared.annotationExportURL(for: shortRaw) == grown.standardizedFileURL,
                 "A saved WebP that becomes too long stays, and a PNG goes beside it, got \(grown.lastPathComponent)")

    let poster = directory.appendingPathComponent(ShareBundle.posterFilename)
    try ImageFileWriter.write(originalImage, to: poster, as: .jpeg, quality: 0.9)
    let share = await ShareBundle.make(id: "check", fileURL: poster, title: nil)
    precondition(share.posterData != nil && share.mediaFilename == "capture-poster.jpg" && share.manifest.media == share.mediaFilename,
                 "The poster of a share must not replace a capture with its name, got \(share.mediaFilename)")
    print("PASS \(ExportFormat.available.map(\.title).joined(separator: ", ")) through card, clipboard, save, editor, and upload")
}

/// Opaque, half transparent, and clear pixels, as in a window with round corners and a shadow.
@MainActor
private func checkTransparentWebP(directory: URL) throws {
    let context = CGContext(data: nil, width: 96, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for (index, alpha) in [1.0, 0.5].enumerated() {
        context.setFillColor(CGColor(srgbRed: 0.9, green: 0.3, blue: 0.2, alpha: alpha))
        context.fill(CGRect(x: index * 32, y: 0, width: 32, height: 64))
    }
    let picture = context.makeImage()!, file = directory.appendingPathComponent("transparent.webp")
    for quality in [0.9, 1] {
        try ImageFileWriter.write(picture, to: file, as: .webP, quality: quality)
        let written = try readPicture(file).image
        let alphas = [16, 48, 80].map { color(written, $0, 32)[3] }, expected = [16, 48, 80].map { color(picture, $0, 32)[3] }
        let difference = meanDifference(written, picture)
        precondition(alphas == expected && expected[2] == 0 && difference < (quality == 1 ? 0.5 : 5),
                     "WebP at \(quality) must keep the transparency, got \(alphas) for \(expected), and colors \(difference) apart")
    }
}

// MARK: - 1x size, sRGB, and border

@MainActor
private func checkFinish(directory: URL) async throws {
    let defaults = UserDefaults.standard
    let original = directory.appendingPathComponent("retina.png")
    try writeCapture(800, 500, space: CGColorSpace.displayP3, dpi: 144, to: original)
    let originalData = try Data(contentsOf: original)
    precondition(AppPreferences.captureFinish(for: original) == CaptureFinish(), "Everything is off in a new install")
    defaults.set("Shot", forKey: ScreenshotFileNaming.templateKey)
    defaults.set(true, forKey: AppPreferences.addsRetinaSuffixKey)
    let full = try await capture(original), fullName = captureName(of: full)
    precondition(fullName == "Shot@2x.png", "got \(fullName)")

    for key in [AppPreferences.reducesRetinaKey, AppPreferences.convertsToSRGBKey, AppPreferences.addsBorderKey] {
        defaults.set(true, forKey: key)
    }
    var framed = BeautifierConfig()
    framed.style = .solid(SolidColor.presets[1])
    framed.shadowStrength = 0 // The two renderers have always drawn it a little differently.
    for (look, width, height) in [(BeautifierConfig(), 400, 250), (framed, 440, 290)] {
        AppPreferences.defaultBeautifierConfig = look
        let card = try await capture(original), cardName = captureName(of: card)
        precondition(cardName == "Shot.png", "A picture at 1x size gets no @2x, got \(cardName)")
        let raw = ScreenshotHistoryStore.shared.annotationEditorURL(for: card)
        let rawData = try Data(contentsOf: raw)
        precondition(rawData == originalData, "The editor works on every pixel of the capture")
        let exported = directory.appendingPathComponent("finished.png")
        try AnnotationRenderer.render(sourceURL: raw, shapes: [], backgroundSettings: look.annotationBackgroundSettings,
                                      destinationURL: exported, contentType: .png)
        let files = [try readPicture(card), try readPicture(exported)]
        for file in files {
            precondition(file.image.width == width && file.image.height == height, "got \(file.image.width) x \(file.image.height)")
            precondition(file.dpi.map { abs($0 - 72) < 0.1 } == true, "1x size means 72 dpi, got \(file.dpi ?? 0)")
            precondition(file.image.colorSpace?.name == CGColorSpace.sRGB, "got \(String(describing: file.image.colorSpace?.name))")
        }
        let difference = meanDifference(files[0].image, files[1].image)
        precondition(difference < 1, "The card and the editor must show the same picture, they differ by \(difference)")
    }
    print("PASS 1x size, sRGB, and border are the same in the card and in the editor, and leave the capture alone")
}

// MARK: - Window captures

/// A window on the desktop wallpaper opens in the editor with that wallpaper as a background that can be changed.
@MainActor
private func checkWindowLook(directory: URL) async throws {
    let wallpaper = directory.appendingPathComponent("wallpaper.png")
    let sky = CGContext(data: nil, width: 1200, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    GradientPreset.presets[3].draw(in: sky, rect: CGRect(x: 0, y: 0, width: 1200, height: 900))
    try ImageFileWriter.write(sky.makeImage()!, to: wallpaper, as: .png, quality: 1)

    // A window as macOS captures it with its shadow, with even margins already.
    let window = directory.appendingPathComponent("window.png")
    let context = CGContext(data: nil, width: 700, height: 500, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 40, color: CGColor(gray: 0, alpha: 0.5))
    context.setFillColor(CGColor(gray: 0.97, alpha: 1))
    context.addPath(CGPath(roundedRect: CGRect(x: 60, y: 60, width: 580, height: 380), cornerWidth: 16, cornerHeight: 16, transform: nil))
    context.fillPath()
    try ImageFileWriter.write(context.makeImage()!, to: window, as: .png, quality: 1, dpi: 72)

    var look = AppPreferences.defaultBeautifierConfig
    look.style = .wallpaper(WallpaperSource(path: wallpaper.path))
    look.cornerRadius = 0
    look.shadowStrength = 0
    UserDefaults.standard.set("{app} - {window}", forKey: ScreenshotFileNaming.templateKey)
    ScreenCapture.shared.windowDetails = .init(look: look, subject: .init(app: "Notes", window: "Q3/Q4: plan"))
    let card = try await capture(window), name = captureName(of: card)
    precondition(name == "Notes - Q3Q4 plan.png", "The name asks for the window that was clicked, got \(name)")

    let record = HistoryStore.shared.record(matching: card)!
    let stored = try JSONDecoder().decode(CaptureRecord.self, from: JSONEncoder().encode(record))
    precondition(record.look == look && stored.look == look, "History keeps the background of the capture")
    let model = AnnotationEditorModel()
    defer { model.releaseEditorResources() }
    model.load(url: ScreenshotHistoryStore.shared.annotationEditorURL(for: card))
    precondition(model.backgroundSettings == look.annotationBackgroundSettings, "got \(model.backgroundSettings.style)")
    let exported = directory.appendingPathComponent("window-export.png")
    try AnnotationRenderer.render(sourceURL: model.baseImageURL!, shapes: model.shapes, backgroundSettings: model.backgroundSettings,
                                  destinationURL: exported, contentType: .png)
    let shown = try readPicture(card).image, edited = try readPicture(exported).image
    let difference = meanDifference(shown, edited)
    precondition(shown.width == 780 && shown.height == 580 && difference < 1,
                 "The editor must show the picture of the card, \(shown.width) x \(shown.height), they differ by \(difference)")
    try? FileManager.default.removeItem(at: snapshotURL("output-window-on-wallpaper"))
    try FileManager.default.copyItem(at: card, to: snapshotURL("output-window-on-wallpaper"))

    // Sharing puts a flat copy of the card into the editor's history. To edit that one is to edit the capture.
    let history = ScreenshotHistoryStore.shared, raw = HistoryStore.shared.urlForRecord(record)
    await history.setCloudURL(for: card, cloudURL: "https://example.com/s/window")
    let shared = history.items.first { $0.cloudURL == "https://example.com/s/window" }!
    let opened = history.annotationEditorURL(for: shared.url)
    precondition(shared.url != raw && opened == raw, "A shared copy must open its capture, got \(opened.lastPathComponent)")
    history.delete(shared)

    // "No Background" as the only edit is still there when the capture opens again.
    precondition(model.hasContent)
    model.backgroundSettings.style = .none
    precondition(model.hasContent, "To take away the background of a capture is an edit")
    let bare = try AnnotationRenderer.renderToTemporaryFile(sourceURL: raw, shapes: [], backgroundSettings: model.backgroundSettings)
    let edit = history.commitAnnotations(displayURL: raw, baseURL: raw, renderedURL: bare,
                                         document: AnnotationDocument(shapes: [], background: model.backgroundSettings))
    let reopened = AnnotationEditorModel()
    defer { reopened.releaseEditorResources() }
    reopened.load(url: history.annotationEditorURL(for: raw))
    precondition(reopened.sourceURL == edit && reopened.backgroundSettings.style == .none && reopened.hasContent,
                 "The capture must open without its background again, got \(reopened.backgroundSettings.style)")
    history.delete(url: edit)

    let next = try await capture(window)
    precondition(HistoryStore.shared.record(matching: next)!.look == nil, "The next capture follows Default Look again")
    print("PASS a window capture keeps its own background as an editable one, and its name")
}

// MARK: - Name

/// The panel that asks for a name, with real key events.
@MainActor
private func checkNamePanel(directory: URL) async throws {
    let orchestrator = CaptureOrchestrator.shared, prompt = CaptureNamePanel.shared
    let original = directory.appendingPathComponent("unnamed.png")
    try writeCapture(320, 200, to: original)
    UserDefaults.standard.set("Suggested", forKey: ScreenshotFileNaming.templateKey)
    UserDefaults.standard.set(true, forKey: AppPreferences.asksForNameKey)
    // BetterShot has no Dock icon and is not the active app when a shortcut takes a capture.
    NSApp.setActivationPolicy(.accessory)

    var trashed: [String] = []
    let moveToTrash = orchestrator.moveToTrash
    defer { orchestrator.moveToTrash = moveToTrash }
    orchestrator.moveToTrash = { url in
        trashed.append(url.lastPathComponent)
        try FileManager.default.removeItem(at: url)
    }

    func ask(about picture: URL? = nil) async throws -> (capture: Task<Void, Never>, panel: NSWindow, file: URL) {
        let file = ScreenshotFileNaming.scratchURL("Capture", extension: "png")
        try FileManager.default.copyItem(at: picture ?? original, to: file)
        let capture = Task { await orchestrator.processCapturedImage(file) }
        var panel: NSWindow?
        let isReady = try await waited {
            panel = NSApp.windows.first { $0.identifier?.rawValue == "BetterShot.CaptureName" && $0.isVisible }
            return panel?.isKeyWindow == true && panel?.firstResponder is NSTextView
        }
        precondition(isReady, "The name panel must take typing at once, key: \(String(describing: panel?.isKeyWindow)), first responder: \(String(describing: panel?.firstResponder))")
        return (capture, panel!, file)
    }
    func press(_ characters: String, _ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = [], in panel: NSWindow) {
        NSApp.sendEvent(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: keyCode)!)
    }
    /// The name of the finished capture. A key without an effect fails the check instead of holding it up.
    func finished(_ capture: Task<Void, Never>, after answer: String) async throws -> String {
        let isAnswered = try await waited { !prompt.isOpen }
        precondition(isAnswered, "\(answer) must answer the name panel")
        await capture.value
        return captureName(of: orchestrator.lastCaptureURL!)
    }

    var asked = try await ask()
    let field = asked.panel.firstResponder as! NSTextView
    precondition(field.string == "Suggested" && field.selectedRange() == NSRange(location: 0, length: 9),
                 "Typing must replace the suggestion, selected \(field.selectedRange()) of \(field.string)")
    field.insertText("Q3/Report", replacementRange: NSRange(location: NSNotFound, length: 0))
    try await Task.sleep(for: .milliseconds(100))
    press("\r", 36, in: asked.panel)
    let typed = try await finished(asked.capture, after: "Return")
    precondition(typed == "Q3Report.png", "got \(typed)")

    // The untouched original of an edited "Q3Report" gets that name.
    asked = try await ask()
    prompt.name = "Q3Report.base"
    prompt.save()
    let reserved = try await finished(asked.capture, after: "Save")
    let base = ScreenshotHistoryStore.baseImageURL(for: URL(fileURLWithPath: "/Q3Report.png")).lastPathComponent
    precondition(base == "Q3Report.base.png" && reserved == "Q3Report.base-1.png", "got \(reserved)")

    let retina = directory.appendingPathComponent("unnamed-retina.png")
    try writeCapture(320, 200, dpi: 144, to: retina)
    UserDefaults.standard.set(true, forKey: AppPreferences.addsRetinaSuffixKey)
    asked = try await ask(about: retina)
    precondition(prompt.name == "Suggested" && prompt.ending == "@2x.png", "got \(prompt.name) and \(prompt.ending)")
    prompt.name = "Invoice"
    prompt.save()
    let invoice = try await finished(asked.capture, after: "Save")
    precondition(invoice == "Invoice@2x.png", "A typed name gets the suffix as well, got \(invoice)")
    UserDefaults.standard.set(false, forKey: AppPreferences.addsRetinaSuffixKey)

    asked = try await ask()
    prompt.name = "Never mind"
    press("\u{1b}", 53, in: asked.panel)
    let cancelled = try await finished(asked.capture, after: "Escape")
    precondition(cancelled == "Suggested.png", "Cancel keeps the capture with the suggested name, got \(cancelled)")

    PreviewOverlay.shared.clearAll()
    let before = orchestrator.lastCaptureURL
    asked = try await ask()
    press("d", 2, .command, in: asked.panel)
    _ = try await finished(asked.capture, after: "Command-D")
    precondition(trashed == ["Suggested.png"] && orchestrator.lastCaptureURL == before && PreviewOverlay.shared.items.isEmpty,
                 "Discard puts the capture in the Trash and shows no card, got \(trashed)")

    // The Trash takes nothing, and every other action is on. None of them may touch what the user wanted to lose.
    let actions: [AfterCaptureAction] = [.save, .copy, .upload]
    for action in actions { UserDefaults.standard.set(true, forKey: action.storageKey(for: .screenshot)) }
    func saves() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: AppPreferences.saveDirectory)) ?? []) }
    let savesBefore = saves()
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString("Before", forType: .string)
    orchestrator.moveToTrash = { _ in throw CocoaError(.fileWriteNoPermission) }
    asked = try await ask()
    prompt.discard()
    let kept = try await finished(asked.capture, after: "Discard"), cards = PreviewOverlay.shared.items
    precondition(kept == "Suggested.png" && cards.count == 1, "What cannot go to the Trash stays, got \(kept) and \(cards.count) cards")
    precondition(saves() == savesBefore && NSPasteboard.general.string(forType: .string) == "Before"
                 && PreviewOverlay.shared.transferStatus(for: cards[0]) == nil,
                 "What the user discarded must not be saved, copied, or shared")
    for action in actions { UserDefaults.standard.set(false, forKey: action.storageKey(for: .screenshot)) }

    // A caller that brings its own list of actions gets no question.
    let copy = ScreenshotFileNaming.scratchURL("Capture", extension: "png")
    try FileManager.default.copyItem(at: original, to: copy)
    let unasked = Task { await orchestrator.processCapturedImage(copy, afterCapture: [.showOverlay]) }
    let isAsking = try await waited(1) { prompt.isOpen }
    if isAsking { prompt.cancel() }
    await unasked.value
    precondition(!isAsking, "A capture with its own actions must not ask")

    asked = try await ask()
    let known = Set(HistoryStore.shared.records.map(\.id))
    prompt.keepOnQuit()
    precondition(HistoryStore.shared.records.contains { !known.contains($0.id) && $0.displayName == "Suggested.png" },
                 "Quitting while the panel is open keeps the capture in History")
    try FileManager.default.copyItem(at: original, to: asked.file)
    prompt.cancel()
    await asked.capture.value

    asked = try await ask()
    let library = ScreenshotHistoryStore.applicationSupportDirectory.path
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: library)
    prompt.keepOnQuit()
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: library)
    precondition(saves().subtracting(savesBefore).count == 1, "When History cannot take the capture, the save folder keeps it")
    prompt.cancel()
    await asked.capture.value
    print("PASS the name panel: typing, reserved names, @2x, Return, Escape, Command-D, a full Trash, own actions, and quitting")
}

// MARK: - Real captures

/// Takes real captures. They move the pointer and press keys, so only a CI machine runs them. A run there takes
/// long, so this reports everything that is wrong at once.
@MainActor
private func checkLiveCaptures(directory: URL) async throws {
    guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
          CGPreflightScreenCaptureAccess(), CGPreflightPostEventAccess() else {
        print("SKIP real captures: only on a CI machine that may record the screen and post events")
        return
    }
    let defaults = UserDefaults.standard, orchestrator = CaptureOrchestrator.shared
    var failures: [String] = []
    func expect(_ isRight: Bool, _ message: String) {
        if !isRight { failures.append(message) }
    }

    let screen = NSScreen.main!, scale = screen.backingScaleFactor
    let display = CGDisplayBounds(CGMainDisplayID())
    NSApp.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: NSRect(x: screen.frame.midX - 200, y: screen.frame.midY - 120, width: 400, height: 240),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.title = "Check window"
    window.backgroundColor = .white
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    defer { window.close() }
    // The upper left corner of the display is the origin for events and captures.
    let center = CGPoint(x: window.frame.midX, y: display.height - window.frame.midY)

    func mouse(_ type: CGEventType, at point: CGPoint, _ flags: CGEventFlags = []) async throws {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
        event.flags = flags
        event.post(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(60))
    }
    func key(_ code: CGKeyCode, isDown: Bool, _ flags: CGEventFlags = []) async throws {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown)!
        event.flags = flags
        event.post(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(60))
    }
    /// The new entry in History, or nil when the capture was cancelled. `act` runs while the capture does.
    func taken(_ request: CaptureRequest, while act: () async throws -> Void = {}) async throws -> CaptureRecord? {
        let newest = HistoryStore.shared.records.first?.id
        let capture = Task { await orchestrator.performCapture(request) }
        try await act()
        let isDone = try await waited { !orchestrator.captureInProgress }
        if !isDone {
            expect(false, "The capture of \(request.action) never ended")
            try Process.run(URL(fileURLWithPath: "/usr/bin/killall"), arguments: ["screencapture"])
            for isDown in [true, false] { try await key(53, isDown: isDown) }
            // Waiting for ever would only hold up the machine.
            let isCancelled = try await waited { !orchestrator.captureInProgress }
            let windows = NSApp.windows.filter(\.isVisible).map { "\($0.title) at level \($0.level.rawValue), key: \($0.isKeyWindow)" }
            precondition(isCancelled, "Real captures: one holds up the rest, open windows: \(windows)\n" + failures.joined(separator: "\n"))
        }
        await capture.value
        let record = HistoryStore.shared.records.first
        return record?.id == newest ? nil : record
    }
    func size(_ record: CaptureRecord?) -> String { record.map { "\($0.pixelWidth) x \($0.pixelHeight)" } ?? "nothing" }

    // Fullscreen, with and without the menu bar.
    let fullscreen = CaptureRequest(action: .fullscreen, screen: screen)
    let whole = try await taken(fullscreen)
    expect(whole?.pixelWidth == Int(display.width * scale) && whole?.pixelHeight == Int(display.height * scale),
           "A fullscreen capture must show the whole display, got \(size(whole))")
    defaults.set(true, forKey: BetterShotPreferences.trimFullscreenMenuBarKey)
    let bar = OnScreenWindow.menuBarHeight(on: display, in: OnScreenWindow.all())
    let trimmed = try await taken(fullscreen)
    print("menu bar: \(bar ?? 0) points in the window list, \(screen.frame.maxY - screen.visibleFrame.maxY) above the visible frame")
    if bar == nil { OnScreenWindow.all().filter { $0.bounds.minY == 0 }.forEach { print("at the top: \($0)") } }
    // Without the bar, the picture starts where a zoomed window does.
    let heightWithoutBar = Int(((screen.visibleFrame.maxY - screen.frame.minY) * scale).rounded())
    expect(bar != nil && trimmed?.pixelHeight == heightWithoutBar, "The menu bar must go, got \(size(trimmed)) of \(size(whole))")

    // The pointer over a plain white window.
    let area = window.frame.insetBy(dx: 150, dy: 90)
    let areaInDisplay = CGRect(x: area.minX, y: display.height - area.maxY, width: area.width, height: area.height)
    func marks(_ image: CGImage) -> Int {
        let bytes = pixels(of: image)
        return stride(from: 0, to: bytes.count, by: 4).filter { min(bytes[$0], bytes[$0 + 1], bytes[$0 + 2]) < 250 }.count
    }
    try await mouse(.mouseMoved, at: center)
    try await Task.sleep(for: .milliseconds(300))
    let pointerCases: [(setting: Bool, request: Bool?, isExpected: Bool)] = [(false, nil, false), (true, nil, true), (true, false, false)]
    for (setting, request, isExpected) in pointerCases {
        defaults.set(setting, forKey: AppPreferences.includesPointerKey)
        let record = try await taken(CaptureRequest(action: .region, area: area, includesCursor: request))
        let live = try record.map { try marks(readPicture(HistoryStore.shared.urlForRecord($0)).image) } ?? 0
        print("pointer setting \(setting), request \(String(describing: request)): \(live) marks")
        expect((live > 20) == isExpected, "The pointer must be \(isExpected ? "in" : "out of") the capture, got \(live) marks")
    }
    for showsCursor in [false, true] {
        let frame = try await FrozenScreenCapture.capture(showsCursor: showsCursor)[CGMainDisplayID()]!
        let frozen = try marks(frame.croppedImage(in: areaInDisplay))
        print("frozen frame, pointer \(showsCursor): \(frozen) marks")
        expect((frozen > 20) == showsCursor, "The pointer must be \(showsCursor ? "in" : "out of") the frozen frame, got \(frozen) marks")
    }
    // An area drawn on the frozen screen. The request wins over the setting there as well.
    AppPreferences.freezeScreenDuringRegionCapture = true
    AppPreferences.captureRegionOnRelease = true
    AppPreferences.preselectPreviousRegion = false
    for showsCursor in [false, true] {
        defaults.set(!showsCursor, forKey: AppPreferences.includesPointerKey)
        try await mouse(.mouseMoved, at: center)
        try await Task.sleep(for: .milliseconds(300))
        let record = try await taken(CaptureRequest(action: .region, includesCursor: showsCursor)) {
            var selector: NSWindow?
            let isOpen = try await waited {
                selector = NSApp.windows.first { $0.isVisible && $0.level.rawValue == Int(CGWindowLevelForKey(.maximumWindow)) }
                return selector != nil
            }
            expect(isOpen, "The selector must open")
            // Straight to its window, because the system gives a click to the window below while this one still comes up.
            let end = NSPoint(x: area.maxX, y: area.maxY)
            for (type, point) in [(NSEvent.EventType.leftMouseDown, area.origin), (.leftMouseDragged, end), (.leftMouseUp, end)] {
                guard let selector else { break }
                selector.sendEvent(NSEvent.mouseEvent(with: type, location: selector.convertPoint(fromScreen: point), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: selector.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
        }
        let selected = try record.map { try marks(readPicture(HistoryStore.shared.urlForRecord($0)).image) }
        print("selected on a frozen screen, pointer \(showsCursor): \(selected ?? -1) marks in \(size(record))")
        expect(selected.map { ($0 > 20) == showsCursor } == true,
               "The pointer must be \(showsCursor ? "in" : "out of") the area of a frozen screen, got \(selected ?? -1) marks")
    }
    AppPreferences.freezeScreenDuringRegionCapture = false

    // macOS's window picker, which is another process and needs a moment before it takes a click.
    func pick(holdingShift: Bool = false) async throws -> CaptureRecord? {
        try await taken(CaptureRequest(action: .window)) {
            try await Task.sleep(for: .seconds(2))
            let flags: CGEventFlags = holdingShift ? .maskShift : []
            if holdingShift { try await key(56, isDown: true, flags) }
            for step in [20.0, 10, 0] { try await mouse(.mouseMoved, at: CGPoint(x: center.x + step, y: center.y), flags) }
            try await Task.sleep(for: .milliseconds(300))
            try await mouse(.leftMouseDown, at: center, flags)
            try await mouse(.leftMouseUp, at: center, flags)
            try await Task.sleep(for: .milliseconds(300))
            if holdingShift { try await key(56, isDown: false) }
        }
    }
    let (width, height) = (Int(window.frame.width * scale), Int(window.frame.height * scale))
    defaults.set("{app} - {window}", forKey: ScreenshotFileNaming.templateKey)
    let plain = try await pick()
    expect(plain?.pixelWidth == width && plain?.pixelHeight == height && plain?.look == nil,
           "A window capture is as large as its window, \(width) x \(height), got \(size(plain))")
    expect(plain?.displayName.hasSuffix(" - Check window.png") == true, "The name must have the title, got \(plain?.displayName ?? "nothing")")

    defaults.set(true, forKey: BetterShotPreferences.captureWindowShadowKey)
    let shadowed = try await pick()
    print("window \(width) x \(height), with its shadow \(size(shadowed))")
    expect((shadowed?.pixelWidth ?? 0) > width && (shadowed?.pixelHeight ?? 0) > height, "The shadow needs room, got \(size(shadowed))")

    defaults.set(false, forKey: BetterShotPreferences.captureWindowShadowKey)
    defaults.set(AppPreferences.WindowBackground.wallpaper.rawValue, forKey: AppPreferences.windowBackgroundKey)
    let onWallpaper = try await pick()
    if let whole, let onWallpaper, case .wallpaper(let source)? = onWallpaper.look?.style {
        let raw = HistoryStore.shared.urlForRecord(onWallpaper)
        let rawImage = try readPicture(raw).image, card = try readPicture(URL(fileURLWithPath: onWallpaper.beautifiedPath!)).image
        let model = AnnotationEditorModel()
        model.load(url: raw)
        print("window on the wallpaper: capture \(size(onWallpaper)), card \(card.width) x \(card.height)")
        expect(CapturePixels.withEvenMargins(rawImage) == nil && pixels(of: rawImage)[3] < 40, "The window must have even margins")
        // The left edge of the card, and the place on the display that it shows. No window and no Dock is there.
        let desktop = try readPicture(HistoryStore.shared.urlForRecord(whole)).image
        let fill = max(Double(card.width) / Double(desktop.width), Double(card.height) / Double(desktop.height))
        let onCard = color(card, 4, card.height / 2)
        let onDisplay = color(desktop, Int(Double(4 - card.width / 2) / fill) + desktop.width / 2, desktop.height / 2)
        print("wallpaper: \(onCard) on the card, \(onDisplay) on the display")
        expect(card.width > rawImage.width && zip(onCard, onDisplay).allSatisfy { abs($0 - $1) < 25 },
               "The card must show the wallpaper of the display, got \(onCard) for \(onDisplay)")
        expect(FileManager.default.fileExists(atPath: source.path)
               && model.backgroundSettings.style == .customWallpaper(AnnotationCustomWallpaper(url: URL(fileURLWithPath: source.path))),
               "The editor must open with the wallpaper, got \(model.backgroundSettings.style)")
        model.releaseEditorResources()
    } else {
        expect(false, "The window must be on the wallpaper, got \(size(onWallpaper)) with \(String(describing: onWallpaper?.look))")
    }
    let skipped = try await pick(holdingShift: true)
    expect(skipped?.look?.style == BackgroundStyle.none && size(skipped) == size(shadowed),
           "Shift leaves the background out and keeps the picture, got \(size(skipped)) with \(String(describing: skipped?.look?.style))")

    // The desktop is covered during a capture, and never after it.
    defaults.set(true, forKey: AppPreferences.hidesDesktopIconsKey)
    let cover = DesktopCover.shared
    var wasCovered = false
    _ = try await taken(fullscreen) { wasCovered = try await waited(5) { cover.isShown(for: .capture) } }
    expect(wasCovered && !cover.isShown(for: .capture), "The desktop icons hide only during the capture")
    let cancelled = try await taken(CaptureRequest(action: .window)) {
        try await Task.sleep(for: .seconds(2))
        wasCovered = cover.isShown(for: .capture)
        try await key(53, isDown: true)
        try await key(53, isDown: false)
    }
    expect(cancelled == nil && wasCovered && !cover.isShown(for: .capture), "Escape must bring the desktop icons back")
    for isShown in [true, false] {
        await ShortcutService.shared.performGlobal(.toggleDesktopIcons)
        expect(cover.isShown(for: .user) == isShown, "The command must switch the desktop icons \(isShown ? "off" : "on")")
    }

    // The next capture does not wait for the name of the one before it.
    defaults.set("Second", forKey: ScreenshotFileNaming.templateKey)
    defaults.set(true, forKey: AppPreferences.asksForNameKey)
    let first = Task { await orchestrator.performCapture(fullscreen) }
    let asks = try await waited { CaptureNamePanel.shared.isOpen }
    expect(asks, "A fullscreen capture must ask for its name")
    CaptureNamePanel.shared.name = "First"
    await orchestrator.performCapture(CaptureRequest(action: .fullscreen, screen: screen, afterCapture: [.showOverlay]))
    let isDone = try await waited { !orchestrator.captureInProgress }
    if !isDone { CaptureNamePanel.shared.cancel() }
    await first.value
    let names = HistoryStore.shared.records.prefix(2).map(\.displayName)
    expect(isDone && names == ["Second.png", "First.png"], "The next capture must answer the name panel, got \(names)")

    // When it comes before the question, there is no question.
    let known = HistoryStore.shared.records.count
    let captures = [fullscreen, CaptureRequest(action: .fullscreen, screen: screen, afterCapture: [.showOverlay])]
        .map { request in Task { await orchestrator.performCapture(request) } }
    let areDone = try await waited { !orchestrator.captureInProgress && HistoryStore.shared.records.count == known + 2 }
    if !areDone { CaptureNamePanel.shared.cancel() }
    for capture in captures { await capture.value }
    expect(areDone, "A capture that waits already must not wait for a name")

    precondition(failures.isEmpty, "Real captures: \(failures.count) wrong\n" + failures.joined(separator: "\n"))
    print("PASS real captures: menu bar, pointer, window shadow, wallpaper, Shift, desktop icons, and names")
}

// MARK: - Settings

@MainActor
private func checkOutputSettings(directory: URL) async throws {
    let defaults = UserDefaults.standard
    defaults.set("../Glass", forKey: AppPreferences.shutterSoundKey)
    precondition(AppPreferences.shutterSoundURL.lastPathComponent == "Screen Capture.aif", "Only a sound of macOS counts")

    for key in [AppPreferences.includesPointerKey, BetterShotPreferences.trimFullscreenMenuBarKey, AppPreferences.hidesDesktopIconsKey,
                AppPreferences.asksForNameKey, AppPreferences.addsRetinaSuffixKey, AppPreferences.reducesRetinaKey,
                AppPreferences.convertsToSRGBKey, AppPreferences.addsBorderKey] {
        defaults.set(true, forKey: key)
    }
    defaults.set(AppPreferences.WindowBackground.wallpaper.rawValue, forKey: AppPreferences.windowBackgroundKey)
    defaults.set("Glass", forKey: AppPreferences.shutterSoundKey)
    defaults.set("{app} {utcdate}", forKey: ScreenshotFileNaming.templateKey)
    AppPreferences.playSound = true
    AppPreferences.exportFormat = .webp
    CaptureNamePanel.shared.suggest("BetterShot_2026-01-02-10-30-00@2x.png", suffix: "@2x")
    for scheme in [ColorScheme.light, .dark] {
        let name = scheme == .light ? "light" : "dark"
        try snapshot(CaptureSettingsTab(), scheme: scheme, width: 580, to: snapshotURL("output-capture-settings-\(name)"), height: 1500)
        try snapshot(GeneralSettingsTab(), scheme: scheme, width: 580, to: snapshotURL("output-general-settings-\(name)"), height: 2400)
        try snapshot(CaptureNameView(prompt: .shared).padding(24), scheme: scheme, width: 428,
                     to: snapshotURL("output-name-panel-\(name)"), height: 170)
    }
}

// MARK: - Helpers

/// Runs a picture through the path of a real capture, and gives the file of its card.
@MainActor
private func capture(_ picture: URL) async throws -> URL {
    let file = ScreenshotFileNaming.scratchURL("Capture", extension: "png")
    try FileManager.default.copyItem(at: picture, to: file)
    await CaptureOrchestrator.shared.processCapturedImage(file)
    return CaptureOrchestrator.shared.lastCaptureURL!
}

@MainActor
private func captureName(of url: URL) -> String {
    HistoryStore.shared.record(matching: url)?.displayName ?? url.lastPathComponent
}

/// True as soon as `isDone` is, and false after `seconds`.
@MainActor
private func waited(_ seconds: Double = 10, until isDone: @MainActor () -> Bool) async throws -> Bool {
    let end = Date(timeIntervalSinceNow: seconds)
    while !isDone() {
        guard Date() < end else { return false }
        try await Task.sleep(for: .milliseconds(20))
    }
    return true
}

/// A file as macOS writes it: with the color space and the resolution of its display.
private func writeCapture(_ width: Int, _ height: Int, space: CFString = CGColorSpace.sRGB, dpi: Double = 72, to url: URL) throws {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: space)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 0.9, green: 0.3, blue: 0.2, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
    try ImageFileWriter.write(context.makeImage()!, to: url, as: .png, quality: 1, dpi: dpi)
}

/// Reads the whole file first, because the next step of a check may remove it.
private func readPicture(_ url: URL) throws -> (image: CGImage, type: String, dpi: Double?) {
    let source = CGImageSourceCreateWithData(try Data(contentsOf: url) as CFData, nil)!
    return (CGImageSourceCreateImageAtIndex(source, 0, nil)!, CGImageSourceGetType(source)! as String, ImageFileWriter.dpi(of: source))
}

/// Red, green, blue, and alpha of each pixel in sRGB, from the upper left corner.
private func pixels(of image: CGImage) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return bytes
}

/// Red, green, blue, and alpha of one pixel, counted from the upper left corner.
private func color(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
    pixels(of: image)[((y * image.width + x) * 4)...].prefix(4).map(Int.init)
}

/// Between 0 and 255 for each channel. Pictures of different sizes have nothing in common.
private func meanDifference(_ first: CGImage, _ second: CGImage) -> Double {
    guard first.width == second.width, first.height == second.height else { return 255 }
    let total = zip(pixels(of: first), pixels(of: second)).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    return Double(total) / Double(first.width * first.height * 4)
}
