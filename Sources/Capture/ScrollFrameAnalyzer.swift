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

    /// Registration needs some overlap with the previous frame. Reject invalid
    /// or out-of-frame shifts before callers round them into pixel integers.
    static func validatedVerticalShift(_ shift: CGFloat, frameHeight: Int) -> CGFloat? {
        guard frameHeight > 0, shift.isFinite, abs(shift) < CGFloat(frameHeight) else { return nil }
        return shift
    }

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

    /// One column of pixels in two frames, and how much each pixel changed.
    private struct ChangedColumn {
        let new: [Int]
        let old: [Int]
        let changes: [Int]
        let first: Int
        let last: Int
    }

    /// Those of about 64 columns that changed, and the rows in which the content moves. What stays above and
    /// below, such as the pinned columns of a turned sheet, is not among the rows, even when a scroll bar runs
    /// through it. No columns when only a caret, a lit cell, or a small menu changed. A few columns are enough:
    /// in a sideways page they can be the only row that moves.
    private static func movement(current: CGImage, previous: CGImage) -> (columns: [ChangedColumn], rows: ClosedRange<Int>)? {
        guard current.width == previous.width, current.height == previous.height,
              let a = frame(for: current), let b = frame(for: previous) else { return nil }
        let samples = Array(stride(from: 0, to: a.width, by: max(1, a.width / 64)))
        let columns = samples.compactMap { x -> ChangedColumn? in
            let new = (0..<a.height).map { a.brightness(x: x, y: $0) }
            let old = (0..<b.height).map { b.brightness(x: x, y: $0) }
            let changes = zip(new, old).map { abs($0 - $1) }
            guard let first = changes.firstIndex(where: { $0 > 8 }), let last = changes.lastIndex(where: { $0 > 8 }) else { return nil }
            return ChangedColumn(new: new, old: old, changes: changes, first: first, last: last)
        }
        guard !columns.isEmpty else { return ([], 0...0) }
        // At each end, one column in eight may be an exception.
        let first = columns.map(\.first).sorted()[columns.count / 8]
        let last = columns.map(\.last).sorted(by: >)[columns.count / 8]
        return last - first >= a.height / 4 ? (columns, first...last) : ([], 0...0)
    }

    /// Rows by which the content moved up between two frames: negative when it moved down, 0 when it
    /// stayed, and nil when no shift explains the change.
    ///
    /// Sideways scrolling uses this on turned frames. Registration goes wrong there: pinned columns hold
    /// it in place, and a sheet with equal columns looks the same again one column further on. So this
    /// tries every shift on the pixels. All columns count the same, because a scroll bar or a cell that
    /// lights up spoils only a few of them.
    static func rowShift(current: CGImage, previous: CGImage) -> Int? {
        guard let (columns, moving) = movement(current: current, previous: previous) else { return nil }
        guard !columns.isEmpty else { return 0 }

        var best: Int?
        var lowestError = 0.15
        var isUnclear = false
        // After a longer way, too little of the page is in both frames, and something always fits.
        for distance in stride(from: 1, through: moving.count * 2 / 3, by: 1) {
            for shift in [distance, -distance] {
                var error = 0.0
                for column in columns where error <= lowestError * Double(columns.count) {
                    var wrong = 0
                    var reached = 0
                    var left = 0
                    for row in max(moving.lowerBound, moving.lowerBound - shift)...min(moving.upperBound, moving.upperBound - shift) {
                        wrong += abs(column.new[row] - column.old[row + shift])
                        reached += column.changes[row]
                        left += column.changes[row + shift]
                    }
                    // Content that moves changes the place that it reaches and the place that it leaves.
                    let expected = min(reached, left)
                    if wrong > 0 { error += wrong < expected ? Double(wrong) / Double(expected) : 1 }
                }
                error /= Double(columns.count)
                if error < lowestError {
                    lowestError = error
                    best = shift
                    isUnclear = false
                } else if error == lowestError, let best, abs(shift - best) == 1 {
                    isUnclear = true // Nothing but level lines, and one row further on fits as well.
                }
            }
        }
        return isUnclear ? nil : best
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
