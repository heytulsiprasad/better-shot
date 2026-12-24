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
    try checkSidewaysPreview(page: page)
    checkSidewaysScrollEvent()
    try await checkScrollDirections(page: page)
    precondition(failures == 0, "\(failures) checks of the selector or scrolling capture failed")
    print("PASS region selector keys, size fields, ratio, snapping, and magnifier")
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
        case .keyDown: view.keyDown(with: event)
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
    expect(rig.view.selection == CGRect(x: 201, y: 200, width: 301, height: 210), "Command must resize from the lower right corner")
    rig.key(Key.enter)
    expect(rig.captured == rig.view.selection && !rig.isCancelled, "Return must capture the area")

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
    rig.key(Key.escape)
    expect(rig.isCancelled)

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
    func showsLoupe(_ setting: RegionMagnifier, _ flags: NSEvent.ModifierFlags) -> Bool {
        UserDefaults.standard.set(setting.rawValue, forKey: AppPreferences.regionMagnifierKey)
        let rig = SelectorRig()
        rig.view.picture = red.makeImage()
        rig.mouse(.mouseMoved, 300, 300)
        rig.key(55, flags, type: .flagsChanged)
        let frame = RegionGeometry.frame(of: RegionLoupe.size, beside: CGPoint(x: 300, y: 300), gap: 20, within: rig.view.bounds)
        let bitmap = NSBitmapImageRep(cgImage: rendered(rig.view))
        let density = CGFloat(bitmap.pixelsWide) / rig.view.bounds.width
        // Inside a pixel of the upper left quarter, clear of the grid lines.
        let color = bitmap.colorAt(x: Int((frame.minX + 6 + 4.5) * density), y: Int((rig.view.bounds.height - frame.maxY + 6 + 4.5) * density))!
        return color.alphaComponent > 0.9 && color.redComponent > 0.7
    }
    expect(AppPreferences.regionMagnifier == .command, "The magnifier must wait for Command by default")
    expect(!showsLoupe(.command, []) && showsLoupe(.command, .command))
    expect(showsLoupe(.always, []) && !showsLoupe(.off, .command))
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
        UserDefaults.standard.set(RegionMagnifier.always.rawValue, forKey: AppPreferences.regionMagnifierKey)
        let magnified = SelectorRig(scheme: scheme)
        magnified.view.picture = backdrop
        magnified.mouse(.leftMouseDown, 150, 480)
        magnified.mouse(.leftMouseDragged, 420, 330)
        try save([(backdrop, frame), (rendered(magnified.view), frame)], size: frame.size, as: "selector-magnifier-\(name)")
        magnified.mouse(.leftMouseDragged, 890, 8)
        try save([(backdrop, frame), (rendered(magnified.view), frame)], size: frame.size, as: "selector-magnifier-corner-\(name)")
        AppPreferences.resetRegionSelector()

        try snapshot(CaptureSettingsTab(), scheme: scheme, width: 580, to: snapshotURL("selector-settings-\(name)"), height: 1500)
    }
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

    // The first column of the table is pinned, like in a spreadsheet.
    let viewport = CGRect(x: 0, y: 0, width: 640, height: 400)
    func frame(at column: Int, pinned: Int = 110) -> CGImage {
        let context = CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: page.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(page.cropping(to: CGRect(x: column, y: 0, width: 640, height: 400))!, in: viewport)
        context.draw(page.cropping(to: CGRect(x: 0, y: 0, width: pinned, height: 400))!, in: CGRect(x: 0, y: 0, width: pinned, height: 400))
        return context.makeImage()!
    }
    let (first, second, far) = (frame(at: 0), frame(at: 150), frame(at: 1100))
    let right = ScrollCaptureController.sidewaysShift(previous: first, current: second)
    expect(right == 150, "Scrolling right must give a positive shift, got \(String(describing: right))")
    let back = ScrollCaptureController.sidewaysShift(previous: second, current: first)
    expect(back == -150, "Scrolling back must give a negative shift, got \(String(describing: back))")
    expect(ScrollCaptureController.sidewaysShift(previous: ScrollCaptureController.turned(first)!,
        current: ScrollCaptureController.turned(second)!) == nil, "Scrolling down must not look like a sideways move")
    expect(ScrollFrameAnalyzer.isShifted(current: second, previous: first, left: 150))
    expect(ScrollFrameAnalyzer.isShifted(current: second, previous: first, left: 149), "Registration may be one pixel off")
    expect(ScrollFrameAnalyzer.isShifted(current: frame(at: 150, pinned: 320), previous: frame(at: 0, pinned: 320), left: 150),
        "Pinned columns must not hide a true move, even when they take half of the area")
    for wrong in [-150, 80, 220] {
        expect(!ScrollFrameAnalyzer.isShifted(current: second, previous: first, left: wrong), "A shift by \(wrong) must not be confirmed")
        expect(!ScrollFrameAnalyzer.isShifted(current: far, previous: first, left: wrong), "Frames without overlap must not confirm \(wrong)")
    }

    for sideways in [true, false] {
        func turn(_ image: CGImage) -> CGImage { sideways ? image : ScrollCaptureController.turned(image)! }
        let size = sideways ? viewport.size : CGSize(width: 400, height: 640)
        // Far from every window, so that the check brings no other app to the front.
        let controller = ScrollCaptureController(captureRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), screen: NSScreen.main!)
        var column = 0
        var preview = CGSize.zero
        controller.frameSource = { turn(frame(at: column)) }
        controller.onPreviewUpdated = { preview = $0.size }
        await controller.startSession()
        expect(controller.stripCount == 1 && controller.stitchedPixelSize == size)
        for (next, strips) in [(25, 1), (150, 2), (330, 3), (230, 3), (500, 4), (690, 5)] {
            column = next
            await controller.settledCapture()
            expect(controller.stripCount == strips, "Expected \(strips) strips at \(next), sideways \(sideways), and got \(controller.stripCount)")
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
        expect(rgba(result) == rgba(expected), "Every pixel of the page must appear once, with the pinned part only at the start; sideways \(sideways)")
    }
}

/// Auto Scroll posts this event, so a native scroll view must go right with it.
@MainActor
private func checkSidewaysScrollEvent() {
    let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
    scroll.documentView = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 100))
    let window = NSWindow(contentRect: scroll.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = scroll
    let event = NSEvent(cgEvent: ScrollCaptureController.scrollEvent(step: 40, sideways: true)!)!
    expect(event.scrollingDeltaX == -40 && event.scrollingDeltaY == 0 && event.hasPreciseScrollingDeltas)
    scroll.scrollWheel(with: event)
    let limit = Date().addingTimeInterval(2)
    while scroll.contentView.bounds.minX == 0, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    expect(scroll.contentView.bounds.minX > 0, "Auto Scroll must go to the right in a sideways capture")
    let down = NSEvent(cgEvent: ScrollCaptureController.scrollEvent(step: 40, sideways: false)!)!
    expect(down.scrollingDeltaX == 0 && down.scrollingDeltaY == -40)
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
        expect(panel.isVisible && !panel.frame.intersects(area), "A sideways capture must show its strip, also when the sides have no room")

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

// MARK: - Pictures

/// A wide table, drawn from made-up words.
@MainActor
private func widePage() -> CGImage {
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
    let widths: [CGFloat] = [110, 134, 96, 158, 121, 87, 143, 109, 171]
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
