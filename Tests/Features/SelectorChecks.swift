import AppKit
import SwiftUI
@testable import BetterShot

/// Region selector and scrolling capture.
@MainActor
func checkSelector(image: CGImage, source: URL, directory: URL) async throws {
    AppPreferences.resetRegionSelector()
    let pointer = CGEvent(source: nil)?.location
    defer {
        AppPreferences.resetRegionSelector()
        if let pointer { CGWarpMouseCursorPosition(pointer) }
    }
    let page = widePage()
    try snapshotSelector(over: page)
    checkSelectorKeys()
    checkSelectorSizeBar()
    checkSelectorMagnifier()
    checkSelectorCrosshairLines()
    try checkSidewaysPreview(page: page)
    checkScrollEvents()
    try await checkScrollDirections(page: page)
    precondition(failures == 0, "\(failures) checks of the selector or scrolling capture failed")
    print("PASS region selector keys, size fields, ratio, snapping, magnifier, and crosshair lines")
    print("PASS sideways and downward scrolling capture, scroll events, and preview placement")
}

/// The machine that runs these is slow, so one run reports every failure and not only the first.
@MainActor
private var failures = 0

@MainActor
private func expect(_ condition: Bool, _ message: @autoclosure () -> String = "", line: UInt = #line) {
    if condition { return }
    failures += 1
    print("FAIL SelectorChecks.swift:\(line) \(message())")
}

// MARK: - Selector

/// The production selector in a window that stays hidden, driven with made-up events.
@MainActor
private final class SelectorRig {
    static let size = CGSize(width: 900, height: 600)
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: SelectorRig.size), styleMask: .borderless, backing: .buffered, defer: false)
    private(set) var view: SelectionView!
    private(set) var captured: CGRect?
    private(set) var isCancelled = false
    private(set) var wantsWindow = false

    init(selection: CGRect? = nil, capturesOnRelease: Bool = false, scheme: ColorScheme = .light) {
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        view = SelectionView(screen: NSScreen.main!, cursor: .crosshair, selection: selection, capturesOnRelease: capturesOnRelease,
            onSelect: { [weak self] in self?.captured = $0 },
            onCancel: { [weak self] in self?.isCancelled = true },
            onWindow: { [weak self] in self?.wantsWindow = true })
        view.frame = CGRect(origin: .zero, size: Self.size)
        view.peers = { [weak self] in self.map { [$0.view] } ?? [] }
        window.contentView = view
        // A key that is down on this Mac must not count as one of the shortcut that opened the selector.
        key(55, type: .flagsChanged)
    }

    /// nil while it is hidden.
    var bar: RegionSizeBar? { view.subviews.compactMap { $0 as? RegionSizeBar }.first { !$0.isHidden } }

    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        default: view.mouseMoved(with: event)
        }
    }

    func drag(from start: CGPoint, to end: CGPoint, _ flags: NSEvent.ModifierFlags = []) {
        mouse(.leftMouseDown, start.x, start.y, flags)
        mouse(.leftMouseDragged, end.x, end.y, flags)
        mouse(.leftMouseUp, end.x, end.y, flags)
    }

    func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .keyDown) {
        let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: code)!
        switch type {
        case .keyDown:
            // With ⌘, AppKit sends Escape only as a key equivalent.
            if code == Key.escape, flags.contains(.command) { _ = view.performKeyEquivalent(with: event) } else { view.keyDown(with: event) }
        case .keyUp: view.keyUp(with: event)
        default: view.flagsChanged(with: event)
        }
    }

    /// Types into a field of the size bar and ends with a key such as Return.
    func enter(_ text: String, into field: NSTextField, then command: Selector) {
        window.makeFirstResponder(field)
        let editor = field.currentEditor() as! NSTextView
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.doCommand(by: command)
        expect(window.firstResponder === view, "Return and Escape must give the keyboard back to the selector")
    }

    func choose(_ title: String) {
        let button = bar!.ratioButton
        button.selectItem(withTitle: title)
        button.sendAction(button.action, to: button.target)
    }
}

private enum Key {
    static let space: UInt16 = 49, escape: UInt16 = 53, enter: UInt16 = 36, tab: UInt16 = 48
    static let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126
}

@MainActor
private func checkSelectorKeys() {
    var rig = SelectorRig()
    rig.mouse(.leftMouseDown, 100, 500)
    rig.mouse(.leftMouseDragged, 300, 400)
    rig.key(Key.space)
    rig.mouse(.leftMouseDragged, 350, 350)
    rig.key(Key.space, type: .keyUp)
    rig.mouse(.leftMouseDragged, 400, 300)
    rig.mouse(.leftMouseUp, 400, 300)
    expect(rig.view.selection == CGRect(x: 150, y: 300, width: 250, height: 150),
        "Space must move the area during a drag, and letting go must resize it from there")
    expect(!rig.wantsWindow, "Space during a drag must not switch to window selection")

    rig = SelectorRig()
    rig.drag(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 500, y: 250), .option)
    expect(rig.view.selection == CGRect(x: 300, y: 250, width: 200, height: 100), "Option must grow the area from where the drag began")

    rig = SelectorRig(selection: CGRect(x: 200, y: 200, width: 300, height: 200))
    rig.drag(from: CGPoint(x: 500, y: 200), to: CGPoint(x: 560, y: 190), .shift)
    expect(rig.view.selection == CGRect(x: 200, y: 200, width: 360, height: 200), "Shift must keep to the axis that moved most")

    rig = SelectorRig(selection: CGRect(x: 200, y: 200, width: 300, height: 200))
    rig.key(Key.right)
    rig.key(Key.up, .shift)
    expect(rig.view.selection == CGRect(x: 201, y: 210, width: 300, height: 200), "Arrow keys must move the area by 1 point, or 10 with Shift")
    rig.key(Key.right, .command)
    rig.key(Key.down, [.command, .shift])
    expect(rig.view.selection == CGRect(x: 201, y: 200, width: 301, height: 210),
        "Command must resize from the lower right corner, got \(String(describing: rig.view.selection))")
    rig.key(Key.enter)
    expect(rig.captured == rig.view.selection && !rig.isCancelled, "Return must capture the area")

    rig = SelectorRig(selection: CGRect(x: 600, y: 100, width: 100, height: 80))
    rig.mouse(.leftMouseDown, 100, 500)
    rig.key(Key.enter)
    expect(rig.captured == nil, "Return at the start of a drag must not capture the area from before")
    rig.mouse(.leftMouseDragged, 300, 400)
    rig.key(Key.enter)
    expect(rig.captured == CGRect(x: 100, y: 400, width: 200, height: 100), "Return during a drag must capture what is drawn, not \(String(describing: rig.captured))")

    rig = SelectorRig()
    rig.mouse(.leftMouseDown, 100, 500)
    rig.mouse(.leftMouseDragged, 300, 400)
    rig.key(Key.right)
    rig.key(Key.down, .shift)
    rig.mouse(.leftMouseUp, 301, 390)
    expect(rig.view.selection == CGRect(x: 100, y: 390, width: 201, height: 110), "Arrow keys must refine a drag in progress")

    rig = SelectorRig()
    rig.mouse(.mouseMoved, 100, 100)
    rig.key(Key.right, .shift)
    let pointer = NSEvent.mouseLocation
    let screen = NSScreen.main!.frame
    expect(abs(pointer.x - screen.minX - 110) <= 1 && abs(pointer.y - screen.minY - 100) <= 1,
        "Without an area, arrow keys must move the pointer; it is at \(pointer)")
    rig.key(Key.space)
    expect(rig.wantsWindow && !rig.isCancelled, "Space without a drag must switch to window selection")
    for flags in [[], NSEvent.ModifierFlags.command] {
        rig = SelectorRig()
        rig.key(Key.escape, flags)
        expect(rig.isCancelled, "Escape must cancel, also while ⌘ is held for the magnifier")
    }

    rig = SelectorRig()
    rig.view.snapping = RegionSnapping(bounds: rig.view.bounds, windows: [CGRect(x: 200, y: 200, width: 300, height: 200)])
    rig.drag(from: CGPoint(x: 204, y: 396), to: CGPoint(x: 497, y: 203))
    expect(rig.view.selection == CGRect(x: 200, y: 200, width: 300, height: 200), "Edges must snap to a window")
    rig.view.clearSelection()
    rig.drag(from: CGPoint(x: 204, y: 396), to: CGPoint(x: 497, y: 203), .command)
    expect(rig.view.selection == CGRect(x: 204, y: 203, width: 293, height: 193), "Command must turn snapping off")
}

@MainActor
private func checkSelectorSizeBar() {
    let scale = NSScreen.main!.backingScaleFactor
    let newline = #selector(NSResponder.insertNewline(_:)), cancel = #selector(NSResponder.cancelOperation(_:))
    var rig = SelectorRig()
    rig.mouse(.leftMouseDown, 100, 500)
    rig.mouse(.leftMouseDragged, 300, 400)
    expect(rig.bar == nil, "The size bar must stay away while an area is drawn")
    rig.mouse(.leftMouseUp, 300, 400)
    guard let bar = rig.bar, let drawn = rig.view.selection else { preconditionFailure("A drawn area must bring the size bar up") }
    expect(drawn == CGRect(x: 100, y: 400, width: 200, height: 100))
    expect(bar.widthField.stringValue == "\(Int(200 * scale))" && bar.heightField.stringValue == "\(Int(100 * scale))",
        "The fields must show pixels")
    expect(!bar.frame.intersects(drawn) && rig.view.bounds.contains(bar.frame))
    bar.layoutSubtreeIfNeeded()
    let content = bar.subviews.first { $0 is NSStackView }!.frame
    expect(bar.bounds.insetBy(dx: 12, dy: 8).insetBy(dx: -0.5, dy: -0.5).contains(content), "The controls need a margin, \(content) in \(bar.bounds)")

    rig.key(Key.tab)
    expect(bar.widthField.currentEditor() != nil, "Tab must reach the width field")
    rig.enter("401", into: bar.widthField, then: newline)
    let width = (401 / scale).rounded()
    expect(rig.view.selection == CGRect(x: 100, y: 400, width: width, height: 100), "A typed width must keep the upper left corner")
    expect(bar.widthField.stringValue == "\(Int(width * scale))", "The field must show the size that the area really has")
    rig.enter("99999", into: bar.heightField, then: newline)
    expect(rig.view.selection == CGRect(x: 100, y: 0, width: width, height: 500), "A typed height must end at the display edge")
    expect(bar.heightField.stringValue == "\(Int(500 * scale))")
    let before = rig.view.selection
    rig.enter("12", into: bar.heightField, then: cancel)
    expect(rig.view.selection == before && bar.heightField.stringValue == "\(Int(500 * scale))" && !rig.isCancelled,
        "Escape in a field must only leave the field")
    expect(rig.captured == nil, "Return in a field must not capture")

    rig = SelectorRig(selection: CGRect(x: 100, y: 400, width: 200, height: 100))
    rig.choose("1:1")
    expect(rig.view.selection == CGRect(x: 100, y: 300, width: 200, height: 200) && AppPreferences.regionRatio?.text == "1:1")
    rig.drag(from: CGPoint(x: 600, y: 500), to: CGPoint(x: 700, y: 470))
    expect(rig.view.selection == CGRect(x: 600, y: 400, width: 100, height: 100), "A chosen ratio must hold for a new area")
    rig = SelectorRig(capturesOnRelease: true)
    rig.mouse(.leftMouseDown, 100, 500)
    rig.mouse(.leftMouseDragged, 300, 400)
    expect(rig.bar == nil)
    rig.mouse(.leftMouseUp, 300, 400)
    expect(rig.captured == CGRect(x: 100, y: 400, width: 200, height: 100) && rig.bar == nil,
        "Capture on release has no size bar, so it must not follow a ratio that nobody can see")
    rig = SelectorRig(selection: CGRect(x: 100, y: 300, width: 160, height: 90))
    rig.choose("Free")
    expect(AppPreferences.regionRatio == nil)
    rig.choose("Keep current ratio")
    expect(AppPreferences.regionRatio?.text == "16:9" && rig.bar?.ratioButton.titleOfSelectedItem == "16:9")
    rig.choose("Free")

    let level = rig.window.level
    rig.window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))
    rig.bar!.menuWillOpen(NSMenu())
    expect(rig.window.level.rawValue < NSWindow.Level.popUpMenu.rawValue, "The ratio menu must open in front of the selector")
    rig.bar!.menuDidClose(NSMenu())
    expect(rig.window.level.rawValue == Int(CGWindowLevelForKey(.maximumWindow)))
    rig.window.level = level
}

@MainActor
private func checkSelectorMagnifier() {
    // Every pixel has its own color, so a loupe that is upside down or one pixel off shows.
    var bytes: [UInt8] = []
    for y in 0..<40 { for x in 0..<64 { bytes += [UInt8(x * 4), UInt8(y * 6), 128, 255] } }
    let picture = CGImage(width: 64, height: 40, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 256,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let bounds = CGRect(x: 0, y: 0, width: 32, height: 20)
    for (point, x, y) in [(CGPoint(x: 10.25, y: 5.25), 20, 29), (CGPoint(x: 0, y: 20), 0, 0), (CGPoint(x: 32, y: 0), 63, 39)] {
        let loupe = RegionLoupe(picture: picture, at: point, in: bounds)!
        expect(loupe.position == "\(x), \(y)", "Expected \(x), \(y) and got \(loupe.position)")
        let color = loupe.color.usingColorSpace(.sRGB)!
        let (red, green) = (Int((color.redComponent * 255).rounded()), Int((color.greenComponent * 255).rounded()))
        expect(red == x * 4 && green == y * 6, "The loupe must read the pixel under the pointer, got \(red), \(green)")
    }

    let red = CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    red.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    red.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
    func showsLoupe(_ setting: RegionPointerAid, _ flags: NSEvent.ModifierFlags, stale: NSEvent.ModifierFlags = [], pressed: Bool = true) -> Bool {
        UserDefaults.standard.set(setting.rawValue, forKey: AppPreferences.regionMagnifierKey)
        let rig = SelectorRig()
        rig.view.picture = red.makeImage()
        rig.view.staleModifiers = stale
        rig.mouse(.mouseMoved, 300, 300)
        // Still down from the shortcut, a key only shows when another one, here Shift, goes up.
        rig.key(pressed ? 55 : 56, flags, type: .flagsChanged)
        let frame = RegionGeometry.frame(of: RegionLoupe.size, beside: CGPoint(x: 300, y: 300), gap: 20, within: rig.view.bounds)
        let bitmap = NSBitmapImageRep(cgImage: rendered(rig.view))
        let density = CGFloat(bitmap.pixelsWide) / rig.view.bounds.width
        // Inside a pixel of the upper left quarter, clear of the grid lines.
        let color = bitmap.colorAt(x: Int((frame.minX + 6 + 4.5) * density), y: Int((rig.view.bounds.height - frame.maxY + 6 + 4.5) * density))!
        return color.alphaComponent > 0.9 && color.redComponent > 0.7
    }
    expect(AppPreferences.regionMagnifier == .command, "The magnifier must wait for Command by default")
    expect(!showsLoupe(.command, []) && showsLoupe(.command, .command), "The magnifier must come with Command only")
    expect(showsLoupe(.always, []) && !showsLoupe(.off, .command), "The magnifier must be there always, or never")
    expect(!showsLoupe(.command, .command, stale: .command, pressed: false), "The Command key of the shortcut must not bring the magnifier")
    expect(showsLoupe(.command, .command, stale: [.command, .shift]),
        "The first new Command must bring the magnifier, also when only the app in front heard that the shortcut was let go")
    let (point, size) = (CGPoint(x: 300, y: 300), RegionLoupe.size), bar = CGRect(x: 280, y: 200, width: 300, height: 40)
    let above = RegionGeometry.frame(of: size, beside: point, gap: 20, within: CGRect(x: 0, y: 0, width: 900, height: 600), clearOf: bar)
    expect(!above.intersects(bar) && above.minY == 320, "The magnifier must keep clear of the size bar, got \(above)")
    AppPreferences.resetRegionSelector()
}

@MainActor
private func checkSelectorCrosshairLines() {
    /// Looks at the four ends of the lines, close to the edges of the display.
    func hasLines(_ rig: SelectorRig, through x: CGFloat, _ y: CGFloat) -> Bool {
        let bitmap = NSBitmapImageRep(cgImage: rendered(rig.view))
        let density = CGFloat(bitmap.pixelsWide) / rig.view.bounds.width
        let column = Int(x * density), row = Int((rig.view.bounds.height - y) * density)
        let (right, bottom) = (bitmap.pixelsWide - 3, bitmap.pixelsHigh - 3)
        func isDrawn(_ x: Int, _ y: Int, _ isLight: Bool) -> Bool {
            let color = bitmap.colorAt(x: x, y: y)!
            return color.alphaComponent > 0.7 && (isLight ? color.redComponent > 0.6 : color.redComponent < 0.2)
        }
        return [(column, 2), (column, bottom), (2, row - 1), (right, row - 1)].allSatisfy { isDrawn($0.0, $0.1, true) }
            && [(column - 1, 2), (column - 1, bottom), (2, row), (right, row)].allSatisfy { isDrawn($0.0, $0.1, false) }
    }
    func rig(_ setting: RegionPointerAid?, selection: CGRect? = nil) -> SelectorRig {
        AppPreferences.resetRegionSelector()
        if let setting { UserDefaults.standard.set(setting.rawValue, forKey: AppPreferences.regionCrosshairLinesKey) }
        let rig = SelectorRig(selection: selection)
        rig.mouse(.mouseMoved, 300, 350)
        return rig
    }
    var lined = rig(nil)
    lined.key(55, .command, type: .flagsChanged)
    expect(!hasLines(lined, through: 300, 350), "By default the lines must stay faint")
    lined = rig(.command)
    expect(!hasLines(lined, through: 300, 350), "Clear lines must wait for Command")
    lined.key(55, .command, type: .flagsChanged)
    expect(hasLines(lined, through: 300, 350), "Clear lines must come with Command")

    lined = rig(.always)
    expect(hasLines(lined, through: 300, 350), "The lines must go through the pointer over the whole display")
    lined.key(Key.right, .shift)
    expect(hasLines(lined, through: 310, 350), "The lines must follow the arrow keys")
    lined.mouse(.leftMouseDown, 100, 500)
    lined.mouse(.leftMouseDragged, 400, 200)
    expect(hasLines(lined, through: 400, 200), "The lines must follow a drag")
    lined.mouse(.leftMouseUp, 400, 200)
    expect(!hasLines(lined, through: 400, 200), "The lines must go when an area is up")
    lined.mouse(.leftMouseDown, 400, 200)
    lined.mouse(.leftMouseDragged, 450, 150)
    expect(hasLines(lined, through: 450, 150), "The lines must come back while the area is resized")
    AppPreferences.resetRegionSelector()
}

@MainActor
private func snapshotSelector(over page: CGImage) throws {
    let backdrop = page.cropping(to: CGRect(x: 0, y: 0, width: 900, height: 600))!
    let frame = CGRect(origin: .zero, size: SelectorRig.size)
    for scheme in [ColorScheme.light, .dark] {
        let name = scheme == .light ? "light" : "dark"
        NSApplication.shared.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        AppPreferences.resetRegionSelector()
        let rig = SelectorRig(selection: CGRect(x: 180, y: 230, width: 480, height: 270), scheme: scheme)
        try save([(backdrop, frame), (rendered(rig.view), frame)], size: frame.size, as: "selector-size-bar-\(name)")
        rig.choose("16:9")
        rig.drag(from: CGPoint(x: 60, y: 500), to: CGPoint(x: 840, y: 20))
        try save([(backdrop, frame), (rendered(rig.view), frame)], size: frame.size, as: "selector-size-bar-ratio-\(name)")

        AppPreferences.regionRatio = nil
        UserDefaults.standard.set(RegionPointerAid.always.rawValue, forKey: AppPreferences.regionMagnifierKey)
        let magnified = SelectorRig(scheme: scheme)
        magnified.view.picture = backdrop
        magnified.mouse(.leftMouseDown, 150, 480)
        magnified.mouse(.leftMouseDragged, 402, 398) // On the red letters of a cell.
        try save([(backdrop, frame), (rendered(magnified.view), frame)], size: frame.size, as: "selector-magnifier-\(name)")
        magnified.mouse(.leftMouseDragged, 890, 39)
        try save([(backdrop, frame), (rendered(magnified.view), frame)], size: frame.size, as: "selector-magnifier-corner-\(name)")
        AppPreferences.resetRegionSelector()

        try snapshot(CaptureSettingsTab(), scheme: scheme, width: 580, to: snapshotURL("selector-settings-\(name)"), height: 1500)
    }

    // A light and a dark half. The lines look the same in both appearances.
    let halves = CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
        space: page.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    halves.draw(backdrop, in: frame)
    halves.setBlendMode(.difference)
    halves.setFillColor(CGColor(gray: 1, alpha: 1))
    halves.fill(CGRect(x: 450, y: 0, width: 450, height: 600))
    UserDefaults.standard.set(RegionPointerAid.always.rawValue, forKey: AppPreferences.regionCrosshairLinesKey)
    let lined = SelectorRig()
    lined.mouse(.leftMouseDown, 230, 470)
    lined.mouse(.leftMouseDragged, 640, 210)
    try save([(halves.makeImage()!, frame), (rendered(lined.view), frame)], size: frame.size, as: "selector-crosshair-lines")
    AppPreferences.resetRegionSelector()
}

// MARK: - Scrolling

/// Scrolls the same page sideways and, turned by 90 degrees, downwards through the production controller.
@MainActor
private func checkScrollDirections(page: CGImage) async throws {
    let small = CGContext(data: nil, width: 7, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for x in 0..<7 {
        for y in 0..<4 {
            small.setFillColor(CGColor(red: CGFloat(x) / 7, green: CGFloat(y) / 4, blue: 0.5, alpha: 1))
            small.fill(CGRect(x: x, y: y, width: 1, height: 1))
        }
    }
    let upright = small.makeImage()!, turned = ScrollCaptureController.turned(upright)!
    let (from, to) = (NSBitmapImageRep(cgImage: upright), NSBitmapImageRep(cgImage: turned))
    expect(turned.width == 4 && turned.height == 7)
    for x in 0..<7 {
        for y in 0..<4 { expect(from.colorAt(x: x, y: y) == to.colorAt(x: y, y: x), "Turning must swap rows and columns") }
    }
    expect(rgba(ScrollCaptureController.turned(turned)!) == rgba(upright), "Turning twice must give the image back")

    // The first column of the table is pinned, like in a spreadsheet, and the knob of a scroll bar starts below it.
    let viewport = CGRect(x: 0, y: 0, width: 640, height: 400)
    func frame(of page: CGImage, at column: Int, pinned: Int, hasScrollBar: Bool) -> CGImage {
        let context = CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: page.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(page.cropping(to: CGRect(x: column, y: 0, width: 640, height: 400))!, in: viewport)
        if pinned > 0 {
            context.draw(page.cropping(to: CGRect(x: 0, y: 0, width: pinned, height: 400))!, in: CGRect(x: 0, y: 0, width: pinned, height: 400))
        }
        if hasScrollBar {
            context.setFillColor(CGColor(gray: 0, alpha: 0.5))
            context.fill(CGRect(x: 2 + column / 3, y: 2, width: 200, height: 8))
        }
        return context.makeImage()!
    }
    /// The shift to the left, when nothing moved up or down.
    func sidewaysShift(previous: CGImage, current: CGImage) -> Int? {
        let (sideways, down) = ScrollCaptureController.shifts(previous: previous, current: current)
        return down ?? 0 == 0 && sideways != 0 ? sideways : nil
    }
    // Equal columns are easily taken for one another. The words repeat after 1,560 points.
    let sheet = widePage(columnWidths: [120])
    for pinned in [0, 120, 320] {
        let (first, second, far) = (frame(of: sheet, at: 0, pinned: pinned, hasScrollBar: true), frame(of: sheet, at: 150, pinned: pinned, hasScrollBar: true),
            frame(of: sheet, at: 900, pinned: pinned, hasScrollBar: true))
        let right = sidewaysShift(previous: first, current: second)
        expect(right == 150, "Scrolling right must give a positive shift, got \(String(describing: right)) with \(pinned) pinned")
        let back = sidewaysShift(previous: second, current: first)
        expect(back == -150, "Scrolling back must give a negative shift, got \(String(describing: back)) with \(pinned) pinned")
        expect(sidewaysShift(previous: first, current: far) == nil, "Frames without overlap have no shift")
        expect(sidewaysShift(previous: ScrollCaptureController.turned(first)!,
            current: ScrollCaptureController.turned(second)!) == nil, "Scrolling down must not look like a sideways move")
    }
    func stripes(at place: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: page.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(12)
        var x = -420 - place
        for gap in 0..<40 where x < 700 {
            context.strokeLineSegments(between: [CGPoint(x: x, y: -40), CGPoint(x: x + 480, y: 440)])
            x += CGFloat(24 + gap * 7 % 13 * 3)
        }
        return context.makeImage()!
    }
    expect(ScrollFrameAnalyzer.rowShift(current: ScrollCaptureController.turned(stripes(at: 15))!, previous: ScrollCaptureController.turned(stripes(at: 0))!) == 15)
    expect(sidewaysShift(previous: stripes(at: 0), current: stripes(at: 15)) == nil,
        "When up or down explains the change as well, the capture must go on as always")

    func part(_ y: Int, _ height: Int) -> CGImage { page.cropping(to: CGRect(x: 0, y: y, width: 640, height: height))! }
    let joined = ScrollCaptureController.mergedImage(existing: part(0, 400), currentFrame: part(150, 400), offsetPx: 150, headerHeight: 390)!
    expect(rgba(joined) == rgba(part(0, 550)), "A header that was taken too high must leave no gap")

    for (sideways, page, pinned) in [(true, sheet, 120), (false, page, 110), (false, sheet, 120)] {
        func turn(_ image: CGImage) -> CGImage { sideways ? image : ScrollCaptureController.turned(image)! }
        let size = sideways ? viewport.size : CGSize(width: 400, height: 640)
        // Far from every window, so that the check brings no other app to the front.
        let controller = ScrollCaptureController(captureRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), screen: NSScreen.main!)
        var column = 0
        var preview = CGSize.zero
        controller.frameSource = { turn(frame(of: page, at: column, pinned: pinned, hasScrollBar: sideways)) }
        controller.onPreviewUpdated = { preview = $0.size }
        await controller.startSession()
        controller.handScrolled(by: sideways ? CGSize(width: -60, height: 2) : CGSize(width: 2, height: -60))
        expect(controller.stripCount == 1 && controller.stitchedPixelSize == size)
        for (next, strips) in [(25, 1), (150, 2), (330, 3), (230, 3), (500, 4), (690, 5)] {
            column = next
            await controller.settledCapture()
            expect(controller.stripCount == strips, "Expected \(strips) strips at \(next), sideways \(sideways), \(pinned) pinned, and got \(controller.stripCount)")
        }
        expect(controller.isTurned == sideways, "The first clear movement must give the direction")
        expect(controller.stitchedPixelSize == (sideways ? CGSize(width: 1330, height: 400) : CGSize(width: 400, height: 1330)))
        expect(abs(preview.width / preview.height - (sideways ? 1330.0 / 400 : 400.0 / 1330)) < 0.02, "The preview must be upright, got \(preview)")
        // Stop also takes the last few pixels, which are too few for a strip of their own.
        column = 720
        await withCheckedContinuation { continuation in
            controller.onSessionDone = { _ in continuation.resume() }
            controller.stopSession()
        }
        guard let result = controller.stitchedImage else { preconditionFailure("Stop must deliver the image") }
        expect(CGSize(width: result.width, height: result.height) == controller.stitchedPixelSize)
        let expected = turn(page.cropping(to: CGRect(x: 0, y: 0, width: 1360, height: 400))!)
        expect(result.width == expected.width && result.height == expected.height,
            "Expected \(expected.width) by \(expected.height) and got \(result.width) by \(result.height)")
        if sideways { try save([(result, CGRect(x: 0, y: 0, width: 1360, height: 400))], size: CGSize(width: 1360, height: 400), as: "scroll-sideways-result") }
        // The scroll bar is in every frame.
        let clean = CGRect(x: 0, y: 0, width: result.width, height: result.height - (sideways ? 12 : 0))
        expect(rgba(result.cropping(to: clean)!) == rgba(expected.cropping(to: clean)!),
            "Every pixel of the page must appear once, with the pinned part only at the start; sideways \(sideways), \(pinned) pinned")
    }

    /// A session that sees `frames` one after the other, and what it says at the end.
    func session(_ size: CGSize, scrolled: CGSize, _ frames: [CGImage]) async -> (size: CGSize, message: String?) {
        let controller = ScrollCaptureController(captureRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), screen: NSScreen.main!)
        var shown = frames[0], message: String?
        controller.frameSource = { shown }
        controller.onStatusMessage = { message = $0 }
        await controller.startSession()
        controller.handScrolled(by: scrolled)
        for frame in frames.dropFirst() { shown = frame; await controller.settledCapture() }
        defer { controller.cancelSession() }
        return (controller.stitchedPixelSize, message)
    }
    // A band of the page glides to the left by itself, and the hand scrolls down.
    func landing(_ down: Int, _ glide: Int) -> CGImage {
        let upright = ScrollCaptureController.turned(frame(of: page, at: down, pinned: 0, hasScrollBar: false))!
        let context = CGContext(data: nil, width: 400, height: 640, bitsPerComponent: 8, bytesPerRow: 0,
            space: page.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(upright, in: CGRect(x: 0, y: 0, width: 400, height: 640))
        context.draw(sheet.cropping(to: CGRect(x: glide, y: 40, width: 400, height: 160))!, in: CGRect(x: 0, y: 240 + down, width: 400, height: 160))
        return context.makeImage()!
    }
    let down = await session(CGSize(width: 400, height: 640), scrolled: CGSize(width: 0, height: -60),
                             [landing(0, 0), landing(0, 90), landing(150, 130), landing(330, 170)])
    expect(down.size == CGSize(width: 400, height: 970), "What moves by itself must not turn a capture, got \(down.size)")
    let film = await session(CGSize(width: 400, height: 640), scrolled: CGSize(width: 0, height: -60), [landing(0, 0), landing(0, 90)])
    expect(film.size == CGSize(width: 400, height: 640) && film.message == nil, "The page rests while a part of it moves, got \(film)")
    // A banner that stays covers the end of each view. In the result it comes once, at the end.
    for sideways in [true, false] {
        func view(_ content: CGImage) -> CGImage {
            let context = CGContext(data: nil, width: content.width, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                space: page.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(content, in: CGRect(x: 0, y: 0, width: content.width, height: 400))
            context.draw(sheet.cropping(to: CGRect(x: 40, y: 0, width: 220, height: 400))!, in: CGRect(x: content.width - 220, y: 0, width: 220, height: 400))
            return sideways ? context.makeImage()! : ScrollCaptureController.turned(context.makeImage()!)!
        }
        let controller = ScrollCaptureController(captureRect: CGRect(origin: CGPoint(x: -9000, y: -9000),
            size: sideways ? viewport.size : CGSize(width: 400, height: 640)), screen: NSScreen.main!)
        var place = 0
        controller.frameSource = { view(page.cropping(to: CGRect(x: place, y: 0, width: 640, height: 400))!) }
        await controller.startSession()
        controller.handScrolled(by: sideways ? CGSize(width: -60, height: 0) : CGSize(width: 0, height: -60))
        for next in [150, 330, 500] {
            place = next
            await controller.settledCapture()
        }
        await withCheckedContinuation { continuation in
            controller.onSessionDone = { _ in continuation.resume() }
            controller.stopSession()
        }
        expect(controller.stitchedImage.map(rgba) == rgba(view(page.cropping(to: CGRect(x: 0, y: 0, width: 1140, height: 400))!)),
            "A banner must appear once, at the end, sideways \(sideways), got \(controller.stitchedPixelSize)")
    }
    // Where a page is mostly blank, a headline can leave before the next one comes in. Then only the way of the hand tells the place.
    let blank = CGContext(data: nil, width: 2300, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
        space: page.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    blank.setFillColor(CGColor(gray: 1, alpha: 1))
    blank.fill(CGRect(x: 0, y: 0, width: 2300, height: 400))
    for x in [300, 1050, 1800] {
        blank.draw(page.cropping(to: CGRect(x: x, y: 0, width: 60, height: 400))!, in: CGRect(x: x, y: 0, width: 60, height: 400))
    }
    let headlines = blank.makeImage()!
    for sideways in [true, false] {
        func turn(_ image: CGImage) -> CGImage { sideways ? image : ScrollCaptureController.turned(image)! }
        let controller = ScrollCaptureController(captureRect: CGRect(origin: CGPoint(x: -9000, y: -9000),
            size: sideways ? viewport.size : CGSize(width: 400, height: 640)), screen: NSScreen.main!)
        var place = 0
        controller.frameSource = { turn(headlines.cropping(to: CGRect(x: place, y: 0, width: 640, height: 400))!) }
        await controller.startSession()
        let step = -150 / NSScreen.main!.backingScaleFactor
        for next in stride(from: 150, through: 1650, by: 150) {
            place = next
            controller.handScrolled(by: sideways ? CGSize(width: step, height: 0) : CGSize(width: 0, height: step))
            await controller.settledCapture()
        }
        await withCheckedContinuation { continuation in
            controller.onSessionDone = { _ in continuation.resume() }
            controller.stopSession()
        }
        expect(controller.stitchedImage.map(rgba) == rgba(turn(headlines.cropping(to: CGRect(x: 0, y: 0, width: 2290, height: 400))!)),
            "Every headline must appear once, sideways \(sideways), got \(controller.stitchedPixelSize)")
    }
    // The first two frames share nothing. Joined anyway, the table would lack its columns in the middle. Its lines fit all the same.
    for sideways in [true, false] {
        let size = sideways ? viewport.size : CGSize(width: 400, height: 640), hand = sideways ? CGSize(width: -700, height: 0) : CGSize(width: 0, height: -700)
        let table = [0, 700, 880, 150].map { place in
            let view = frame(of: sheet, at: place, pinned: 0, hasScrollBar: true)
            return sideways ? view : ScrollCaptureController.turned(view)!
        }
        let far = await session(size, scrolled: hand, Array(table.prefix(3)))
        expect(far.size == size && far.message != nil, "A page that moved too far must not be joined, got \(far.size), sideways \(sideways)")
        let back = await session(size, scrolled: hand, table)
        expect(back.size == (sideways ? CGSize(width: 790, height: 400) : CGSize(width: 400, height: 790)) && back.message == nil,
            "Back in reach, it must go on, got \(back.size), sideways \(sideways)")
    }
    // The hint stays until the parts join again, also after most of the way back.
    let controller = ScrollCaptureController(captureRect: CGRect(x: -9000, y: -9000, width: 640, height: 400), screen: NSScreen.main!)
    var place = 0, message: String?
    controller.frameSource = { frame(of: sheet, at: place, pinned: 0, hasScrollBar: true) }
    controller.onStatusMessage = { message = $0 }
    await controller.startSession()
    for (next, step, isLost) in [(700, -700.0, true), (610, 600, true), (150, 0, false)] {
        place = next
        controller.handScrolled(by: CGSize(width: step, height: 0))
        await controller.settledCapture()
        expect((message != nil) == isLost, "At \(next), the hint must \(isLost ? "stay" : "go"), got \(String(describing: message))")
    }
    controller.cancelSession()

    // A header comes in after the first step, and the page shines through it. It is no part of the page.
    // On a page that starts with blank space, a photo that comes in late at the top is one.
    func view(_ content: CGImage, at place: Int, _ extra: (CGContext) -> Void) -> CGImage {
        let context = CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: page.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(content.cropping(to: CGRect(x: place, y: 0, width: 640, height: 400))!, in: viewport)
        extra(context)
        return ScrollCaptureController.turned(context.makeImage()!)!
    }
    func capture(_ frames: [CGImage]) async -> CGImage? {
        let controller = ScrollCaptureController(captureRect: CGRect(x: -9000, y: -9000, width: 400, height: 640), screen: NSScreen.main!)
        var shown = frames[0]
        controller.frameSource = { shown }
        await controller.startSession()
        controller.handScrolled(by: CGSize(width: 0, height: -60))
        for frame in frames.dropFirst().dropLast() { shown = frame; await controller.settledCapture() }
        shown = frames.last!
        await withCheckedContinuation { continuation in
            controller.onSessionDone = { _ in continuation.resume() }
            controller.stopSession()
        }
        return controller.stitchedImage
    }
    func header(_ context: CGContext) {
        context.setFillColor(CGColor(red: 0.1, green: 0.2, blue: 0.5, alpha: 0.8))
        context.fill(CGRect(x: 0, y: 0, width: 56, height: 400))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        for letter in 0..<12 { context.fill(CGRect(x: 20, y: 30 + letter * 16, width: 14, height: 8)) }
    }
    let clear = await capture([view(page, at: 0) { _ in }] + [150, 330, 500, 500].map { view(page, at: $0, header) })
    expect(clear.map(rgba) == rgba(ScrollCaptureController.turned(page.cropping(to: CGRect(x: 0, y: 0, width: 1140, height: 400))!)!),
        "A header that the page shines through must not be in the result")
    // This one is narrower than the page. In the last look before Stop, it lies over rows that the result has already.
    func floating(_ context: CGContext) {
        context.setFillColor(CGColor(gray: 1, alpha: 0.8))
        context.fill(CGRect(x: 12, y: 120, width: 48, height: 160))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        for letter in 0..<8 { context.fill(CGRect(x: 28, y: 132 + letter * 17, width: 14, height: 9)) }
        context.setFillColor(CGColor(gray: 0, alpha: 0.008))  // Its shadow ends too softly to look like a part of it.
        context.fill(CGRect(x: 60, y: 116, width: 8, height: 168))
    }
    let open = await capture([view(page, at: 0) { _ in }] + [150, 330, 500, 500].map { view(page, at: $0, floating) })
    expect(open.map(rgba) == rgba(ScrollCaptureController.turned(page.cropping(to: CGRect(x: 0, y: 0, width: 1140, height: 400))!)!),
        "A bar that floats over the page must not be in the result")
    func photo(_ context: CGContext) { context.draw(part(0, 100), in: CGRect(x: 10, y: 40, width: 100, height: 300)) }
    let late = await capture([view(headlines, at: 100) { _ in }, view(headlines, at: 220) { _ in }, view(headlines, at: 220, photo)])
    let first = view(headlines, at: 100) { _ in }, last = view(headlines, at: 220, photo)
    expect(late.map(rgba) == ScrollCaptureController.mergedImage(existing: first, currentFrame: last, offsetPx: 120).map(rgba),
        "A photo that comes in before Stop must be in the result")
    // Beside a pinned side bar, a photo loads after the first frame. A later strip must not bring its gray box back.
    func article(isLoaded: Bool) -> CGImage {
        let context = CGContext(data: nil, width: 1200, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: page.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(page.cropping(to: CGRect(x: 0, y: 0, width: 1200, height: 400))!, in: CGRect(x: 0, y: 0, width: 1200, height: 400))
        context.setFillColor(isLoaded ? CGColor(red: 0.1, green: 0.3, blue: 0.4, alpha: 1) : CGColor(gray: 0.9, alpha: 1))
        context.fill(CGRect(x: 200, y: 160, width: 120, height: 200))
        return context.makeImage()!
    }
    func bar(_ context: CGContext) { context.draw(sheet.cropping(to: CGRect(x: 0, y: 0, width: 640, height: 60))!, in: CGRect(x: 0, y: 0, width: 640, height: 60)) }
    let beside = await capture([view(article(isLoaded: false), at: 0, bar)] + [150, 330, 500, 500].map { view(article(isLoaded: true), at: $0, bar) })
    let right = CGRect(x: 0, y: 0, width: 1140, height: 340)
    expect(beside.flatMap { ScrollCaptureController.turned($0)!.cropping(to: right) }.map(rgba) == rgba(article(isLoaded: true).cropping(to: right)!),
        "A photo must stay in the result beside a side bar")
}

/// Auto Scroll posts these events. `ScrollCaptureIntegration` shows that a real page follows them.
@MainActor
private func checkScrollEvents() {
    for sideways in [true, false] {
        let event = NSEvent(cgEvent: ScrollCaptureController.scrollEvent(step: 40, sideways: sideways)!)!
        expect(event.scrollingDeltaX == (sideways ? -40 : 0) && event.scrollingDeltaY == (sideways ? 0 : -40) && event.hasPreciseScrollingDeltas)
    }
}

@MainActor
private func checkSidewaysPreview(page: CGImage) throws {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 870)
    func strip(_ image: CGSize, beside area: CGRect) -> CGRect? {
        let controls = ScrollCaptureSessionPresenter.panelFrame(size: ScrollCaptureSessionView.size, selection: area,
            screenFrame: screen, visibleFrame: screen, topInset: 0)
        let frame = ScrollCapturePreviewPanel.stripFrame(for: image, beside: area, controls: controls, in: screen)
        if let frame { expect(screen.contains(frame) && !frame.intersects(area) && !frame.intersects(controls), "Strip at \(frame)") }
        return frame
    }
    let middle = CGRect(x: 100, y: 300, width: 1240, height: 300)
    expect(strip(CGSize(width: 496, height: 120), beside: middle) == CGRect(x: 100, y: 612, width: 496, height: 120))
    let long = strip(CGSize(width: 5000, height: 120), beside: middle)!
    expect(long.width == 1416 && long.height == 33, "A long strip must shrink to the screen, got \(long)")
    expect(strip(CGSize(width: 496, height: 120), beside: CGRect(x: 100, y: 560, width: 1240, height: 300))!.maxY < 560)
    expect(strip(CGSize(width: 496, height: 120), beside: CGRect(x: 100, y: 8, width: 1240, height: 300))!.minY > 308)
    expect(strip(CGSize(width: 496, height: 120), beside: screen) == nil)

    let visible = NSScreen.main!.visibleFrame
    let area = CGRect(x: visible.minX + 60, y: visible.midY - 100, width: min(900, visible.width - 120), height: 240)
    let captured = page.cropping(to: CGRect(x: 0, y: 0, width: 1500, height: 400))!
    for scheme in [ColorScheme.light, .dark] {
        let panel = ScrollCapturePreviewPanel(captureRect: area, screen: NSScreen.main!)
        expect(!panel.isVisible)
        panel.updatePreview(image: NSImage(cgImage: captured, size: CGSize(width: 450, height: 120)), sideways: true)
        defer { panel.orderOut(nil) }
        expect(panel.isVisible && !panel.frame.intersects(area) && (panel.frame.minY > area.maxY || panel.frame.maxY < area.minY),
            "A sideways capture must show its strip above or below the area, got \(panel.frame)")

        NSApplication.shared.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        let model = ScrollCaptureSessionModel()
        model.isStarting = false
        model.pointSize = CGSize(width: 1500, height: 240)
        let controls = NSHostingView(rootView: ScrollCaptureSessionView(model: model, stop: {}, cancel: {})
            .environment(\.colorScheme, scheme).background(EditorChrome.workspace))
        controls.appearance = NSApplication.shared.appearance
        let controlsFrame = ScrollCaptureSessionPresenter.panelFrame(size: ScrollCaptureSessionView.size, selection: area,
            screenFrame: NSScreen.main!.frame, visibleFrame: visible, topInset: NSScreen.main!.safeAreaInsets.top)
        controls.frame = CGRect(origin: .zero, size: controlsFrame.size)
        let scale = CGFloat(page.height) / area.height
        let content = page.cropping(to: CGRect(x: 0, y: 0, width: area.width * scale, height: area.height * scale))!
        func local(_ frame: CGRect) -> CGRect { frame.offsetBy(dx: -visible.minX, dy: -visible.minY) }
        try save([(content, local(area)), (rendered(controls), local(controlsFrame)), (rendered(panel.contentView!), local(panel.frame))],
            size: visible.size, as: "scroll-sideways-session-\(scheme == .light ? "light" : "dark")")
    }
}

// MARK: - On the real screen

/// The selector as a person gets it: over real windows, with real mouse and key events, photographed by the system.
/// `BETTERSHOT_CHECK_SELECTOR=1` runs only this. It takes over the pointer and needs Screen Recording and Accessibility permissions.
@MainActor
func checkLiveSelector() async throws {
    precondition(CGPreflightScreenCaptureAccess() && ShortcutService.hasAccessibilityPermission,
        "Requires existing Screen Recording and Accessibility permissions; no permission changes were made.")
    // Like the app, which has no Dock icon and starts behind the app in front.
    NSApplication.shared.setActivationPolicy(.accessory)
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let pointer = CGEvent(source: nil)?.location
    defer { if let pointer { CGWarpMouseCursorPosition(pointer) } }
    let live = LiveSelector()
    defer { live.table.close() }

    _ = await live.open()
    await live.press(Key.escape)
    _ = await found { live.outcome }
    expect(live.isCancelled, "The selector must have the keyboard before anybody clicks")

    var view = await live.open()
    let picture = await found { view.picture }
    if let picture {
        let frame = RegionGeometry.localRect(global: live.table.frame, screenFrame: live.screen.frame)
        let density = CGFloat(picture.width) / live.screen.frame.width
        let header = NSBitmapImageRep(cgImage: picture).colorAt(x: Int((frame.minX + 4) * density), y: Int((live.screen.frame.height - frame.maxY + 4) * density))!
        expect(header.blueComponent > 0.85, "The magnifier must see the screen without the dimmed selector, got \(header)")
        expect(density == live.screen.backingScaleFactor, "The magnifier must see every pixel of the display")
    } else {
        expect(false, "The picture for the magnifier must arrive")
    }
    await live.mouse(.mouseMoved, 402, 398)
    await live.key(55, down: true, .maskCommand)
    try await live.photograph("selector-live-magnifier")
    await live.key(55, down: false)
    let before = NSEvent.mouseLocation
    await live.press(Key.right, .maskShift)
    _ = await found { NSEvent.mouseLocation != before ? true : nil }
    let after = NSEvent.mouseLocation
    expect(abs(after.x - before.x - 10) <= 1 && abs(after.y - before.y) <= 1, "An arrow key must move the pointer from \(before), it is at \(after)")

    await live.mouse(.mouseMoved, 150, 480)
    await live.mouse(.leftMouseDown, 150, 480)
    await live.drag(from: CGPoint(x: 150, y: 480), to: CGPoint(x: 420, y: 330))
    await live.key(Key.space, down: true)
    await live.drag(from: CGPoint(x: 420, y: 330), to: CGPoint(x: 470, y: 300))
    try await live.photograph("selector-live-space")
    await live.key(Key.space, down: false)
    await live.drag(from: CGPoint(x: 470, y: 300), to: CGPoint(x: 500, y: 280))
    await live.mouse(.leftMouseUp, 500, 280)
    await live.expectArea(CGRect(x: 200, y: 280, width: 300, height: 170), "Space must move the area and then let it grow")

    let bar = await found { view.subviews.compactMap { $0 as? RegionSizeBar }.first { !$0.isHidden } }
    guard let bar else { preconditionFailure("A drawn area must bring the size bar up") }
    try await live.photograph("selector-live-size-bar")
    await live.click(bar.ratioButton)
    let opened = await found { view.window!.level.rawValue < NSWindow.Level.popUpMenu.rawValue ? true : nil }
    expect(opened == true, "A click must open the ratio menu")
    try await live.photograph("selector-live-ratio-menu")
    for _ in 1...4 { await live.press(Key.down) }
    await live.press(Key.enter)
    _ = await found { AppPreferences.regionRatio }
    expect(AppPreferences.regionRatio?.text == "16:9", "The menu must hear the keyboard, got \(AppPreferences.regionRatio?.text ?? "nothing")")
    await live.expectArea(CGRect(x: 200, y: 281, width: 300, height: 169), "The area must take the ratio")
    expect(view.window!.level.rawValue == Int(CGWindowLevelForKey(.maximumWindow)) && view.window!.isKeyWindow)

    await live.press(Key.tab)
    await live.type("\(Int(400 * live.screen.backingScaleFactor))")
    try await live.photograph("selector-live-typing")
    await live.press(Key.enter)
    await live.expectArea(CGRect(x: 200, y: 225, width: 400, height: 225), "A typed width must keep the ratio")
    await live.press(Key.right)
    await live.press(Key.up, .maskShift)
    await live.expectArea(CGRect(x: 201, y: 235, width: 400, height: 225), "Arrow keys must move the area")
    let chosen = RegionGeometry.globalRect(local: view.selection!, screenFrame: live.screen.frame)
    await live.press(Key.enter)
    _ = await found { live.outcome }
    if case .region(let region)? = live.outcome {
        expect(region.pointsRect == RegionGeometry.pointsRect(global: chosen, primaryHeight: CGDisplayBounds(CGMainDisplayID()).height))
    } else {
        expect(false, "Return must capture the area")
    }
    expect(front == nil || NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "The app in front must have its focus back before the picture is taken")

    // The second time: on a frozen screen, dark, with the magnifier always on, and snapping to a window of another program.
    let other = CGRect(x: 330, y: 230, width: 320, height: 210)
    let program = try await live.showWindowOfAnotherProgram(at: other)
    defer { program.terminate() }
    NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
    AppPreferences.regionRatio = nil
    UserDefaults.standard.set(RegionPointerAid.always.rawValue, forKey: AppPreferences.regionMagnifierKey)
    UserDefaults.standard.set(true, forKey: AppPreferences.snapRegionToWindowsKey)
    view = await live.open(frozenFrames: try await FrozenScreenCapture.capture())
    expect(view.picture != nil, "The magnifier must see the frozen screen at once")
    await live.expectArea(CGRect(x: 201, y: 235, width: 400, height: 225), "The last area must open selected")
    let (from, to) = (CGPoint(x: other.minX + 4, y: other.maxY - 4), CGPoint(x: other.maxX - 3, y: other.minY + 3))
    await live.mouse(.mouseMoved, from.x, from.y)
    await live.mouse(.leftMouseDown, from.x, from.y)
    await live.drag(from: from, to: to)
    await live.mouse(.leftMouseUp, to.x, to.y)
    await live.expectArea(other, "The area must snap to the other window")
    try await live.photograph("selector-live-snapped")
    await live.press(Key.escape)
    _ = await found { live.outcome }
    expect(live.isCancelled, "Escape must cancel an area that is up for adjustment")
    precondition(failures == 0, "\(failures) checks of the live selector failed")
    print("PASS live region selector: magnifier picture, keys, size bar, ratio menu, frozen screen, and snapping")
}

/// Waits until there is a value. nil after some seconds.
@MainActor
private func found<Value>(_ value: () -> Value?) async -> Value? {
    let limit = Date().addingTimeInterval(5)
    while Date() < limit {
        if let value = value() { return value }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return nil
}

/// Everything happens over one window with the table, so the pictures show nothing else.
/// All points are measured from its lower left corner.
@MainActor
private final class LiveSelector {
    let screen = NSScreen.main!
    let table: NSWindow
    private(set) var outcome: RegionSelectionOutcome?
    private let source = CGEventSource(stateID: .hidSystemState)

    init() {
        let size = SelectorRig.size
        let corner = NSScreen.main!.visibleFrame.origin
        table = NSWindow(contentRect: CGRect(x: corner.x + 60, y: corner.y + 60, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false)
        table.isReleasedWhenClosed = false
        table.contentView = NSImageView(image: NSImage(cgImage: widePage().cropping(to: CGRect(origin: .zero, size: size))!, size: size))
        table.orderFrontRegardless()
    }

    private var view: SelectionView? {
        NSApplication.shared.windows.filter(\.isVisible).compactMap { window in
            window.contentView as? SelectionView ?? window.contentView?.subviews.compactMap { $0 as? SelectionView }.first
        }.first { $0.screen == screen }
    }

    var area: CGRect? {
        view?.selection.map { RegionGeometry.localRect(global: RegionGeometry.globalRect(local: $0, screenFrame: screen.frame), screenFrame: table.frame) }
    }

    var isCancelled: Bool { if case .cancelled? = outcome { true } else { false } }

    /// The app handles posted events a moment later.
    func expectArea(_ expected: CGRect, _ message: String, line: UInt = #line) async {
        _ = await found { area == expected ? true : nil }
        expect(area == expected && outcome == nil, "\(message), got \(String(describing: area))", line: line)
    }

    func open(frozenFrames: [CGDirectDisplayID: FrozenScreenFrame] = [:]) async -> SelectionView {
        outcome = nil
        // Always the same start, for the pictures.
        await mouse(.mouseMoved, 10, 10)
        Task { outcome = await RegionSelectionOverlay().selectRegion(frozenFrames: frozenFrames) }
        guard let view = await found({ self.view }) else { preconditionFailure("The selector must open") }
        // The app needs a moment to come to the front, and keys go to the app in front.
        _ = await found { view.window!.isKeyWindow && NSApplication.shared.isActive ? true : nil }
        return view
    }

    private func post(_ event: CGEvent?, _ flags: CGEventFlags = []) async {
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(40))
    }

    func mouse(_ type: CGEventType, _ x: CGFloat, _ y: CGFloat) async {
        let point = CGPoint(x: table.frame.minX + x, y: CGDisplayBounds(CGMainDisplayID()).height - table.frame.minY - y)
        await post(CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left))
    }

    func drag(from start: CGPoint, to end: CGPoint) async {
        for step in 1...10 {
            let part = CGFloat(step) / 10
            await mouse(.leftMouseDragged, start.x + (end.x - start.x) * part, start.y + (end.y - start.y) * part)
        }
    }

    func click(_ control: NSView) async {
        let frame = control.window!.convertToScreen(control.convert(control.bounds, to: nil))
        for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            await mouse(type, frame.midX - table.frame.minX, frame.midY - table.frame.minY)
        }
    }

    func key(_ code: UInt16, down: Bool, _ flags: CGEventFlags = []) async {
        await post(CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down), flags)
    }

    func press(_ code: UInt16, _ flags: CGEventFlags = []) async {
        await key(code, down: true, flags)
        await key(code, down: false, flags)
    }

    func type(_ text: String) async {
        for unit in text.utf16 {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                event?.keyboardSetUnicodeString(stringLength: 1, unicodeString: [unit])
                await post(event)
            }
        }
    }

    func photograph(_ name: String) async throws {
        try? await Task.sleep(for: .milliseconds(200))
        let frame = RegionGeometry.pointsRect(global: table.frame, primaryHeight: CGDisplayBounds(CGMainDisplayID()).height)
        let camera = Process()
        camera.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        camera.arguments = ["-x", "-C", "-R", RegionGeometry.screencaptureArgument(frame), try snapshotURL(name).path]
        try camera.run()
        while camera.isRunning { try await Task.sleep(for: .milliseconds(20)) }
    }

    /// The selector does not snap to windows of its own program, so a script shows one.
    func showWindowOfAnotherProgram(at area: CGRect) async throws -> Process {
        let frame = area.offsetBy(dx: table.frame.minX, dy: table.frame.minY)
        let program = Process()
        program.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        program.arguments = ["-l", "JavaScript", "-e", """
            ObjC.import('Cocoa');
            const app = $.NSApplication.sharedApplication;
            app.setActivationPolicy(1);
            const frame = $.NSMakeRect(\(frame.minX), \(frame.minY), \(frame.width), \(frame.height));
            const window = $.NSWindow.alloc.initWithContentRectStyleMaskBackingDefer(frame, 0, 2, false);
            window.backgroundColor = $.NSColor.systemTealColor;
            window.orderFrontRegardless;
            app.performSelectorWithObjectAfterDelay('terminate:', null, 20);
            app.run;
            """]
        try program.run()
        let isUp = await found {
            (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]])?
                .contains { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == program.processIdentifier }
                == true ? true : nil
        }
        expect(isUp == true, "The other program must show its window")
        return program
    }
}

// MARK: - Pictures

/// A wide table, drawn from made-up words.
@MainActor
private func widePage(columnWidths widths: [CGFloat] = [110, 134, 96, 158, 121, 87, 143, 109, 171]) -> CGImage {
    let size = CGSize(width: 2000, height: 600)
    let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    NSColor(srgbRed: 0.98, green: 0.98, blue: 0.97, alpha: 1).setFill()
    CGRect(origin: .zero, size: size).fill()
    NSColor(srgbRed: 0.86, green: 0.9, blue: 0.95, alpha: 1).setFill()
    CGRect(x: 0, y: size.height - 40, width: size.width, height: 40).fill()
    let words = ["Amber", "Birch", "Cedar", "Delta", "Ember", "Fjord", "Grove", "Harbor", "Island", "Juniper", "Kelp", "Lagoon", "Maple"]
    var x: CGFloat = 0
    var column = 0
    while x < size.width {
        for row in 0..<16 {
            let y = size.height - 40 - CGFloat(row) * 36
            let text = row == 0 ? "\(words[column % words.count]) \(column)" : "\(words[(column * 5 + row * 7) % words.count]) \((column * 37 + row * 91) % 997)"
            let color = (column * 3 + row) % 7 == 0 ? NSColor(srgbRed: 0.72, green: 0.2, blue: 0.16, alpha: 1) : NSColor(srgbRed: 0.13, green: 0.15, blue: 0.2, alpha: 1)
            (text as NSString).draw(at: CGPoint(x: x + 10, y: y + 11), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: row == 0 ? .semibold : .regular), .foregroundColor: color,
            ])
            NSColor(srgbRed: 0.8, green: 0.82, blue: 0.85, alpha: 1).setFill()
            CGRect(x: x, y: y, width: widths[column % widths.count], height: 1).fill()
        }
        x += widths[column % widths.count]
        CGRect(x: x - 1, y: 0, width: 1, height: size.height).fill()
        column += 1
    }
    return context.makeImage()!
}

/// What a view draws, with its transparent parts.
@MainActor
private func rendered(_ view: NSView) -> CGImage {
    view.layoutSubtreeIfNeeded()
    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: bitmap)
    return bitmap.cgImage!
}

/// Writes a snapshot of pictures on top of each other. The last one is in front.
@MainActor
private func save(_ layers: [(CGImage, CGRect)], size: CGSize, as name: String) throws {
    let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.setFillColor(CGColor(gray: 0.55, alpha: 1))
    context.fill(CGRect(origin: .zero, size: size))
    for (image, frame) in layers { context.draw(image, in: frame) }
    try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: snapshotURL(name))
}

/// The pixels in one fixed format, so that images with different formats compare.
private func rgba(_ image: CGImage) -> Data {
    let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
        space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return Data(bytes: context.data!, count: image.width * 4 * image.height)
}
