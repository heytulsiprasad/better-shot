import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
@testable import BetterShot

/// Preview cards, after-capture actions, and pinned captures.
@MainActor
func checkCardsAndPins(image: CGImage, source: URL, directory: URL) async throws {
    let domain = ProcessInfo.processInfo.processName
    let settings = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
    let records = Set(HistoryStore.shared.records.map(\.id))
    let edits = Set(ScreenshotHistoryStore.shared.items.map(\.id))
    let presenter = PreviewPanelPresenter.shared
    let (onEditVideo, onAnnotate) = (presenter.onEditVideo, presenter.onAnnotate)
    defer {
        PreviewOverlay.shared.clearAll()
        PinnedScreenshotController.shared.unpinAll()
        ToastWindow.shared.dismiss(animated: false)
        for record in HistoryStore.shared.records where !records.contains(record.id) { HistoryStore.shared.deleteRecord(record) }
        for item in ScreenshotHistoryStore.shared.items where !edits.contains(item.id) { ScreenshotHistoryStore.shared.delete(item) }
        (presenter.onEditVideo, presenter.onAnnotate) = (onEditVideo, onAnnotate)
        UserDefaults.standard.setPersistentDomain(settings, forName: domain)
        PreviewOverlay.shared.refreshSettings()
    }
    let fixture = CardFixture(source: source, directory: directory)
    AppPreferences.saveDirectory = fixture.saves.path
    AppPreferences.resetOverlaySettings()
    AppPreferences.resetCardSettings()
    AppPreferences.overlayDismissDelay = AppPreferences.overlayDismissNever
    AppPreferences.keepInDeckUntilSaved = false

    try await checkAfterRecording(image: image, fixture)
    try await checkCardClosing(fixture)
    try await checkCardKeys(fixture)
    try await checkCardSwipes(fixture)
    try await checkCardFiles(image: image, fixture)
    try await checkUploadsWithoutCards(fixture)
    try await checkPins(fixture)
    try await snapshotCardsAndPins(fixture)
}

@MainActor
private struct CardFixture {
    let source: URL
    let directory: URL
    var saves: URL { directory.appendingPathComponent("card-saves", isDirectory: true) }

    var savedFiles: [URL] {
        (try? FileManager.default.contentsOfDirectory(at: saves, includingPropertiesForKeys: nil)) ?? []
    }

    /// Takes a screenshot the usual way and gives the file that its card shows.
    func capture(_ actions: Set<AfterCaptureAction> = [.showOverlay], from file: URL? = nil) async throws -> URL {
        let shot = directory.appendingPathComponent("card-\(UUID().uuidString).png")
        try FileManager.default.copyItem(at: file ?? source, to: shot)
        await CaptureOrchestrator.shared.processCapturedImage(shot, afterCapture: actions)
        return PreviewOverlay.shared.items.last!
    }
}

/// Waits for an event, never for a fixed time.
@MainActor
private func wait(for event: String, _ hasHappened: @MainActor () -> Bool) async throws {
    for _ in 0..<400 where !hasHappened() { try await Task.sleep(for: .milliseconds(25)) }
    precondition(hasHappened(), event)
}

private func centre(_ frame: CGRect) -> NSPoint { NSPoint(x: frame.midX, y: frame.midY) }

// MARK: - After Capture

@MainActor
private func checkAfterRecording(image: CGImage, _ fixture: CardFixture) async throws {
    for type in AfterCaptureType.allCases {
        let listed = AfterCaptureAction.actions(for: type)
        let keys = listed.map { $0.storageKey(for: type) }
        precondition(Set(keys).count == keys.count, "Each switch in the table has its own key")
        AfterCaptureActions.restoreDefaults()
        precondition(AfterCaptureActions.enabledActions(for: type)
            == (type == .screenshot ? [.showOverlay, .copy, .save] : [.showOverlay]), "The defaults of a new install, \(type)")
    }

    let movie = fixture.directory.appendingPathComponent("card-movie.mov")
    try await ExportIntegration.makeMovie(at: movie, image: image.cropping(to: CGRect(x: 800, y: 400, width: 320, height: 240))!, duration: 1)
    let overlay = PreviewOverlay.shared
    var edited: URL?
    PreviewPanelPresenter.shared.onEditVideo = { edited = $0 }
    let lists: [Set<AfterCaptureAction>] = [[], [.showOverlay], [.openVideoEditor], [.showOverlay, .openVideoEditor], [.save, .copy], [.upload]]
    for (index, list) in lists.enumerated() {
        let session = RecordingSession(directoryURL: fixture.directory.appendingPathComponent("card-\(index).bettershotrec", isDirectory: true))
        try FileManager.default.createDirectory(at: session.directoryURL, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: movie, to: session.screenURL)
        edited = nil
        let files = fixture.savedFiles.count, clipboard = NSPasteboard.general.changeCount
        await AfterCaptureActions.finishRecording(session, actions: list, displayID: nil)
        let path = session.directoryURL.standardizedFileURL.path
        precondition(ScreenshotHistoryStore.shared.items.contains { $0.recordingSessionPath == path },
                     "Every recording reaches History, list \(list)")
        precondition((edited != nil) == list.contains(.openVideoEditor), "list \(list)")
        // Without a cloud account the upload fails at once, and a failure brings the card back.
        precondition(overlay.items.count == (list == [.showOverlay] || list == [.upload] ? 1 : 0),
                     "The editor takes the place of the card, list \(list)")
        precondition(fixture.savedFiles.count == files + (list.contains(.save) ? 1 : 0), "Only a listed Save exports, list \(list)")
        precondition((NSPasteboard.general.changeCount != clipboard) == list.contains(.copy), "Only a listed Copy copies, list \(list)")
        if list.contains(.copy) {
            let copied = NSPasteboard.general.readObjects(forClasses: [NSURL.self])?.first as? URL
            precondition(copied.map { !$0.path.contains(".bettershotrec") && FileManager.default.fileExists(atPath: $0.path) } == true,
                         "The clipboard has a file of its own, because the editor deletes the film in the package")
        }
        if list == [.showOverlay] {
            let project = overlay.items[0]
            overlay.clearAll()
            await AfterCaptureActions.finishRecording(session, actions: [.showOverlay], displayID: nil, media: fixture.source)
            precondition(overlay.items == [fixture.source], "Another form of the recording takes the place of the video")
            await AfterCaptureActions.finishRecording(session, actions: [.openVideoEditor], displayID: nil, media: fixture.source)
            precondition(edited == project, "The editor always opens the project")
        }
        overlay.clearAll()
    }
    precondition(AfterCaptureActions.actions(onceMade: fixture.source, from: [.showOverlay, .save, .openVideoEditor]) == [.showOverlay, .save],
                 "A GIF goes where the list says; the editor is open already")
    precondition(AfterCaptureActions.actions(onceMade: nil, from: [.showOverlay, .save, .copy, .upload]) == [.showOverlay]
        && AfterCaptureActions.actions(onceMade: nil, from: [.showOverlay, .save, .openVideoEditor]).isEmpty,
                 "Without its GIF the video is only shown, never saved, copied, or uploaded")
    print("PASS after-recording actions: History first, editor instead of the card, Save, Copy, Upload, and other media")
}

// MARK: - Cards

@MainActor
private func checkCardClosing(_ fixture: CardFixture) async throws {
    let overlay = PreviewOverlay.shared
    precondition(CardClosing.allCases.map { AppPreferences.closesCard(after: $0) } == [true, true, false, false],
                 "Copy and Save close a card, Upload and Drag do not, as before")
    for keep in [false, true] {
        AppPreferences.keepInDeckUntilSaved = keep
        var card = try await fixture.capture()
        overlay.copy(card, inverted: true)
        precondition(overlay.items == [card], "⌥ keeps the card once")
        overlay.copy(card)
        precondition(overlay.items.isEmpty)

        card = try await fixture.capture()
        let files = fixture.savedFiles.count
        overlay.save(card, inverted: true)
        let saved = overlay.items[0]
        precondition(overlay.items.count == 1 && saved != card && fixture.savedFiles.count == files + 1)
        precondition(saved.deletingLastPathComponent().resolvingSymlinksInPath() == fixture.saves.resolvingSymlinksInPath()
            && overlay.thumbnails[saved] != nil, "A card that stays after Save shows the saved file")
        overlay.save(saved, inverted: true)
        precondition(overlay.items == [saved] && fixture.savedFiles.count == files + 1, "A second Save updates the same file")

        UserDefaults.standard.set(false, forKey: CardClosing.save.storageKey)
        overlay.save(saved)
        precondition(overlay.items == [saved], "The setting keeps the card")
        overlay.save(saved, inverted: true)
        precondition(overlay.items.isEmpty, "⌥ closes the card that would stay")
        UserDefaults.standard.removeObject(forKey: CardClosing.save.storageKey)

        card = try await fixture.capture()
        let count = HistoryStore.shared.records.count
        overlay.close(card)
        precondition(overlay.items.isEmpty && HistoryStore.shared.records.count == count + (keep ? 1 : 0),
                     "Closing a card with a key or a swipe leaves the capture in History")
        ToastWindow.shared.dismiss(animated: false)
        if keep { try await wait(for: "The files of a closed card go") { !FileManager.default.fileExists(atPath: card.path) } }
        overlay.close(card)
        precondition(!NSApp.windows.contains { $0.identifier?.rawValue == "BetterShot.Toast" && $0.isVisible },
                     "Closing a card that is gone reports no failure")
    }
    AppPreferences.keepInDeckUntilSaved = false
    print("PASS closing a card after Copy and Save, ⌥, and the saved file on a card that stays")
}

@MainActor
private func checkCardKeys(_ fixture: CardFixture) async throws {
    let overlay = PreviewOverlay.shared
    var pointer = NSPoint.zero, time = ProcessInfo.processInfo.systemUptime
    overlay.pointerLocation = { pointer }
    defer { overlay.pointerLocation = { NSEvent.mouseLocation } }
    let older = try await fixture.capture()
    pointer = centre(overlay.frame(of: older)!)
    overlay.updateHover()
    precondition(overlay.hoveredCard == older)
    let newer = try await fixture.capture()
    precondition(overlay.hoveredCard == newer, "A card that a new one pushes up loses the pointer")
    pointer = centre(overlay.frame(of: older)!)
    func claims(_ keyCode: CGKeyCode, _ flags: CGEventFlags = [], isRepeat: Bool = false) -> Bool {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true)!
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        return overlay.claimsKey(event, at: time)
    }
    let (c, w, x, space): (CGKeyCode, CGKeyCode, CGKeyCode, CGKeyCode) = (8, 13, 7, 49)
    func waitForDeck() async throws {
        try await wait(for: "The deck is on the screen") {
            NSWindow.windowNumber(at: pointer, belowWindowWithWindowNumber: 0) == overlay.panel?.windowNumber
        }
    }
    try await waitForDeck()

    // SwiftUI gives the first card the focus, also while the deck has no keyboard.
    func drawn(with point: NSPoint) async throws -> Data? {
        let resting = pointer
        defer { pointer = resting; overlay.updateHover() }
        pointer = point
        overlay.updateHover()
        try await Task.sleep(for: .milliseconds(400))
        let view = overlay.panel!.contentView!, picture = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: picture)
        return picture.tiffRepresentation
    }
    let resting = try await drawn(with: .zero), used = try await drawn(with: centre(overlay.frame(of: older)!))
    precondition(resting != used, "The buttons of a card come with the pointer, and not before")
    precondition(!overlay.panel!.contentView!.needsPanelToBecomeKey, "A click on a card leaves the keyboard with the app in front")
    let dropped: NSApplication.ModalResponse = await withCheckedContinuation { _ = PanelAnswer($0) }
    precondition(dropped == .cancel, "A file panel that macOS drops is a Cancel, so its card does not wait for ever")

    precondition(!claims(c), "Typing stays with the app in front")
    precondition(!claims(c, .maskCommand), "After typing, no key is for the card until the pointer moves")
    pointer.x += 3
    precondition(!claims(c, .maskCommand), "A trembling hand does not choose a card")
    pointer.x += 6
    precondition(!claims(space), "A space in the middle of a sentence stays there, also when the pointer moved")
    pointer.x += 6
    precondition(!claims(x, .maskCommand), "Only the listed keys belong to a card")
    pointer.x += 6
    precondition(!claims(c, [.maskCommand, .maskShift]), "⇧⌘C is not ⌘C")
    pointer.x += 6
    UserDefaults.standard.set(false, forKey: AppPreferences.cardKeysKey)
    precondition(!claims(c, .maskCommand), "The switch turns the card keys off")
    UserDefaults.standard.removeObject(forKey: AppPreferences.cardKeysKey)
    pointer.x -= 6

    let clipboard = NSPasteboard.general.changeCount
    precondition(claims(c, .maskCommand), "⌘C on a card is for the card")
    precondition(claims(c, .maskCommand, isRepeat: true), "The repeats of a claimed key go nowhere")
    try await waitForDismissal(of: older)
    precondition(overlay.items == [newer] && NSPasteboard.general.changeCount != clipboard, "The card under the pointer is copied, not the newest")

    pointer = NSPoint(x: overlay.panel!.frame.minX - 40, y: pointer.y)
    precondition(!claims(c, .maskCommand), "Beside the cards every key goes to the app in front")
    pointer = centre(overlay.frame(of: newer)!)
    precondition(claims(w, .maskCommand))
    try await waitForDismissal(of: newer)
    precondition(overlay.items.isEmpty && HistoryStore.shared.record(matching: newer) != nil)

    // Three cards. The pointer rests on the lowest one, and each card that closes makes room for the next.
    pointer = .zero
    var cards: [URL] = []
    for _ in 1...3 { cards.append(try await fixture.capture()) }
    pointer = centre(overlay.frame(of: cards[2])!)
    try await waitForDeck()
    let doubleClick = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                         context: nil, eventNumber: 0, clickCount: 2, pressure: 0)
    overlay.click(.copy, on: cards[2], event: nil)
    overlay.click(.copy, on: cards[1], event: doubleClick)
    precondition(overlay.items == [cards[0], cards[1]], "The second click of a double click does not reach the next card")
    precondition(!claims(w, .maskCommand), "A card that slides under a resting pointer takes no key")
    pointer.x += 6
    for card in [cards[1], cards[0]] {
        precondition(claims(w, .maskCommand), "⌘W ⌘W closes two cards")
        try await waitForDismissal(of: card)
    }

    pointer = .zero
    let sharing = try await fixture.capture(), upload = FakeUpload("keys")
    overlay.share(sharing) { _, _, _ in try await upload.run() }
    pointer = centre(overlay.frame(of: sharing)!)
    try await waitForDeck()
    precondition(!claims(c, .maskCommand), "A card that uploads can not copy, so the app in front gets ⌘C")
    pointer.x += 6
    time += 1
    precondition(!claims(space), "It gets the space too")
    pointer.x += 6
    precondition(claims(w, .maskCommand), "Such a card can only close")
    try await waitForDismissal(of: sharing)
    overlay.cancelShare(for: sharing)
    print("PASS card keys: the card under the pointer, typing, other combinations, repeats, double clicks, uploads, and the switch")
}

@MainActor
private func checkCardSwipes(_ fixture: CardFixture) async throws {
    let overlay = PreviewOverlay.shared
    let card = try await fixture.capture(), other = try await fixture.capture()
    func swipe(_ distance: CGSize) {
        let point = centre(overlay.frame(of: card)!)
        precondition(overlay.swipe(.began, by: .zero, at: point, time: 0))
        for step in 1...10 {
            _ = overlay.swipe(.changed, by: CGSize(width: distance.width / 10, height: distance.height / 10), at: point, time: Double(step) / 20)
        }
    }
    func lift() { _ = overlay.swipe(.ended, by: .zero, at: .zero, time: 1) }

    precondition(!overlay.swipe([], by: CGSize(width: 40, height: 0), at: centre(overlay.frame(of: card)!), time: 0), "A mouse wheel moves no card")
    swipe(CGSize(width: 30, height: 0))
    precondition(overlay.offset(of: card) == 30 && overlay.offset(of: other) == 0, "The card follows the fingers")
    lift()
    try await wait(for: "A short swipe springs back") { overlay.swipeOffset == .zero }
    swipe(CGSize(width: -90, height: 0))
    precondition(overlay.swipeOffset == .zero, "Away from the edge nothing moves")
    lift()
    precondition(overlay.items == [card, other])
    swipe(CGSize(width: 0, height: 60))
    precondition(overlay.swipeOffset == CGSize(width: 0, height: 60), "The whole deck follows the fingers down")
    lift()
    try await wait(for: "A swipe down hides the deck") { overlay.isHidden && overlay.swipeOffset == .zero }
    overlay.toggleVisibility()
    precondition(overlay.items == [card, other] && !overlay.isHidden)
    swipe(CGSize(width: 90, height: 0))
    lift()
    try await waitForDismissal(of: card)
    precondition(overlay.items == [other] && HistoryStore.shared.record(matching: card) != nil, "A swipe to the edge closes that card alone")
    overlay.clearAll()
    print("PASS card swipes: follow, spring back, ignored direction, hide, and close")
}

@MainActor
private func checkCardFiles(image: CGImage, _ fixture: CardFixture) async throws {
    let overlay = PreviewOverlay.shared
    let variants: [(keep: Bool, actions: Set<AfterCaptureAction>)] = [(false, [.showOverlay]), (true, [.showOverlay]), (false, [.showOverlay, .save])]
    for (keep, actions) in variants {
        AppPreferences.keepInDeckUntilSaved = keep
        let card = try await fixture.capture(actions)
        let original = keep ? DeckStaging.rawURL(for: card)
            : HistoryStore.shared.urlForRecord(HistoryStore.shared.record(matching: card)!)
        precondition(original != card)
        overlay.turn(card, .rotateLeft)
        for number in 1...PreviewOverlay.maxItems {
            overlay.show(url: fixture.directory.appendingPathComponent("card-next-\(number).png"), automaticallyDismiss: false)
        }
        precondition(overlay.items.count == PreviewOverlay.maxItems && overlay.items.contains(card),
                     "A full deck gives up an idle card, not one whose file is in use")
        try await wait(for: "Turning ends") { overlay.busyItems.isEmpty }
        for file in [card, original] {
            let picture = NSBitmapImageRep(data: try Data(contentsOf: file))!
            precondition(picture.pixelsWide == 1080 && picture.pixelsHigh == 1920, "The card's picture and the untouched original turn together")
            let top = picture.colorAt(x: 20, y: 20)!
            precondition(top.blueComponent > top.redComponent, "The right side is on top after a turn to the left")
        }
        precondition(overlay.revisions[card] == 1 && overlay.thumbnails[card]!.size.height > overlay.thumbnails[card]!.size.width)

        precondition(!overlay.hasEdits(card))
        let store = ScreenshotHistoryStore.shared
        let document = ScreenshotHistoryStore.editDocumentURL(for: store.annotationEditorURL(for: DeckStaging.retain(card)))
        try Data("{}".utf8).write(to: document)
        precondition(overlay.hasEdits(card))
        overlay.turn(card, .rotateLeft)
        try await wait(for: "Refusing to turn ends") { overlay.busyItems.isEmpty }
        precondition(overlay.revisions[card] == 1, "An edited capture turns only in the editor")
        try FileManager.default.removeItem(at: document)
        let editor = AnnotationEditorModel()
        editor.load(url: store.annotationEditorURL(for: DeckStaging.retain(card)))
        overlay.turn(card, .rotateLeft)
        try await wait(for: "Refusing to turn under an editor ends") { overlay.busyItems.isEmpty }
        precondition(overlay.revisions[card] == 1, "The objects of an open editor belong to the picture as it was")
        editor.releaseEditorResources()

        if actions.contains(.save) {
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: fixture.saves.path)
            overlay.turn(card, .rotateLeft)
            try await wait(for: "Turning without the save folder ends") { overlay.busyItems.isEmpty }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.saves.path)
            for file in [card, original] {
                precondition(ScreenshotImageLoader.imageSize(at: file) == CGSize(width: 1080, height: 1920),
                             "A save folder that refuses the change leaves every copy as it was")
            }
        }
        overlay.clearAll()
    }
    func picture(_ name: String, _ properties: [CFString: Any]) -> URL {
        let file = fixture.directory.appendingPathComponent("card-\(name).png")
        let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
        return file
    }
    let retina = picture("retina", [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144])
    let plain = picture("plain", [kCGImagePropertyDPIWidth: 72, kCGImagePropertyDPIHeight: 72])
    let scales = [retina, plain, picture("silent", [:])].map { ScreenshotFileActions.pixelsPerPoint(of: $0, otherwise: 3).rounded() }
    precondition(scales == [2, 1, 3], "What a file says about its resolution counts more than the screen, got \(scales)")

    AppPreferences.keepInDeckUntilSaved = true
    var records = HistoryStore.shared.records.count
    let unsaved = try await fixture.capture(from: retina)
    overlay.copyAt1x(unsaved)
    try await waitForDismissal(of: unsaved)
    precondition(HistoryStore.shared.records.count == records + 1, "The clipboard has only the small picture, so the large one goes to History")

    records = HistoryStore.shared.records.count
    var deck: [URL] = []
    for _ in 1...PreviewOverlay.maxItems { deck.append(try await fixture.capture()) }
    overlay.hide()
    precondition(HistoryStore.shared.records.count == records)
    _ = try await fixture.capture([])
    precondition(overlay.items == deck && overlay.isHidden, "A capture without a card takes no place in the deck and does not show it")
    precondition(HistoryStore.shared.records.count == records + 1)
    _ = try await fixture.capture()
    precondition(!overlay.items.contains(deck[0]) && overlay.items.count == PreviewOverlay.maxItems && !overlay.isHidden)
    precondition(HistoryStore.shared.records.count == records + 2, "The card that a full deck gives up goes to History")
    overlay.clearAll()
    AppPreferences.keepInDeckUntilSaved = false

    let sharp = try await fixture.capture(from: retina)
    overlay.copyAt1x(sharp, inverted: true)
    try await wait(for: "Copy at 1x ends") { overlay.busyItems.isEmpty }
    let small = NSBitmapImageRep(data: NSPasteboard.general.data(forType: .png)!)!
    precondition(small.pixelsWide == 960 && small.pixelsHigh == 540, "One pixel for each point, got \(small.pixelsWide) x \(small.pixelsHigh)")
    precondition(ScreenshotImageLoader.imageSize(at: sharp) == CGSize(width: 1920, height: 1080), "The capture keeps its pixels")
    let info = await CaptureInfo.load(from: sharp)
    precondition(info?.dimensions == "1920 × 1080" && info?.fileExtension == "png" && info?.duration == nil && info!.byteCount > 0)
    let film = await CaptureInfo.load(from: fixture.directory.appendingPathComponent("card-movie.mov"))
    precondition(film?.dimensions == "320 × 240" && abs((film?.duration ?? 0) - 1) < 0.1)

    let saved = try ScreenshotFileActions.saveCapture(from: sharp)
    overlay.clearAll()
    overlay.show(url: saved)
    let original = HistoryStore.shared.urlForRecord(HistoryStore.shared.record(matching: saved)!)
    overlay.moveToTrash(saved) { _ in throw CocoaError(.fileWriteNoPermission) }
    precondition(overlay.items == [saved] && HistoryStore.shared.record(matching: saved) != nil, "A capture that cannot go to the Trash keeps its card")
    var trashed: Set<String> = []
    overlay.moveToTrash(saved) { file in
        trashed.insert(file.resolvingSymlinksInPath().path)
        try FileManager.default.moveItem(at: file, to: fixture.directory.appendingPathComponent("trashed-\(UUID().uuidString)"))
    }
    precondition(trashed.isSuperset(of: [saved, original].map { $0.resolvingSymlinksInPath().path }), "The original and the saved copy go together")
    precondition(overlay.items.isEmpty && HistoryStore.shared.record(matching: saved) == nil)

    // A picture of one's own that was edited here has no record, only its entry with the edits.
    let own = fixture.directory.appendingPathComponent("card-own.png")
    try FileManager.default.copyItem(at: fixture.source, to: own)
    let edits = ScreenshotHistoryStore.shared, copy = edits.importScreenshot(from: own, sourceCapturePath: own.path)
    precondition(edits.items.contains { $0.url == copy })
    overlay.show(url: copy)
    overlay.moveToTrash(copy) { try FileManager.default.removeItem(at: $0) }
    precondition(overlay.items.isEmpty && !edits.items.contains { $0.url == copy } && FileManager.default.fileExists(atPath: own.path),
                 "The entry goes with the edited copy, and the picture itself stays")
    print("PASS turning with the original, no turning of edits, resolutions, Copy at 1x, a full deck, file details, and Trash with its failure")
}

// MARK: - Uploads

/// A pretended upload that takes as long as a check needs.
@MainActor
private final class FakeUpload {
    let link: String
    var error: Error?
    var isDone = false

    init(_ name: String) { link = "https://example.com/s/\(name)" }

    func run() async throws -> CloudUploadResult {
        while !isDone { try await Task.sleep(for: .milliseconds(10)) }
        if let error { throw error }
        return CloudUploadResult(id: "1", url: link, filename: "capture.png", size: 1)
    }
}

@MainActor
private func checkUploadsWithoutCards(_ fixture: CardFixture) async throws {
    let overlay = PreviewOverlay.shared
    var clipboard: String? { NSPasteboard.general.string(forType: .string) }

    let closed = try await fixture.capture(), slow = FakeUpload("closed")
    overlay.share(closed) { _, _, _ in try await slow.run() }
    overlay.remove(closed)
    guard overlay.items.isEmpty, overlay.toastURL == closed, case .working = overlay.transferStatus(for: closed) else {
        preconditionFailure("The toast shows an upload whose card is closed")
    }
    slow.isDone = true
    try await wait(for: "An upload outlives its card and copies its link") { clipboard == slow.link }
    guard overlay.toastURL == closed, case .linkReady = overlay.transferStatus(for: closed) else {
        preconditionFailure("The toast shows the link of an upload without a card")
    }
    overlay.dismissToast()
    precondition(overlay.toastURL == nil && overlay.transferStatus(for: closed) == nil)

    let stopped = try await fixture.capture(), cancelled = FakeUpload("stopped")
    NSPasteboard.general.clearContents()
    overlay.share(stopped) { _, _, _ in try await cancelled.run() }
    overlay.remove(stopped)
    overlay.cancelShare(for: stopped)
    precondition(overlay.toastURL == nil && overlay.transferStatus(for: stopped) == nil)
    cancelled.isDone = true
    try await Task.sleep(for: .milliseconds(100))
    precondition(clipboard == nil && overlay.items.isEmpty, "Cancel stops an upload for good")

    let failing = try await fixture.capture(), broken = FakeUpload("failing")
    broken.error = URLError(.notConnectedToInternet)
    overlay.share(failing) { _, _, _ in try await broken.run() }
    overlay.remove(failing)
    broken.isDone = true
    try await wait(for: "A failed upload brings its card back") { overlay.items == [failing] }
    guard case .failed(_, _, true) = overlay.transferStatus(for: failing) else { preconditionFailure("A failure offers Retry") }
    overlay.forget(failing)

    let session = RecordingSession(directoryURL: fixture.directory.appendingPathComponent("card-deleted.bettershotrec", isDirectory: true))
    try FileManager.default.createDirectory(at: session.directoryURL, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: fixture.directory.appendingPathComponent("card-movie.mov"), to: session.screenURL)
    let deleted = FakeUpload("deleted")
    NSPasteboard.general.clearContents()
    overlay.show(url: session.screenURL)
    overlay.share(session.screenURL) { _, _, _ in try await deleted.run() }
    ScreenshotPreviewStack.shared.dismissRecordingSession(session.directoryURL)
    precondition(overlay.items.isEmpty && overlay.toastURL == nil && overlay.transferStatus(for: session.screenURL) == nil)
    deleted.isDone = true
    try await Task.sleep(for: .milliseconds(100))
    precondition(clipboard == nil, "A deleted recording gets no public link, whatever file of it was shared")

    let first = try await fixture.capture(), second = try await fixture.capture(), both = FakeUpload("both")
    for card in [first, second] { overlay.share(card) { _, _, _ in try await both.run() } }
    overlay.clearAll()
    precondition(overlay.toastURL == second)
    overlay.dismissToast()
    precondition(overlay.toastURL == first, "The toast goes on with the next upload that has no card")
    both.isDone = true
    try await wait(for: "Both uploads end") { overlay.transferStatus(for: first) == nil || overlay.transferStatus(for: second) == nil }
    overlay.dismissToast()

    let kept = try await fixture.capture(), quick = FakeUpload("kept"), last = FakeUpload("gone")
    quick.isDone = true
    last.isDone = true
    overlay.share(kept) { _, _, _ in try await quick.run() }
    try await wait(for: "The link is ready") { clipboard == quick.link }
    precondition(overlay.items == [kept], "A card stays with its link, as before")
    overlay.dismissShareStatus(for: kept)
    overlay.share(kept, inverted: true) { _, _, _ in try await last.run() }
    try await waitForDismissal(of: kept)
    precondition(clipboard == last.link && overlay.toastURL == kept, "⌥ closes the card after its upload, and the toast has the link")
    overlay.dismissToast()
    overlay.clearAll()
    print("PASS uploads without their card: link, toast, Cancel, failure, several at once, and ⌥")
}

// MARK: - Pins

@MainActor
private func checkPins(_ fixture: CardFixture) async throws {
    let controller = PinnedScreenshotController.shared
    let card = try await fixture.capture()
    let picture = try Data(contentsOf: card)
    PreviewOverlay.shared.perform(.pin, for: card)
    let pin = controller.pins[0]
    let panel = NSApp.windows.first { $0.identifier?.rawValue == "BetterShot.Pin" && $0.isVisible }!
    precondition(PreviewOverlay.shared.items.isEmpty && controller.pins.count == 1)
    precondition(panel.frame.size == CGSize(width: 400, height: 225) && !panel.hasShadow && !panel.canBecomeKey, "A new pin looks as before")

    func scroll(_ lines: Int32, _ flags: CGEventFlags = [], isMomentum: Bool = false) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)!
        event.flags = flags
        if isMomentum { event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(CGMomentumScrollPhase.continuous.rawValue)) }
        panel.sendEvent(NSEvent(cgEvent: event)!)
    }
    func press(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        panel.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: panel.windowNumber,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: keyCode)!)
    }
    let top = panel.frame.maxY
    scroll(4)
    precondition(panel.frame.width > 400 && abs(panel.frame.maxY - top) <= 1 && pin.opacity == 1, "Scrolling resizes a pin, as before")
    let size = panel.frame.size
    scroll(-4, .maskAlternate)
    precondition(panel.frame.size == size && pin.opacity < 1, "⌥ and scrolling change the opacity")
    let faded = pin.opacity
    scroll(-1, isMomentum: true)
    precondition(panel.frame.size == size && pin.opacity < faded, "The end of the gesture goes on with the opacity, also without ⌥")
    for _ in 0..<40 { scroll(-10, .maskAlternate) }
    precondition(pin.opacity == 0.2, "A pin stays visible")
    let origin = panel.frame.origin
    press(124)
    press(126, .shift)
    precondition(panel.frame.origin == CGPoint(x: origin.x + 1, y: origin.y + 10), "Arrow keys move a pin by 1 point, with ⇧ by 10")

    pin.setLocked(true)
    precondition(panel.ignoresMouseEvents && controller.hasLockedPins, "Clicks go through a locked pin")
    await ShortcutService.shared.performGlobal(.unlockPins)
    precondition(!panel.ignoresMouseEvents && !controller.hasLockedPins)
    await ShortcutService.shared.performGlobal(.togglePins)
    precondition(controller.isHidden && !panel.isVisible)
    controller.pin(url: fixture.source)
    precondition(!controller.isHidden && panel.isVisible && controller.pins.count == 2, "A new pin brings the others back")

    let saved = try ScreenshotFileActions.saveCapture(from: card)
    precondition(controller.pinnedURLs.first?.standardizedFileURL == saved.standardizedFileURL, "A pin knows where its capture went")
    precondition(!FileManager.default.fileExists(atPath: card.path))
    let file = try pin.file()
    precondition((try? Data(contentsOf: file)) == picture && file.deletingPathExtension().lastPathComponent == ScreenshotFileActions.captureName(for: saved),
                 "A pin still copies and drags its picture when the capture has moved")
    try FileManager.default.removeItem(at: file.deletingLastPathComponent())

    let sharp = PinnedMedia.picture(picture, of: fixture.source, screenScale: 2)!
    precondition(sharp.size == CGSize(width: 960, height: 540), "A pin starts as large as the capture was on its screen")
    let place = panel.frame.origin
    panel.setFrameOrigin(NSPoint(x: NSScreen.main!.frame.maxX - 1, y: place.y))
    press(124)
    precondition(panel.frame.minX == NSScreen.main!.frame.maxX - 1, "Arrow keys do not move a pin off the screen")
    controller.toggleHidden()
    panel.setFrameOrigin(NSPoint(x: 20_000, y: 20_000))
    controller.toggleHidden()
    precondition(NSScreen.screens.contains { $0.frame.intersects(panel.frame) }, "A pin whose display is gone comes back to a screen")

    pin.showActualSize()
    let scale = panel.backingScaleFactor
    precondition(abs(panel.frame.width - 1920 / scale) <= 1 && abs(panel.frame.height - 1080 / scale) <= 1, "Actual Size shows every pixel")
    let click = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: .center)!
    panel.sendEvent(NSEvent(cgEvent: click)!)
    precondition(controller.pins.count == 1 && !panel.isVisible, "A middle click closes a pin")
    controller.unpinAll()

    UserDefaults.standard.set(true, forKey: AppPreferences.pinShadowKey)
    controller.pin(url: fixture.source)
    let shadowed = NSApp.windows.first { $0.identifier?.rawValue == "BetterShot.Pin" && $0.isVisible }!
    precondition(shadowed.hasShadow, "The shadow is a setting")
    UserDefaults.standard.removeObject(forKey: AppPreferences.pinShadowKey)
    controller.unpinAll()
    try await checkDraggedRecordings(fixture)
    print("PASS pins: size, opacity, arrow keys, lock, hide, lost display, file, actual size, middle click, shadow, and recordings")
}

/// The footage of an edited recording shows what was cut away, so neither a pin nor a card gives it to another app.
@MainActor
private func checkDraggedRecordings(_ fixture: CardFixture) async throws {
    let controller = PinnedScreenshotController.shared, overlay = PreviewOverlay.shared
    let session = RecordingSession(directoryURL: fixture.directory.appendingPathComponent("card-dragged.bettershotrec", isDirectory: true))
    try FileManager.default.createDirectory(at: session.directoryURL, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: fixture.directory.appendingPathComponent("card-movie.mov"), to: session.screenURL)
    controller.pin(url: session.screenURL)
    try await wait(for: "A recording is pinned") { controller.pins.count == 1 }
    let pin = controller.pins[0]
    precondition(pin.canDrag, "Nothing was cut away yet")

    var document = RecordingEditDocument(style: RecordingStudioDefaults.style, zoomEnabled: false, zoomCues: [], clipTimeline: .full(sourceDuration: 1))
    document.crop = [0.25, 0.25, 0.5, 0.5]
    try session.writeEditDocument(document)
    precondition(!pin.canDrag && (try? pin.file()) == nil, "The pin of an edited recording waits for its film")
    overlay.show(url: session.screenURL)
    let first = overlay.dragItem(of: session.screenURL)!
    precondition(!first.registeredTypeIdentifiers.contains(UTType.fileURL.identifier) && overlay.busyItems[session.screenURL] != nil,
                 "The first drag of its card makes the film")
    try await wait(for: "The film is made") { overlay.busyItems.isEmpty }
    let film = try Data(contentsOf: session.existingFinalURL!)
    let second = overlay.dragItem(of: session.screenURL)!
    precondition(second.registeredTypeIdentifiers.contains(UTType.fileURL.identifier), "The next drag has it")
    let dragged = try Data(contentsOf: pin.file())
    precondition(pin.canDrag && dragged == film)
    overlay.clearAll()
    controller.unpinAll()
}

// MARK: - Pictures

@MainActor
private func snapshotCardsAndPins(_ fixture: CardFixture) async throws {
    let overlay = PreviewOverlay.shared, pins = PinnedScreenshotController.shared
    let movie = fixture.directory.appendingPathComponent("card-movie.mov")
    let thumbnail = NSImage(contentsOf: fixture.source)!
    let picture = CaptureInfo(width: 2880, height: 1800, fileExtension: "png", byteCount: 3_456_789)
    let film = CaptureInfo(width: 3840, height: 2160, fileExtension: "mp4", byteCount: 123_456_789, duration: 754)
    let older = try await fixture.capture()
    let newer = try await fixture.capture()

    for scheme in [ColorScheme.light, .dark] {
        let name = scheme == .light ? "light" : "dark"
        for size in OverlayCardSize.allCases {
            AppPreferences.overlayCardSize = size
            overlay.refreshSettings()
            try snapshot(HStack(spacing: 20) {
                PreviewCardView(overlay: overlay, url: older, thumbnail: thumbnail, info: picture, isHovered: true)
                PreviewCardView(overlay: overlay, url: movie, thumbnail: thumbnail, info: film, isHovered: true)
            }, scheme: scheme, width: size.thumbnailSize.width * 2 + 80, to: snapshotURL("card-info-\(size.rawValue)-\(name)"),
                height: size.thumbnailSize.height + 60)
        }
        AppPreferences.overlayCardSize = .small
        var layout = OverlayToolLayout.standard
        layout.assign(.trash, to: .bottomLeft)
        AppPreferences.overlayToolLayout = layout
        let small = OverlayCardSize.small.thumbnailSize
        try snapshot(PreviewCardView(overlay: overlay, url: older, thumbnail: thumbnail, info: picture, isHovered: true),
                     scheme: scheme, width: small.width + 60, to: snapshotURL("card-trash-tool-\(name)"), height: small.height + 60)
        UserDefaults.standard.removeObject(forKey: AppPreferences.overlayToolLayoutKey)
        for position in [OverlayPosition.bottomRight, .bottomLeft] {
            AppPreferences.overlayPosition = position
            overlay.refreshSettings()
            try snapshot(PreviewDeckView(overlay: overlay), scheme: scheme, width: overlay.panelSize.width,
                         to: snapshotURL("card-deck-\(position.rawValue)-\(name)"), height: overlay.panelSize.height)
        }
        AppPreferences.overlayPosition = .bottomRight
        overlay.refreshSettings()
        try snapshot(HStack(alignment: .top, spacing: 32) {
            VStack(alignment: .leading, spacing: 5) { CardMenu(overlay: overlay, url: newer, apps: PreviewOverlay.apps(toOpen: newer)) }
            VStack(alignment: .leading, spacing: 5) { CardMenu(overlay: overlay, url: movie, apps: PreviewOverlay.apps(toOpen: movie)) }
        }.padding(16), scheme: scheme, width: 460, to: snapshotURL("card-menu-\(name)"), height: 560)
        try snapshot(SettingsPage { AfterCaptureSettings() }, scheme: scheme, width: 580, to: snapshotURL("card-after-capture-\(name)"), height: 640)
        try snapshot(SettingsPage { CardSettings() }, scheme: scheme, width: 580, to: snapshotURL("card-settings-\(name)"), height: 760)

        for _ in 0..<3 { pins.pin(url: fixture.source) }
        let (plain, locked, faded) = (pins.pins[0], pins.pins[1], pins.pins[2])
        locked.setLocked(true)
        faded.opacity = 0.4
        for hasBorder in [false, true] {
            UserDefaults.standard.set(hasBorder, forKey: AppPreferences.pinBorderKey)
            UserDefaults.standard.set(!hasBorder, forKey: AppPreferences.pinRoundedCornersKey)
            try snapshot(HStack(spacing: 16) {
                PinnedScreenshotView(pin: plain, isHovered: true).frame(width: 200, height: 112)
                PinnedScreenshotView(pin: locked).frame(width: 200, height: 112)
                PinnedScreenshotView(pin: faded, isHovered: true).frame(width: 200, height: 112)
                VStack(alignment: .leading, spacing: 5) { PinMenu(pin: plain) }
            }, scheme: scheme, width: 860, to: snapshotURL("pins\(hasBorder ? "-border" : "")-\(name)"), height: 340)
        }
        AppPreferences.resetCardSettings()
        overlay.hide()
        try snapshot(MenuBarContentView(dismissPopover: {}), scheme: scheme, width: 296, to: snapshotURL("card-tray-\(name)"), height: 620)
        overlay.toggleVisibility()
        pins.unpinAll()
    }
    print("PASS pictures of cards, their menu, pins, the tray, and the settings in light and dark")
}
