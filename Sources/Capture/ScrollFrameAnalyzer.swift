// Adapted from MacShot (GPLv3); see Resources/Licenses/MacShot.txt.
import CoreGraphics
import Foundation

/// Pixel comparisons used by scroll capture to work out what is scrolling and
/// what isn't: the scrollbar strip down the right edge, and any frozen header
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
    }

    private static func totals(_ values: [Int]) -> [Int] {
        values.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1) }
    }

    private static func edges(_ column: [Int]) -> [Int] {
        totals([0] + zip(column, column.dropFirst()).map { abs($0 - $1) > 8 ? 1 : 0 })
    }

    /// Those of about 64 columns that changed, and the rows in which the content moves. What stays above and
    /// below, such as the pinned columns of a turned sheet, is not among the rows, even when a scroll bar runs
    /// through it. No columns when only a caret, a lit cell, or a small menu changed. A few columns are enough:
    /// in a sideways page they can be the only row that moves.
    private static func movement(current: CGImage, previous: CGImage,
                                 rightMarginPx: Int = 0) -> (columns: [ChangedColumn], rows: ClosedRange<Int>)? {
        guard current.width == previous.width, current.height == previous.height,
              let a = frame(for: current), let b = frame(for: previous) else { return nil }
        let samples = Array(stride(from: 0, to: max(1, a.width - rightMarginPx), by: max(1, a.width / 64)))
        let columns = samples.compactMap { x -> ChangedColumn? in
            let new = (0..<a.height).map { a.brightness(x: x, y: $0) }
            let old = (0..<b.height).map { b.brightness(x: x, y: $0) }
            let changes = zip(new, old).map { abs($0 - $1) }
            guard let first = changes.firstIndex(where: { $0 > 8 }), let last = changes.lastIndex(where: { $0 > 8 }) else { return nil }
            return ChangedColumn(new: new, old: old, changes: totals(changes), newEdges: edges(new), oldEdges: edges(old),
                                 first: first, last: last)
        }
        guard !columns.isEmpty else { return ([], 0...0) }
        // At each end, one column in eight may be an exception.
        let first = columns.map(\.first).sorted()[columns.count / 8]
        let last = columns.map(\.last).sorted(by: >)[columns.count / 8]
        return last - first >= a.height / 4 ? (columns, first...last) : ([], 0...0)
    }

    /// Those of `rows` that are in both frames after a shift. With too little of them, something always fits.
    private static func shared(_ rows: ClosedRange<Int>, in moving: ClosedRange<Int>, at shift: Int) -> ClosedRange<Int>? {
        let first = max(rows.lowerBound, moving.lowerBound - shift)
        let last = min(rows.upperBound, moving.upperBound - shift)
        return (last - first + 1) * (rows == moving ? 3 : 2) >= rows.count ? first...last : nil
    }

    /// How badly these rows of the columns fit when the content moved up by `shift` rows: 0 when all pixels are the same,
    /// and 1 when nothing fits. Nil above the limit, and when nothing is to be seen there. All columns count the same,
    /// because a scroll bar or a cell that lights up spoils only a few of them.
    private static func mismatch(of columns: ArraySlice<ChangedColumn>, rows: ClosedRange<Int>, at shift: Int, limit: Double) -> Double? {
        var error = 0.0
        var isSeen = false
        for column in columns {
            var wrong = 0
            for row in rows { wrong += abs(column.new[row] - column.old[row + shift]) }
            // Content that moves changes the place that it reaches and the place that it leaves.
            let expected = min(column.changes.sum(rows), column.changes.sum(rows, movedBy: shift))
            if wrong > 0 { error += wrong < expected ? Double(wrong) / Double(expected) : 1 }
            if error > limit * Double(columns.count) { return nil }
            isSeen = isSeen || expected > 0
        }
        return isSeen ? error / Double(columns.count) : nil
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
                      let error = mismatch(of: columns, rows: rows, at: shift, limit: 2 * lowestError) else { continue }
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
    static func rowShift(current: CGImage, previous: CGImage, rightMarginPx: Int = 0) -> Int? {
        guard let (columns, moving) = movement(current: current, previous: previous, rightMarginPx: rightMarginPx) else { return nil }
        guard !columns.isEmpty else { return 0 }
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
        let most = votes.filter { $0.key != 0 }.max { ($0.value, -abs($0.key)) < ($1.value, -abs($1.key)) }
        if let most, most.value >= 3, isLikely(most.key) { return most.key }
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

    /// Rows at the top that stay while the rest moves.
    static func pinnedRows(current: CGImage, previous: CGImage) -> Int? {
        guard let (columns, moving) = movement(current: current, previous: previous), !columns.isEmpty else { return nil }
        return moving.lowerBound
    }

    /// How many rows at the top of the frame are unchanged — a pinned header
    /// that must not be stitched in again with every strip.
    ///
    /// Returns the row index of the first changed row; `height` when the whole
    /// frame is unchanged, and nil when the frames can't be compared.
    static func frozenTopRows(current: CGImage, previous: CGImage, rightMarginPx: Int) -> Int? {
        guard current.width == previous.width, current.height == previous.height,
              let a = frame(for: current), let b = frame(for: previous) else { return nil }

        let lastColumn = max(1, a.width - max(0, rightMarginPx))
        let columnStep = 4

        for row in 0..<a.height {
            var sad: UInt64 = 0
            var samples = 0
            for column in stride(from: 0, to: lastColumn, by: columnStep) {
                guard let difference = pixelDifference(a, b, x: column, y: row) else { continue }
                sad += difference
                samples += 1
            }
            // A row we couldn't sample counts as changed, so detection stops
            // rather than silently treating the whole frame as frozen.
            let average = samples > 0 ? sad / UInt64(samples) : UInt64.max
            if average > differenceThreshold { return row }
        }
        return a.height
    }
}

private extension [Int] {
    /// What the rows add up to, in a list of totals.
    nonisolated func sum(_ rows: ClosedRange<Int>, movedBy shift: Int = 0) -> Int {
        self[rows.upperBound + 1 + shift] - self[rows.lowerBound + shift]
    }
}
