// Adapted from MacShot (GPLv3); see Resources/Licenses/MacShot.txt.
import CoreGraphics
import Foundation

/// Pixel comparisons used by scroll capture to work out what is scrolling and
/// what isn't: the scrollbar strip down the right edge, and any header
/// pinned to the top of the window.
///
/// Kept free of capture state so it can be reasoned about — and tested — on
/// plain images. `ScrollCaptureController` owns the decisions; this owns the
/// arithmetic.
///
/// Row addressing goes through each image's own `bytesPerRow`. Deriving the
/// stride as `width * 4` is wrong whenever the window server pads rows for
/// alignment, and the error compounds row by row, so every sample after the
/// first row lands in the wrong place.
nonisolated enum ScrollFrameAnalyzer {

    /// SAD (sum of absolute differences) above which two samples count as
    /// different content rather than compression or antialiasing noise.
    static let differenceThreshold: UInt64 = 8

    /// A frame ready for comparison: raw bytes plus the geometry needed to
    /// address them. `data` keeps the pixel buffer alive for the scan.
    struct Frame {
        let data: CFData
        let bytes: UnsafePointer<UInt8>
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let redOffset: Int
        let greenOffset: Int
        let blueOffset: Int

        /// Byte offset of a pixel, or nil when it falls outside the buffer.
        func offset(x: Int, y: Int) -> Int? {
            guard x >= 0, y >= 0, x < width, y < height else { return nil }
            let offset = y * bytesPerRow + x * 4
            guard offset + 3 < CFDataGetLength(data) else { return nil }
            return offset
        }

        func brightness(x: Int, y: Int) -> Int {
            guard let offset = offset(x: x, y: y) else { return 0 }
            return Int(bytes[offset + redOffset]) + 2 * Int(bytes[offset + greenOffset]) + Int(bytes[offset + blueOffset])
        }

        func column(_ x: Int) -> [Int] { (0..<height).map { brightness(x: x, y: $0) } }
    }

    /// Wraps a `CGImage` for scanning. Returns nil for anything that isn't
    /// 8-bit, 32-bits-per-pixel — the byte offsets below only make sense there.
    static func frame(for image: CGImage) -> Frame? {
        let (minimumStride, strideOverflow) = image.width.multipliedReportingOverflow(by: 4)
        let (minimumBytes, sizeOverflow) = image.bytesPerRow.multipliedReportingOverflow(by: image.height)
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32,
              image.colorSpace?.model == .rgb, !image.bitmapInfo.contains(.floatComponents),
              image.width > 0, image.height > 0,
              !strideOverflow, !sizeOverflow, image.bytesPerRow >= minimumStride,
              let data = image.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return nil }
        // A buffer shorter than the geometry claims would read past the end.
        guard CFDataGetLength(data) >= minimumBytes else { return nil }
        let first: Bool
        switch image.alphaInfo {
        case .first, .premultipliedFirst, .noneSkipFirst: first = true
        case .last, .premultipliedLast, .noneSkipLast: first = false
        default: return nil
        }
        let order = image.bitmapInfo.intersection(.byteOrderMask)
        guard order == .byteOrderDefault || order == .byteOrder32Big || order == .byteOrder32Little else { return nil }
        // AlphaFirst describes significance, not the first byte in memory.
        // Match R/G/B by channel even when the two frames use different layouts.
        let little = order == .byteOrder32Little
        let rgb = first ? (little ? (2, 1, 0) : (1, 2, 3)) : (little ? (3, 2, 1) : (0, 1, 2))
        return Frame(data: data, bytes: bytes, width: image.width,
                     height: image.height, bytesPerRow: image.bytesPerRow,
                     redOffset: rgb.0, greenOffset: rgb.1, blueOffset: rgb.2)
    }

    /// Absolute difference of the three colour channels at one pixel.
    private static func pixelDifference(_ a: Frame, _ b: Frame, x: Int, y: Int) -> UInt64? {
        guard let aOffset = a.offset(x: x, y: y), let bOffset = b.offset(x: x, y: y) else { return nil }
        let diff = abs(Int(a.bytes[aOffset + a.redOffset]) - Int(b.bytes[bOffset + b.redOffset]))
            + abs(Int(a.bytes[aOffset + a.greenOffset]) - Int(b.bytes[bOffset + b.greenOffset]))
            + abs(Int(a.bytes[aOffset + a.blueOffset]) - Int(b.bytes[bOffset + b.blueOffset]))
        return UInt64(diff)
    }

    /// Width in pixels of the changing strip at the right edge — the scrollbar,
    /// which must be excluded from matching or it drags the alignment with it.
    ///
    /// Returns 0 when the right edge is static, or nil when the two frames
    /// can't be compared at all (different sizes, unsupported pixel format).
    static func scrollbarWidth(current: CGImage, previous: CGImage) -> Int? {
        guard current.width == previous.width, current.height == previous.height,
              let a = frame(for: current), let b = frame(for: previous) else { return nil }

        let rowStart = a.height * 2 / 10
        let rowEnd = a.height * 8 / 10
        guard rowEnd > rowStart else { return 0 }
        let rowStep = max(1, (rowEnd - rowStart) / 40)

        var width = 0
        let maxScanCols = min(50, a.width / 8)
        for columnOffset in 0..<max(0, maxScanCols) {
            let column = a.width - 1 - columnOffset
            var sad: UInt64 = 0
            var samples = 0
            for row in stride(from: rowStart, to: rowEnd, by: rowStep) {
                guard let difference = pixelDifference(a, b, x: column, y: row) else { continue }
                sad += difference
                samples += 1
            }
            guard samples > 0 else { continue }

            if sad / UInt64(samples) > differenceThreshold {
                width = columnOffset + 1
            } else if width > 0 {
                break  // found the inner edge of the changing strip
            }
        }
        return width
    }

    /// One column of pixels in two frames. The lists of totals have the sum of all rows above each row.
    private struct ChangedColumn {
        let new: [Int]
        let old: [Int]
        /// How much the pixels changed.
        let changes: [Int]
        /// How many pixels differ from the pixel above them.
        let newEdges: [Int]
        let oldEdges: [Int]
        let first: Int
        let last: Int

        /// Whether both frames have the same edge there when the content moved up by `shift` rows.
        func sharesEdge(_ row: Int, at shift: Int) -> Bool {
            newEdges[row + 1] > newEdges[row] && oldEdges[row + shift + 1] > oldEdges[row + shift]
                && abs(new[row - 1] - old[row - 1 + shift]) <= 8 && abs(new[row] - old[row + shift]) <= 8
        }

        /// Whether every edge of the old frame is still in its place, also when a photo has loaded beside it.
        func keepsEdges(_ rows: ClosedRange<Int>) -> Bool {
            rows.dropFirst().allSatisfy { oldEdges[$0 + 1] == oldEdges[$0] || newEdges[$0 + 1] > newEdges[$0] }
        }
    }

    private struct Movement {
        /// Those of about 64 columns that changed. None when only a caret, a lit cell, or a small menu changed between
        /// things that stay. One is enough: in a sheet, the row numbers can be all that moves.
        var columns: [ChangedColumn] = []
        /// The rows in which they changed. What stays above and below, such as the pinned columns of a turned sheet, is
        /// not among them, even when a scroll bar runs through it.
        var changed = 0...0
        /// These rows and the blank ones around them, which look the same after they have moved.
        var around = 0...0
        /// Whether all other columns are blank there.
        var isAlone = false
    }

    private static func totals(_ values: [Int]) -> [Int] {
        values.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1) }
    }

    private static func edges(_ column: [Int]) -> [Int] {
        totals([0] + zip(column, column.dropFirst()).map { abs($0 - $1) > 8 ? 1 : 0 })
    }

    private static func movement(current: CGImage, previous: CGImage, rightMarginPx: Int = 0) -> Movement? {
        guard current.width == previous.width, current.height == previous.height,
              let a = frame(for: current), let b = frame(for: previous) else { return nil }
        let samples = Array(stride(from: 0, to: max(1, a.width - rightMarginPx), by: max(1, a.width / 64)))
        var others: [[Int]] = []
        let columns = samples.compactMap { x -> ChangedColumn? in
            let (new, old) = (a.column(x), b.column(x))
            let changes = zip(new, old).map { abs($0 - $1) }
            guard let first = changes.firstIndex(where: { $0 > 8 }), let last = changes.lastIndex(where: { $0 > 8 }) else {
                others.append(edges(new))
                return nil
            }
            return ChangedColumn(new: new, old: old, changes: totals(changes), newEdges: edges(new), oldEdges: edges(old),
                                 first: first, last: last)
        }
        guard !columns.isEmpty else { return Movement() }
        // At each end, one column in eight may be an exception.
        let first = columns.map(\.first).sorted()[columns.count / 8]
        let last = columns.map(\.last).sorted(by: >)[columns.count / 8]
        let top = columns.map { $0.newEdges.lastEdge(in: 0..<first).map { $0 + 1 } ?? 0 }.sorted(by: >)[columns.count / 8]
        let end = columns.map { $0.newEdges.firstEdge(in: min(last + 2, a.height)..<a.height) ?? a.height }.sorted()[columns.count / 8]
        guard end - top > a.height / 4 else { return Movement() }
        return Movement(columns: columns, changed: first...last, around: top...end - 1,
                        isAlone: others.allSatisfy { $0.firstEdge(in: top + 1..<end) == nil })
    }

    /// Those of `rows` that are in both frames after a shift. With too little of them, something always fits.
    private static func shared(_ rows: ClosedRange<Int>, in moving: ClosedRange<Int>, at shift: Int) -> ClosedRange<Int>? {
        let first = max(rows.lowerBound, moving.lowerBound - shift)
        let last = min(rows.upperBound, moving.upperBound - shift)
        return (last - first + 1) * (rows == moving ? 3 : 2) >= rows.count ? first...last : nil
    }

    /// How badly these rows of the columns fit when the content moved up by `shift` rows: 0 when all pixels are the same,
    /// and 1 when nothing fits. Nil above the limit, and when fewer edges than needed lie on each other, because blank rows
    /// always fit. All columns count the same, because a scroll bar or a cell that lights up spoils only a few of them.
    private static func mismatch(of columns: ArraySlice<ChangedColumn>, rows: ClosedRange<Int>, at shift: Int,
                                 limit: Double, needed: Int = 1) -> Double? {
        var error = 0.0
        for column in columns {
            var wrong = 0
            for row in rows { wrong += abs(column.new[row] - column.old[row + shift]) }
            // Content that moves changes the place that it reaches and the place that it leaves.
            let expected = min(column.changes.sum(rows), column.changes.sum(rows, movedBy: shift))
            if wrong > 0 { error += wrong < expected ? Double(wrong) / Double(expected) : 1 }
            if error > limit * Double(columns.count) { return nil }
        }
        var common = 0
        for column in columns where common < needed {
            // An edge at the first row belongs to what stays above.
            for row in rows.dropFirst() where column.sharesEdge(row, at: shift) { common += 1 }
        }
        return common >= needed ? error / Double(columns.count) : nil
    }

    /// Rows by which this part of the page moved up, when it fits at one place only. The lines of a table fit again one
    /// row further on. When the page has moved out of reach, they are all that fits, and several places are about as good.
    private static func onlyShift(of columns: ArraySlice<ChangedColumn>, rows: ClosedRange<Int>, in moving: ClosedRange<Int>) -> Int? {
        let limit = 0.15
        var fits: [(shift: Int, error: Double)] = []
        var lowestError = limit
        for distance in 1..<max(2, moving.count) {
            for shift in [distance, -distance] {
                guard let rows = shared(rows, in: moving, at: shift),
                      let error = mismatch(of: columns, rows: rows, at: shift, limit: 2 * lowestError,
                                           needed: max(1, columns.count / 8)) else { continue }
                fits.append((shift, error))
                lowestError = min(lowestError, error)
            }
        }
        guard let best = fits.min(by: { $0.error < $1.error }), best.error < limit else { return nil }
        // With nothing but level lines, the next pixel is as good too.
        let isClear = !fits.contains { other in
            let way = abs(other.shift - best.shift)
            return way > 2 && other.error <= 2 * best.error || way == 1 && other.error == best.error
        }
        return isClear ? best.shift : nil
    }

    /// Rows by which the content moved up between two frames: negative when it moved down, 0 when it
    /// stayed, and nil when no shift explains the change, or more than one.
    ///
    /// Registration goes wrong where pinned columns hold it in place, where the page has moved too far, and in a sheet,
    /// because it looks the same again one row further on. So this tries every shift on the pixels.
    /// `way` is how far somebody has scrolled between the frames, as far as anyone knows. The end of the page can have cut off
    /// up to `less` of it. That is nil when the way is only a guess.
    static func rowShift(current: CGImage, previous: CGImage, rightMarginPx: Int = 0, way: Int = 0, less: Int? = nil) -> Int? {
        guard let movement = movement(current: current, previous: previous, rightMarginPx: rightMarginPx) else { return nil }
        let (columns, changed, around) = (movement.columns, movement.changed, movement.around)
        guard !columns.isEmpty else { return 0 }
        let enough = max(1, columns.count / 8), isInReach = way != 0 && abs(way) < around.count
        func error(at shift: Int, needed: Int = 0) -> Double? {
            let rows = max(around.lowerBound, around.lowerBound - shift)...min(around.upperBound, around.upperBound - shift)
            return mismatch(of: columns[...], rows: rows, at: shift, limit: 0.02, needed: needed)
        }

        // A caret, or the knob of a scroll bar.
        let isSmall = columns.count <= 2 && changed.count < current.height / 4
        let lines = Lines(of: columns, in: around)
        // The page has most likely gone as far as the hand, and a few pixels more when it also moves by itself.
        let nearly = current.height / 40, isKnown = less != nil && (way, less) != (0, 0), less = less ?? 0
        /// Of equal cards, the borders fit again one card further on, but the words contradict. The less fits, the less may contradict.
        func isLikely(_ shift: Int) -> Bool {
            let (fitting, contradicting) = lines.compare(at: shift)!
            if shift == 0, abs(way) > nearly {
                // After a way longer than the view, the page can also have passed by unseen.
                return lines.rests && (abs(way) < around.count || lines.still >= 4 * contradicting)
            }
            return !isKnown || abs(shift - way) <= nearly || fitting >= (3 * fitting >= around.count ? 2 : 5) * contradicting
        }
        let found = isSmall ? nil : (changed.count > current.height / 4 ? findShift(of: columns, in: changed) : nil)
            ?? (around.count > changed.count ? findShift(of: columns, in: around) : nil)
        if let shift = found, isLikely(shift) {
            if isInReach, shift != way {
                // The search needs a third of the view. After a longer way, a sheet fits almost as well one row before.
                if let there = error(at: way, needed: enough), there < error(at: shift) ?? 1 { return way }
                if let there = lineShift(of: lines, way: way, not: shift), lines.score(at: there) > lines.score(at: shift) { return there }
            }
            // Far from the last strip, the page can look as if it had moved the other way. At its end it springs back a little
            // while the hand still goes on, and at the end of a feed a large gray box can go away. Then the page fits exactly.
            let far = current.height / 4
            if shift > 0 && way < -far || shift < -far && way > far {
                return isInReach && shift < 0 && error(at: shift, needed: enough) != nil ? shift : nil
            }
            // Without a hand, for example after a key, the page can go anywhere. Far from the way of a hand, it must fit exactly.
            if !isKnown || way - less - nearly...way + nearly ~= shift || 3 * abs(shift) <= 2 * around.count
                || error(at: shift, needed: enough) != nil { return shift }
        }

        // Now only the way can tell the place.
        let places = (1..<around.count).flatMap { [$0, -$0] }.filter { error(at: $0, needed: enough) != nil }
        if isInReach {
            // In a table, equal rows fit at several places, and the page can have stopped before the way ended.
            if error(at: way, needed: movement.isAlone ? 1 : enough) != nil, !places.contains(where: { $0 * way > 0 && abs($0) < abs(way) }) {
                return way
            }
            // On a page with much blank space, all that was there can leave before more comes in. Then every shift is right that
            // no pixel contradicts. The way of a mouse wheel is only a guess, and after more than half a view, something small
            // in the middle that stays and only changes leaves blank rows too, but then both frames show it.
            let inside = around.lowerBound + 1..<around.upperBound + 1
            let isOneBlank = columns.allSatisfy { $0.oldEdges.firstEdge(in: inside) == nil }
                || columns.allSatisfy { $0.newEdges.firstEdge(in: inside) == nil }
            if places.isEmpty, movement.isAlone, isOneBlank || abs(way) <= around.count / 2 {
                let blank = stride(from: way, through: way.signum() * max(abs(way), around.count / 2), by: way.signum())
                    .compactMap { shift in error(at: shift).map { (shift: shift, error: $0) } }
                if let best = blank.min(by: { $0.error < $1.error }) { return best.shift }
            }
        }
        if isSmall { return 0 }
        // Whatever was there is still there, unless it passed by unseen.
        if abs(way) <= around.count, columns.allSatisfy({ $0.keepsEdges(around) }) { return 0 }
        guard let shift = lineShift(of: lines, way: way, less: less), isLikely(shift) else { return nil }
        // Not when more speaks for another place, or nothing for a guess.
        return lines.score(at: shift) > found.map(lines.score) ?? (isKnown ? .min : 0) ? shift : nil
    }

    /// The rows of the new frame that show letters or lines, in each quarter of its width. What fits without a movement is not
    /// among them: it is pinned, or the page rests.
    private struct Lines {
        /// `paper` is the most frequent brightness in the row. `still` counts the rows with letters that have not changed.
        private var parts: [(columns: ArraySlice<ChangedColumn>, rows: [(row: Int, paper: Int)], still: Int)] = []
        let moving: ClosedRange<Int>
        var still: Int { parts.reduce(0) { $0 + $1.still } }

        init(of columns: [ChangedColumn], in moving: ClosedRange<Int>) {
            self.moving = moving
            let width = max(1, columns.count / 4)
            for left in stride(from: 0, through: columns.count - width, by: width) {
                let part = columns[left..<left + width]
                // One word can fill a narrow part, but not all of them.
                let wide = width < 8 ? columns[...] : part
                var (rows, still): ([(row: Int, paper: Int)], Int) = ([], 0)
                for row in moving {
                    func edges(_ columns: ArraySlice<ChangedColumn>) -> Int { columns.lazy.filter { $0.newEdges[row + 1] > $0.newEdges[row] }.count }
                    guard edges(part) >= 2 else { continue }
                    guard part.contains(where: { abs($0.new[row] - $0.old[row]) > 8 }) else {
                        // The lines of a sheet are in the same place again after a way of whole rows.
                        if 4 * edges(wide) < 3 * wide.count { still += 1 }
                        continue
                    }
                    let values = part.map { $0.new[row] }
                    rows.append((row, values.max { a, b in values.filter { abs($0 - a) <= 8 }.count < values.filter { abs($0 - b) <= 8 }.count }!))
                }
                parts.append((part, rows, still))
            }
        }

        /// Whether the page rests while prices or a clock change on it. A side bar rests too when the page beside it has moved. So
        /// each quarter must show it, except for a few rows, and no other place may fit.
        var rests: Bool {
            let quarters = parts.map { part in
                var quarter = self
                quarter.parts = [part]
                return quarter
            }
            let least = max(8, moving.count / 40), contradicting = quarters.map { $0.compare(at: 0)!.contradicting }
            return zip(quarters, contradicting).allSatisfy { $0.still + least / 2 >= $1 } && still >= contradicting.reduce(0, +)
                && !(1 - moving.count..<moving.count).contains { shift in
                    shift != 0 && fitting(at: shift) >= least && quarters.reduce(0) { $0 + max(0, $1.score(at: shift) - $1.still) } >= least
                }
        }

        /// How much speaks for a place.
        func score(at shift: Int) -> Int {
            let (fitting, contradicting) = compare(at: shift)!
            return (shift != 0 ? fitting : rests ? still : 0) - 2 * contradicting
        }

        /// How many of them are in both frames and fit there, and how many contradict: they show other words on the same paper.
        /// A film does not: where its two pictures differ, neither of them shows the paper. Nor does a gray box that has made way
        /// for the words. Nil when less than `least` fit.
        func compare(at shift: Int, least: Int = 0) -> (fitting: Int, contradicting: Int)? {
            let fitting = fitting(at: shift)
            guard fitting >= least else { return nil }
            return (fitting, count { columns, line in
                let row = line.row + shift
                guard moving.contains(row) else { return false }
                if columns.lazy.filter({ $0.oldEdges[row + 1] > $0.oldEdges[row] }).count < 2,
                   columns.contains(where: { abs($0.old[row] - line.paper) > 8 }) { return false }
                var (both, one, none) = (0, 0, 0)
                for column in columns {
                    let (new, old) = (column.new[line.row], column.old[row])
                    switch (abs(new - line.paper) <= 8, abs(old - line.paper) <= 8) {
                    case (true, true): both += 1
                    case (false, false): none += abs(new - old) > 8 ? 1 : 0
                    default: one += abs(new - old) > 8 ? 1 : 0
                    }
                }
                return 4 * both >= columns.count && one > 0 && one >= 2 * none
            })
        }

        /// How many of them fit at all of these places.
        func fitting(at shifts: Int...) -> Int {
            count { columns, line in
                shifts.allSatisfy { shift in
                    moving.contains(line.row + shift) && columns.allSatisfy { abs($0.new[line.row] - $0.old[line.row + shift]) <= 8 }
                }
            }
        }

        private func count(_ condition: (ArraySlice<ChangedColumn>, (row: Int, paper: Int)) -> Bool) -> Int {
            parts.reduce(0) { sum, part in sum + part.rows.filter { condition(part.columns, $0) }.count }
        }
    }

    /// A film can fill most of the view. Then a few lines of the page are enough when they fit where the way ended, and most of
    /// them at no place before, nor at `other`. Where the page ended earlier, they fit at one place only.
    private static func lineShift(of lines: Lines, way: Int, less: Int = 0, not other: Int? = nil) -> Int? {
        guard way != 0 || less > 0 else { return nil }
        let count = lines.moving.count, least = max(8, count / 40)
        let places = (1 - count...count - 1).compactMap { shift in
            lines.compare(at: shift, least: least).map { (shift: shift, fitting: $0, score: $0 - 2 * $1) }
        }
        // The page stops at a whole pixel.
        let there = places.filter { abs($0.shift - way) <= 1 }.max { $0.fitting < $1.fitting }
        if let there, !places.contains(where: {
            guard $0.shift == other || $0.shift * way > 0 && abs($0.shift) < abs(way) else { return false }
            // A line that is two rows high or more fits also one row too far.
            if abs($0.shift - there.shift) <= 1 { return $0.fitting + ($0.shift < there.shift ? 1 : 0) > there.fitting }
            return 2 * $0.fitting > there.fitting && 2 * lines.fitting(at: $0.shift, there.shift) > there.fitting
        }) { return there.shift }
        guard less > 0, other == nil, let best = places.max(by: { $0.score < $1.score }), best.score >= least, way - less...way ~= best.shift,
              !places.contains(where: { abs($0.shift - best.shift) > 1 && 2 * $0.score > best.score }) else { return nil }
        // After a way longer than the view, the page can also have passed by unseen. Then more must fit, and next to nothing contradict.
        return abs(way) < count || best.score >= 3 * least && 10 * best.score >= 9 * best.fitting ? best.shift : nil
    }

    private static func findShift(of columns: [ChangedColumn], in moving: ClosedRange<Int>) -> Int? {
        let height = max(1, moving.count / 6)
        let bands = stride(from: moving.lowerBound, through: moving.upperBound + 1 - height, by: height).map { $0...$0 + height - 1 }
        if let shift = onlyShift(of: columns[...], rows: moving, in: moving), isLikely(shift) { return shift }

        // A film, or photos that load late, fit nowhere. So the parts of the page vote for the place where they fit.
        // Empty frames for photos look alike. So only a part with some lines or letters may vote.
        let width = max(1, columns.count / 4)
        var votes: [Int: Int] = [:]
        for left in stride(from: 0, through: columns.count - width, by: width) {
            let part = columns[left..<left + width]
            for rows in bands where part.reduce(0, { $0 + $1.newEdges.sum(rows) }) >= 4 * width {
                let isStill = part.allSatisfy { $0.changes.sum(rows) <= 8 }
                if let shift = isStill ? 0 : onlyShift(of: part, rows: rows, in: moving) { votes[shift, default: 0] += 1 }
            }
        }
        // A menu or a banner that stays pinned says nothing about the rest of the page.
        // Two rows of equal cards can give a tie.
        let most = votes.filter { $0.key != 0 }.sorted { $0.value > $1.value }
        if let first = most.first, first.value >= 3, most.dropFirst().first?.value != first.value, isLikely(first.key) { return first.key }
        return votes[0, default: 0] >= 3 && isResting() ? 0 : nil

        /// Whether more of the page fits there than contradicts. What stays pinned, and what it hides, does neither.
        func isLikely(_ shift: Int) -> Bool {
            var fitting = 0
            var contradicting = 0
            for rows in bands.compactMap({ shared($0, in: moving, at: shift) }) {
                for column in columns where column.newEdges.sum(rows) >= 4 && column.oldEdges.sum(rows, movedBy: shift) >= 4
                    && column.changes.sum(rows) > 8 && column.changes.sum(rows, movedBy: shift) > 8 {
                    if mismatch(of: [column], rows: rows, at: shift, limit: 0.5) != nil { fitting += 1 } else { contradicting += 1 }
                }
            }
            return fitting >= contradicting
        }

        /// Whether most of what was there is still there. Photos that load late only fill empty frames.
        func isResting() -> Bool {
            var still = 0
            var gone = 0
            for rows in bands {
                for column in columns where column.oldEdges.sum(rows) >= 4 {
                    let lost = rows.dropFirst().filter { row in
                        abs(column.old[row] - column.old[row - 1]) > 8 && abs(column.old[row] - column.new[row]) > 8
                    }
                    if lost.count < 4 { still += 1 } else { gone += 1 }
                }
            }
            return still >= 2 * gone
        }
    }

    /// The first row in which two frames differ, or their height when they are the same, in each of 64 parts of their width.
    static func firstChanges(current: CGImage, previous: CGImage, above least: Int = 8) -> [(columns: Range<Int>, row: Int)] {
        guard current.width == previous.width, current.height == previous.height,
              let a = frame(for: current), let b = frame(for: previous) else { return [] }
        return (0..<64).map { $0 * a.width / 64..<($0 + 1) * a.width / 64 }.map { columns in
            (columns, (0..<a.height).first { row in columns.contains { abs(a.brightness(x: $0, y: row) - b.brightness(x: $0, y: row)) > least } } ?? a.height)
        }
    }

    /// What stays in place at the top of a frame while the page moves up below it.
    struct Bars {
        /// The rows that the whole page is covered in. It may shine through.
        var header = 0
        /// This can reach further, for example beside a pinned side bar: these rows look better in the frame before, where they
        /// are nearer to the middle. There, only `columns` stay in place.
        var kept = 0
        var columns: [Range<Int>] = []
    }

    /// The rows at the top that stay in place while the page moves up by `shift` rows.
    ///
    /// Where both frames show the same, it does not matter from which one a row comes. So only pixels that differ count:
    /// for a header when the new one stays, and against it when the page itself has changed, such as a photo that has loaded.
    static func bars(current: CGImage, previous: CGImage, shift: Int, rightMarginPx: Int = 0) -> Bars {
        guard current.width == previous.width, current.height == previous.height, shift < current.height,
              let a = frame(for: current), let b = frame(for: previous) else { return Bars() }
        var signs = [Int](repeating: 0, count: a.height - shift)
        var page = signs  // What moves in plain sight. Nothing covers it.
        var bands = [[Int]](repeating: signs, count: 64)
        var plain = bands  // The same as `page` for each band.
        let movement = movement(current: current, previous: previous, rightMarginPx: rightMarginPx) ?? Movement()
        let moving = movement.columns.isEmpty ? 0...a.height - 1 : movement.changed
        for x in stride(from: 0, to: max(1, a.width - rightMarginPx), by: max(1, a.width / 512)) {   // The foot of one letter counts too.
            let band = x * 64 / a.width
            let (new, old) = (a.column(x), b.column(x))
            // Below the last row that has moved, a banner can stay. The old frame shows it in place of this part of the page.
            let next = min(moving.upperBound + 1, a.height - 1)
            let isPage = moving.lazy.filter { min(abs(new[$0] - new[next]), abs(old[$0] - new[next])) <= 8 }.count >= 8
            let banner = !isPage ? next : (next + 1..<max(next + 1, a.height)).first { abs(new[$0] - new[$0 - 1]) > 8 } ?? a.height
            for row in signs.indices {
                let moves = abs(new[row] - old[row + shift])
                let stays = abs(new[row] - old[row])
                guard moves > 8 else {
                    // Below glass, the page has less contrast.
                    if stays > 255 {
                        page[row] += stays * stays
                        plain[band][row] += stays * stays
                    }
                    continue
                }
                let below = abs(new[row + shift] - old[row + shift])
                let sign: Int
                if stays <= 8, below <= 8 {
                    // One of the two is blank, and the other one is a header, or a banner of the old frame that covers the page.
                    sign = row + shift >= banner ? -moves * moves : moves * moves * (signs.count - 2 * row) / a.height
                } else if row + shift < a.height / 5, 2 * stays >= moves, 2 * below < moves {
                    continue  // In the old frame, the header covers this part of the page.
                } else {
                    // Squares, because letters say more than the many pixels of a tint.
                    sign = 2 * stays < moves && stays < below ? moves * moves : -moves * moves
                }
                signs[row] += sign
                bands[band][row] += sign
            }
        }
        // Each of the two ends where the most speaks for it.
        var (header, mostForHeader, forHeader) = (0, 0, 0)
        var (kept, most, sum, seen) = (0, 0, 0, 0)
        for (row, sign) in signs.enumerated() {
            sum += sign
            forHeader += sign - page[row]
            if forHeader > mostForHeader { (header, mostForHeader) = (row + 1, forHeader) }
            // What stays below some of the open page is a bar when it has letters. A row that lights up under the pointer
            // has only a tint. What stays far below is no header.
            seen += page[row]
            if sum > most, row - kept < a.height / 16 || sum - most > seen / 8 { (kept, most, seen) = (row + 1, sum, 0) }
            if seen > 0, row - kept >= a.height / 8 { break }
        }
        guard kept > 0 else { return Bars() }
        header = min(header, kept)
        // Two side bars have the page between them. A part of a bar can look the same as the page behind it.
        var (columns, isOpen) = ([Range<Int>](), false)
        for band in bands.indices {
            guard bands[band][header..<kept].reduce(0, +) > 0 else {
                if plain[band][header..<kept].contains(where: { $0 > 0 }) { isOpen = false }
                continue
            }
            // It can begin and end within the next band.
            let (start, end) = (max(0, band - 1) * a.width / 64, min(64, band + 2) * a.width / 64)
            if let last = columns.last, isOpen || last.upperBound >= start { columns[columns.count - 1] = last.lowerBound..<end } else { columns.append(start..<end) }
            isOpen = true
        }
        return Bars(header: header, kept: kept, columns: columns.isEmpty ? [0..<a.width] : columns)
    }
}

private extension [Int] {
    /// What the rows add up to, in a list of totals.
    nonisolated func sum(_ rows: ClosedRange<Int>, movedBy shift: Int = 0) -> Int {
        self[rows.upperBound + 1 + shift] - self[rows.lowerBound + shift]
    }

    /// The first and the last row with an edge, in a list of totals.
    nonisolated func firstEdge(in rows: Range<Int>) -> Int? { rows.first { self[$0 + 1] > self[$0] } }
    nonisolated func lastEdge(in rows: Range<Int>) -> Int? { rows.last { self[$0 + 1] > self[$0] } }
}
