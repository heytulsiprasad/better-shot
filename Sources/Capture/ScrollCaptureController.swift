import Cocoa

// Scroll registration, settlement and auto-scroll adapted from MacShot (GPLv3).
// See Resources/Licenses/MacShot.txt.

@MainActor
final class ScrollCaptureController {

    private(set) var stripCount = 0
    private(set) var stitchedImage: CGImage?
    private(set) var isActive = false
    private(set) var autoScrollActive = false
    private var isCancelled = false
    private var isStopping = false
    private var didFinishSession = false

    /// The page scrolls sideways. Its frames and `stitchedImage` are then turned by 90 degrees, so that
    /// the stitching only ever grows downwards. Stopping turns the image back.
    private(set) var isTurned = false

    var stitchedPixelSize: CGSize {
        guard let image = stitchedImage else { return .zero }
        return isTurned ? CGSize(width: image.height, height: image.width)
            : CGSize(width: image.width, height: image.height)
    }

    var onStripAdded: ((Int) -> Void)?
    var onSessionDone: ((NSImage?) -> Void)?
    var onPreviewUpdated: ((NSImage) -> Void)?
    var onAutoScrollChanged: ((Bool) -> Void)?
    var onStatusMessage: ((String?) -> Void)?

    /// Frames include only windows below this one, so BetterShot's session panels never appear in them.
    var captureBelowWindowID: CGWindowID = kCGNullWindowID

    /// Checks scroll a synthetic page here instead of the screen.
    var frameSource: (() -> CGImage?)?

    private var autoScrollSpeed = 3
    private var maxScrollHeight = 30_000
    private var frozenDetectionEnabled = true

    private let captureRect: NSRect
    private let captureRectCG: CGRect
    private let backingScale: CGFloat
    private let captureQueue = DispatchQueue(label: "bettershot.scrollcapture", qos: .userInitiated)

    private var shotA: CGImage?
    /// The frame of the last strip. The first one is the whole picture.
    private var joined: CGImage?
    /// How far a hand, or Auto Scroll, has gone to the right and down since `shotA`.
    private var way = CGSize.zero
    /// The rows of a pinned header in the last strip, and the page that the top of this strip has covered.
    private var headerHeight = 0
    private var covered: CGImage?
    private var rightMarginPx = 0
    private var rightMarginDetected = false

    private var scrollMonitorGlobal: Any?
    private var scrollMonitorLocal: Any?
    private var autoScrollTask: Task<Void, Never>?
    private var targetAppPID: pid_t = 0

    private let manualCaptureInterval: TimeInterval = 0.15
    private var lastCaptureTime: TimeInterval = 0
    private var settlementTimer: Timer?
    private let settlementInterval: TimeInterval = 0.25
    private let maxMatchNotFound = 8

    private var isCapturing = false

    /// How far a hand has scrolled each way. A page can also move by itself, so pictures alone never turn a capture.
    private var scrolled = CGSize.zero

    /// The hand goes sideways, and no strip has given the capture its direction yet.
    private var isHandSideways: Bool { stripCount == 1 && !isTurned && scrolled.width > scrolled.height }

    /// `above`: the page has gone back, and it is so many rows above the last strip.
    private enum Step: Equatable { case appended, unchanged, tooSmall, above(Int), unmatched, lost }

    private typealias WindowListCreateImage = @convention(c) (
        CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption) -> Unmanaged<CGImage>?

    /// `CGWindowListCreateImage` is hidden from Swift at this deployment target but still ships; it is several times faster than ScreenCaptureKit for single frames.
    private static let createWindowListImage: WindowListCreateImage? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")
            .map { unsafeBitCast($0, to: WindowListCreateImage.self) }

    init(captureRect: NSRect, screen: NSScreen) {
        self.captureRect = captureRect
        self.backingScale = screen.backingScaleFactor
        let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
        captureRectCG = CGRect(x: captureRect.minX, y: primaryHeight - captureRect.maxY,
                               width: captureRect.width, height: captureRect.height)
    }

    func startSession() async {
        guard !isActive, !isCancelled, !didFinishSession else { return }

        let ud = UserDefaults.standard
        autoScrollSpeed = min(4, max(1, ud.object(forKey: "scrollAutoScrollSpeed") as? Int ?? 3))
        maxScrollHeight = ud.object(forKey: "scrollMaxHeight") as? Int ?? 30_000
        frozenDetectionEnabled = ud.object(forKey: "scrollFrozenDetection") as? Bool ?? true
        resolveTargetApp()

        isActive = true
        isCapturing = true
        defer { isCapturing = false }

        guard let firstFrame = await captureSettledFrame() else {
            if !isCancelled { finishSession(with: nil) }
            return
        }
        guard isActive, !isCancelled else { return }
        shotA = firstFrame
        stitchedImage = firstFrame
        stripCount = 1
        await emitPreview()
        onStripAdded?(stripCount)

        guard !isStopping else { return }
        startManualScrollMonitors()
        if ud.bool(forKey: "scrollAutoScrollEnabled") { toggleAutoScroll() }
    }

    func stopSession() {
        guard isActive, !isStopping else { return }
        isStopping = true
        stopAutoScroll()
        removeManualScrollMonitors()
        Task {
            await settledCapture(final: true)
            if isTurned, let turned = stitchedImage {
                stitchedImage = await onCaptureQueue { Self.turned(turned) }
                isTurned = false
            }
            if isActive { finishSession(with: stitchedImage) }
        }
    }

    func cancelSession() {
        isCancelled = true
        endSession()
    }

    private func finishSession(with image: CGImage?) {
        guard !didFinishSession else { return }
        didFinishSession = true
        endSession()
        onSessionDone?(image.map { NSImage(cgImage: $0, size: pointSize(of: $0)) })
    }

    private func endSession() {
        isActive = false
        stopAutoScroll()
        removeManualScrollMonitors()
    }

    private func pointSize(of image: CGImage) -> CGSize {
        CGSize(width: CGFloat(image.width) / backingScale, height: CGFloat(image.height) / backingScale)
    }

    private func resolveTargetApp() {
        let point = CGPoint(x: captureRectCG.midX, y: captureRectCG.midY)
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID) as? [[String: Any]] else { return }
        for info in windows {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), rect.contains(point),
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != ProcessInfo.processInfo.processIdentifier else { continue }
            targetAppPID = pid
            NSRunningApplication(processIdentifier: pid)?.activate(options: [])
            return
        }
    }

    private func captureFrame() -> CGImage? {
        if let frameSource { return frameSource() }
        let options: CGWindowListOption = captureBelowWindowID == kCGNullWindowID
            ? .optionOnScreenOnly : .optionOnScreenBelowWindow
        return Self.createWindowListImage?(captureRectCG, options, captureBelowWindowID,
                                           .boundsIgnoreFraming)?.takeRetainedValue()
    }

    /// Grabs frames until two consecutive TIFF representations match byte for byte, returning the last frame if the content keeps animating.
    private func captureSettledFrame() async -> CGImage? {
        var previousTIFF: Data?
        var previousFrame: CGImage?
        var waitNs: UInt64 = 10_000_000

        for _ in 0..<12 {
            guard !isCancelled, !Task.isCancelled else { return nil }
            guard let frame = captureFrame() else {
                try? await Task.sleep(nanoseconds: 30_000_000)
                continue
            }
            let tiff = await onCaptureQueue { NSBitmapImageRep(cgImage: frame).tiffRepresentation }
            guard !isCancelled, !Task.isCancelled else { return nil }
            if let tiff, tiff == previousTIFF { return frame }
            previousTIFF = tiff
            previousFrame = frame
            try? await Task.sleep(nanoseconds: waitNs)
            waitNs = min(waitNs * 3 / 2, 80_000_000)
        }
        return previousFrame
    }

    private func onCaptureQueue<T>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            captureQueue.async { continuation.resume(returning: work()) }
        }
    }

    /// For a hand that goes sideways. The first clear movement turns the capture, and it stays so.
    /// Returns the step for a frame that must wait, and nil when `frame` can be joined.
    private func findDirection(from previous: CGImage, to frame: CGImage, final: Bool) async -> Step? {
        let (sideways, down) = await onCaptureQueue { Self.shifts(previous: previous, current: frame) }
        if let down, down != 0 {
            scrolled.width = 0
            return nil
        }
        guard let shift = sideways else { return .lost }
        guard shift != 0 else { return .unchanged }
        guard shift > 0 else { return .above(-shift) }
        guard let canvas = stitchedImage else { return .unmatched }
        guard final || shift >= frame.width / 10 else { return .tooSmall }
        let turned = await onCaptureQueue { (previous: Self.turned(previous), canvas: Self.turned(canvas)) }
        guard let turnedPrevious = turned.previous, let turnedCanvas = turned.canvas else { return .unmatched }
        shotA = turnedPrevious
        stitchedImage = turnedCanvas
        isTurned = true
        return nil
    }

    @discardableResult
    private func process(_ upright: CGImage, final: Bool = false) async -> Step {
        guard let last = shotA else {
            shotA = upright
            return .unmatched
        }
        // The hand can go on while this looks for the place.
        let way = self.way
        if isHandSideways, let step = await findDirection(from: last, to: upright, final: final) {
            return step
        }
        guard let frame = isTurned ? await onCaptureQueue({ Self.turned(upright) }) : upright,
              let previous = shotA else { return .unmatched }
        if !rightMarginDetected { detectRightMargin(current: frame, previous: previous) }

        let excludedRight = rightMarginPx
        let rows = Int(((isTurned ? way.width : way.height) * backingScale).rounded())
        let offset = await onCaptureQueue {
            ScrollFrameAnalyzer.rowShift(current: frame, previous: previous, rightMarginPx: excludedRight, way: rows)
        }
        guard isActive, !isCancelled, !Task.isCancelled else { return .unmatched }
        guard let offset else { return .lost }
        guard offset >= 0 else { return .above(-offset) }
        guard offset > 0 || final else {
            compareNext(with: frame, after: way)
            return .unchanged
        }
        guard final || offset >= frame.height / 10 else { return .tooSmall }

        guard let existing = stitchedImage else { return .unmatched }
        let (findsHeaders, lastHeader, covered, joined) = (frozenDetectionEnabled, headerHeight, self.covered, self.joined ?? existing)
        let strip = await onCaptureQueue { () -> (page: CGImage?, header: Int, covered: CGImage?) in
            if offset == 0 {
                // Only what has changed since the last strip is new. A bar that floats over the page was there before.
                let changed = ScrollFrameAnalyzer.firstChange(current: frame, previous: joined, rightMarginPx: excludedRight)
                return (Self.mergedImage(existing: existing, currentFrame: frame, offsetPx: 0, headerHeight: max(lastHeader, changed)), lastHeader, nil)
            }
            let (header, kept, bar) = !findsHeaders ? (0, 0, 0..<0)
                : ScrollFrameAnalyzer.headerRows(current: frame, previous: previous, shift: offset, rightMarginPx: excludedRight)
            // The strip before has this header too, and it can be new there. Then the page comes back.
            let uncovered = [CGRect(x: 0, y: 0, width: frame.width, height: header),
                             CGRect(x: bar.lowerBound, y: header, width: bar.count, height: kept - header + Self.shadowRows(frame))]
                .compactMap { part in covered?.cropping(to: part).map { ($0, part.origin) } }
            let top = existing.height + offset - frame.height
            return (Self.mergedImage(existing: existing, currentFrame: frame, offsetPx: offset, headerHeight: kept, bar: bar, uncovered: uncovered), header,
                    Self.picture(rows: min(frame.height / 5, frame.height - offset), of: [(existing, CGPoint(x: 0, y: -top))]
                                 + uncovered.map { ($0, CGPoint(x: $1.x, y: $1.y - CGFloat(offset))) }))
        }
        guard isActive, !isCancelled, !Task.isCancelled, let merged = strip.page else { return .unmatched }

        stitchedImage = merged
        self.joined = frame
        headerHeight = strip.header
        self.covered = strip.covered
        compareNext(with: frame, after: way)
        stripCount += 1
        await emitPreview()
        onStripAdded?(stripCount)
        if maxScrollHeight > 0 && merged.height >= maxScrollHeight { stopSession() }
        return .appended
    }

    private func compareNext(with frame: CGImage, after done: CGSize) {
        shotA = frame
        way = CGSize(width: way.width - done.width, height: way.height - done.height)
    }

    /// Pixels the content moved to the left and up between two frames; nil where no shift explains the change.
    nonisolated static func shifts(previous: CGImage, current: CGImage) -> (sideways: Int?, down: Int?) {
        guard let turnedPrevious = turned(previous), let turnedCurrent = turned(current) else { return (nil, nil) }
        return (ScrollFrameAnalyzer.rowShift(current: turnedCurrent, previous: turnedPrevious),
                ScrollFrameAnalyzer.rowShift(current: current, previous: previous))
    }

    /// Swaps rows and columns: right becomes down, pinned columns become the header, and a scroll bar
    /// at the bottom comes to the right edge. Turning twice gives the image back.
    nonisolated static func turned(_ image: CGImage) -> CGImage? {
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: nil, width: image.height, height: image.width,
                                      bitsPerComponent: 8, bytesPerRow: image.height * 4,
                                      space: colorSpace, bitmapInfo: bitmapInfo) else { return nil }
        context.interpolationQuality = .none
        context.concatenate(CGAffineTransform(a: 0, b: -1, c: -1, d: 0,
                                              tx: CGFloat(image.height), ty: CGFloat(image.width)))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    /// The shadow of a bar fades out so slowly that its last rows look like the page. The strip before has them without it.
    nonisolated private static func shadowRows(_ frame: CGImage) -> Int { frame.height / 40 }

    /// Appends `offsetPx` rows and redraws everything below the pinned header from the newer frame, so content that faded or loaded in late is kept settled.
    /// Below `bar`, the columns of the header, its shadow is left out. `uncovered` goes to the top of the strip before.
    nonisolated static func mergedImage(existing: CGImage, currentFrame: CGImage, offsetPx: Int, headerHeight: Int = 0, bar: Range<Int> = 0..<0,
                                        uncovered: [(image: CGImage, place: CGPoint)] = []) -> CGImage? {
        // A header that was taken too high must leave no gap after a longer step.
        let header = max(0, min(headerHeight, currentFrame.height - offsetPx))
        guard existing.width == currentFrame.width, offsetPx >= 0, header < currentFrame.height,
              currentFrame.height <= existing.height + offsetPx,
              let body = currentFrame.cropping(to: CGRect(x: 0, y: header, width: currentFrame.width,
                                                          height: currentFrame.height - header)) else { return nil }
        let top = CGFloat(existing.height - currentFrame.height)
        let start = CGPoint(x: 0, y: top + CGFloat(offsetPx + header))
        let shadow = CGRect(x: bar.lowerBound, y: Int(start.y), width: bar.count, height: shadowRows(currentFrame))
        return picture(rows: existing.height + offsetPx, of: [(existing, .zero)] + uncovered.map { ($0, CGPoint(x: $1.x, y: $1.y + top)) }
                       + [(body, start)] + [existing.cropping(to: shadow)].compactMap { $0.map { ($0, shadow.origin) } })
    }

    /// Draws parts of a page over each other. The place of a part is its upper left corner, and it can be outside of the picture.
    nonisolated private static func picture(rows: Int, of parts: [(image: CGImage, place: CGPoint)]) -> CGImage? {
        guard let first = parts.first?.image else { return nil }
        let colorSpace = first.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: nil, width: first.width, height: rows,
                                      bitsPerComponent: 8, bytesPerRow: first.width * 4,
                                      space: colorSpace, bitmapInfo: bitmapInfo) else { return nil }
        for (image, place) in parts {
            context.draw(image, in: CGRect(x: place.x, y: CGFloat(rows - image.height) - place.y, width: CGFloat(image.width), height: CGFloat(image.height)))
        }
        return context.makeImage()
    }

    func toggleAutoScroll() {
        guard isActive, !isStopping, stitchedImage != nil else { return }
        if autoScrollActive {
            stopAutoScroll()
            // The page has moved on since the last strip. With one more step, the two could not be joined any more.
            Task { await settledCapture() }
            return
        }
        guard ShortcutService.hasAccessibilityPermission else {
            onStatusMessage?("Allow Accessibility in Settings, then retry Auto Scroll.")
            ShortcutService.requestAccessibilityPermission()
            return
        }
        guard targetAppPID != 0 else {
            onStatusMessage?("No target app found. Cancel and reselect the area.")
            return
        }
        onStatusMessage?(nil)
        settlementTimer?.invalidate()
        settlementTimer = nil
        autoScrollActive = true
        onAutoScrollChanged?(true)

        let point = CGPoint(x: captureRectCG.midX, y: captureRectCG.midY)
        CGWarpMouseCursorPosition(point)
        NSRunningApplication(processIdentifier: targetAppPID)?.activate(options: [])
        autoScrollTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            await self?.autoScrollLoop(point: point)
        }
    }

    /// Posts continuous pixel scrolls, which scroll utilities such as Mac Mouse Fix pass through without reversing or smoothing them.
    private func autoScrollLoop(point: CGPoint) async {
        // How often it has lost its place since the last strip, and how often the page has rested, as it does at its end.
        var failures = 0
        var rests = 0
        var share: CGFloat = 1
        // What a hand has scrolled is joined first. Together with one more step, it could be too far.
        var isFirst = true
        // After a lost step, it goes back this way and looks again. By then, photos may have loaded.
        var back: Int32 = 0
        // How often the page has ended since the last strip.
        var ends = 0
        var goesSideways = false
        while isActive && autoScrollActive && !Task.isCancelled {
            if isCapturing {
                try? await Task.sleep(nanoseconds: 20_000_000)
                continue
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == targetAppPID else {
                stopAutoScroll()
                return
            }
            let sideways = isTurned || goesSideways
            let length = sideways ? captureRect.width - CGFloat(headerHeight) / backingScale : captureRect.height
            let way = isFirst || back > 0 ? 0 : Int32(max(1, length * CGFloat(autoScrollSpeed) / 8 * share))
            scroll(by: way, sideways: sideways, at: point)
            isCapturing = true
            try? await Task.sleep(nanoseconds: 50_000_000)
            var step = Step.unmatched
            if let frame = await captureSettledFrame(), isActive, !Task.isCancelled {
                step = await process(frame)
            }
            isCapturing = false
            guard isActive, autoScrollActive, !Task.isCancelled else { return }
            if isFirst, let message = message(for: step) {
                // The hand has left the reach of the last strip, and every step would lead further away.
                stopAutoScroll()
                onStatusMessage?(message)
                return
            }
            if step == .appended || isFirst {
                failures = 0
                rests = 0
                if step == .appended { share = min(1, 2 * share) }
                // A short way to the side gives no strip yet, but it gives the direction.
                goesSideways = step == .tooSmall && isHandSideways
                isFirst = false
                back = 0
                ends = 0
            } else if back > 0 {
                if case .above(let rows) = step {
                    // It went back further than it had gone on, so the page ended there. A film or the scroll bar hid that.
                    // More of the page may load, or a shorter step may join its last rows.
                    scroll(by: back, sideways: sideways, at: point)
                    ends += 1
                    if ends == 3 { return Int(CGFloat(back) * backingScale) - rows > 2 ? loseAutoScroll() : stopSession() }
                    failures = 0
                }
                back = 0
            } else {
                if step == .unchanged || step == .tooSmall { rests += 1 } else { failures += 1 }
                if step == .lost {
                    // A banner that stays can hide so much that the page needs smaller steps.
                    scroll(by: -way, sideways: sideways, at: point)
                    back = way
                    share = max(0.25, share / 2)
                }
                if rests >= maxMatchNotFound { return stopSession() }
                if failures >= maxMatchNotFound { return loseAutoScroll() }
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// More of the page is there. A hand can go on from here.
    private func loseAutoScroll() {
        stopAutoScroll()
        onStatusMessage?("Auto Scroll lost its place. Scroll on by hand.")
    }

    private func scroll(by step: Int32, sideways: Bool, at point: CGPoint) {
        guard step != 0 else { return }
        if sideways { way.width += CGFloat(step) } else { way.height += CGFloat(step) }
        let event = Self.scrollEvent(step: step, sideways: sideways)
        event?.location = point
        event?.post(tap: .cghidEventTap)
    }

    /// Scrolls down, or to the right.
    nonisolated static func scrollEvent(step: Int32, sideways: Bool) -> CGEvent? {
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: sideways ? 2 : 1,
                wheel1: sideways ? 0 : -step, wheel2: sideways ? -step : 0, wheel3: 0)
    }

    private func stopAutoScroll() {
        autoScrollTask?.cancel()
        autoScrollTask = nil
        guard autoScrollActive else { return }
        autoScrollActive = false
        onAutoScrollChanged?(false)
    }

    private func startManualScrollMonitors() {
        scrollMonitorGlobal = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.onManualScrollEvent(event)
        }
        scrollMonitorLocal = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.onManualScrollEvent(event)
            return event
        }
    }

    private func removeManualScrollMonitors() {
        settlementTimer?.invalidate()
        settlementTimer = nil
        if let monitor = scrollMonitorGlobal { NSEvent.removeMonitor(monitor) }
        if let monitor = scrollMonitorLocal { NSEvent.removeMonitor(monitor) }
        scrollMonitorGlobal = nil
        scrollMonitorLocal = nil
    }

    func handScrolled(by delta: CGSize) {
        way = CGSize(width: way.width - delta.width, height: way.height - delta.height)
        scrolled.width += abs(delta.width)
        scrolled.height += abs(delta.height)
    }

    private func onManualScrollEvent(_ event: NSEvent) {
        guard isActive, !isStopping, !autoScrollActive, captureRect.contains(NSEvent.mouseLocation) else { return }
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 40  // A mouse wheel counts lines. Browsers go so far for one.
        handScrolled(by: CGSize(width: event.scrollingDeltaX * unit, height: event.scrollingDeltaY * unit))

        settlementTimer?.invalidate()
        settlementTimer = Timer.scheduledTimer(withTimeInterval: settlementInterval, repeats: false) { [weak self] _ in
            Task { @MainActor in await self?.settledCapture() }
        }

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastCaptureTime >= manualCaptureInterval else { return }
        lastCaptureTime = now
        Task { await grabAndProcess() }
    }

    private func grabAndProcess() async {
        guard isActive, !isStopping, !isCapturing, let frame = captureFrame() else { return }
        isCapturing = true
        defer { isCapturing = false }
        await process(frame)
    }

    func settledCapture(final: Bool = false) async {
        while isActive && isCapturing {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        guard isActive, final || (!isStopping && !autoScrollActive) else { return }
        isCapturing = true
        defer { isCapturing = false }
        var step = Step.lost
        // A film can spoil one look, and after Stop there is no other.
        for _ in 0..<(final ? 3 : 1) where step == .lost {
            guard let frame = await captureSettledFrame(), isActive else { return }
            step = await process(frame, final: final)
        }
        let message = message(for: step)
        // On the way back, the message stays until the parts join again.
        if message != nil || step != .lost { onStatusMessage?(message) }
    }

    /// The parts join again as soon as they overlap. After a short way, it is a film that has changed the page.
    private func message(for step: Step) -> String? {
        step == .lost && abs(way.width) + abs(way.height) > min(captureRect.width, captureRect.height) / 3
            ? "Moved too far. Scroll back a little." : nil
    }

    private func detectRightMargin(current: CGImage, previous: CGImage) {
        guard let scrollbarWidth = ScrollFrameAnalyzer.scrollbarWidth(current: current, previous: previous) else { return }
        rightMarginDetected = true
        if scrollbarWidth >= 3 && scrollbarWidth <= 40 {
            rightMarginPx = scrollbarWidth + 4
        }
    }

    private func emitPreview() async {
        guard let image = stitchedImage, onPreviewUpdated != nil else { return }
        let sideways = isTurned
        let breadth = sideways ? ScrollCapturePreviewPanel.previewHeight : ScrollCapturePreviewPanel.previewWidth
        let scale = min(1, breadth * backingScale / CGFloat(image.width))
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let preview = await onCaptureQueue {
            let small = (try? AnnotationScenePreviewRenderer.downscaled(image, scale: scale, colorSpace: colorSpace)) ?? image
            return sideways ? Self.turned(small) ?? small : small
        }
        guard isActive, !isCancelled, image === stitchedImage else { return }
        onPreviewUpdated?(NSImage(cgImage: preview, size: pointSize(of: preview)))
    }
}
