import CoreGraphics

/// The fixed ratio of an area, kept as text such as "16:9".
nonisolated struct RegionRatio: Equatable, Sendable {
    let width: Int
    let height: Int

    static let presets = ["1:1", "4:3", "3:2", "16:9", "9:16"].compactMap { RegionRatio($0) }

    /// 1280 by 720 becomes 16:9.
    init?(width: Int, height: Int) {
        guard width > 0, height > 0 else { return nil }
        var (divisor, rest) = (width, height)
        while rest != 0 { (divisor, rest) = (rest, divisor % rest) }
        self.width = width / divisor
        self.height = height / divisor
    }

    init?(_ text: String) {
        let sides = text.split(separator: ":").compactMap { Int($0) }
        guard sides.count == 2 else { return nil }
        self.init(width: sides[0], height: sides[1])
    }

    var text: String { "\(width):\(height)" }
    var value: CGFloat { CGFloat(width) / CGFloat(height) }

    /// Free areas rarely have a short ratio, so 637:411 reads 1.55:1.
    var title: String {
        guard max(width, height) >= 100 else { return text }
        let hundredths = Double((value * 100).rounded())
        return "\(hundredths / 100):1"
    }
}

/// The lines that a dragged edge jumps to: the edges of the display and of the windows on it.
nonisolated struct RegionSnapping {
    static let reach: CGFloat = 6

    let bounds: CGRect
    let windows: [CGRect]

    /// `windows` come front to back. One that is completely behind another has no edge to see.
    init(bounds: CGRect, windows: [CGRect]) {
        self.bounds = bounds
        self.windows = windows.map { $0.integral.intersection(bounds) }.reduce(into: []) { visible, window in
            if !window.isEmpty, !visible.contains(where: { $0.contains(window) }) { visible.append(window) }
        }
    }

    /// The nearest line for an edge at `value` that spans `span` on the other axis.
    func line(near value: CGFloat, on axis: RegionAxis, across span: ClosedRange<CGFloat>, except: CGFloat? = nil) -> CGFloat? {
        let near = (span.lowerBound - Self.reach)...(span.upperBound + Self.reach)
        var nearest: CGFloat?
        for frame in [bounds] + windows where frame.span(axis.other).overlaps(near) {
            for line in [frame.span(axis).lowerBound, frame.span(axis).upperBound] where line != except {
                let distance = abs(line - value)
                if distance <= Self.reach, nearest.map({ distance < abs($0 - value) }) ?? true { nearest = line }
            }
        }
        return nearest
    }
}

/// A drag with the mouse button down: a new area, a handle of the area, or the whole area.
///
/// Space moves the area, ⇧ keeps to one axis, ⌥ grows it from the point where it began, and ⌘ stops snapping.
/// A key that goes down or up starts a new leg from the area on screen, so nothing jumps.
nonisolated struct RegionDrag {
    enum Key { case space, shift, option, command }

    /// Smaller than this is a click.
    static let minimumSide: CGFloat = 3

    /// nil while a new area is drawn.
    let handle: RegionHandle?
    var rect: CGRect { shown.rect }
    /// False for a click, also when its start snapped to a line.
    var hasArea: Bool { travelled && rect.width > Self.minimumSide && rect.height > Self.minimumSide }

    private struct Corners {
        var fixed: CGPoint
        var moving: CGPoint
        var centre: CGPoint

        var rect: CGRect {
            CGRect(x: min(fixed.x, moving.x), y: min(fixed.y, moving.y),
                   width: abs(moving.x - fixed.x), height: abs(moving.y - fixed.y))
        }
    }

    private let bounds: CGRect
    private let ratio: CGFloat?
    private let snapping: RegionSnapping?
    private let start: CGPoint
    private var travelled = false
    private var keys: Set<Key>
    /// Stays on the display, also while the mouse is on another one.
    private(set) var pointer: CGPoint
    private var legStart: CGPoint
    private var leg: Corners
    private var shown: Corners
    /// ⇧ from the start of a new area would leave it without a width or a height.
    private var locksAxis: Bool
    /// Where an arrow key left the pointer. Snapping waits near it, or it would take the step back.
    private var nudgedTo: CGPoint?

    init(_ handle: RegionHandle?, of area: CGRect?, from point: CGPoint, within bounds: CGRect,
         ratio: CGFloat? = nil, snapping: RegionSnapping? = nil, keys: Set<Key> = []) {
        self.bounds = bounds
        self.ratio = ratio
        self.snapping = snapping
        self.keys = keys
        if let handle, let area {
            self.handle = handle
            start = point.clamped(to: bounds)
            leg = Corners(
                fixed: CGPoint(x: handle.movesLeft ? area.maxX : area.minX, y: handle.movesBottom ? area.maxY : area.minY),
                moving: CGPoint(x: handle.movesLeft ? area.minX : area.maxX, y: handle.movesBottom ? area.minY : area.maxY),
                centre: CGPoint(x: area.midX, y: area.midY)
            )
            shown = leg
            locksAxis = true
        } else {
            self.handle = nil
            start = CGPoint(x: point.x.rounded(), y: point.y.rounded()).clamped(to: bounds)
            var corner = start
            if let snapping, keys.isDisjoint(with: [.option, .command]) {
                for axis in RegionAxis.allCases {
                    let across = start[axis.other]
                    corner[axis] = snapping.line(near: start[axis], on: axis, across: across...across) ?? start[axis]
                }
            }
            leg = Corners(fixed: corner, moving: start, centre: corner)
            shown = Corners(fixed: corner, moving: corner, centre: corner)
            locksAxis = false
        }
        pointer = start
        legStart = start
    }

    mutating func move(to point: CGPoint) {
        let point = point.clamped(to: bounds)
        guard point != pointer else { return }
        pointer = point
        if start.distance(to: point) > Self.minimumSide { travelled = true }
        if let nudgedTo, nudgedTo.distance(to: point) > RegionSnapping.reach { self.nudgedTo = nil }
        update()
    }

    mutating func press(_ keys: Set<Key>) {
        let changed = keys.symmetricDifference(self.keys)
        self.keys = keys
        guard travelled, !changed.isEmpty else { return }
        if changed != [.command] { startNewLeg() }
        let grows = changed.contains(.option) && keys.contains(.option)
        // Once the corner went past the point where the drag began, the area grows from its own middle.
        if grows, !RegionAxis.allCases.allSatisfy({ rect.span($0).contains(leg.centre[$0]) }) {
            leg.centre = CGPoint(x: rect.midX, y: rect.midY)
        }
        if grows || changed.contains(.command) { update() }
    }

    /// An arrow key moved the pointer to `point`, which cannot go as far as the edge of the area.
    mutating func nudge(dx: CGFloat, dy: CGFloat, pointer point: CGPoint) {
        startNewLeg()
        travelled = true
        advance(by: CGSize(width: dx, height: dy), leads: dx != 0 ? .x : .y, snaps: false)
        pointer = point
        nudgedTo = point
        startNewLeg()
    }

    private var movesArea: Bool { handle == .move || keys.contains(.space) }

    private mutating func startNewLeg() {
        leg = shown
        legStart = pointer
        locksAxis = min(rect.width, rect.height) > Self.minimumSide
    }

    private mutating func update() {
        var step = CGSize(width: (pointer.x - legStart.x).rounded(), height: (pointer.y - legStart.y).rounded())
        var axis: RegionAxis?
        if keys.contains(.shift), movesArea || locksAxis {
            axis = abs(step.width) >= abs(step.height) ? .x : .y
            if axis == .x { step.height = 0 } else { step.width = 0 }
        }
        advance(by: step, leads: axis, snaps: nudgedTo == nil && !keys.contains(.command))
    }

    private mutating func advance(by step: CGSize, leads: RegionAxis?, snaps: Bool) {
        if movesArea {
            let area = leg.rect
            let moved = RegionAdjustment.moved(area, by: step, within: bounds)
            let (dx, dy) = (moved.minX - area.minX, moved.minY - area.minY)
            shown = Corners(fixed: leg.fixed.offset(dx, dy), moving: leg.moving.offset(dx, dy), centre: leg.centre.offset(dx, dy))
            return
        }
        let target = leg.moving.offset(drives(.x) ? step.width : 0, drives(.y) ? step.height : 0).clamped(to: bounds)
        shown = area(to: target, leads: leads)
        guard snaps, let snapping else { return }

        var snapped = target
        var nearest: (axis: RegionAxis, distance: CGFloat)?
        for axis in RegionAxis.allCases where drives(axis) && (leads ?? axis) == axis {
            let edge = shown.moving[axis]
            guard let line = snapping.line(near: edge, on: axis, across: shown.rect.span(axis.other), except: anchor[axis]) else { continue }
            if ratio != nil {
                // The ratio leaves one length to choose, so only the nearer edge can snap.
                guard abs(line - edge) < nearest?.distance ?? .infinity else { continue }
                nearest = (axis, abs(line - edge))
                snapped = target
            }
            snapped[axis] = line
        }
        shown = area(to: snapped, leads: nearest?.axis ?? leads)
    }

    private func drives(_ axis: RegionAxis) -> Bool {
        guard let handle else { return true }
        return axis == .x ? handle.movesLeft || handle.movesRight : handle.movesTop || handle.movesBottom
    }

    /// The point that stays while the corner moves.
    private var anchor: CGPoint { keys.contains(.option) ? leg.centre : leg.fixed }

    private func area(to corner: CGPoint, leads: RegionAxis?) -> Corners {
        let x = side(.x, to: corner), y = side(.y, to: corner)
        let size = RegionGeometry.fitted(CGSize(width: x.length, height: y.length),
                                         leads: !y.driven ? .x : !x.driven ? .y : leads, ratio: ratio,
                                         room: CGSize(width: x.room, height: y.room))
        let horizontal = x.ends(length: size.width), vertical = y.ends(length: size.height)
        return Corners(fixed: CGPoint(x: horizontal.fixed, y: vertical.fixed),
                       moving: CGPoint(x: horizontal.moving, y: vertical.moving), centre: leg.centre)
    }

    private func side(_ axis: RegionAxis, to corner: CGPoint) -> Side {
        let driven = drives(axis)
        return Side(from: driven ? anchor[axis] : leg.fixed[axis], to: corner[axis], limits: bounds.span(axis),
                    driven: driven, centred: driven && keys.contains(.option))
    }

    private struct Side {
        let from: CGFloat
        let to: CGFloat
        let limits: ClosedRange<CGFloat>
        let driven: Bool
        let centred: Bool

        var length: CGFloat { abs(to - from) * (centred ? 2 : 1) }

        var room: CGFloat {
            guard driven else { return limits.upperBound - limits.lowerBound }
            let before = from - limits.lowerBound, after = limits.upperBound - from
            return centred ? 2 * min(before, after) : to < from ? before : after
        }

        /// A side that the handle does not drive follows the ratio from its middle.
        func ends(length: CGFloat) -> (fixed: CGFloat, moving: CGFloat) {
            if driven && !centred { return (from, to < from ? from - length : from + length) }
            let middle = centred ? from : (from + to) / 2
            let low = min(max((middle - length / 2).rounded(), limits.lowerBound), limits.upperBound - length)
            return to < from ? (low + length, low) : (low, low + length)
        }
    }
}

nonisolated private extension CGPoint {
    subscript(axis: RegionAxis) -> CGFloat {
        get { axis == .x ? x : y }
        set { if axis == .x { x = newValue } else { y = newValue } }
    }

    func offset(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: x + dx, y: y + dy) }

    func distance(to other: CGPoint) -> CGFloat { hypot(other.x - x, other.y - y) }

    func clamped(to rect: CGRect) -> CGPoint {
        CGPoint(x: min(max(x, rect.minX), rect.maxX), y: min(max(y, rect.minY), rect.maxY))
    }
}

nonisolated private extension CGRect {
    func span(_ axis: RegionAxis) -> ClosedRange<CGFloat> { axis == .x ? minX...maxX : minY...maxY }
}
