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
    let older = try await fixture.capture()
    overlay.updateHover(pointer: centre(overlay.frame(of: older)!))
    precondition(overlay.hoveredCard == older)
    let newer = try await fixture.capture()
    precondition(overlay.hoveredCard == overlay.items.first { overlay.frame(of: $0)!.contains(NSEvent.mouseLocation) },
                 "A card that a new one pushes up loses the pointer")
    var pointer = centre(overlay.frame(of: older)!)
    func claims(_ keyCode: CGKeyCode, _ flags: CGEventFlags = [], isRepeat: Bool = false) -> Bool {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true)!
        event.flags = flags
        event.setIntegerValueField(.keyboardEventAutorepeat, value: isRepeat ? 1 : 0)
        return overlay.claimsKey(event, pointer: pointer)
    }
    let (c, w, x): (CGKeyCode, CGKeyCode, CGKeyCode) = (8, 13, 7)
    try await wait(for: "The deck is on the screen") {
        NSWindow.windowNumber(at: pointer, belowWindowWithWindowNumber: 0) == overlay.panel?.windowNumber
    }
    precondition(!claims(c), "Typing stays with the app in front")
    precondition(!claims(c, .maskCommand), "After typing, no key is for the card until the pointer moves")
    pointer.x += 1
    precondition(!claims(x, .maskCommand), "Only the listed keys belong to a card")
    pointer.x += 1
    precondition(!claims(c, [.maskCommand, .maskShift]), "⇧⌘C is not ⌘C")
    pointer.x += 1
    UserDefaults.standard.set(false, forKey: AppPreferences.cardKeysKey)
    precondition(!claims(c, .maskCommand), "The switch turns the card keys off")
    UserDefaults.standard.removeObject(forKey: AppPreferences.cardKeysKey)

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
    print("PASS card keys: the card under the pointer, typing, other combinations, repeats, and the switch")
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
    AppPreferences.keepInDeckUntilSaved = false

    let retina = fixture.directory.appendingPathComponent("card-retina.png")
    let destination = CGImageDestinationCreateWithURL(retina as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144] as CFDictionary)
    precondition(CGImageDestinationFinalize(destination))
    let sharp = try await fixture.capture(from: retina)
    overlay.copyAt1x(sharp, inverted: true)
    try await wait(for: "Copy at 1x ends") { overlay.busyItems.isEmpty }
    let small = NSBitmapImageRep(data: NSPasteboard.general.data(forType: .png)!)!
    precondition(small.pixelsWide == 960 && small.pixelsHigh == 540, "One pixel for each point, got \(small.pixelsWide) x \(small.pixelsHigh)")
    precondition(ScreenshotImageLoader.imageSize(at: sharp) == CGSize(width: 1920, height: 1080), "The capture keeps its pixels")
    precondition(!PreviewOverlay.apps(toOpen: sharp).isEmpty, "A Mac has at least one app that opens a PNG")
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
    print("PASS turning with the original, no turning of edits, Copy at 1x, file details, and Trash with its failure")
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

    func scroll(_ lines: Int32, _ flags: CGEventFlags = []) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)!
        event.flags = flags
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
    print("PASS pins: size, opacity, arrow keys, lock, hide, file, actual size, middle click, and shadow")
}

// MARK: - Pictures

/// Counts how often SwiftUI builds the entries of a right-click menu that nobody opens.
private struct MenuProbe: View {
    @MainActor static var bodies = ["menu": 0, "submenu": 0]
    let level: String
    var body: some View {
        Self.bodies[level]! += 1
        return Button("Probe") {}
    }
}

@MainActor
private func snapshotCardsAndPins(_ fixture: CardFixture) async throws {
    let overlay = PreviewOverlay.shared, pins = PinnedScreenshotController.shared
    let movie = fixture.directory.appendingPathComponent("card-movie.mov")
    let thumbnail = NSImage(contentsOf: fixture.source)!
    let picture = CaptureInfo(width: 2880, height: 1800, fileExtension: "png", byteCount: 3_456_789)
    let film = CaptureInfo(width: 3840, height: 2160, fileExtension: "mp4", byteCount: 123_456_789, duration: 754)
    let older = try await fixture.capture()
    let newer = try await fixture.capture()

    try snapshot(Color.red.contextMenu { MenuProbe(level: "menu"); Menu("More") { MenuProbe(level: "submenu") } },
                 scheme: .light, width: 60, to: snapshotURL("card-menu-probe"), height: 60)
    print("NOTE entries built before a right click: \(MenuProbe.bodies)")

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
