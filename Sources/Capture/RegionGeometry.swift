import CoreGraphics

nonisolated enum RegionAxis: CaseIterable {
    case x, y

    var other: RegionAxis { self == .x ? .y : .x }
}

nonisolated enum RegionGeometry {
    static func globalRect(local: CGRect, screenFrame: CGRect) -> CGRect {
        local.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY)
    }

    static func localRect(global: CGRect, screenFrame: CGRect) -> CGRect {
        global.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }

    /// Flips a global AppKit (bottom-left) rect into screencapture's top-left point space.
    static func pointsRect(global: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: global.minX, y: primaryHeight - global.maxY, width: global.width, height: global.height)
    }

    static func screencaptureArgument(_ rect: CGRect) -> String {
        [rect.minX, rect.minY, rect.width, rect.height].map { String(Int($0.rounded())) }.joined(separator: ",")
    }

    /// Captures work in whole points.
    static func whole(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width.rounded(), height: rect.height.rounded())
    }

    /// The size that fits into the room. With a ratio, the side that leads stays exact and the other one follows it.
    static func fitted(_ size: CGSize, leads: RegionAxis?, ratio: CGFloat?, room: CGSize) -> CGSize {
        guard let ratio else { return CGSize(width: min(size.width, room.width), height: min(size.height, room.height)) }
        // The tolerance keeps 900 points at 16:9 from becoming 1599 points wide.
        func whole(_ value: CGFloat) -> CGFloat { (value + 0.001).rounded(.down) }
        func follower(_ value: CGFloat, of leader: CGFloat) -> CGFloat { leader > 0 ? max(1, value.rounded()) : 0 }
        if (leads ?? (size.width >= size.height * ratio ? .x : .y)) == .x {
            let width = min(size.width, room.width, whole(room.height * ratio))
            return CGSize(width: width, height: follower(width / ratio, of: width))
        }
        let height = min(size.height, room.height, whole(room.width / ratio))
        return CGSize(width: follower(height * ratio, of: height), height: height)
    }

    /// A typed or stepped size: whole points, on the display, and with the upper left corner where it was.
    static func resized(_ rect: CGRect, to size: CGSize, leads: RegionAxis, ratio: CGFloat?, within bounds: CGRect) -> CGRect {
        let size = fitted(CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded())), leads: leads,
                          ratio: ratio, room: CGSize(width: bounds.maxX - rect.minX, height: rect.maxY - bounds.minY))
        return CGRect(x: rect.minX, y: rect.maxY - size.height, width: size.width, height: size.height)
    }

    /// The pointer after an arrow key. A display ends one point before its right and lower edge.
    static func nudged(_ point: CGPoint, dx: CGFloat, dy: CGFloat, within bounds: CGRect) -> CGPoint {
        CGPoint(x: min(max(point.x + dx, bounds.minX), bounds.maxX - 1), y: min(max(point.y + dy, bounds.minY + 1), bounds.maxY))
    }

    /// Right of the pointer and below it, or on the other side where the display ends or `obstacle` lies.
    /// The gap keeps it clear of the crosshair.
    static func frame(of size: CGSize, beside point: CGPoint, gap: CGFloat, within bounds: CGRect, clearOf obstacle: CGRect? = nil) -> CGRect {
        let right = point.x + gap, below = point.y - gap - size.height
        let frame = CGRect(x: right + size.width <= bounds.maxX ? right : point.x - gap - size.width,
                           y: below >= bounds.minY ? below : point.y + gap, width: size.width, height: size.height)
        guard let obstacle, frame.intersects(obstacle) else { return frame }
        let other = CGRect(x: frame.minX, y: frame.minY < point.y ? point.y + gap : below, width: size.width, height: size.height)
        return bounds.contains(other) && !other.intersects(obstacle) ? other : frame
    }

    /// Below the area, else above it, else inside it.
    static func frame(of size: CGSize, for area: CGRect, gap: CGFloat, within bounds: CGRect) -> CGRect {
        let below = area.minY - gap - size.height, above = area.maxY + gap
        let y = below >= bounds.minY + gap ? below : above + size.height <= bounds.maxY - gap ? above : area.minY + gap
        let x = min(max(area.midX - size.width / 2, bounds.minX + gap), bounds.maxX - gap - size.width)
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }
}

nonisolated enum RegionHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, move

    var movesLeft: Bool { [.topLeft, .left, .bottomLeft].contains(self) }
    var movesRight: Bool { [.topRight, .right, .bottomRight].contains(self) }
    var movesTop: Bool { [.topLeft, .top, .topRight].contains(self) }
    var movesBottom: Bool { [.bottomLeft, .bottom, .bottomRight].contains(self) }

    func point(in rect: CGRect) -> CGPoint {
        let x = movesLeft ? rect.minX : movesRight ? rect.maxX : rect.midX
        let y = movesTop ? rect.maxY : movesBottom ? rect.minY : rect.midY
        return CGPoint(x: x, y: y)
    }
}

nonisolated enum RegionAdjustment {
    static let handleRadius: CGFloat = 8

    static func handle(at point: CGPoint, in rect: CGRect) -> RegionHandle? {
        let nearest = RegionHandle.allCases
            .filter { $0 != .move }
            .map { ($0, distance(point, $0.point(in: rect))) }
            .min { $0.1 < $1.1 }
        if let nearest, nearest.1 <= handleRadius { return nearest.0 }
        return rect.contains(point) ? .move : nil
    }

    static func moved(_ rect: CGRect, by delta: CGSize, within bounds: CGRect) -> CGRect {
        CGRect(
            x: min(max(rect.minX + delta.width, bounds.minX), bounds.maxX - rect.width),
            y: min(max(rect.minY + delta.height, bounds.minY), bounds.maxY - rect.height),
            width: rect.width,
            height: rect.height
        )
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
}
