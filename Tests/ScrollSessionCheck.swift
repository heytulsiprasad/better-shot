import AppKit

/// Whole sessions of scrolling capture through the production controller. Joining so many large pictures takes a quarter of an hour
/// in Debug code, so these checks run here, in optimized code. `ScrollCaptureIntegration` scrolls a real page.
@main
enum ScrollSessionCheck {
    static func main() async {
        await checkScrollDirections(page: widePage())
        precondition(failures == 0, "\(failures) checks of scrolling capture failed")
        print("PASS sideways and downward scrolling capture, a hand that is too fast, bars that float or stay, late photos, a film at the end, a page that follows late, a key, and the last look")
    }
}

/// One run reports every failure and not only the first.
private var failures = 0
private func expect(_ condition: Bool, _ message: @autoclosure () -> String = "", line: UInt = #line) {
    if condition { return }
    failures += 1
    fputs("FAIL line \(line): \(message())\n", stderr)  // A failed precondition loses what is still in the buffer of stdout.
}

// What the controller uses from the rest of the app. Without the permission, no check can scroll the Mac that it runs on.
enum ShortcutService {
    static let hasAccessibilityPermission = false
    static func requestAccessibilityPermission() {}
}
enum ScrollCapturePreviewPanel { static let previewWidth: CGFloat = 200, previewHeight: CGFloat = 120 }
enum AnnotationScenePreviewRenderer {
    nonisolated static func downscaled(_ image: CGImage, scale: CGFloat, colorSpace: CGColorSpace) throws -> CGImage { image }
}

/// Scrolls the same page sideways and, turned by 90 degrees, downwards through the production controller.
private func checkScrollDirections(page: CGImage) async {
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
    func capture(_ frames: [CGImage], steps: [CGFloat] = [60], isExact: Bool = true) async -> CGImage? {
        let controller = ScrollCaptureController(captureRect: CGRect(x: -9000, y: -9000, width: 400, height: 640), screen: NSScreen.main!)
        var shown = frames[0]
        controller.frameSource = { shown }
        await controller.startSession()
        for (i, frame) in frames.dropFirst().dropLast().enumerated() {
            if i < steps.count { controller.handScrolled(by: CGSize(width: 0, height: -steps[i]), isExact: isExact) }
            shown = frame
            await controller.settledCapture()
        }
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
    for end in [500, 505, 520, 540] {
        let open = await capture([view(page, at: 0) { _ in }] + [150, 330, 500, end].map { view(page, at: $0, floating) })
        expect(open.map(rgba) == rgba(ScrollCaptureController.turned(page.cropping(to: CGRect(x: 0, y: 0, width: 640 + end, height: 400))!)!),
            "A bar that floats over the page must not be in the result, also after a short way at the end, to \(end)")
    }
    // On a long page, the knob of the scroll bar is still at the height of the bar. It lies on the blank edge of the page, and it has gone
    // at the last look.
    func edge(_ context: CGContext, knob: Int?) {
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 60))
        context.setFillColor(CGColor(gray: 0, alpha: 0.5))
        if let knob { context.fill(CGRect(x: knob, y: 4, width: 30, height: 8)) }
    }
    let faded = await capture([view(page, at: 0) { edge($0, knob: nil) }]
        + [150, 330, 500].map { place in view(page, at: place) { floating($0); edge($0, knob: 10 + place / 20) } }
        + [view(page, at: 500) { floating($0); edge($0, knob: nil) }])
    let left = CGRect(x: 0, y: 0, width: 1140, height: 340)
    expect(faded.flatMap { ScrollCaptureController.turned($0)!.cropping(to: left) }.map(rgba) == rgba(page.cropping(to: left)!),
        "A knob that goes away must not bring the bar into the result")
    // A film fills two thirds of the last view. The page ends after 500, but the hand goes on.
    var seed = 1
    func cinema(at place: Int) -> CGImage {
        view(page, at: place) { context in
            for x in 0..<22 {
                for y in 0..<20 {
                    seed = (seed &* 1_103_515_245 &+ 12_345) & 0x7fff_ffff
                    context.setFillColor(CGColor(gray: CGFloat(seed >> 16 & 255) / 255, alpha: 1))
                    context.fill(CGRect(x: 640 - place + x * 20, y: y * 20, width: 20, height: 20))
                }
            }
        }
    }
    let places = [0, 150, 300, 450, 500, 500, 500]
    let watched = await capture(places.map(cinema), steps: [150, 150, 150, 150, 150])
    let around = [CGRect(x: 0, y: 0, width: 640, height: 400), CGRect(x: 1080, y: 0, width: 60, height: 400)]
    expect(watched?.height == 1140, "A page that ends in a film must be complete, got \(watched?.height ?? 0)")
    expect(around.allSatisfy { rect in watched.flatMap { ScrollCaptureController.turned($0)!.cropping(to: rect) }.map(rgba) == rgba(page.cropping(to: rect)!) },
        "The page around a film must be right")
    // The page follows the hand late, so a look while it scrolls shows less than the hand has done. The last one comes after a pause.
    for places in [[0, 130, 280, 430, 480], [0, 0, 150, 300, 480], [0, 150, 290, 410, 465]] {
        let controller = ScrollCaptureController(captureRect: CGRect(x: -9000, y: -9000, width: 400, height: 640), screen: NSScreen.main!)
        var shown = 0, hand = 0, time = 0.0
        controller.frameSource = { cinema(at: shown) }
        controller.clock = { time }
        await controller.startSession()
        for (place, next) in zip(places, [150, 300, 440, 480, 480]) {
            controller.handScrolled(by: CGSize(width: 0, height: -CGFloat(next - hand) / NSScreen.main!.backingScaleFactor))
            (shown, hand, time) = (place, next, time + 0.06)
            await controller.grabAndProcess()
        }
        shown = hand
        await controller.settledCapture()
        await withCheckedContinuation { continuation in
            controller.onSessionDone = { _ in continuation.resume() }
            controller.stopSession()
        }
        expect(controller.stitchedPixelSize.height == 1120, "A page that follows late must be complete, got \(controller.stitchedPixelSize.height) after \(places)")
    }
    // After a short step of the hand, a key or the scroll bar moves the page. No event tells how far.
    // The last two times the hand first goes back, with a trackpad and with a mouse wheel.
    for (places, steps, isExact, height) in [([0, 30, 510], [30], true, 1150), ([0, 30, 510, 510], [30], true, 1150),
                                             ([0, 30, 300, 360, 360], [30, 0, 60], true, 1000), ([0, 300, 90, 90, 510], [300, -210], true, 1150),
                                             ([0, 300, 90, 90, 510], [320, -240], false, 1150)] as [([Int], [CGFloat], Bool, Int)] {
        let keyed = await capture(places.map { view(page, at: $0) { _ in } }, steps: steps.map { $0 / NSScreen.main!.backingScaleFactor }, isExact: isExact)
        expect(keyed.map(rgba) == rgba(ScrollCaptureController.turned(page.cropping(to: CGRect(x: 0, y: 0, width: height, height: 400))!)!),
            "A page that a key has moved must be complete, got \(keyed?.height ?? 0) after \(places)")
    }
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
    for bars in [[0], [0, 340]] {
        func pinned(_ context: CGContext) {
            for y in bars { context.draw(sheet.cropping(to: CGRect(x: 0, y: y, width: 640, height: 60))!, in: CGRect(x: 0, y: y, width: 640, height: 60)) }
        }
        let beside = await capture([view(article(isLoaded: false), at: 0, pinned)] + [150, 330, 500, 500].map { view(article(isLoaded: true), at: $0, pinned) })
        // A few columns next to a bar can keep the older look.
        let between = CGRect(x: 0, y: 70 * (bars.count - 1), width: 1140, height: 330 - 70 * (bars.count - 1))
        expect(beside.flatMap { ScrollCaptureController.turned($0)!.cropping(to: between) }.map(rgba) == rgba(article(isLoaded: true).cropping(to: between)!),
            "A photo must stay in the result beside \(bars.count) side bars")
    }
}

/// The pixels in one fixed format, so that images with different formats compare.
private func rgba(_ image: CGImage) -> Data {
    let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
        space: image.colorSpace!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return Data(bytes: context.data!, count: image.width * 4 * image.height)
}
