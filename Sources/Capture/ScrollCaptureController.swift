import Cocoa
import Vision

// Scroll registration, settlement and auto-scroll adapted from MacShot (GPLv3).
// See Resources/Licenses/MacShot.txt.

@MainActor
final class ScrollCaptureController {

    private(set) var stripCount = 0
    private(set) var stitchedImage: CGImage?
    private(set) var isActive = false
    private(set) var autoScrollActive = false
    private(set) var frozenTopHeight: CGFloat = 0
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
    private var headerHeight = 0
    private var headerDetectionDone = false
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

    private enum Step { case appended, unchanged, tooSmall, unmatched, lost }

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
        if let down, down != 0 { return nil }
        guard let shift = sideways else { return .lost }
        guard shift != 0 else { return .unchanged }
        guard shift > 0, let canvas = stitchedImage else { return .unmatched }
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
        if stripCount == 1, !isTurned, scrolled.width > scrolled.height,
           let step = await findDirection(from: last, to: upright, final: final) {
            return step
        }
        guard let frame = isTurned ? await onCaptureQueue({ Self.turned(upright) }) : upright,
              let previous = shotA else { return .unmatched }
        if !rightMarginDetected { detectRightMargin(current: frame, previous: previous) }

        let knownHeader = headerDetectionDone ? headerHeight : nil
        let excludedRight = rightMarginPx
        let sideways = isTurned
        let offset = await onCaptureQueue {
            // Vision takes rows that look alike for one another, so it only helps where no exact shift fits,
            // such as on a page that fades in or plays a video.
            let exact = ScrollFrameAnalyzer.rowShift(current: frame, previous: previous)
            if sideways || exact ?? 0 != 0 { return exact }
            // Pinned rows hold the registration in place, so the first join must leave them out as well.
            let excludedTop = knownHeader
                ?? ScrollFrameAnalyzer.frozenTopRows(current: frame, previous: previous, rightMarginPx: excludedRight) ?? 0
            return Self.visionScrollOffset(previous: previous, current: frame,
                                           excludedTop: excludedTop, excludedRight: excludedRight)
        }
        guard isActive, !isCancelled, !Task.isCancelled else { return .unmatched }
        guard let offset else { return .lost }
        guard offset >= 0 else { return .unmatched }
        guard offset > 0 || final else {
            shotA = frame
            return .unchanged
        }
        guard final || offset >= frame.height / 10 else { return .tooSmall }

        if frozenDetectionEnabled && !headerDetectionDone {
            detectHeader(current: frame, previous: previous, shiftPx: offset)
        }
        guard let existing = stitchedImage else { return .unmatched }
        let header = headerDetectionDone ? headerHeight : 0
        let merged = await onCaptureQueue {
            Self.mergedImage(existing: existing, currentFrame: frame, offsetPx: offset, headerHeight: header)
        }
        guard isActive, !isCancelled, !Task.isCancelled, let merged else { return .unmatched }

        stitchedImage = merged
        shotA = frame
        stripCount += 1
        await emitPreview()
        onStripAdded?(stripCount)
        if maxScrollHeight > 0 && merged.height >= maxScrollHeight { stopSession() }
        return .appended
    }

    /// Vertical content shift in pixels between two frames, measured by Vision with the header and scrollbar cropped out.
    nonisolated static func visionScrollOffset(previous: CGImage, current: CGImage,
                                               excludedTop: Int, excludedRight: Int) -> Int? {
        guard previous.width == current.width, previous.height == current.height else { return nil }
        let top = min(max(0, excludedTop), current.height / 5)
        let crop = CGRect(x: 0, y: top, width: current.width - max(0, excludedRight), height: current.height - top)
        guard crop.width > 20, crop.height > 20,
              let old = previous.cropping(to: crop), let new = current.cropping(to: crop) else { return nil }
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: old)
        guard (try? VNImageRequestHandler(cgImage: new, options: [:]).perform([request])) != nil,
              let result = request.results?.first as? VNImageTranslationAlignmentObservation,
              let shift = ScrollFrameAnalyzer.validatedVerticalShift(result.alignmentTransform.ty,
                                                                     frameHeight: old.height) else { return nil }
        return Int(shift.rounded())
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
    nonisolated static func mergedImage(existing: CGImage, currentFrame: CGImage,
                                        offsetPx: Int, headerHeight: Int = 0) -> CGImage? {
        // A page that starts empty makes the header look too high. After a longer step, that would leave a gap.
        let header = max(0, min(headerHeight, currentFrame.height - offsetPx))
        guard existing.width == currentFrame.width, offsetPx >= 0, header < currentFrame.height,
              currentFrame.height <= existing.height + offsetPx,
              let body = currentFrame.cropping(to: CGRect(x: 0, y: header, width: currentFrame.width,
                                                          height: currentFrame.height - header)) else { return nil }
        let width = currentFrame.width
        let totalHeight = existing.height + offsetPx
        let colorSpace = existing.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: nil, width: width, height: totalHeight,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: colorSpace, bitmapInfo: bitmapInfo) else { return nil }
        context.draw(existing, in: CGRect(x: 0, y: offsetPx, width: width, height: existing.height))
        context.draw(body, in: CGRect(x: 0, y: 0, width: width, height: body.height))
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
        var failures = 0
        // What a hand has scrolled is joined first. Together with one more step, it could be too far.
        var isFirst = true
        while isActive && autoScrollActive && !Task.isCancelled {
            if isCapturing {
                try? await Task.sleep(nanoseconds: 20_000_000)
                continue
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == targetAppPID else {
                stopAutoScroll()
                return
            }
            if !isFirst {
                let length = isTurned ? captureRect.width - frozenTopHeight : captureRect.height
                let event = Self.scrollEvent(step: Int32(max(1, length * CGFloat(autoScrollSpeed) / 8)), sideways: isTurned)
                event?.location = point
                event?.post(tap: .cghidEventTap)
            }
            isCapturing = true
            try? await Task.sleep(nanoseconds: 50_000_000)
            var step = Step.unmatched
            if let frame = await captureSettledFrame(), isActive, !Task.isCancelled {
                step = await process(frame)
            }
            isCapturing = false
            guard isActive, autoScrollActive, !Task.isCancelled else { return }
            if step == .appended || isFirst {
                failures = 0
                isFirst = false
            } else {
                failures += 1
                if failures >= maxMatchNotFound {
                    stopSession()
                    return
                }
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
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
        scrolled.width += abs(delta.width)
        scrolled.height += abs(delta.height)
    }

    private func onManualScrollEvent(_ event: NSEvent) {
        guard isActive, !isStopping, !autoScrollActive, captureRect.contains(NSEvent.mouseLocation) else { return }
        handScrolled(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))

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
        guard let frame = await captureSettledFrame(), isActive else { return }
        let step = await process(frame, final: final)
        // The parts join again as soon as they overlap.
        onStatusMessage?(step == .lost ? "Moved too far. Scroll back a little." : nil)
    }

    private func detectRightMargin(current: CGImage, previous: CGImage) {
        guard let scrollbarWidth = ScrollFrameAnalyzer.scrollbarWidth(current: current, previous: previous) else { return }
        rightMarginDetected = true
        if scrollbarWidth >= 3 && scrollbarWidth <= 40 {
            rightMarginPx = scrollbarWidth + 4
        }
    }

    private func detectHeader(current: CGImage, previous: CGImage, shiftPx: Int) {
        guard shiftPx > 5,
              let frozenRows = isTurned ? ScrollFrameAnalyzer.pinnedRows(current: current, previous: previous)
                : ScrollFrameAnalyzer.frozenTopRows(current: current, previous: previous, rightMarginPx: rightMarginPx),
              frozenRows < current.height else { return }
        if frozenRows >= 10 && frozenRows < current.height * 6 / 10 {
            headerHeight = frozenRows
            frozenTopHeight = CGFloat(headerHeight) / backingScale
            headerDetectionDone = true
        } else if frozenRows < 10 {
            headerDetectionDone = true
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
