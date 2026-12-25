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
            let pinned = ScrollFrameAnalyzer.pinnedRows(current: moved, previous: start)!
            precondition((90...150).contains(pinned), "The first 90 rows are pinned, got \(pinned)")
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
        print("PASS sideways shifts and pinned columns under a scroll bar, a lit cell, equal columns, and a thin row")
    }

    static func shift(from previous: CGImage, to current: CGImage) -> Int? {
        ScrollFrameAnalyzer.rowShift(current: current, previous: previous)
    }

    /// Equal columns with a pinned one in front, and a scroll bar whose knob starts below the pinned column.
    static func sheet(at place: Int, down: Int = 0, isLit: Bool = false) -> CGImage {
        frame { x, y in
            if y >= 308, y < 316, x - place / 8 >= 2, x - place / 8 < 60 { return 120 }
            let gray = x < 90 ? cell(x + 8000, y + down) / 2 : cell(x + place, y + down)
            return isLit && x >= 300 && x < 380 && y >= 144 && y < 167 ? gray - 20 : gray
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
