import AppKit
import ScreenCaptureKit

/// Hides desktop icons and widgets behind a picture of the wallpaper. Finder and its settings stay untouched,
/// so nothing has to be put back if BetterShot quits.
@MainActor
final class DesktopCover {
    static let shared = DesktopCover()

    /// Everyone who wants the desktop clean. The cover goes when the last one is done.
    enum Reason { case user, capture, recording }

    private var reasons: Set<Reason> = []
    private var windows: [NSWindow] = []
    private var generation = 0
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private init() {}

    func isShown(for reason: Reason) -> Bool { reasons.contains(reason) }

    /// Unlike BetterShot's other windows, the cover belongs in captures. A filter that leaves
    /// BetterShot out has to name these windows as exceptions.
    var windowIDs: Set<CGWindowID> { Set(windows.map { CGWindowID($0.windowNumber) }) }

    /// Returns once the cover is on screen, so a capture can start right away.
    func show(for reason: Reason) async {
        let isFirst = reasons.isEmpty
        reasons.insert(reason)
        guard isFirst else { return }
        observe()
        await rebuild()
    }

    func hide(for reason: Reason) {
        guard reasons.remove(reason) != nil, reasons.isEmpty else { return }
        generation += 1
        observers.forEach { $0.removeObserver($1) }
        observers.removeAll()
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    private func observe() {
        // Displays come and go, and each Space can have its own wallpaper.
        for (center, name) in [(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in await DesktopCover.shared.rebuild() }
            }))
        }
    }

    private func rebuild() async {
        generation += 1
        let current = generation
        let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let screens = NSScreen.screens
        var pictures: [CGImage?] = []
        for screen in screens {
            pictures.append(await Self.wallpaper(of: screen, in: content))
        }
        // A newer rebuild or a hide may have overtaken the wallpaper pictures.
        guard current == generation else { return }
        if windows.map(\.frame) == screens.map(\.frame) {
            // A running recording knows these windows by their number, so they stay when only the Space changed.
            for (window, picture) in zip(windows, pictures) { window.contentView?.layer?.contents = picture }
        } else {
            let covers = zip(screens, pictures).map { Self.makeWindow(on: $0, showing: $1) }
            covers.forEach { $0.orderFrontRegardless() }
            windows.forEach { $0.orderOut(nil) }
            windows = covers
        }
        CATransaction.flush()
        try? await Task.sleep(for: .milliseconds(80))
    }

    /// A picture of what the desktop shows now, which also covers dynamic, video, and per-Space
    /// wallpapers. The wallpaper's file is the fallback.
    private static func wallpaper(of screen: NSScreen, in content: SCShareableContent?) async -> CGImage? {
        let bounds = ActiveDisplayResolver.displayID(for: screen).map(CGDisplayBounds) ?? .null
        // macOS 27 keeps the wallpaper one level below the desktop level; the plain backstop sits lower still.
        let desktop = content?.windows.first {
            abs($0.windowLayer - Int(CGWindowLevelForKey(.desktopWindow))) <= 1 && $0.frame == bounds
        }
        if let desktop {
            let configuration = SCStreamConfiguration()
            configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
            configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
            configuration.showsCursor = false
            if let image = try? await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: desktop), configuration: configuration) { return image }
        }
        return NSWorkspace.shared.desktopImageURL(for: screen).flatMap(NSImage.init(contentsOf:))?
            .cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private static func makeWindow(on screen: NSScreen, showing image: CGImage?) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Above the desktop icons and the widgets, which sit two levels higher, and below every normal window.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 10)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.animationBehavior = .none
        window.backgroundColor = .black
        let view = NSView()
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.contentsGravity = .resizeAspectFill
        window.contentView = view
        return window
    }
}
