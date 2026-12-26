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

    /// Checks scroll a synthetic page here instead of the screen, and with a clock of their own a slow machine changes nothing.
    var frameSource: (() -> CGImage?)?
    var clock = { ProcessInfo.processInfo.systemUptime }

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
    /// How far a hand, or Auto Scroll, has gone to the right and down since `shotA`. The end of the page can have cut off up to
    /// `forward` of it. That leaves out the way back. A mouse wheel counts lines, so its way is only a guess.
    private var way = (all: SIMD2<Double>.zero, forward: SIMD2<Double>.zero, isGuess: false)
    /// The last look has shown the whole way, and the hand has rested since. Now only something else can move the page, such as a key.
    private var isFollowed = false
    /// The steps of a hand in the last quarter of a second. The page can show them later. Auto Scroll waits for the page.
    private var recent: [(time: TimeInterval, step: SIMD2<Double>, isExact: Bool)] = []
    /// The bars of the last strip, and the page that the top of this strip has covered.
    private var bars = ScrollFrameAnalyzer.Bars()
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
            // In front of a film this would wait for a long time. Meanwhile the hand can scroll on, and no other look would see the page.
            if settlementTimer?.isValid == true { return frame }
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
        let way = self.way, now = clock()
        recent.removeAll { now - $0.time > settlementInterval }
        let late = recent.reduce(.zero) { $0 + $1.step }
        if isHandSideways, let step = await findDirection(from: last, to: upright, final: final) {
            return step
        }
        guard let frame = isTurned ? await onCaptureQueue({ Self.turned(upright) }) : upright,
              let previous = shotA else { return .unmatched }
        if !rightMarginDetected { detectRightMargin(current: frame, previous: previous) }

        let excludedRight = rightMarginPx
        let (rows, forward, lateRows, isFollowed) = (pixels(way.all), pixels(way.forward), pixels(late), self.isFollowed)
        let less = way.isGuess || isFollowed ? nil : forward
        let offset = await onCaptureQueue {
            ScrollFrameAnalyzer.rowShift(current: frame, previous: previous, rightMarginPx: excludedRight, way: rows, less: less)
                // A key can have moved the page far from where the hand has left it.
                ?? (isFollowed ? ScrollFrameAnalyzer.rowShift(current: frame, previous: previous, rightMarginPx: excludedRight) : nil)
        }
        guard isActive, !isCancelled, !Task.isCancelled else { return .unmatched }
        guard let offset else { return .lost }
        let isNext = final || offset == 0 || offset >= frame.height / 10
        // Where the way is only a guess, the place is less certain too. Then the sum of all steps says more.
        if isNext || !way.isGuess {
            // Of the rest of the way, the page can still show the last steps. Its end has cut off the others.
            let rest = min(max(rows - offset, min(0, lateRows)), max(0, lateRows))
            self.way.all += points(offset + rest) - way.all
            self.way.forward += points(min(forward, max(0, rest))) - way.forward
        }
        self.isFollowed = recent.isEmpty || pixels(self.way.all) == offset
        guard offset >= 0 else { return .above(-offset) }
        guard isNext else { return .tooSmall }
        guard offset > 0 || final else {
            compareNext(with: frame, at: offset)
            return .unchanged
        }

        guard let existing = stitchedImage else { return .unmatched }
        let (findsHeaders, lastBars, covered, joined) = (frozenDetectionEnabled, bars, self.covered, self.joined ?? existing)
        let strip = await onCaptureQueue { () -> (page: CGImage?, bars: ScrollFrameAnalyzer.Bars, covered: CGImage?) in
            let top = existing.height - frame.height
            if offset == 0 {
                // Only what has changed since the last strip is new, such as a photo. What the bars of that strip cover stays.
                let changes = ScrollFrameAnalyzer.firstChanges(current: frame, previous: joined).compactMap { columns, row in
                    let row = max(row, lastBars.header)
                    return frame.cropping(to: CGRect(x: columns.lowerBound, y: row, width: columns.count, height: frame.height - row))
                        .map { (image: $0, place: CGPoint(x: columns.lowerBound, y: row)) }
                }
                let parts = changes + Self.page(under: lastBars, from: lastBars.header, in: existing, at: top, before: frame, at: 0)
                return (changes.isEmpty ? nil : Self.picture(rows: existing.height, of: [(existing, .zero)] + Self.moved(parts, by: top)), lastBars, nil)
            }
            let bars = findsHeaders ? ScrollFrameAnalyzer.bars(current: frame, previous: previous, shift: offset, rightMarginPx: excludedRight) : .init()
            // The strip before has this header too, and it can be new there. Then the page comes back.
            let uncovered = covered.map { Self.page(under: bars, from: 0, in: $0, at: 0, before: existing, at: top) } ?? []
            return (Self.mergedImage(existing: existing, currentFrame: frame, offsetPx: offset, headerHeight: bars.kept, bars: bars, uncovered: uncovered), bars,
                    Self.picture(rows: min(frame.height / 4, frame.height - offset), of: Self.moved([(existing, CGPoint(x: 0, y: -top))] + uncovered, by: -offset)))
        }
        guard isActive, !isCancelled, !Task.isCancelled, let merged = strip.page else { return .unmatched }

        stitchedImage = merged
        self.joined = frame
        bars = strip.bars
        self.covered = strip.covered
        compareNext(with: frame, at: offset)
        stripCount += 1
        await emitPreview()
        onStripAdded?(stripCount)
        if maxScrollHeight > 0 && merged.height >= maxScrollHeight { stopSession() }
        return .appended
    }

    private func compareNext(with frame: CGImage, at offset: Int) {
        shotA = frame
        way.all -= points(offset)
        way.isGuess = recent.contains { !$0.isExact }
    }

    private func go(by step: SIMD2<Double>, isExact: Bool = true) {
        way.all += step
        isFollowed = false
        if isExact { way.forward += pointwiseMax(step, .zero) } else { way.isGuess = true }
    }

    /// The part of a way along the capture.
    private func pixels(_ way: SIMD2<Double>) -> Int {
        Int(((isTurned ? way.x : way.y) * backingScale).rounded())
    }

    private func points(_ rows: Int) -> SIMD2<Double> {
        let points = Double(rows) / backingScale
        return isTurned ? [points, 0] : [0, points]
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

    /// Appends `offsetPx` rows and redraws everything below the pinned header from the newer frame, so content that faded or loaded in late is kept settled.
    /// `uncovered` goes to the top of the strip before.
    nonisolated static func mergedImage(existing: CGImage, currentFrame: CGImage, offsetPx: Int, headerHeight: Int = 0, bars: ScrollFrameAnalyzer.Bars = .init(),
                                        uncovered: [(image: CGImage, place: CGPoint)] = []) -> CGImage? {
        // A header that was taken too high must leave no gap after a longer step.
        let header = max(0, min(headerHeight, currentFrame.height - offsetPx))
        guard existing.width == currentFrame.width, offsetPx >= 0, header < currentFrame.height,
              currentFrame.height <= existing.height + offsetPx,
              let body = currentFrame.cropping(to: CGRect(x: 0, y: header, width: currentFrame.width,
                                                          height: currentFrame.height - header)) else { return nil }
        let top = existing.height - currentFrame.height
        let new = [(body, CGPoint(x: 0, y: header))] + page(under: bars, from: header, in: existing, at: top + offsetPx, before: currentFrame, at: 0)
        return picture(rows: existing.height + offsetPx, of: [(existing, .zero)] + moved(uncovered, by: top) + moved(new, by: top + offsetPx))
    }

    nonisolated private static func moved(_ parts: [(image: CGImage, place: CGPoint)], by rows: Int) -> [(image: CGImage, place: CGPoint)] {
        parts.map { ($0, CGPoint(x: $1.x, y: $1.y + CGFloat(rows))) }
    }

    /// What the bars of a frame cover from its row `first` on, out of an older look at the page. The frame begins at the row `oldTop`
    /// of that look, and at `newTop` of the newer one.
    nonisolated private static func page(under bars: ScrollFrameAnalyzer.Bars, from first: Int, in old: CGImage, at oldTop: Int,
                                         before new: CGImage, at newTop: Int) -> [(image: CGImage, place: CGPoint)] {
        guard bars.kept > 0 else { return [] }
        func part(_ image: CGImage, _ top: Int, _ columns: Range<Int>, _ from: Int, _ to: Int) -> (image: CGImage, place: CGPoint)? {
            let from = max(first, from)
            return image.cropping(to: CGRect(x: columns.lowerBound, y: top + from, width: columns.count, height: max(0, to - from)))
                .map { ($0, CGPoint(x: columns.lowerBound, y: from)) }
        }
        // The shadow of a bar fades out so slowly that its last rows look like the page. Where the page below them has changed as
        // well, it is no shadow, but for example a photo that has loaded.
        let (all, end, shadow) = (0..<old.width, bars.kept, (new.height - newTop) / 40)
        let below = [part(old, oldTop, all, end + shadow, end + 2 * shadow), part(new, newTop, all, end + shadow, end + 2 * shadow)]
            .compactMap { $0.flatMap { picture(rows: $0.image.height, of: [($0.image, .zero)]) } }
        let still = below.count == 2 ? ScrollFrameAnalyzer.firstChanges(current: below[0], previous: below[1], above: 32).filter { $0.row == below[0].height }.map(\.columns) : []
        let start = end - bars.header > shadow ? end : bars.header  // Between two side bars, these rows have the page.
        return ([part(old, oldTop, all, 0, bars.header)] + bars.columns.map { part(old, oldTop, $0, bars.header, end) }
                + still.map { part(old, oldTop, $0, start, end + shadow) }).compactMap { $0 }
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
            let length = sideways ? captureRect.width - CGFloat(bars.header) / backingScale : captureRect.height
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
                // At the end of a feed, the row with "Loading" can go away. Then the page is a little shorter.
                if step == .lost || step == .unmatched { failures += 1 } else { rests += 1 }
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
        go(by: sideways ? [Double(step), 0] : [0, Double(step)])
        let event = Self.scrollEvent(step: step, sideways: sideways)
        event?.location = point
        event?.setIntegerValueField(.eventSourceUserData, value: Self.ownEvent)
        event?.post(tap: .cghidEventTap)
    }

    /// The last step of Auto Scroll comes back when it has ended. It is no hand, and the message about a lost place must stay.
    private static let ownEvent: Int64 = 0x5363_726F_6C6C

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

    func handScrolled(by delta: CGSize, isExact: Bool = true) {
        let step = SIMD2<Double>(-delta.width, -delta.height)
        go(by: step, isExact: isExact)
        recent.append((clock(), step, isExact))
        scrolled.width += abs(delta.width)
        scrolled.height += abs(delta.height)
    }

    private func onManualScrollEvent(_ event: NSEvent) {
        guard isActive, !isStopping, !autoScrollActive, captureRect.contains(NSEvent.mouseLocation),
              event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Self.ownEvent else { return }
        let isExact = event.hasPreciseScrollingDeltas
        let unit: CGFloat = isExact ? 1 : 40  // A mouse wheel counts lines. Browsers go so far for one.
        handScrolled(by: CGSize(width: event.scrollingDeltaX * unit, height: event.scrollingDeltaY * unit), isExact: isExact)

        settlementTimer?.invalidate()
        settlementTimer = Timer.scheduledTimer(withTimeInterval: settlementInterval, repeats: false) { [weak self] _ in
            Task { @MainActor in await self?.settledCapture() }
        }

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastCaptureTime >= manualCaptureInterval else { return }
        lastCaptureTime = now
        Task { await grabAndProcess() }
    }

    /// A look while the hand scrolls. The page can still be behind it.
    func grabAndProcess() async {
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
        if !final { recent = [] }  // The page has had the time to follow.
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
        step == .lost && abs(way.all.x) + abs(way.all.y) > min(captureRect.width, captureRect.height) / 3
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
