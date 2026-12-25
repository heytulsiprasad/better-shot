import AppKit
import ScreenCaptureKit

struct RegionSelection {
    let pointsRect: CGRect  // In global display points (top-left origin, matching SCK coordinates)
    let scaleFactor: CGFloat
    let displayID: CGDirectDisplayID
}

enum RegionSelectionOutcome {
    case region(RegionSelection)
    case window
    case cancelled
}

@MainActor
final class RegionSelectionOverlay {

    private var allowsWindowSelection = true
    private var controlScreen: NSScreen?
    private var onControlSelection: ((RegionSelectionOutcome) -> Void)?

    func beginControlDrag(at point: CGPoint, completion: @escaping (RegionSelectionOutcome) -> Void) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { completion(.cancelled); return }
        controlScreen = screen
        onControlSelection = completion
        allowsWindowSelection = false
        showOverlays()
        selectionViews.first?.beginDrag(at: CGPoint(x: point.x - screen.frame.minX, y: point.y - screen.frame.minY))
    }

    func updateControlDrag(at point: CGPoint, ended: Bool = false) {
        guard let screen = controlScreen else { return }
        let local = CGPoint(x: min(max(point.x - screen.frame.minX, 0), screen.frame.width),
                            y: min(max(point.y - screen.frame.minY, 0), screen.frame.height))
        if ended { selectionViews.first?.endDrag(at: local) }
        else { selectionViews.first?.updateDrag(at: local) }
    }

    func cancelControlDrag() { if controlScreen != nil { finish(.cancelled) } }

    private var overlayWindows: [NSWindow] = []
    private var selectionViews: [SelectionView] = []
    private var continuation: CheckedContinuation<RegionSelectionOutcome, Never>?
    private var previousApp: NSRunningApplication?
    private var frozenFrames: [CGDirectDisplayID: FrozenScreenFrame] = [:]
    private var pictureTask: Task<Void, Never>?

    /// Returns once the app that was frontmost is active again, so captures show its windows as focused.
    func selectRegion(allowsWindowSelection: Bool = true, frozenFrames: [CGDirectDisplayID: FrozenScreenFrame] = [:]) async -> RegionSelectionOutcome {
        self.allowsWindowSelection = allowsWindowSelection
        self.frozenFrames = frozenFrames
        defer { self.frozenFrames = [:] }
        previousApp = NSWorkspace.shared.frontmostApplication.flatMap {
            $0.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : $0
        }
        let outcome = await withCheckedContinuation { cont in
            self.continuation = cont
            showOverlays()
        }
        if let app = previousApp {
            previousApp = nil
            app.activate()
            for _ in 0..<25 where !app.isActive { try? await Task.sleep(for: .milliseconds(20)) }
        }
        return outcome
    }

    private func showOverlays() {
        let crosshair = NSCursor.crosshair
        let capturesOnRelease = controlScreen != nil || AppPreferences.captureRegionOnRelease
        let windowFrames = AppPreferences.snapRegionToWindows ? Self.windowFrames() : nil

        for screen in controlScreen.map({ [$0] }) ?? NSScreen.screens {
            let window = OverlayWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isOpaque = false
            window.backgroundColor = .clear
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
            window.hasShadow = false
            window.ignoresMouseEvents = false
            window.acceptsMouseMovedEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenPrimary]

            let previousRegion = (controlScreen == nil && AppPreferences.preselectPreviousRegion ? AppPreferences.lastRegionRect : nil)
                .flatMap { screen.frame.contains($0) ? RegionGeometry.localRect(global: RegionGeometry.whole($0).intersection(screen.frame), screenFrame: screen.frame) : nil }
            let overlayView = SelectionView(
                screen: screen,
                cursor: crosshair,
                selection: previousRegion,
                capturesOnRelease: capturesOnRelease
            ) { [weak self] rect in
                self?.finishSelection(rect: rect, screen: screen)
            } onCancel: { [weak self] in
                self?.finish(.cancelled)
            } onWindow: { [weak self] in
                if self?.allowsWindowSelection == true { self?.finish(.window) }
            }

            overlayView.onBeginSelection = { [weak self, weak overlayView] in
                self?.selectionViews.forEach { if $0 !== overlayView { $0.clearSelection() } }
            }
            overlayView.peers = { [weak self] in self?.selectionViews ?? [] }
            overlayView.snapping = windowFrames.map { frames in
                RegionSnapping(bounds: CGRect(origin: .zero, size: screen.frame.size),
                               windows: frames.map { RegionGeometry.localRect(global: $0, screenFrame: screen.frame) })
            }
            if let frozenImage = ActiveDisplayResolver.displayID(for: screen).flatMap({ frozenFrames[$0]?.image }) {
                let backdrop = FrozenBackdropView(image: frozenImage, frame: NSRect(origin: .zero, size: screen.frame.size))
                overlayView.frame = backdrop.bounds
                overlayView.autoresizingMask = [.width, .height]
                overlayView.picture = frozenImage
                backdrop.addSubview(overlayView)
                window.contentView = backdrop
            } else {
                window.contentView = overlayView
            }
            if controlScreen != nil { window.orderFrontRegardless() }
            else { window.makeKeyAndOrderFront(nil) }
            overlayWindows.append(window)
            selectionViews.append(overlayView)
        }

        if controlScreen == nil {
            NSApp.activate(ignoringOtherApps: true)
            selectionViews.first(where: \.hasSelection)?.window?.makeKeyAndOrderFront(nil)
        }
        crosshair.push()
        crosshair.set()
        if frozenFrames.isEmpty, AppPreferences.regionMagnifier != .off { takePictures() }
    }

    /// Runs beside the selector, which is already up and never waits for it.
    private func takePictures() {
        let ids = Set(overlayWindows.map { CGWindowID($0.windowNumber) })
        pictureTask = Task { [weak self] in
            guard let pictures = try? await RegionPictures.capture(without: ids), !Task.isCancelled, let self else { return }
            for view in selectionViews { view.picture = ActiveDisplayResolver.displayID(for: view.screen).flatMap { pictures[$0] } }
        }
    }

    /// The normal windows of other apps, front to back, in global AppKit coordinates.
    private static func windowFrames() -> [CGRect] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        return (windows ?? []).compactMap { window in
            guard (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
                  (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != ProcessInfo.processInfo.processIdentifier,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return RegionGeometry.pointsRect(global: frame, primaryHeight: primaryHeight)
        }
    }

    private func finishSelection(rect: CGRect, screen: NSScreen) {
        let globalRect = RegionGeometry.globalRect(local: rect, screenFrame: screen.frame)
        AppPreferences.lastRegionRect = globalRect

        let selection = RegionSelection(
            pointsRect: RegionGeometry.pointsRect(global: globalRect, primaryHeight: CGDisplayBounds(CGMainDisplayID()).height),
            scaleFactor: screen.backingScaleFactor,
            displayID: ActiveDisplayResolver.displayID(for: screen) ?? CGMainDisplayID()
        )
        finish(.region(selection))
    }

    private func finish(_ outcome: RegionSelectionOutcome) {
        pictureTask?.cancel()
        pictureTask = nil
        NSCursor.pop()
        closeOverlays()
        continuation?.resume(returning: outcome)
        continuation = nil
        let callback = onControlSelection
        onControlSelection = nil
        controlScreen = nil
        callback?(outcome)
    }

    private func closeOverlays() {
        for window in overlayWindows {
            window.orderOut(nil)
        }
        overlayWindows.removeAll()
        selectionViews.removeAll()
    }
}

// MARK: - Overlay Window (prevents AppKit cursor resets)

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cursorUpdate(with event: NSEvent) {
        // Swallow cursor updates — we manage the cursor ourselves in SelectionView
    }
}

// MARK: - Frozen Backdrop

private final class FrozenBackdropView: NSView {
    private let image: CGImage

    init(image: CGImage, frame: NSRect) {
        self.image = image
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.contents = image
    }
}

// MARK: - Selection View

final class SelectionView: NSView {
    private var drag: RegionDrag?
    private var mouseLocation: NSPoint?
    private(set) var selection: CGRect?
    private var movesSelection: Bool
    var hasSelection: Bool { selection != nil }
    private var isDragging: Bool { drag != nil }
    private var modifiers: NSEvent.ModifierFlags = []
    /// The keys of the shortcut that opened the selector mean nothing here until they went up once.
    var staleModifiers = NSEvent.modifierFlags
    private var spaceIsDown = false
    var onBeginSelection: () -> Void = {}
    /// The views of all displays. Only the key window hears the keyboard, also when the pointer is elsewhere.
    var peers: () -> [SelectionView] = { [] }
    private var sizeBar: RegionSizeBar?
    /// nil draws and resizes freely.
    var snapping: RegionSnapping?
    /// This display without the selector, for the magnifier.
    var picture: CGImage? { didSet { needsDisplay = true } }
    private let magnifier = AppPreferences.regionMagnifier
    private let crosshairLines = AppPreferences.regionCrosshairLines
    private var trackingArea: NSTrackingArea?
    let screen: NSScreen
    private let crosshairCursor: NSCursor
    private let capturesOnRelease: Bool
    private let onSelect: (CGRect) -> Void
    private let onCancel: () -> Void
    private let onWindow: () -> Void

    init(
        screen: NSScreen,
        cursor: NSCursor,
        selection: CGRect?,
        capturesOnRelease: Bool,
        onSelect: @escaping (CGRect) -> Void,
        onCancel: @escaping () -> Void,
        onWindow: @escaping () -> Void
    ) {
        self.screen = screen
        self.crosshairCursor = cursor
        self.selection = selection
        self.movesSelection = selection == nil
        self.capturesOnRelease = capturesOnRelease
        self.onSelect = onSelect
        self.onCancel = onCancel
        self.onWindow = onWindow
        super.init(frame: screen.frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        updateTrackingAreas()
        if window != nil { refresh() }
    }

    override func updateTrackingAreas() {
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
        super.updateTrackingAreas()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: crosshairCursor)
        crosshairCursor.set()
    }

    override func cursorUpdate(with event: NSEvent) {
        crosshairCursor.set()
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.3).setFill()
        bounds.fill()

        // Below the area, which stays as clear as the picture that it becomes.
        if shows(crosshairLines), selection == nil || isDragging { drawCrosshairLines() }
        if let drag, drag.handle == nil {
            drawSelection(drag.rect)
        } else if let selection {
            drawAdjustableSelection(selection)
        } else if let mouse = mouseLocation, !shows(crosshairLines) {
            drawGuideLines(at: mouse)
        }
        drawLoupe()
    }

    private func shows(_ aid: RegionPointerAid) -> Bool {
        aid == .always || aid == .command && modifiers.contains(.command)
    }

    /// A light and a dark hairline side by side can be seen on every color. The edge of a new area comes between them.
    private func drawCrosshairLines() {
        guard let pointer else { return }
        let hairline = 1 / screen.backingScaleFactor
        for (color, side) in [(NSColor.white, 0), (.black, -hairline)] {
            color.withAlphaComponent(0.8).setFill()
            CGRect(x: pointer.x.rounded() + side, y: bounds.minY, width: hairline, height: bounds.height).fill()
            CGRect(x: bounds.minX, y: pointer.y.rounded() + side, width: bounds.width, height: hairline).fill()
        }
    }

    private func drawLoupe() {
        guard shows(magnifier), let picture, let pointer, !isOverSizeBar(pointer),
              let loupe = RegionLoupe(picture: picture, at: pointer, in: bounds) else { return }
        loupe.draw(in: RegionGeometry.frame(of: RegionLoupe.size, beside: pointer, gap: 20, within: bounds,
                                            clearOf: sizeBar.flatMap { $0.isHidden ? nil : $0.frame }))
    }

    private func drawGuideLines(at point: NSPoint) {
        let lineColor = NSColor.white.withAlphaComponent(0.4)
        lineColor.setStroke()

        let path = NSBezierPath()
        path.lineWidth = 0.5

        // Vertical guide line
        path.move(to: NSPoint(x: point.x, y: bounds.minY))
        path.line(to: NSPoint(x: point.x, y: bounds.maxY))

        // Horizontal guide line
        path.move(to: NSPoint(x: bounds.minX, y: point.y))
        path.line(to: NSPoint(x: bounds.maxX, y: point.y))

        path.stroke()
    }

    private func drawSelection(_ selectionRect: CGRect) {
        guard selectionRect.width > 2, selectionRect.height > 2 else { return }

        NSColor.clear.setFill()
        selectionRect.fill(using: .copy)

        NSColor.white.setStroke()
        let borderPath = NSBezierPath(rect: selectionRect)
        borderPath.lineWidth = 1.5
        borderPath.stroke()

        drawLabel(pixelSize(selectionRect), below: selectionRect)
    }

    private func drawAdjustableSelection(_ rect: CGRect) {
        NSColor.clear.setFill()
        rect.fill(using: .copy)

        NSColor.white.setStroke()
        let borderPath = NSBezierPath(rect: rect)
        borderPath.lineWidth = 1.5
        borderPath.stroke()

        for handle in RegionHandle.allCases where handle != .move {
            let p = handle.point(in: rect)
            let dot = NSBezierPath(ovalIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
            NSColor.white.setFill()
            dot.fill()
            NSColor.black.withAlphaComponent(0.5).setStroke()
            dot.lineWidth = 1
            dot.stroke()
        }

        // The size bar takes the place of the label.
        if capturesOnRelease { drawLabel("\(pixelSize(rect))  ·  \(hint)", below: rect) }
    }

    private var hint: String {
        "↩ to capture  ·  \(movesSelection ? "drag to adjust" : "drag the edges to resize, or draw a new area")  ·  esc"
    }

    private func pixelSize(_ rect: CGRect) -> String {
        "\(pixels(rect.width)) × \(pixels(rect.height))"
    }

    private func pixels(_ points: CGFloat) -> Int { Int(points * screen.backingScaleFactor) }

    private func drawLabel(_ text: String, below rect: CGRect) {
        let label = text as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let labelSize = label.size(withAttributes: attrs)
        let width = labelSize.width + 12
        let height = labelSize.height + 4
        let labelRect = CGRect(
            x: min(max(rect.midX - width / 2, bounds.minX + 8), bounds.maxX - width - 8),
            y: max(rect.minY - height - 4, bounds.minY + 8),
            width: width,
            height: height
        )
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: labelRect, xRadius: 4, yRadius: 4).fill()
        label.draw(at: NSPoint(x: labelRect.minX + 6, y: labelRect.minY + 2), withAttributes: attrs)
    }

    // MARK: - Size and Ratio

    /// Redraws after a change of the area, with the size bar beside it. The bar is away while a new area is drawn,
    /// and there is nothing to adjust when letting go of the mouse captures.
    private func refresh() {
        needsDisplay = true
        guard let selection, !capturesOnRelease, drag == nil || drag?.handle != nil else {
            sizeBar?.isHidden = true
            return
        }
        let bar = sizeBar ?? makeSizeBar()
        sizeBar = bar
        bar.show(width: pixels(selection.width), height: pixels(selection.height), ratio: AppPreferences.regionRatio, hint: hint)
        var room = bounds
        room.size.height -= screen.safeAreaInsets.top
        bar.frame = RegionGeometry.frame(of: bar.fittingSize, for: selection, gap: 10, within: room)
        bar.isHidden = false
        if bar.superview == nil { addSubview(bar) }
    }

    private func makeSizeBar() -> RegionSizeBar {
        let bar = RegionSizeBar()
        bar.onSize = { [weak self] pixels, axis in
            guard let self, var size = selection?.size else { return }
            let points = pixels / screen.backingScaleFactor
            if axis == .x { size.width = points } else { size.height = points }
            resize(to: size, leads: axis)
        }
        bar.onRatio = { [weak self] in self?.choose($0) }
        bar.onKeepRatio = { [weak self] in
            guard let size = self?.selection?.size else { return }
            self?.choose(RegionRatio(width: Int(size.width), height: Int(size.height)))
        }
        bar.onConfirm = { [weak self] in self?.confirm() }
        return bar
    }

    /// Without the bar nobody could see or free a ratio, so it holds only where the bar is.
    private var ratio: CGFloat? { capturesOnRelease ? nil : AppPreferences.regionRatio?.value }

    private func choose(_ ratio: RegionRatio?) {
        AppPreferences.regionRatio = ratio
        if let selection { resize(to: selection.size, leads: .x) }
    }

    private func resize(to size: CGSize, leads: RegionAxis) {
        guard let selection else { return }
        self.selection = RegionGeometry.resized(selection, to: size, leads: leads, ratio: ratio, within: bounds)
        refresh()
    }

    // MARK: - Mouse Events

    func clearSelection() {
        selection = nil
        refresh()
    }

    /// The previous area only resizes from its edges, so a drag inside it can draw a new area.
    private func adjustmentHandle(at point: NSPoint) -> RegionHandle? {
        guard let selection, let handle = RegionAdjustment.handle(at: point, in: selection) else { return nil }
        return handle == .move && !movesSelection ? nil : handle
    }

    private func isOverSizeBar(_ point: NSPoint) -> Bool {
        sizeBar.map { !$0.isHidden && $0.frame.contains(point) } ?? false
    }

    private func updateCursor(at point: NSPoint) {
        if let sizeBar, isOverSizeBar(point) {
            sizeBar.cursor(at: convert(point, to: sizeBar)).set()
            return
        }
        guard let handle = adjustmentHandle(at: point) else {
            crosshairCursor.set()
            return
        }
        Self.cursor(for: handle, dragging: false).set()
    }

    private static func cursor(for handle: RegionHandle, dragging: Bool) -> NSCursor {
        guard #available(macOS 15.0, *) else {
            switch handle {
            case .move: return dragging ? .closedHand : .openHand
            case .top, .bottom: return .resizeUpDown
            case .left, .right: return .resizeLeftRight
            case .topLeft, .topRight, .bottomLeft, .bottomRight: return .crosshair
            }
        }
        let position: NSCursor.FrameResizePosition
        switch handle {
        case .move: return dragging ? .closedHand : .openHand
        case .topLeft: position = .topLeft
        case .top: position = .top
        case .topRight: position = .topRight
        case .right: position = .right
        case .bottomRight: position = .bottomRight
        case .bottom: position = .bottom
        case .bottomLeft: position = .bottomLeft
        case .left: position = .left
        }
        return .frameResize(position: position, directions: .all)
    }

    override func mouseEntered(with event: NSEvent) {
        updateCursor(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        // The key window also hears about moves on the other displays.
        guard NSMouseInRect(loc, bounds, false) else { return }
        mouseLocation = loc
        updateCursor(at: loc)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        guard drag == nil else { return }
        mouseLocation = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        setModifiers(event.modifierFlags)
        beginDrag(at: convert(event.locationInWindow, from: nil), clickCount: event.clickCount)
    }

    func beginDrag(at loc: CGPoint, clickCount: Int = 1) {
        mouseLocation = loc
        if clickCount == 2, let selection, selection.contains(loc) {
            onSelect(selection)
            return
        }
        let handle = adjustmentHandle(at: loc)
        drag = RegionDrag(handle, of: selection, from: loc, within: bounds, ratio: ratio, snapping: snapping, keys: dragKeys)
        (handle.map { Self.cursor(for: $0, dragging: true) } ?? crosshairCursor).set()
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        setModifiers(event.modifierFlags)
        updateDrag(at: convert(event.locationInWindow, from: nil))
    }

    func updateDrag(at loc: CGPoint) {
        guard drag != nil else { return }
        drag?.move(to: loc)
        mouseLocation = drag?.pointer
        showDrag()
    }

    private func showDrag() {
        if let drag, drag.handle != nil { selection = drag.rect } else { crosshairCursor.set() }
        refresh()
    }

    override func mouseUp(with event: NSEvent) {
        setModifiers(event.modifierFlags)
        endDrag(at: convert(event.locationInWindow, from: nil))
    }

    func endDrag(at end: CGPoint) {
        updateDrag(at: end)
        guard let drag else { return }
        self.drag = nil
        spaceIsDown = false
        mouseLocation = NSMouseInRect(end, bounds, false) ? end : nil
        if drag.handle != nil {
            updateCursor(at: end)
        } else if drag.hasArea {
            if capturesOnRelease {
                onSelect(drag.rect)
                return
            }
            onBeginSelection()
            selection = drag.rect
            movesSelection = true
            updateCursor(at: end)
        } else if selection == nil {
            onCancel()
            return
        }
        refresh()
    }

    // MARK: - Keyboard

    private var dragKeys: Set<RegionDrag.Key> {
        var keys: Set<RegionDrag.Key> = spaceIsDown ? [.space] : []
        if modifiers.contains(.shift) { keys.insert(.shift) }
        if modifiers.contains(.option) { keys.insert(.option) }
        if modifiers.contains(.command) { keys.insert(.command) }
        return keys
    }

    private func setModifiers(_ flags: NSEvent.ModifierFlags) {
        staleModifiers.formIntersection(flags)
        let current = flags.subtracting(staleModifiers)
        guard current != modifiers else { return }
        modifiers = current
        drag?.press(dragKeys)
        if isDragging { showDrag() } else { needsDisplay = true }
    }

    private func setSpace(_ isDown: Bool) {
        spaceIsDown = isDown
        drag?.press(dragKeys)
    }

    override func flagsChanged(with event: NSEvent) {
        // A key that goes down now is new. That it went up before can have reached only the app that was in front.
        let key: NSEvent.ModifierFlags = switch event.keyCode {
        case 54, 55: .command
        case 56, 60: .shift
        case 58, 61: .option
        case 59, 62: .control
        default: []
        }
        for view in peers() {
            view.staleModifiers.subtract(event.modifierFlags.intersection(key))
            view.setModifiers(event.modifierFlags)
        }
    }

    override func keyDown(with event: NSEvent) {
        let dragging = peers().first(where: \.isDragging)
        switch event.keyCode {
        case 53:
            onCancel()
        case 49:
            // Space moves the area during a drag. Still held when the drag ends, it must not switch to windows.
            guard !event.isARepeat else { break }
            if let dragging { dragging.setSpace(true) } else { onWindow() }
        case 36, 76:
            confirm()
        case 48:
            if let sizeBar, !sizeBar.isHidden { window?.makeFirstResponder(sizeBar.widthField) }
        case 123...126:
            stepArrow(event, dragging: dragging)
        default:
            break
        }
    }

    /// While ⌘ is held, Escape comes here and not to `keyDown`. macOS 26 keeps ⌘Escape for its Game Overlay,
    /// but ⌘⇧ of the shortcut can still be down.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.keyCode == 53, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        onCancel()
        return true
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { peers().first(where: \.isDragging)?.setSpace(false) }
    }

    private func confirm() {
        // During a drag this is what is drawn now, not the area from before.
        let view = peers().first(where: \.isDragging) ?? self
        let drawn = view.drag.map { $0.handle == nil && !$0.hasArea ? .zero : $0.rect }
        guard let area = drawn ?? view.selection, !area.isEmpty else { return }
        view.onSelect(area)
    }

    /// Arrow keys move the area and resize it with ⌘. Without an area, or while one is drawn, they move the pointer.
    private func stepArrow(_ event: NSEvent, dragging: SelectionView?) {
        let length: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        let (dx, dy): (CGFloat, CGFloat) = switch event.keyCode {
        case 123: (-length, 0)
        case 124: (length, 0)
        case 125: (0, -length)
        default: (0, length)
        }
        guard dragging == nil, let selection else {
            (dragging ?? peers().first { $0.pointer != nil })?.movePointer(dx: dx, dy: dy)
            return
        }
        if event.modifierFlags.contains(.command) {
            resize(to: CGSize(width: selection.width + dx, height: selection.height - dy), leads: dx != 0 ? .x : .y)
        } else {
            self.selection = RegionAdjustment.moved(selection, by: CGSize(width: dx, height: dy), within: bounds)
            refresh()
        }
    }

    /// Where the pointer is on this display, also before it moved for the first time.
    private var pointer: NSPoint? {
        if let mouseLocation { return mouseLocation }
        let point = NSEvent.mouseLocation
        guard NSMouseInRect(point, screen.frame, false) else { return nil }
        return NSPoint(x: point.x - screen.frame.minX, y: point.y - screen.frame.minY)
    }

    /// The system reports no movement for a pointer that a program moves, so the view follows by itself.
    private func movePointer(dx: CGFloat, dy: CGFloat) {
        guard let pointer else { return }
        let point = RegionGeometry.nudged(pointer, dx: dx, dy: dy, within: bounds)
        CGWarpMouseCursorPosition(CGPoint(x: screen.frame.minX + point.x,
                                          y: CGDisplayBounds(CGMainDisplayID()).height - screen.frame.minY - point.y))
        // Without this the mouse stays frozen for a moment after the jump.
        CGAssociateMouseAndMouseCursorPosition(1)
        mouseLocation = point
        if isDragging {
            drag?.nudge(dx: dx, dy: dy, pointer: point)
            showDrag()
        } else {
            updateCursor(at: point)
            needsDisplay = true
        }
    }
}
