import CoreGraphics
import Foundation

/// The sideways search of scrolling capture, on made-up frames of 480 by 320 pixels. They are turned, so right is down.
@main
enum ScrollShiftCheck {
    static func main() {
        let start = sheet(at: 0)
        for (way, isLit) in [(20, false), (80, true), (137, false), (250, true)] {
            let moved = sheet(at: way, isLit: isLit)
            let (right, back) = (shift(from: start, to: moved), shift(from: moved, to: start))
            precondition(right == way && back == -way, "Expected \(way) and got \(String(describing: right)), \(String(describing: back))")
            let pinned = ScrollFrameAnalyzer.headerRows(current: moved, previous: start, shift: way)
            precondition(pinned == 90, "The first 90 rows are pinned, got \(pinned)")
        }
        precondition(shift(from: start, to: start) == 0)
        precondition(shift(from: start, to: sheet(at: 0, isLit: true)) == 0, "One cell that lights up is no movement")
        precondition(shift(from: start, to: sheet(at: 1500)) == nil, "Frames that share nothing have no shift")
        for way in [31, 96] {
            precondition(shift(from: start, to: sheet(at: 0, down: way)) == nil, "Scrolling down is no sideways movement")
        }

        // At 90 the ends of the bars are in both frames. At 320 they are out of sight.
        precondition(shift(from: bars(at: 0), to: bars(at: 90)) == 90)
        precondition(shift(from: bars(at: 0), to: bars(at: 320)) == nil, "Several shifts fit, so none may be chosen")
        // Only a row of photos moves, in the middle of a page that stays.
        func row(at place: Int) -> CGImage { frame { x, y in y < 160 || y >= 185 ? cell(x, y) : cell(x + place, y) } }
        precondition(shift(from: row(at: 0), to: row(at: 137)) == 137, "A few rows that move are enough")

        // With letters in two rows only, the lines of the sheet still fit when the page is out of reach.
        func sparse(at place: Int) -> CGImage { frame { x, y in y / 24 == 2 || y / 24 == 9 ? cell(x + place, y) : (x + place) % 80 == 79 || y % 24 == 23 ? 210 : 250 } }
        precondition(shift(from: sparse(at: 0), to: sparse(at: 137)) == 137)
        for way in [400, 425, 1500] { precondition(shift(from: sparse(at: 0), to: sparse(at: way)) == nil, "Nothing tells where the page went, at \(way)") }

        // A film fits nowhere, a banner stays at the end, and what comes out from below it was never seen.
        func page(at place: Int, time: Int) -> CGImage {
            frame { x, y in
                if x >= 400, y >= 96 { return cell(x, y) / 2 }
                let isFilm = (200..<330).contains(x + place) && (96..<192).contains(y)
                return isFilm ? noise((x + place) / 6, y / 6, time) % 256 : cell(x + place, y)
            }
        }
        for way in [30, 60, 100] {
            let got = shift(from: page(at: 0, time: 1), to: page(at: way, time: 2))
            precondition(got == way, "Expected \(way) beside a film and got \(String(describing: got))")
        }
        precondition(shift(from: page(at: 0, time: 1), to: page(at: 1500, time: 2)) == nil, "The banner alone does not say that the page rests")
        func photos(areLoaded: Bool) -> CGImage {
            frame { x, y in
                let isPhoto = (20..<110).contains(x) || (340..<430).contains(x)
                return isPhoto ? areLoaded ? noise(x / 6, y / 6) % 256 : 230 : noise(x / 3, y / 4) % 3 == 0 ? 40 : 250
            }
        }
        precondition(shift(from: photos(areLoaded: false), to: photos(areLoaded: true)) == 0, "The page rests while photos load")

        // One half goes on, and the other one, its mirror image, goes back.
        func halves(at place: Int) -> CGImage { frame { x, y in y < 160 ? cell(x + place, y) : cell(479 - x + place, y - 160) } }
        precondition(shift(from: halves(at: 0), to: halves(at: 60)) == nil, "Neither half may win")

        // Where a page has much blank space, a headline can leave before the next one comes in. Then only the way tells the place.
        func headlines(at place: Int) -> CGImage {
            frame { x, y in
                (200..<224).contains((x + place) % 600) && y < 200 && noise((x + place) / 3, y / 4) % 3 == 0 ? 40 : 250
            }
        }
        for way in [90, -90] {
            precondition(shift(from: headlines(at: 100), to: headlines(at: 100 + way)) == way, "One headline is enough")
        }
        precondition(shift(from: headlines(at: 0), to: headlines(at: 290)) == nil, "A page that lost its headline does not rest")
        precondition(shift(from: headlines(at: 0), to: headlines(at: 290), way: 290) == 290)
        precondition(shift(from: headlines(at: 290), to: headlines(at: 400), way: 110) == 110, "The next one comes in")
        // At the end of such a page the hand goes on, and only a small thing turns.
        func wheel(_ time: Int) -> CGImage {
            frame { x, y in (220..<260).contains(x) && (140..<180).contains(y) ? noise(x / 4, y / 4, time) % 256 : 250 }
        }
        for way in [0, 30, 300] {
            precondition(shift(from: wheel(1), to: wheel(2), way: way) ?? 0 == 0, "What turns in its place is no way")
        }

        // The numbers in front are all that moves, when a table goes on by whole rows.
        let onlyNumbers = shift(from: table(at: 0, row: 24, numbers: 5..<12, words: 0..<0), to: table(at: 72, row: 24, numbers: 5..<12, words: 0..<0))
        precondition(onlyNumbers == 72, "Expected 72 and got \(String(describing: onlyNumbers))")
        // At the end of a list, the page stops before the hand does. With nothing but equal rows, no place is sure.
        precondition(shift(from: table(at: 0, numbers: 0..<0), to: table(at: 41, numbers: 0..<0), way: 161) == nil)
        // After a long way, five rows less fit almost as well, and on the way back the table can look as if it had gone on.
        let long = shift(from: table(at: 786, row: 24), to: table(at: 417, row: 24), way: -369)
        precondition(long == -369, "Expected -369 and got \(String(describing: long))")
        precondition(shift(from: table(at: 825, row: 24), to: table(at: 417, row: 24), way: -163) == nil)

        // The page shines through this header.
        func under(_ place: Int, hasHeader: Bool = true) -> CGImage {
            frame { x, y in hasHeader && x < 60 ? (cell(x + place, y) + 4 * (noise(x / 4, y / 4) % 5 == 0 ? 60 : 220)) / 5 : cell(x + place, y) }
        }
        for way in [40, 100, 200] {
            let header = ScrollFrameAnalyzer.headerRows(current: under(300 + way), previous: under(300), shift: way)
            precondition((55...60).contains(header), "The header has 60 rows, got \(header) after \(way)")
            precondition(ScrollFrameAnalyzer.headerRows(current: under(300 + way, hasHeader: false), previous: under(300, hasHeader: false), shift: way) == 0)
        }
        print("PASS sideways shifts and pinned columns under a scroll bar, a lit cell, equal columns, a thin row, a film, a banner, late photos, blank space, equal rows, and a header that the page shines through")
    }

    static func shift(from previous: CGImage, to current: CGImage, way: Int = 0) -> Int? {
        ScrollFrameAnalyzer.rowShift(current: current, previous: previous, way: way)
    }

    /// Equal columns with a pinned one in front, and a scroll bar whose knob starts below the pinned column.
    static func sheet(at place: Int, down: Int = 0, isLit: Bool = false) -> CGImage {
        frame { x, y in
            if y >= 308, y < 316, x - place / 8 >= 2, x - place / 8 < 60 { return 120 }
            let gray = x < 90 ? cell(x + 8000, y + down) / 2 : cell(x + place, y + down)
            return isLit && x >= 300 && x < 380 && y >= 144 && y < 167 ? gray - 20 : gray
        }
    }

    /// A table whose rows differ only in the numbers in front.
    static func table(at place: Int, row: Int = 40, numbers: Range<Int> = 6..<30, words: Range<Int> = 60..<200) -> CGImage {
        frame { x, y in
            let (number, line) = ((x + place) / row, (x + place) % row)
            if line == row - 1 { return 210 }
            guard (row / 2 - 6..<row / 2 + 6).contains(line) else { return 250 }
            let isInk = numbers.contains(y) ? noise(number, y / 3, line / 3) % 2 == 0 : words.contains(y) && noise(y / 3, line / 3) % 2 == 0
            return isInk ? 30 : 250
        }
    }

    /// Cells of 80 by 24 pixels with lines around them. Three of four have some letters.
    static func cell(_ x: Int, _ y: Int) -> Int {
        let (column, row, left, top) = (x / 80, y / 24, x % 80, y % 24)
        if left == 79 || top == 23 { return 210 }
        let word = noise(column, row), letter = left / 8
        guard word % 4 > 0, letter > 0, letter < 4 + word % 5, left % 8 < 6, top >= 7, top < 16 else { return 250 }
        return noise(word, letter * 8 + left % 8 / 2, top / 2) % 2 == 0 ? 30 : 250
    }

    /// A bar in every band of 12 pixels. All bars start and end at different places, and another one starts at 700.
    static func bars(at place: Int) -> CGImage {
        frame { x, y in
            let end = 150 + noise(y / 12, 9) % 100
            return 40 + noise(y / 12, x + place < end ? 1 : x + place < 700 ? 2 : 3) % 200
        }
    }

    static func noise(_ a: Int, _ b: Int, _ c: Int = 0) -> Int {
        (((a &* 7919 &+ b) &* 104_729 &+ c) &* 1_103_515_245 &+ 12_345) >> 12 & 0xffff
    }

    static func frame(_ gray: (Int, Int) -> Int) -> CGImage {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(480 * 320 * 4)
        for x in 0..<480 {
            for y in 0..<320 {
                let value = UInt8(gray(x, y))
                bytes += [value, value, value, 255]
            }
        }
        return CGImage(width: 320, height: 480, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 1280,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}
