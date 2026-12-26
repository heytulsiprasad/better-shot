import AppKit
import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

enum PinnedMedia {
    case image(NSImage)
    case video(player: AVQueuePlayer, looper: AVPlayerLooper, size: CGSize)

    /// A picture as large as it was on its screen. `screenScale` counts for one that does not state its resolution.
    static func picture(_ data: Data, of url: URL, screenScale: CGFloat) -> Self? {
        guard let image = NSImage(data: data) else { return nil }
        let pixels = Self.image(image).pixelSize, scale = ScreenshotFileActions.pixelsPerPoint(of: url, otherwise: screenScale)
        image.size = CGSize(width: pixels.width / scale, height: pixels.height / scale)
        return .image(image)
    }

    var size: CGSize {
        switch self {
        case .image(let image): image.size
        case .video(_, _, let size): size
        }
    }

    var pixelSize: CGSize {
        guard case .image(let image) = self, let picture = image.representations.first, picture.pixelsWide > 0 else { return size }
        return CGSize(width: picture.pixelsWide, height: picture.pixelsHigh)
    }
}

// MARK: - PinnedScreenshotController

/// Manages multiple pinned screenshot floating windows.
@MainActor
final class PinnedScreenshotController {
    static let shared = PinnedScreenshotController()
    private var panels: [PinPanel] = []
    private(set) var isHidden = false

    private init() {
        // A display can go away and leave its pins where nobody can see them.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Self.shared.panels.forEach { $0.comeBackToScreen() } }
        }
    }

    var pins: [Pin] { panels.map { $0.pin } }
    var hasPinnedWindows: Bool { !panels.isEmpty }
    var hasLockedPins: Bool { pins.contains { $0.isLocked } }
    /// The files of the pinned captures, for whoever clears old files away.
    var pinnedURLs: [URL] { pins.map { $0.captureURL } }

    /// Creates a new borderless, always-on-top floating panel showing the capture at `url`.
    func pin(url: URL, on preferredScreen: NSScreen? = nil) {
        let isVideo = UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true
        guard isVideo else {
            let scale = (preferredScreen ?? NSScreen.main)?.backingScaleFactor ?? 1
            if let data = try? Data(contentsOf: url), let picture = PinnedMedia.picture(data, of: url, screenScale: scale) {
                show(Pin(picture, url: url, data: data), on: preferredScreen)
            }
            return
        }
        Task { @MainActor in
            guard let media = await Self.loadVideo(url) else { return }
            show(Pin(media, url: url), on: preferredScreen)
        }
    }

    private static func loadVideo(_ url: URL) async -> PinnedMedia? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (naturalSize, transform) = try? await track.load(.naturalSize, .preferredTransform) else {
            return nil
        }
        let rotated = naturalSize.applying(transform)
        let size = CGSize(width: abs(rotated.width), height: abs(rotated.height))
        guard size.width > 0, size.height > 0 else { return nil }
        let player = AVQueuePlayer()
        player.isMuted = true
        let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset))
        player.play()
        return .video(player: player, looper: looper, size: size)
    }

    private func show(_ pin: Pin, on preferredScreen: NSScreen?) {
        if isHidden { toggleHidden() }
        let panel = PinPanel(pin: pin)
        if let screen = preferredScreen ?? NSScreen.main {
            let sf = screen.visibleFrame
            let x = sf.midX - panel.frame.width / 2 + CGFloat(panels.count) * 20
            let y = sf.midY - panel.frame.height / 2 - CGFloat(panels.count) * 20
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        panels.append(panel)
        panel.orderFront(nil)
    }

    func close(_ pin: Pin) {
        guard let index = panels.firstIndex(where: { $0.pin === pin }) else { return }
        panels.remove(at: index).setVisible(false)
    }

    /// Closes all pinned panels.
    func unpinAll() {
        panels.forEach { $0.setVisible(false) }
        panels.removeAll()
        isHidden = false
    }

    /// Puts every pin away, or brings all of them back.
    func toggleHidden() {
        guard hasPinnedWindows else { return }
        isHidden.toggle()
        panels.forEach { $0.setVisible(!isHidden) }
    }

    func unlockAll() {
        pins.forEach { $0.setLocked(false) }
    }
}

// MARK: - Pin

/// One pinned capture and everything its menu can do with it.
@MainActor
@Observable
final class Pin {
    let media: PinnedMedia
    /// The picture as it was pinned. The capture can be edited, saved elsewhere, or deleted later. A video has none.
    private let data: Data?
    private let url: URL
    private let recordID: UUID?
    let name: String

    var opacity: CGFloat = 1
    private(set) var isLocked = false
    fileprivate(set) var isFocused = false
    @ObservationIgnored private var scale: CGFloat = 1
    @ObservationIgnored fileprivate weak var panel: PinPanel?

    init(_ media: PinnedMedia, url: URL, data: Data? = nil) {
        self.media = media
        self.data = data
        self.url = url
        recordID = HistoryStore.shared.record(matching: url)?.id
        name = ScreenshotFileActions.captureFileName(for: url, extension: url.pathExtension)
    }

    var isVideo: Bool { data == nil }

    /// The footage of an edited recording would show what was cut away, so its pin waits for the film.
    var canDrag: Bool { !isVideo || RecordingDeliverable.draggableFile(for: url) != nil }

    /// Where the capture is now. Saving and editing move it to another file.
    var captureURL: URL {
        HistoryStore.shared.records.first { $0.id == recordID }.map { HistoryStore.shared.displayURLForRecord($0) } ?? url
    }

    /// A file for another app: what the pin shows, with the name of the capture.
    func file() throws -> URL {
        guard let data else {
            guard let film = RecordingDeliverable.draggableFile(for: url) else { throw CocoaError(.fileNoSuchFile) }
            return try ScreenshotFileActions.captureNamedFile(for: film, of: url)
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("BetterShot-Pin", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try data.write(to: file)
        return file
    }

    func copy() {
        run("Copy Failed") { [self] in
            if isVideo { try VideoFileActions.copyToClipboard(from: await RecordingDeliverable.fileForOtherApps(of: url)) }
            else { try ScreenshotFileActions.copyImageToClipboard(from: file()) }
            ToastWindow.shared.show(title: "Copied", message: "\(isVideo ? "Recording" : "Screenshot") copied to clipboard",
                systemIcon: "doc.on.doc", on: panel?.screen)
        }
    }

    func saveAs() {
        let panel = ScreenshotFileActions.savePanel(for: isVideo ? url : URL(fileURLWithPath: name))
        run("Couldn’t save capture") { [self] in _ = try await ScreenshotFileActions.save(isVideo ? url : file(), with: panel) }
    }

    func recognizeText() {
        ToastWindow.shared.show(title: "Recognizing text…", message: "This can take a moment.",
            systemIcon: "doc.text.viewfinder", duration: 120, on: panel?.screen)
        run("Couldn’t recognize text") { [self] in
            CaptureOrchestrator.shared.completeTextCapture(try await ImageTextRecognizer.recognizeContent(at: file()), action: .ocr)
        }
    }

    func openEditor() {
        withCapture { PreviewPanelPresenter.shared.openEditor(for: $0) }
    }

    func revealInFinder() {
        withCapture { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    }

    private func withCapture(_ action: (URL) -> Void) {
        let file = captureURL
        guard FileManager.default.fileExists(atPath: file.path) else {
            ToastWindow.shared.show(isError: true, title: "Capture unavailable", message: "This file has been moved or deleted.",
                systemIcon: "exclamationmark.triangle", on: panel?.screen)
            return
        }
        action(file)
    }

    private func run(_ failure: String, _ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await work() }
            catch { PreviewOverlay.shared.showFailure(failure, error, on: panel?.screen) }
        }
    }

    // MARK: Window

    /// The size that shows every pixel of the capture.
    private var actualSize: CGSize {
        let pixelsPerPoint = panel?.backingScaleFactor ?? 1
        return CGSize(width: media.pixelSize.width / pixelsPerPoint, height: media.pixelSize.height / pixelsPerPoint)
    }

    func showActualSize() {
        scale = actualSize.width / PinGeometry.firstSize(of: media.size).width
        resize(to: actualSize)
    }

    func scroll(by delta: CGFloat, changesOpacity: Bool) {
        if changesOpacity {
            opacity = PinGeometry.opacity(opacity, scrolledBy: delta)
            return
        }
        let firstSize = PinGeometry.firstSize(of: media.size)
        scale = PinGeometry.scale(scale, scrolledBy: delta, actual: actualSize.width / firstSize.width)
        resize(to: CGSize(width: firstSize.width * scale, height: firstSize.height * scale))
    }

    private func resize(to size: CGSize) {
        guard let panel else { return }
        panel.setFrame(PinGeometry.anchoredFrame(panel.frame, resizedTo: size), display: true, animate: false)
        updateShadow()
    }

    /// A see-through pin has no shadow, because it would show through.
    func updateShadow() {
        panel?.hasShadow = AppPreferences.pinShadow && opacity == 1
        panel?.invalidateShadow()
    }

    /// A locked pin lets every click through, so it cannot unlock itself.
    func setLocked(_ locked: Bool) {
        guard locked != isLocked else { return }
        isLocked = locked
        panel?.ignoresMouseEvents = locked
        guard locked else { return }
        panel?.returnKeyboard()
        ToastWindow.shared.show(title: "Pin locked", message: "Clicks go through it. \(Self.wayBack)",
            systemIcon: "lock.fill", duration: 5, on: panel?.screen)
    }

    private static var wayBack: String {
        if let shortcut = ShortcutService.shared.effectiveShortcut(for: .unlockPins) {
            return "Press \(shortcut.displayString) to unlock it."
        }
        return AppPreferences.visibility().menuBar ? "To unlock it, choose Unlock Pins in the menu bar."
            : "To unlock it, give Unlock Pins a shortcut in Settings."
    }
}

// MARK: - PinPanel

/// The window of a pin: scroll and middle click anywhere on it, arrow keys once a click gave it the keyboard.
private final class PinPanel: NSPanel {
    let pin: Pin
    /// Only a click takes the keyboard. Moving a pin leaves it with the app in front.
    private var takesKeyboard = false
    private var scrollsOpacity = false
    override var canBecomeKey: Bool { takesKeyboard }

    init(pin: Pin) {
        self.pin = pin
        super.init(
            contentRect: NSRect(origin: .zero, size: PinGeometry.firstSize(of: pin.media.size)),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        identifier = NSUserInterfaceItemIdentifier("BetterShot.Pin")
        title = pin.name
        isOpaque = false
        backgroundColor = .clear
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        let hostingView = NSHostingView(rootView: PinnedScreenshotView(pin: pin))
        // The panel sets the size, and the view fills it.
        hostingView.sizingOptions = []
        contentView = hostingView
        pin.panel = self
        pin.updateShadow()
    }

    func setVisible(_ visible: Bool) {
        if case .video(let player, _, _) = pin.media { visible ? player.play() : player.pause() }
        if visible { comeBackToScreen() }
        visible ? orderFront(nil) : orderOut(nil)
    }

    private static func isOnScreen(_ frame: NSRect) -> Bool { NSScreen.screens.contains { $0.frame.intersects(frame) } }

    func comeBackToScreen() {
        guard !Self.isOnScreen(frame), let place = NSScreen.main?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: place.midX - frame.width / 2, y: place.midY - frame.height / 2))
    }

    /// Ordering a panel out is the only way to give the keyboard back to the app in front.
    func returnKeyboard() {
        guard isKeyWindow else { return }
        orderOut(nil)
        orderFront(nil)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .scrollWheel:
            // The momentum after a gesture goes on with what the fingers did, also when ⌥ is up by then.
            if event.momentumPhase.isEmpty { scrollsOpacity = event.modifierFlags.contains(.option) }
            pin.scroll(by: event.deltaY, changesOpacity: scrollsOpacity)
        case .otherMouseDown where event.buttonNumber == 2:
            PinnedScreenshotController.shared.close(pin)
        case .keyDown where event.modifierFlags.isDisjoint(with: [.command, .control, .option]):
            let escape: UInt16 = 53
            if let step = PinGeometry.step(keyCode: event.keyCode, isLarge: event.modifierFlags.contains(.shift)) {
                let next = frame.offsetBy(dx: step.dx, dy: step.dy)
                if Self.isOnScreen(next) { setFrameOrigin(next.origin) }
            } else if event.keyCode == escape {
                returnKeyboard()
            } else {
                super.sendEvent(event)
            }
        case .leftMouseDown where !event.modifierFlags.contains(.control):
            takeKeyboardAfterClick()
            super.sendEvent(event)
        default:
            super.sendEvent(event)
        }
    }

    /// AppKit keeps the mouse-up of a window drag to itself, so this waits for the button.
    private func takeKeyboardAfterClick() {
        let start = NSEvent.mouseLocation
        Task {
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(20)) }
            let end = NSEvent.mouseLocation
            guard isVisible, !pin.isLocked, hypot(end.x - start.x, end.y - start.y) < 3 else { return }
            takesKeyboard = true
            makeKey()
        }
    }

    override func becomeKey() {
        super.becomeKey()
        pin.isFocused = true
    }

    override func resignKey() {
        super.resignKey()
        takesKeyboard = false
        pin.isFocused = false
    }
}

// MARK: - PinnedScreenshotView

/// SwiftUI content view for a single pinned screenshot panel.
struct PinnedScreenshotView: View {
    let pin: Pin

    @State private var isHovered: Bool
    @AppStorage(AppPreferences.pinRoundedCornersKey) private var hasRoundedCorners = true
    @AppStorage(AppPreferences.pinShadowKey) private var hasShadow = false
    @AppStorage(AppPreferences.pinBorderKey) private var hasBorder = false

    /// `isHovered` is for pictures of a pin in use. A live one finds it out by itself.
    init(pin: Pin, isHovered: Bool = false) {
        self.pin = pin
        _isHovered = State(initialValue: isHovered)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: hasRoundedCorners ? 8 : 0, style: .continuous)
    }

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .overlay { mediaView }
            .clipShape(shape)
            .overlay { if hasBorder { shape.strokeBorder(.gray.opacity(0.8), lineWidth: 1) } }
            .opacity(pin.opacity)
            .overlay { if pin.isFocused { shape.strokeBorder(Color.accentColor, lineWidth: 2) } }
            // The controls keep their full strength on a see-through pin.
            .overlay(alignment: .topTrailing) {
                if isHovered, !pin.isLocked {
                    Button("Close", systemImage: "xmark.circle.fill") { PinnedScreenshotController.shared.close(pin) }
                        .labelStyle(.iconOnly)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                        .font(.system(size: 18))
                        .buttonStyle(.plain)
                        .padding(4)
                        .help("Close")
                        .transition(.opacity.animation(.easeInOut(duration: 0.15)))
                }
            }
            .overlay(alignment: .topLeading) {
                if pin.isLocked {
                    mark("lock.fill").accessibilityLabel("Locked")
                } else if isHovered, pin.canDrag {
                    mark("arrow.up.doc.fill")
                        .overlay { PinDragHandle(pin: pin) }
                        .accessibilityLabel("Drag as file")
                        .help("Drag the file into another app")
                        .transition(.opacity.animation(.easeInOut(duration: 0.15)))
                }
            }
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.15)) {
                    isHovered = hovering
                }
            }
            // A locked pin does not hear that the pointer left.
            .onChange(of: pin.isLocked) { isHovered = false }
            .onChange(of: [hasShadow, hasRoundedCorners, pin.opacity == 1]) { pin.updateShadow() }
            .contextMenu { PinMenu(pin: pin) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Pinned capture \(pin.name)")
    }

    @ViewBuilder
    private var mediaView: some View {
        switch pin.media {
        case .image(let image):
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        case .video(let player, _, _):
            PassthroughPlayerView(player: player)
        }
    }

    private func mark(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 18, height: 18)
            .background(.black.opacity(0.6), in: Circle())
            .padding(4)
    }
}

/// The right-click menu of a pin.
struct PinMenu: View {
    let pin: Pin

    var body: some View {
        Group {
            Button("Copy") { pin.copy() }
            Button("Save As…") { pin.saveAs() }
            Button(pin.isVideo ? "Edit" : "Annotate") { pin.openEditor() }
            if !pin.isVideo { Button("Recognize Text") { pin.recognizeText() } }
        }
        Divider()
        Group {
            Menu("Opacity") {
                ForEach([100, 80, 60, 40, 20], id: \.self) { percent in
                    Toggle("\(percent) %", isOn: Binding(
                        get: { Int((pin.opacity * 100).rounded()) == percent },
                        set: { _ in pin.opacity = CGFloat(percent) / 100 }
                    ))
                }
            }
            Button("Actual Size") { pin.showActualSize() }
            Button("Lock") { pin.setLocked(true) }
        }
        Divider()
        Group {
            Button("Show in Finder") { pin.revealInFinder() }
            Button("Close") { PinnedScreenshotController.shared.close(pin) }
            Button("Close All") { PinnedScreenshotController.shared.unpinAll() }
        }
    }
}

// MARK: - Drag handle

/// Starts a file drag where the rest of the pin moves the window.
private struct PinDragHandle: NSViewRepresentable {
    let pin: Pin

    func makeNSView(context: Context) -> PinDragHandleView { PinDragHandleView() }

    func updateNSView(_ nsView: PinDragHandleView, context: Context) { nsView.pin = pin }
}

private final class PinDragHandleView: NSView, NSDraggingSource {
    var pin: Pin?

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard let file = try? pin?.file() else { return }
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(bounds.insetBy(dx: -16, dy: -16), contents: NSWorkspace.shared.icon(forFile: file.path))
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}

// MARK: - Video surface

/// Draws the looping player while staying invisible to hit-testing, so hover,
/// scroll-zoom, drag-to-move and the context menu keep working like the image pin.
private struct PassthroughPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = _PassthroughAVPlayerView()
        view.player = player
        view.controlsStyle = .none
        view.videoGravity = .resizeAspectFill
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        nsView.player = player
    }
}

private final class _PassthroughAVPlayerView: AVPlayerView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
