import AppKit
import SwiftUI

/// Shows a floating deck of preview cards after capture. Uses a borderless NSPanel.
@MainActor
@Observable
final class PreviewOverlay {
    static let shared = PreviewOverlay()

    static let maxItems = 5
    private static let clearAllHeight: CGFloat = 26

    private(set) var isPresented = false
    private(set) var items: [URL] = []
    /// Cards whose file is in use, with the word that they show meanwhile. They take no pointer events.
    private(set) var busyItems: [URL: String] = [:] {
        didSet { updateHover() }
    }
    /// The card under the pointer. SwiftUI does not say that a card has moved away from a resting pointer.
    private(set) var hoveredCard: URL?
    private(set) var thumbnails: [URL: NSImage] = [:]
    /// Rises when the file of a card changes, so that its picture and details load again.
    private(set) var revisions: [URL: Int] = [:]
    private var failedSaves: Set<URL> = []
    private(set) var panel: NSPanel?
    private var focusedActions: Set<URL> = []
    /// The card that has the keyboard, by itself or through one of its tools.
    @ObservationIgnored private var focusedCard: URL?
    /// Where the pointer lay when a card came up or slid under it, or when a key went to the app in front.
    /// Until it moves a few points away, the keyboard is not meant for a card.
    @ObservationIgnored private var idlePointer: NSPoint?
    /// When a key last went to the app in front. Nothing else about such a key is kept.
    @ObservationIgnored private var lastTyping: TimeInterval = 0
    /// Checks put the pointer where they need it.
    @ObservationIgnored var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    /// The key that a card took last. Its repeats go nowhere, or a long ⌘W would also close a window of the app in front.
    @ObservationIgnored private var claimedKey: Int64?
    @ObservationIgnored private var activeSwipe: CardSwipe?
    private var swipedCard: URL?
    /// How far a swipe has moved its card to the side, or the whole deck down.
    private(set) var swipeOffset = CGSize.zero
    private var dismissTasks: [URL: Task<Void, Never>] = [:]
    private var targetScreen: NSScreen?
    private(set) var shareStatuses: [URL: TransferStatus] = [:]
    private var shareIDs: [URL: UUID] = [:]
    private var shareTasks: [URL: Task<Void, Never>] = [:]
    /// The untouched original of each capture that uploads. A closed card has given its own file away.
    @ObservationIgnored private var sharedOriginals: [URL: URL] = [:]
    /// The share that the toast at the top of the screen shows. It can outlive its card.
    private(set) var toastURL: URL? {
        didSet {
            // A finished share without a card ends when the toast leaves it.
            if let oldValue, oldValue != toastURL, !items.contains(oldValue), shareIDs[oldValue] == nil {
                shareStatuses.removeValue(forKey: oldValue)
            }
            refreshToast()
        }
    }
    private var toastPanel: NSPanel?
    private(set) var cardSize = AppPreferences.overlayCardSize
    private(set) var edgeMargin = AppPreferences.overlayEdgeMargin
    private(set) var position = AppPreferences.overlayPosition
    private var mouseMovedGlobalMonitor: Any?
    private var mouseMovedLocalMonitor: Any?
    private var panelGeneration: UInt = 0

    var currentScreen: NSScreen? { targetScreen }
    /// The deck still has cards, but someone put it away.
    var isHidden: Bool { !isPresented && !items.isEmpty }

    var panelSize: CGSize {
        let size = cardSize
        let base = size.panelSize(margin: edgeMargin)
        let extraCards = CGFloat(max(items.count - 1, 0))
        let height = base.height
            + extraCards * (size.thumbnailSize.height + DeckGeometry.spacing)
            + (items.count > 1 ? Self.clearAllHeight : 0)
        return CGSize(width: base.width, height: height)
    }

    private init() {}

    func show(url: URL, on screen: NSScreen? = nil, automaticallyDismiss: Bool = true, thumbnail: NSImage? = nil) {
        refreshSettings()
        cancelScheduledDismiss(for: url)
        if let thumbnail { thumbnails[url] = thumbnail }
        items.removeAll { $0 == url }
        items.append(url)
        while items.count > Self.maxItems {
            // Keep active transfers and files in use in the deck; evict the oldest idle card.
            guard let evicted = items.first(where: { shareIDs[$0] == nil && busyItems[$0] == nil }) else { break }
            close(evicted)
            // This capture is nowhere else yet, so the deck is one card longer.
            if items.contains(evicted) { break }
        }
        targetScreen = screen

        isPresented = true
        refreshPresentation()

        if automaticallyDismiss { scheduleDismiss(for: url) }
        startMouseTrackingIfNeeded()
    }

    func remove(_ url: URL) {
        focusedActions.remove(url)
        failedSaves.remove(url)
        cancelScheduledDismiss(for: url)
        items.removeAll { $0 == url }
        thumbnails.removeValue(forKey: url)
        revisions.removeValue(forKey: url)
        releaseShare(of: url)
        if items.isEmpty {
            dismiss()
        } else {
            positionPanel()
        }
        discardAfterViewUpdate([url])
    }

    /// The capture itself is gone, so its upload and its card end, whichever of its files they go by.
    /// A card with staged files stays, because those can make a new copy.
    func forget(_ url: URL) {
        let capture = Self.identity(of: url)
        for (shared, original) in sharedOriginals where [shared, original].contains(where: { Self.identity(of: $0) == capture }) {
            cancelShare(for: shared)
        }
        for card in items where Self.identity(of: card) == capture { remove(card) }
    }

    /// A recording is its package, and any file in it can have the card. The package may be gone from the disk already.
    private static func identity(of url: URL) -> String {
        let package = [url, url.deletingLastPathComponent()].first { $0.pathExtension == RecordingSession.directoryExtension }
        return (package ?? url).standardizedFileURL.path
    }

    /// Closes the card, not the capture: one that only the deck has goes to History first.
    func close(_ url: URL) {
        if items.contains(url), retainedURL(for: url) != nil { remove(url) }
    }

    /// The library's copy of a card's file. Without one the card stays, and says why.
    func retainedURL(for url: URL) -> URL? {
        let retained = DeckStaging.retain(url)
        guard DeckStaging.isStaged(retained) else { return retained }
        showSaveFailure(for: url)
        return nil
    }

    func dismiss() {
        isPresented = false
        failedSaves.removeAll()
        dismissTasks.values.forEach { $0.cancel() }
        dismissTasks.removeAll()
        focusedActions.removeAll()

        stopMouseTracking()
        let dismissedPanel = panel
        panel = nil
        let closed = items
        items.removeAll()
        thumbnails.removeAll()
        revisions.removeAll()
        closed.forEach(releaseShare)
        Task { @MainActor in
            dismissedPanel?.orderOut(nil)
        }
    }

    func hide() {
        isPresented = false
        panel?.orderOut(nil)
    }

    func toggleVisibility() {
        guard !items.isEmpty else { return }
        if isPresented { hide() }
        else {
            isPresented = true
            refreshPresentation()
        }
    }

    func refreshPresentation() {
        let shouldShow = isPresented && !items.isEmpty
        if !shouldShow || panel?.screen != (targetScreen ?? ActiveDisplayResolver.screenForScreenshotCapture()) {
            teardownPanel()
        }
        guard isPresented, !items.isEmpty else { return }
        idlePointer = pointerLocation()
        // Create on the final display to preserve hit testing across mixed DPI screens.
        if panel == nil { createPanel() }
        positionPanel()
        panel?.orderFrontRegardless()
        startMouseTrackingIfNeeded()
    }

    func clearAll() {
        let discardedItems = items
        dismiss()
        discardAfterViewUpdate(discardedItems)
    }

    private func discardAfterViewUpdate(_ urls: [URL]) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            for url in urls where !items.contains(url) {
                QuickLookPanel.close(url)
                DeckStaging.discard(url)
            }
        }
    }

    /// `inverted` turns the setting around once, for a click with ⌥.
    func closes(after action: CardClosing, inverted: Bool = false) -> Bool {
        AppPreferences.closesCard(after: action) != inverted
    }

    /// Blocks a card while `work` needs its file, and says what failed. `keepsCard` leaves its timer off afterwards.
    func whileBusy(_ url: URL, _ label: String, failure: String, keepsCard: Bool = false,
                   _ work: @escaping @MainActor () async throws -> Void) {
        guard busyItems[url] == nil else { return }
        busyItems[url] = label
        cancelScheduledDismiss(for: url)
        let screen = targetScreen
        Task {
            do {
                try await work()
                busyItems.removeValue(forKey: url)
                if !keepsCard { scheduleDismiss(for: url) }
            } catch {
                busyItems.removeValue(forKey: url)
                showFailure(failure, error, on: screen)
            }
        }
    }

    func showFailure(_ title: String, _ error: Error, on screen: NSScreen?) {
        ToastWindow.shared.show(isError: true, title: title, message: error.localizedDescription,
            systemIcon: "exclamationmark.triangle", on: screen)
    }

    func saveAll() {
        var savedCount = 0
        let snapshot = items
        for url in snapshot where shareIDs[url] == nil && busyItems[url] == nil {
            if Self.isVideo(url) {
                save(url)
            } else if let saved = saveScreenshot(url) {
                savedCount += 1
                if closes(after: .save) { remove(url) } else { replace(url, with: saved) }
            }
        }
        showSavedToast(count: savedCount)
    }

    func save(_ url: URL, inverted: Bool = false) {
        let closes = closes(after: .save, inverted: inverted)
        if Self.isVideo(url) {
            let screen = targetScreen
            whileBusy(url, "Saving…", failure: "Couldn't save recording") { [self] in
                _ = try await RecordingDeliverable.saveToDefaultLocation(for: url)
                if closes { remove(url) }
                ToastWindow.shared.show(message: "Recording saved!", on: screen)
            }
            return
        }
        guard busyItems[url] == nil, let saved = saveScreenshot(url) else { return }
        showSavedToast(count: 1)
        if closes { remove(url) } else { replace(url, with: saved) }
    }

    private func saveScreenshot(_ url: URL) -> URL? {
        do {
            return try ScreenshotFileActions.saveCapture(from: url)
        } catch {
            showSaveFailure(for: url)
            return nil
        }
    }

    /// Saving takes the place of the library's preview, so a card that stays shows the saved file from then on.
    private func replace(_ url: URL, with saved: URL) {
        guard saved != url, let index = items.firstIndex(of: url) else { return scheduleDismiss(for: url) }
        guard !items.contains(saved) else { return remove(url) }
        cancelScheduledDismiss(for: url)
        failedSaves.remove(url)
        items[index] = saved
        updateHover()
        thumbnails[saved] = thumbnails.removeValue(forKey: url)
        shareStatuses[saved] = shareStatuses.removeValue(forKey: url)
        if toastURL == url { toastURL = saved }
        discardAfterViewUpdate([url])
        scheduleDismiss(for: saved)
    }

    func copy(_ url: URL, inverted: Bool = false) {
        let closes = closes(after: .copy, inverted: inverted)
        if Self.isVideo(url) {
            whileBusy(url, "Preparing…", failure: "Copy Failed") { [self] in
                try VideoFileActions.copyToClipboard(from: await RecordingDeliverable.fileForOtherApps(of: url))
                finishCopy(of: url, closes: closes)
            }
            return
        }
        guard busyItems[url] == nil else { return }
        do {
            try ScreenshotFileActions.copyImageToClipboard(from: url)
            finishCopy(of: url, closes: closes)
        } catch {
            cancelScheduledDismiss(for: url)
            showFailure("Copy Failed", error, on: targetScreen)
        }
    }

    /// A card that closes is feedback enough. One that stays, or was gone before, needs a message.
    func finishCopy(of url: URL, closes: Bool) {
        if closes, items.contains(url) { return remove(url) }
        ToastWindow.shared.show(title: "Copied", message: "\(Self.isVideo(url) ? "Recording" : "Screenshot") copied to clipboard",
            systemIcon: "doc.on.doc", on: targetScreen)
        scheduleDismiss(for: url)
    }

    /// The drag has its own copy of the file. SwiftUI does not tell how a drag ends, so this waits for the mouse button.
    func closeAfterDrag(_ url: URL) {
        guard closes(after: .drag) else { return }
        Task {
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(50)) }
            guard let panel, !panel.frame.contains(NSEvent.mouseLocation) else { return }
            close(url)
        }
    }

    /// The file of a card has new contents under the same name.
    func reload(_ url: URL, _ thumbnail: NSImage?) {
        guard items.contains(url) else { return }
        thumbnails[url] = thumbnail
        revisions[url, default: 0] += 1
    }

    func showSaveFailure(for url: URL) {
        failedSaves.insert(url)
        cancelScheduledDismiss(for: url)
        ToastWindow.shared.show(isError: true, title: "Couldn’t save capture", message: "The capture is still in the deck. Check the save folder in General settings and try Save again.", systemIcon: "exclamationmark.triangle", on: targetScreen)
    }

    var hasStagedItems: Bool { items.contains { DeckStaging.isStaged($0) || Self.isVideo($0) } }

    static func isVideo(_ url: URL) -> Bool {
        CaptureKind.resolved(for: url) == .recording
    }

    private func showSavedToast(count: Int) {
        guard count > 0 else { return }
        ToastWindow.shared.show(
            message: count == 1 ? "Screenshot saved!" : "\(count) screenshots saved!",
            icon: NSImage(named: "AppIcon") ?? NSApp.applicationIconImage,
            on: targetScreen
        )
    }

    func cancelScheduledDismiss(for url: URL) {
        dismissTasks.removeValue(forKey: url)?.cancel()
    }

    func refreshSettings() {
        cardSize = AppPreferences.overlayCardSize
        edgeMargin = AppPreferences.overlayEdgeMargin
        position = AppPreferences.overlayPosition
        positionPanel()
        for url in items {
            cancelScheduledDismiss(for: url)
            scheduleDismiss(for: url)
        }
    }

    func transferStatus(for url: URL) -> TransferStatus? {
        if let id = shareIDs[url], let progress = CloudUploader.shared.uploadProgress[id] {
            return .working(stage: .uploading, progress: progress)
        }
        return shareStatuses[url]
    }

    typealias Upload = (_ id: UUID, _ file: URL, _ name: String) async throws -> CloudUploadResult

    /// Uploads a capture, with or without a card, and copies its link. Tests pass their own `upload`.
    func share(_ url: URL, inverted: Bool = false, upload: Upload? = nil) {
        guard shareIDs[url] == nil else { return }
        guard upload != nil || CloudUploader.shared.canShare else {
            if R2CredentialStore.shared.isConfigured {
                failShare(of: url, "Uploads are off",
                    message: "Turn on Upload when I share in Settings \u{2192} Sharing, then try again.")
            } else {
                failShare(of: url, "Set up cloud sharing",
                    message: "Add your cloud account in Settings \u{2192} Sharing, then try again.")
            }
            return
        }
        let savedURL = DeckStaging.retain(url)
        guard !DeckStaging.isStaged(savedURL) else {
            failShare(of: url, "Couldn’t prepare capture",
                message: "The screenshot is still in the deck. Check available disk space and retry.")
            return
        }
        let send = upload ?? { try await CloudUploader.shared.upload(itemID: $0, fileURL: $1, named: $2) }
        let name = ScreenshotFileActions.captureName(for: url)
        let id = UUID()
        let closes = closes(after: .upload, inverted: inverted)
        cancelScheduledDismiss(for: url)
        sharedOriginals[url] = HistoryStore.shared.record(matching: savedURL).map { HistoryStore.shared.urlForRecord($0) } ?? savedURL
        shareIDs[url] = id
        shareStatuses[url] = .working(stage: .processing, progress: nil)
        toastURL = url
        shareTasks[url] = Task {
            do {
                let uploadURL = try await RecordingDeliverable.resolve(for: savedURL)
                try Task.checkCancellation()
                let result = try await send(id, uploadURL, name)
                if let session = RecordingDeliverable.session(for: savedURL) {
                    await ScreenshotHistoryStore.shared.importRecordingSession(session)
                    ScreenshotHistoryStore.shared.setCloudURL(forSession: session, cloudURL: result.url)
                } else {
                    await ScreenshotHistoryStore.shared.setCloudURL(for: savedURL, cloudURL: result.url)
                }
                try Task.checkCancellation()
                guard shareIDs[url] == id, let link = URL(string: result.url) else { return }
                endShare(of: url)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(result.url, forType: .string)
                shareStatuses[url] = .linkReady(url: link)
                // Another share may have the toast by now. Without a card the link has no other place.
                if closes || !items.contains(url) { toastURL = url }
                if closes, items.contains(url) { remove(url) }
            } catch {
                guard shareIDs[url] == id else { return }
                endShare(of: url)
                shareStatuses.removeValue(forKey: url)
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    if toastURL == url { dismissToast() }
                    scheduleDismiss(for: url)
                } else {
                    // A closed card took its staged file along; the retained copy is still there to retry.
                    failShare(of: items.contains(url) ? url : savedURL, "Upload failed", message: error.localizedDescription)
                }
            }
        }
    }

    private func endShare(of url: URL) {
        shareIDs.removeValue(forKey: url)
        shareTasks.removeValue(forKey: url)
        sharedOriginals.removeValue(forKey: url)
    }

    func isSharing(_ url: URL) -> Bool { shareIDs[url] != nil }

    /// A failure brings the card back, because the capture still waits for its upload.
    private func failShare(of url: URL, _ headline: String, message: String) {
        if !items.contains(url) { show(url: url, automaticallyDismiss: false) }
        cancelScheduledDismiss(for: url)
        shareStatuses[url] = .failed(headline: headline, message: message, canRetry: true)
        toastURL = url
    }

    /// A closed card leaves its running upload to the toast, and its finished link as long as the toast shows it.
    private func releaseShare(of url: URL) {
        if shareIDs[url] != nil {
            if toastURL == nil { toastURL = url }
            return
        }
        if toastURL == url, case .linkReady = shareStatuses[url] { return }
        shareStatuses.removeValue(forKey: url)
        if toastURL == url { dismissToast() }
    }

    func dismissShareStatus(for url: URL) {
        cancelShare(for: url)
        shareStatuses.removeValue(forKey: url)
        scheduleDismiss(for: url)
    }

    /// Only this stops an upload. Closing its card does not.
    func cancelShare(for url: URL) {
        shareTasks[url]?.cancel()
        if let id = shareIDs[url] {
            CloudUploader.shared.cancelUpload(for: id)
            shareStatuses.removeValue(forKey: url)
        }
        endShare(of: url)
        if toastURL == url { dismissToast() }
        scheduleDismiss(for: url)
    }

    /// Closes the toast, or gives it to the next upload that runs without a card.
    func dismissToast() {
        let shown = toastURL
        toastURL = shareIDs.keys.first { $0 != shown && !items.contains($0) }
    }

    /// The toast has its own window, so it stays when the deck is hidden or empty.
    private func refreshToast() {
        guard toastURL != nil else {
            toastPanel?.orderOut(nil)
            toastPanel = nil
            return
        }
        if toastPanel == nil {
            let panel = ToastWindow.makePanel(hostingView: NSHostingView(rootView: ShareToastView(overlay: self)))
            panel.identifier = NSUserInterfaceItemIdentifier("BetterShot.TransferToast")
            panel.title = "Export and sharing status"
            toastPanel = panel
        }
        positionToast()
    }

    private func positionToast() {
        guard let toastPanel,
              let screen = (items.isEmpty ? nil : targetScreen) ?? ActiveDisplayResolver.screenForScreenshotCapture() else { return }
        toastPanel.setFrameOrigin(ToastWindow.origin(for: toastPanel.frame.size, in: screen.visibleFrame))
        // Progress updates must not raise windows or steal keyboard focus.
        if !toastPanel.isVisible { toastPanel.orderFrontRegardless() }
    }

    private func teardownPanel() {
        stopMouseTracking()
        panel?.orderOut(nil)
        panel = nil
    }

    private func startMouseTrackingIfNeeded() {
        stopMouseTracking()
        guard AppPreferences.overlayFollowsMouse else { return }

        mouseMovedGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            Task { @MainActor in self?.handleMouseMoved() }
        }
        mouseMovedLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            Task { @MainActor in self?.handleMouseMoved() }
            return event
        }
    }

    private func stopMouseTracking() {
        if let monitor = mouseMovedGlobalMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMovedGlobalMonitor = nil
        }
        if let monitor = mouseMovedLocalMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMovedLocalMonitor = nil
        }
    }

    private func handleMouseMoved() {
        let generation = panelGeneration
        guard !items.isEmpty, AppPreferences.overlayFollowsMouse else { return }
        guard let newScreen = ActiveDisplayResolver.activeScreen(preferPointer: true),
              newScreen != targetScreen else { return }
        guard panelGeneration == generation else { return }

        targetScreen = newScreen
        refreshPresentation()
    }

    // MARK: - Tools

    func openAnnotateEditor(for url: URL) {
        guard let savedURL = retainedURL(for: url) else { return }
        remove(url)
        PreviewPanelPresenter.shared.openEditor(for: savedURL)
    }

    /// The second click of a double click was not meant for this card: the first one closed another card in its place.
    func click(_ tool: OverlayTool, on url: URL, event: NSEvent? = NSApp.currentEvent) {
        if let event, event.type == .leftMouseUp, event.clickCount > 1 { return }
        perform(tool, for: url, inverted: NSEvent.modifierFlags.contains(.option))
    }

    /// `inverted` is a click with ⌥: the card closes when it would stay, and stays when it would close.
    func perform(_ tool: OverlayTool, for url: URL, inverted: Bool = false) {
        switch tool {
        case .pin:
            guard let savedURL = retainedURL(for: url) else { return }
            PinnedScreenshotController.shared.pin(url: savedURL, on: currentScreen)
            remove(url)
        case .dismiss:
            remove(url)
        case .edit:
            openAnnotateEditor(for: url)
        case .share:
            share(url, inverted: inverted)
        case .save:
            save(url, inverted: inverted)
        case .copy:
            copy(url, inverted: inverted)
        case .trash:
            askToTrash(url)
        }
    }

    // MARK: - Keys and Swipes

    private var geometry: DeckGeometry? {
        guard let panel, panel.isVisible else { return nil }
        return DeckGeometry(panel: panel.frame, card: cardSize.thumbnailSize, margin: edgeMargin,
                            isLeft: position == .bottomLeft, count: items.count)
    }

    /// Where a card lies on the screen.
    func frame(of url: URL) -> CGRect? {
        guard let index = items.firstIndex(of: url) else { return nil }
        return geometry?.frame(ofCardAt: index)
    }

    private func card(at point: NSPoint) -> URL? {
        geometry?.card(at: point).map { items[$0] }
    }

    func updateHover() {
        let card = card(at: pointerLocation())
        if card != hoveredCard { hoveredCard = card }
    }

    /// Whether the card under the pointer takes this key before the app in front sees it.
    func claimsKey(_ event: CGEvent, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if isRepeat, keyCode == claimedKey { return true }
        claimedKey = nil
        let pointer = pointerLocation()
        // Open menus, dialogs, and the shortcut recorder need these keys themselves.
        guard !isRepeat, AppPreferences.cardKeys, let url = card(at: pointer), hasMoved(to: pointer),
              NSWindow.windowNumber(at: pointer, belowWindowWithWindowNumber: 0) == panel?.windowNumber,
              NSApp.modalWindow == nil, RunLoop.main.currentMode != .eventTracking,
              !ShortcutService.shared.isRecordingShortcut,
              let key = NSEvent(cgEvent: event).flatMap({ CardKey($0) }), takes(key, for: url),
              key != .quickLook || mayTakeSpace(at: time) else {
            idlePointer = pointer
            lastTyping = time
            return false
        }
        claimedKey = keyCode
        runOutsideTasks { [self] in
            // The next card slides under the pointer now, and it may take the next key: ⌘W ⌘W closes two.
            let idle = idlePointer
            press(key, for: url)
            idlePointer = idle
        }
        return true
    }

    /// A trembling hand is not a decision.
    private func hasMoved(to pointer: NSPoint) -> Bool {
        idlePointer.map { hypot(pointer.x - $0.x, pointer.y - $0.y) >= 5 } ?? true
    }

    /// Space also ends a word in the app in front, and it presses a tool of the deck that has the keyboard.
    private func mayTakeSpace(at time: TimeInterval) -> Bool {
        time - lastTyping >= 1 && (panel?.isKeyWindow != true || focusedActions.isEmpty)
    }

    /// While a card shares or its file is in use, only Close works. Its other keys stay with the app in front.
    func takes(_ key: CardKey, for url: URL) -> Bool {
        items.contains(url) && (key == .close || (transferStatus(for: url) == nil && busyItems[url] == nil))
    }

    /// The same keys while the deck itself has the keyboard. Space goes to the focused control.
    func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let key = CardKey(event), key != .quickLook,
              let url = card(at: pointerLocation()) ?? focusedCard ?? items.last else { return false }
        if !event.isARepeat { press(key, for: url) }
        return true
    }

    func setFocused(_ focused: Bool, for url: URL) {
        if focused { focusedCard = url } else if focusedCard == url { focusedCard = nil }
    }

    func offset(of url: URL) -> CGFloat {
        swipedCard == url ? swipeOffset.width : 0
    }

    /// Moves a card, or the whole deck, along with two fingers. A mouse wheel has no phase, so it moves nothing.
    /// `delta` follows the fingers, positive to the right and down. False when the fingers are not on a card.
    func swipe(_ phase: NSEvent.Phase, by delta: CGSize, at point: NSPoint, time: TimeInterval) -> Bool {
        if phase == .began {
            guard let url = card(at: point), busyItems[url] == nil else { return false }
            swipedCard = url
            activeSwipe = CardSwipe(card: cardSize.thumbnailSize, edgeIsLeft: position == .bottomLeft)
        }
        guard var motion = activeSwipe, let url = swipedCard else { return false }
        switch phase {
        case .began, .changed:
            motion.move(by: delta, at: time)
            activeSwipe = motion
            swipeOffset = motion.offset
        case .ended, .cancelled:
            activeSwipe = nil
            finishSwipe(phase == .ended ? motion.outcome(at: time) : .springBack, of: url)
        default:
            return false
        }
        return true
    }

    private func finishSwipe(_ outcome: CardSwipe.Outcome, of url: URL) {
        let goal = switch outcome {
        case .springBack: CGSize.zero
        case .closeCard: CGSize(width: position == .bottomLeft ? -panelSize.width : panelSize.width, height: 0)
        case .hideDeck: CGSize(width: 0, height: panelSize.height)
        }
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
        if duration > 0 { withAnimation(.easeOut(duration: duration)) { swipeOffset = goal } }
        Task {
            // The card closes on time, whether or not the slide was drawn.
            try? await Task.sleep(for: .seconds(duration))
            switch outcome {
            case .springBack: break
            case .closeCard: close(url)
            case .hideDeck: hide()
            }
            // The next swipe may have begun already.
            if activeSwipe == nil { swipeOffset = .zero }
        }
    }

    // MARK: - Panel Setup

    private func createPanel() {
        panelGeneration &+= 1
        let panel = PreviewDeckPanel(
            contentRect: NSRect(x: 0, y: 0, width: 160, height: 130),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.identifier = NSUserInterfaceItemIdentifier("BetterShot.CaptureOverlay")
        panel.title = "Capture overlay"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false

        panel.contentView = PreviewDeckHostingView(rootView: PreviewDeckView(overlay: self))

        self.panel = panel
    }

    private func positionPanel() {
        // An explicit target (the screen a capture actually happened on)
        // always wins; only a nil target (re-showing a card with no capture
        // context, e.g. from History) falls through to the same follow-mouse
        // / pinned-display resolution a fresh capture would use.
        let screen = targetScreen ?? ActiveDisplayResolver.screenForScreenshotCapture()
        guard let panel, let screen else { return }
        targetScreen = screen // remember what we actually resolved, so live mouse-tracking can diff against it

        let screenFrame = screen.visibleFrame
        let panelSize = panelSize

        let x: CGFloat
        let y: CGFloat

        switch position {
        case .bottomRight:
            x = screenFrame.maxX - panelSize.width
            y = screenFrame.minY
        case .bottomLeft:
            x = screenFrame.minX
            y = screenFrame.minY
        }

        panel.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: panelSize), display: true)
        let hovered = hoveredCard
        updateHover()
        if hoveredCard != hovered { idlePointer = pointerLocation() }
        positionToast()
    }

    func setActionFocused(_ focused: Bool, for url: URL) {
        if focused { focusedActions.insert(url) }
        else { focusedActions.remove(url) }
    }

    private func dismissalIsPaused(for url: URL) -> Bool {
        // VoiceOver reads a card without the pointer or the keyboard on it, and that takes its time.
        if QuickLookPanel.isShowing(url) || NSWorkspace.shared.isVoiceOverEnabled { return true }
        guard let panel, panel.isVisible else { return false }
        // The menu of a card reaches beyond the panel, and the pointer with it.
        return panel.frame.contains(NSEvent.mouseLocation) || RunLoop.main.currentMode == .eventTracking
            || (panel.isKeyWindow && focusedActions.contains(url))
    }

    func scheduleDismiss(for url: URL) {
        cancelScheduledDismiss(for: url)
        guard items.contains(url), !failedSaves.contains(url), busyItems[url] == nil else { return }
        let delay = AppPreferences.overlayDismissDelay
        guard AppPreferences.overlayDismisses(after: delay),
              (Self.isVideo(url) || !AppPreferences.keepInDeckUntilSaved || !DeckStaging.isStaged(url)),
              shareStatuses[url] == nil else { return }
        dismissTasks[url] = Task { [weak self] in
            var deadline = ContinuousClock.now.advanced(by: .seconds(delay))
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(min(0.1, delay)))
                guard !Task.isCancelled, let self, items.contains(url) else { return }
                // Read live panel state: missing hover/focus-exit events cannot kill the timer.
                if dismissalIsPaused(for: url) {
                    deadline = .now.advanced(by: .seconds(delay))
                } else if ContinuousClock.now >= deadline {
                    remove(url)
                    return
                }
            }
        }
    }
}

/// A click on a card leaves the keyboard with the app in front, where ⌘V comes next. Whoever moves the focus into the
/// deck with the keyboard still gets there.
private final class PreviewDeckHostingView: NSHostingView<PreviewDeckView> {
    override var needsPanelToBecomeKey: Bool { false }

    /// While another app is in front, macOS sends the movements of the pointer only some time after it came in. A quick one
    /// rests on a card by then.
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        Task {
            for _ in 0..<5 {
                try? await Task.sleep(for: .milliseconds(100))
                PreviewOverlay.shared.updateHover()
            }
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        PreviewOverlay.shared.updateHover()
    }
}

private final class PreviewDeckPanel: NSPanel {
    /// When a window goes away, such as the bar of a recording, AppKit gives the keyboard to the one that had it before, also
    /// while another app is in front. There, the deck takes it only for something that asks, such as the share menu.
    private var isAsked = false
    override var canBecomeKey: Bool { isAsked || KeyboardLoan.isInFront }
    override var canBecomeMain: Bool { false }

    override func makeKey() {
        isAsked = true
        super.makeKey()
    }

    override func resignKey() {
        super.resignKey()
        isAsked = false
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel {
            // The deltas follow the content. Only natural scrolling moves it the way of the fingers.
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            if PreviewOverlay.shared.swipe(event.phase,
                by: CGSize(width: event.scrollingDeltaX * sign, height: event.scrollingDeltaY * sign),
                at: convertPoint(toScreen: event.locationInWindow), time: event.timestamp) { return }
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        (isKeyWindow && PreviewOverlay.shared.performKeyEquivalent(with: event)) || super.performKeyEquivalent(with: event)
    }
}

// MARK: - Preview Deck SwiftUI View

struct PreviewDeckView: View {
    let overlay: PreviewOverlay

    private var pinnedLeft: Bool { overlay.position == .bottomLeft }

    var body: some View {
        VStack(alignment: pinnedLeft ? .leading : .trailing, spacing: DeckGeometry.spacing) {
            if overlay.items.count > 1 {
                HStack(spacing: 6) {
                    if overlay.hasStagedItems {
                        deckButton("Save All") { overlay.saveAll() }
                    }
                    deckButton("Clear All") { overlay.clearAll() }
                }
            }
            ForEach(overlay.items, id: \.self) { url in
                PreviewCardView(overlay: overlay, url: url, thumbnail: overlay.thumbnails[url])
                    .id([url.path, "\(overlay.revisions[url, default: 0])"])
                    .overlay(alignment: pinnedLeft ? .topTrailing : .topLeading) {
                        if overlay.items.count > 1, url == overlay.items.last {
                            NewestCardMark().offset(x: pinnedLeft ? 3 : -3, y: -3)
                        }
                    }
                    .offset(x: overlay.offset(of: url))
            }
        }
        .offset(y: overlay.swipeOffset.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: pinnedLeft ? .bottomLeading : .bottomTrailing)
        .padding(pinnedLeft ? [.leading, .bottom] : [.trailing, .bottom], overlay.edgeMargin)
        .frame(width: overlay.panelSize.width, height: overlay.panelSize.height)
    }

    private func deckButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.black.opacity(0.55), in: Capsule())
            .buttonStyle(.plain)
    }
}

private struct NewestCardMark: View {
    var body: some View {
        Circle()
            .fill(Color.accentColor)
            .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
            .frame(width: 10, height: 10)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Newest capture")
    }
}

/// The sharing status at the shared toast position, for a share with or without a card.
private struct ShareToastView: View {
    let overlay: PreviewOverlay

    var body: some View {
        ZStack {
            if let url = overlay.toastURL, let status = overlay.transferStatus(for: url) {
                TransferStatusCard(status: status,
                    onCancel: { overlay.cancelShare(for: url) },
                    onRetry: { overlay.share(url) }, onDismiss: { overlay.dismissToast() })
                    .id(url)
            }
        }
        .frame(width: 340, height: 88)
    }
}

// MARK: - Preview Card SwiftUI View

struct PreviewCardView: View {
    let overlay: PreviewOverlay
    let url: URL
    private let looksHovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var windowState
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @FocusState private var hasFocus: Bool
    @FocusState private var focusedAction: String?
    @AppStorage(AppPreferences.overlayToolLayoutKey) private var layoutData = Data()
    @AppStorage(AppPreferences.overlayAlwaysShowActionsKey) private var alwaysShowActions = false

    @State private var thumbnail: NSImage?
    @State private var isLoadingThumbnail = true
    @State private var info: CaptureInfo?
    @State private var apps: [URL] = []

    /// `info` and `isHovered` are for pictures of a card in use. A live card finds them out by itself.
    init(overlay: PreviewOverlay, url: URL, thumbnail: NSImage? = nil, info: CaptureInfo? = nil, isHovered: Bool = false) {
        self.overlay = overlay
        self.url = url
        looksHovered = isHovered
        _thumbnail = State(initialValue: thumbnail)
        _info = State(initialValue: info)
    }

    private var size: OverlayCardSize { overlay.cardSize }
    private var cardSize: CGSize { size.thumbnailSize }
    private var controlScale: CGFloat { size.controlScale }

    private var isVideo: Bool { PreviewOverlay.isVideo(url) }
    private var isHovered: Bool { looksHovered || (overlay.hoveredCard == url && overlay.busyItems[url] == nil) }
    /// SwiftUI gives the first card the focus also while the deck has no keyboard. Then nobody chose that card.
    private var isActive: Bool { isHovered || (windowState == .key && (hasFocus || focusedAction != nil)) }
    private var showsActions: Bool { isActive || alwaysShowActions || isVoiceOverOn }

    var body: some View {
        Group {
            if let status = overlay.transferStatus(for: url) {
                TransferStatusCard(status: status,
                    onCancel: { overlay.cancelShare(for: url) },
                    onRetry: { overlay.share(url) },
                    onDismiss: { overlay.dismissShareStatus(for: url) }, compactSize: cardSize,
                    onSettings: CloudUploader.shared.canShare ? nil : {
                        SettingsWindowController.shared.open(section: .sharing)
                    })
            } else if let image = thumbnail {
                ZStack {
                    // onDrag/onTapGesture live on this base image, not on the
                    // ZStack as a whole: the hover buttons below are siblings
                    // drawn on top of it, and a drag-source recognizer
                    // spanning the whole card (buttons included) beats a
                    // physical mouse's tiny mouseDown-to-mouseUp jitter to
                    // the punch, starting a native drag under the Copy/Save
                    // buttons that snaps back on release — trackpad taps
                    // don't have enough movement to trigger it, which is why
                    // this only showed up with a mouse.
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: cardSize.width, height: cardSize.height)
                        .background(Color.black.opacity(0.9))
                        .clipped()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            overlay.click(.edit, on: url)
                        }
                        .onDrag { overlay.dragItem(of: url) ?? NSItemProvider(object: image) }

                    if isVideo {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 28 * controlScale))
                            .foregroundStyle(.white.opacity(0.9))
                            .shadow(radius: 4)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }

                    hoverOverlay()
                        .opacity(showsActions ? 1 : 0)
                        .allowsHitTesting(showsActions)
                        .accessibilityHidden(!showsActions)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: showsActions)

                }
                .frame(width: cardSize.width, height: cardSize.height)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            } else {
                Button {
                    openEditor()
                } label: {
                    VStack(spacing: 8) {
                        if isLoadingThumbnail {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: isVideo ? "play.rectangle" : "photo")
                                .font(.title2)
                        }
                        Text(isLoadingThumbnail ? "Loading preview…" : "Open \(isVideo ? "recording" : "image")")
                            .font(.caption)
                    }
                    .frame(width: cardSize.width, height: cardSize.height)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isVideo ? "Open recording editor" : "Open image editor")
            }
        }
        .onHover { _ in overlay.updateHover() }
        .focusable()
        .focused($hasFocus)
        .onChange(of: focusedAction) {
            overlay.setActionFocused(focusedAction != nil, for: url)
        }
        .onChange(of: hasFocus || focusedAction != nil) { _, isFocused in overlay.setFocused(isFocused, for: url) }
        .onDisappear {
            overlay.setActionFocused(false, for: url)
            overlay.setFocused(false, for: url)
        }
        .onKeyPress(.return) {
            guard overlay.transferStatus(for: url) == nil else { return .ignored }
            openEditor()
            return .handled
        }
        .onKeyPress(.space, phases: .down) { _ in
            guard focusedAction == nil, overlay.transferStatus(for: url) == nil else { return .ignored }
            overlay.press(.quickLook, for: url)
            return .handled
        }
        .contextMenu { CardMenu(overlay: overlay, url: url, apps: apps) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isVideo ? "Recording preview" : "Screenshot preview")
        .task(id: url) { await loadThumbnail() }
        .task(id: [isActive, showsActions]) {
            guard showsActions else { return }
            // The film of a recording can be rendered, or drop out of date, while its card is up.
            if info == nil || RecordingDeliverable.session(for: url) != nil { info = await CaptureInfo.load(from: url) }
            if apps.isEmpty { apps = PreviewOverlay.apps(toOpen: url) }
        }
        .disabled(overlay.busyItems[url] != nil)
        .allowsHitTesting(overlay.busyItems[url] == nil)
        .overlay {
            if let label = overlay.busyItems[url] {
                ProgressView(label)
                    .controlSize(.small)
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func openEditor() {
        overlay.openAnnotateEditor(for: url)
    }

    private func loadThumbnail() async {
        guard thumbnail == nil else {
            isLoadingThumbnail = false
            return
        }
        // Both kinds go through the history store's decoder: it samples a bounded
        // thumbnail rather than the full bitmap, and it is nonisolated, so the
        // decode runs off the main actor instead of on the tick that just
        // finished rendering the capture.
        let source = HistoryStore.ThumbnailSource(
            url: url,
            kind: PreviewOverlay.isVideo(url) ? .recording : .screenshot
        )
        let sampleSize = max(cardSize.width, cardSize.height) * 2 // retina headroom at the current card size
        isLoadingThumbnail = true
        let task = Task.detached(priority: .userInitiated) {
            HistoryStore.decodeThumbnail(source, maxSize: sampleSize)
        }
        let image = await task.value
        guard !Task.isCancelled else { return }
        thumbnail = image
        isLoadingThumbnail = false
    }

    private func hoverOverlay() -> some View {
        ZStack {
            Color.black.opacity(0.28)
                .allowsHitTesting(false)
            OverlayToolArrangement(scale: controlScale) { slot in
                if let tool = OverlayToolLayout(data: layoutData).assignments[slot] {
                    Button { overlay.click(tool, on: url) } label: {
                        OverlayToolLabel(tool: tool, slot: slot, scale: controlScale)
                    }
                    .buttonStyle(.plain)
                    .focused($focusedAction, equals: tool.rawValue)
                    .accessibilityLabel(tool.title)
                    .help(tool.title)
                }
            }
            if isActive, let info {
                CaptureInfoLabel(info: info, scale: controlScale)
                    .frame(maxWidth: cardSize.width - 2 * OverlayToolLabel.cornerWidth * controlScale)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 6 * controlScale)
            }
        }
    }

}

/// Lies between the two lower corner buttons.
private struct CaptureInfoLabel: View {
    let info: CaptureInfo
    let scale: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            Text(info.dimensions)
            Text(info.file())
        }
        .font(.system(size: 8 * scale, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(.white)
        .padding(.horizontal, 5 * scale)
        .frame(minHeight: 22 * scale)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6 * scale))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
