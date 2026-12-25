import AppKit
import ScreenCaptureKit

/// Hides desktop icons and widgets behind a picture of the wallpaper. Finder and its settings stay untouched,
/// so nothing has to be put back if BetterShot quits.
@MainActor
final class DesktopCover {
    static let shared = DesktopCover()

    /// Everyone who wants the desktop clean. The cover goes when the last one is done.
    enum Reason { case user, capture, recording }

    /// Runs when other windows than before cover the desktop.
    var onChange: (() async -> Void)?

    private var reasons: Set<Reason> = []
    /// One for each display. A running recording knows them by their number, so they stay as long as their display.
    private var windows: [CGDirectDisplayID: NSWindow] = [:]
    /// Every caller waits for the same one.
    private var update: Task<Void, Never>?
    private var isOutdated = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private init() {}

    func isShown(for reason: Reason) -> Bool { reasons.contains(reason) }

    /// Unlike BetterShot's other windows, the cover belongs in captures. A filter that leaves
    /// BetterShot out has to name these windows as exceptions.
    var windowIDs: Set<CGWindowID> { Set(windows.values.map { CGWindowID($0.windowNumber) }) }

    /// Returns once the cover is on screen, so a capture can start right away.
    func show(for reason: Reason) async {
        let isFirst = reasons.isEmpty
        reasons.insert(reason)
        if isFirst {
            observe()
            refresh()
        }
        await update?.value
    }

    func hide(for reason: Reason) {
        guard reasons.remove(reason) != nil, reasons.isEmpty else { return }
        observers.forEach { $0.removeObserver($1) }
        observers.removeAll()
        windows.values.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    private func observe() {
        // Displays come and go, and each Space can have its own wallpaper.
        for (center, name) in [(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
                               (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in DesktopCover.shared.refresh() }
            }))
        }
    }

    /// A change during an update makes that one run again.
    private func refresh() {
        isOutdated = true
        guard update == nil else { return }
        update = Task {
            while isOutdated, !reasons.isEmpty {
                isOutdated = false
                await rebuild()
            }
            update = nil
        }
    }

    private func rebuild() async {
        let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        var pictures: [CGDirectDisplayID: CGImage] = [:]
        for screen in NSScreen.screens {
            guard let displayID = ActiveDisplayResolver.displayID(for: screen) else { continue }
            pictures[displayID] = await Self.wallpaper(of: screen, in: content)
        }
        // The last one may have finished while the pictures were taken. Then the desktop stays as it is.
        guard !reasons.isEmpty else { return }
        let previousIDs = windowIDs
        var remaining = windows
        windows = [:]
        for screen in NSScreen.screens {
            guard let displayID = ActiveDisplayResolver.displayID(for: screen) else { continue }
            let window = remaining.removeValue(forKey: displayID) ?? Self.makeWindow(on: screen)
            window.setFrame(screen.frame, display: true)
            if let picture = pictures[displayID] { window.contentView?.layer?.contents = picture }
            window.orderFrontRegardless()
            windows[displayID] = window
        }
        remaining.values.forEach { $0.orderOut(nil) }
        CATransaction.flush()
        try? await Task.sleep(for: .milliseconds(80))
        if windowIDs != previousIDs { await onChange?() }
    }

    /// A picture of what the desktop shows now, which also covers dynamic, video, and per-Space
    /// wallpapers. The wallpaper's file is the fallback.
    static func wallpaper(of screen: NSScreen, in content: SCShareableContent?) async -> CGImage? {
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

    private static func makeWindow(on screen: NSScreen) -> NSWindow {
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
        view.layer?.contentsGravity = .resizeAspectFill
        window.contentView = view
        return window
    }
}
