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
            let pinned = headerRows(from: start, to: moved, way)
            precondition(pinned == (90, 90), "The first 90 rows are pinned, got \(pinned)")
        }
        precondition(shift(from: start, to: start) == 0)
        precondition(shift(from: start, to: sheet(at: 0, isLit: true)) == 0, "One cell that lights up is no movement")
        precondition(shift(from: start, to: sheet(at: 1500)) == nil, "Frames that share nothing have no shift")
        // The hand is a little ahead of the page. Next to the right place, many lines fit too.
        let ahead = shift(from: start, to: sheet(at: 80), way: 82)
        precondition(ahead == 80, "The page went 80, and not \(String(describing: ahead))")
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
        // This film fills most of the view. The few lines beside it tell the place only together with the way.
        func cinema(at place: Int, time: Int) -> CGImage {
            frame { x, y in (130..<450).contains(x + place) ? hash((x + place) / 6, y / 6, time) % 256 : cell(x + place, y) }
        }
        for way in [40, 60, 90] {
            let (before, after) = (cinema(at: 0, time: 1), cinema(at: way, time: 2))
            let got = shift(from: before, to: after, way: way)
            precondition(got == way, "Expected \(way) around a large film and got \(String(describing: got))")
            let less = shift(from: before, to: after, way: way + 30)
            precondition(less == nil || less == way, "The page went only \(way) and not \(String(describing: less))")
            let ended = shift(from: before, to: after, way: way + 30, less: way + 30)
            precondition(ended == way, "The page ended after \(way) and not \(String(describing: ended))")
            let resting = shift(from: before, to: cinema(at: 0, time: 2), way: way, less: way)
            precondition(resting == nil || resting == 0, "The page rests while the film goes on, and it did not go \(String(describing: resting))")
        }
        // Equal cards with other titles, and a banner that hides more than half of the view. After a long step, no card is in
        // both frames, but the borders and the buttons fit again one card further on.
        func cards(at place: Int, hasBanner: Bool = true) -> CGImage {
            frame { x, y in
                if hasBanner, x >= 216 { return noise(x / 4, y / 4) % 7 == 0 && x > 250 ? 230 : 60 }
                let (card, line) = ((x + place) / 90, (x + place) % 90)
                if line < 6 { return 235 }
                if line == 6 || line == 89 { return 180 }
                if (18..<34).contains(line), y < 200 { return noise(card, y / 3, line / 3) % 2 == 0 ? 30 : 250 }
                return (60..<72).contains(line) && (240..<290).contains(y) && noise(y / 3, line / 3) % 2 == 0 ? 90 : 250
            }
        }
        for way in [30, 75, 110] {
            let got = shift(from: cards(at: 0), to: cards(at: way), way: way, less: way)
            precondition(got == way, "Expected \(way) above a banner and got \(String(describing: got))")
        }
        for way in stride(from: 30, through: 210, by: 20) {
            let rows = headerRows(from: cards(at: 0), to: cards(at: way), way)
            precondition(rows == (0, 0), "What the banner has covered is no header, got \(rows) after \(way)")
        }
        // Between a header and a bar at the end, the page can be blank. Nothing covers it there.
        func hero(at place: Int) -> CGImage {
            frame { x, y in
                if x < 56 || x >= 440 { return noise(x / 4, y / 4) % 3 == 0 ? 40 : x < 56 ? 245 : 200 }
                let line = x + place
                return (100..<190).contains(line) && line % 30 < 12 && noise(line / 3, y / 3) % 2 == 0 ? 30 : 250
            }
        }
        for way in [120, 220, 300] {
            let rows = headerRows(from: hero(at: 0), to: hero(at: way), way)
            precondition(rows == (56, 56), "The header has 56 rows above a blank page, got \(rows) after \(way)")
        }
        for way in [240, 290, 380] {
            let got = shift(from: cards(at: 0), to: cards(at: way), way: way, less: way)
            precondition(got == nil, "No card is in both frames after \(way), but it went \(String(describing: got))")
        }
        // At the end of a feed, a large gray box goes away. The page gets shorter while the hand goes on.
        let shorter = shift(from: cards(at: 400, hasBanner: false), to: cards(at: 250, hasBanner: false), way: 180, less: 180)
        precondition(shorter == -150, "The page is 150 shorter, got \(String(describing: shorter))")
        // After a short step of the hand, a key moves the page far. The way says too little then.
        func text(at place: Int) -> CGImage { frame { x, y in cell(x + place, y) } }
        for (place, way) in [(240, 18), (360, 20), (360, 40), (400, 20)] {
            for less in [nil, 0, way] {
                let got = shift(from: text(at: 0), to: text(at: place), way: way, less: less)
                precondition(got == place, "Expected \(place) after a key and got \(String(describing: got))")
            }
        }
        precondition(shift(from: text(at: 0), to: text(at: 667), way: 667, less: 667) == nil, "A page that has passed by unseen has no place")
        // Prices change at the end of a page, and the hand goes on.
        func prices(_ time: Int) -> CGImage {
            frame { x, y in
                let (item, line) = (x / 40, x % 40)
                guard (14..<26).contains(line), !(220..<240).contains(y) else { return line == 39 ? 210 : 250 }
                return noise(y >= 240 && item % 4 == 0 ? item + 100 * time : item, y / 4, line / 3) % 2 == 0 ? 30 : 250
            }
        }
        for way in [0, 60, 200, 300] {
            precondition(shift(from: prices(1), to: prices(2), way: way, less: way) == 0, "The page rests while prices change, also after \(way)")
        }
        // Beside a side bar with words, which stays, a sheet with few words goes on by whole rows. The top bar gets a shadow then.
        for (every, seed) in [(3, 0), (5, 50), (8, 100), (8, 150)] {
            func app(at place: Int) -> CGImage {
                frame { x, y in
                    if x < 40 { return noise(x / 4, y / 4) % 5 == 0 ? 60 : 245 }
                    let shadow = place > 0 && x < 46 ? 30 : 0
                    if y < 110 { return ((10..<20).contains((x - 40) % 30) && (10..<90).contains(y) && noise(x, y / 4) % 2 == 0 ? 30 : 250) - shadow }
                    let (row, line, column) = ((x + place) / 24, (x + place) % 24, y / 42)
                    if line == 23 || y % 42 == 41 { return 210 - shadow }
                    let hasWord = noise(row, column + seed) % every == 0 && (8..<18).contains(line) && (6..<34).contains(y % 42)
                    return (hasWord && noise(row * 40 + line, y / 3) % 2 == 0 ? 30 : 250) - shadow
                }
            }
            for way in stride(from: 24, through: 360, by: 24) {
                // The last one is a mouse wheel.
                for (more, less) in [(0, way), (14, way + 14), (40, nil)] {
                    let got = shift(from: app(at: 0), to: app(at: way), way: way + more, less: less)
                    precondition(got == way || got == nil, "The sheet went \(way) beside its side bar, and not \(String(describing: got))")
                }
            }
        }
        func photos(areLoaded: Bool) -> CGImage {
            frame { x, y in
                let isPhoto = (20..<110).contains(x) || (340..<430).contains(x)
                return isPhoto ? areLoaded ? noise(x / 6, y / 6) % 256 : 230 : noise(x / 3, y / 4) % 3 == 0 ? 40 : 250
            }
        }
        precondition(shift(from: photos(areLoaded: false), to: photos(areLoaded: true)) == 0, "The page rests while photos load")

        // A photo fills its gray box. All edges are still there, only the brightness beside them is new.
        func box(isLoaded: Bool) -> CGImage {
            frame { x, y in (60..<420).contains(x) && (40..<280).contains(y) ? isLoaded ? 20 + noise(x / 12, y / 12) % 180 : 230 : 250 }
        }
        precondition(shift(from: box(isLoaded: false), to: box(isLoaded: true)) == 0, "The page rests while its only photo loads")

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
        // The end of a page springs back while the hand still goes on.
        precondition(shift(from: sheet(at: 70), to: sheet(at: 40), way: 260) == -30)
        precondition(shift(from: sheet(at: 200), to: sheet(at: 40), way: 260) == nil, "It never springs back this far")

        // The page shines through this header.
        func under(_ place: Int, hasHeader: Bool = true) -> CGImage {
            frame { x, y in hasHeader && x < 60 ? (cell(x + place, y) + 4 * (noise(x / 4, y / 4) % 5 == 0 ? 60 : 220)) / 5 : cell(x + place, y) }
        }
        for way in [40, 100, 200] {
            let rows = headerRows(from: under(300), to: under(300 + way), way)
            precondition((55...60).contains(rows.header) && rows.kept == rows.header, "The header has 60 rows, got \(rows) after \(way)")
            precondition(headerRows(from: under(300, hasHeader: false), to: under(300 + way, hasHeader: false), way) == (0, 0))
        }
        // This one blurs what is below it, and it ends with a thin line.
        func glass(_ place: Int) -> CGImage {
            frame { x, y in
                guard x < 57 else { return cell(x + place, y) }
                guard x < 56 else { return 204 }
                var blur = 0
                for i in stride(from: -12, through: 12, by: 4) { for j in stride(from: -12, through: 12, by: 4) { blur += cell(x + place + i, y + j) } }
                return (250 * 7 + blur / 49 * 3) / 10
            }
        }
        for way in [40, 120, 200] {
            let rows = headerRows(from: glass(300), to: glass(300 + way), way)
            precondition(rows == (57, 57), "The header has 57 rows, got \(rows) after \(way)")
        }
        // This one floats over the middle of the page. A step can be shorter than the bar is high, and in lines of text far apart
        // the page above the bar shows more than what lies below it.
        func floating(_ place: Int, hasLines: Bool) -> CGImage {
            frame { x, y in
                let x0 = x + place, page = !hasLines ? cell(x0, y) : x0 % 60 < 12 && noise(x0 / 60, y / 6) % 2 == 0 ? 30 : 250
                guard (16..<72).contains(x), (80..<240).contains(y) else { return page }
                return (40..<56).contains(x) && noise(x / 4, y / 4) % 3 == 0 ? 40 : (page + 4 * 250) / 5
            }
        }
        for (way, hasLines) in [(50, false), (100, false), (200, false), (100, true), (200, true)] {
            let (start, moved) = (floating(300, hasLines: hasLines), floating(300 + way, hasLines: hasLines))
            let rows = ScrollFrameAnalyzer.bars(current: moved, previous: start, shift: way)
            precondition((56...72).contains(rows.kept) && rows.columns.count == 1 && (68...80).contains(rows.columns[0].lowerBound) && (240...252).contains(rows.columns[0].upperBound),
                         "The bar ends at row 72 and has the columns from 80 to 240, got \(rows) after \(way)")
        }
        // Beside a pinned side bar, a photo loads. The bar is no header, or the gray box would come back with the next strip.
        func besideBar(_ place: Int, isLoaded: Bool) -> CGImage {
            frame { x, y in
                if y < 60 { return cell(x + 8000, y) }
                let isPhoto = (330..<400).contains(x + place) && (100..<300).contains(y)
                return isPhoto ? isLoaded ? noise((x + place) / 6, y / 6) % 200 : 230 : cell(x + place, y)
            }
        }
        for way in [40, 60, 100] {
            let rows = headerRows(from: besideBar(200, isLoaded: false), to: besideBar(200 + way, isLoaded: true), way)
            precondition(rows.header == 0 && rows.kept <= 130 - way, "A side bar is no header, got \(rows) after \(way)")
        }
        // The row under the pointer has a tint. It must not stay when the page moves on.
        for way in [40, 80, 160] {
            let rows = headerRows(from: table(at: 400, pointer: 240), to: table(at: 400 + way, pointer: 240), way)
            precondition(rows == (0, 0), "A lit row is no header, got \(rows) after \(way)")
        }
        print("PASS sideways shifts and pinned columns under a scroll bar, a lit cell, equal columns, a thin row, a film, banners, equal cards, a blank page, a shorter page, a key, prices, a sheet beside a side bar, late photos, blank space, equal rows, headers that the page shines through, a floating bar, a side bar, and a lit row")
    }

    static func headerRows(from previous: CGImage, to current: CGImage, _ way: Int) -> (header: Int, kept: Int) {
        let rows = ScrollFrameAnalyzer.bars(current: current, previous: previous, shift: way)
        return (rows.header, rows.kept)
    }

    static func shift(from previous: CGImage, to current: CGImage, way: Int = 0, less: Int? = nil) -> Int? {
        ScrollFrameAnalyzer.rowShift(current: current, previous: previous, way: way, less: less)
    }

    /// Equal columns with a pinned one in front, and a scroll bar whose knob starts below the pinned column.
    static func sheet(at place: Int, down: Int = 0, isLit: Bool = false) -> CGImage {
        frame { x, y in
            if y >= 308, y < 316, x - place / 8 >= 2, x - place / 8 < 60 { return 120 }
            let gray = x < 90 ? cell(x + 8000, y + down) / 2 : cell(x + place, y + down)
            return isLit && x >= 300 && x < 380 && y >= 144 && y < 167 ? gray - 20 : gray
        }
    }

    /// A table whose rows differ only in the numbers in front. The row under the pointer has a tint.
    static func table(at place: Int, row: Int = 40, numbers: Range<Int> = 6..<30, words: Range<Int> = 60..<200, pointer: Int? = nil) -> CGImage {
        frame { x, y in
            let (number, line) = ((x + place) / row, (x + place) % row)
            if line == row - 1 { return 210 }
            let paper = pointer.map { ($0 + place) / row } == number ? 230 : 250
            guard (row / 2 - 6..<row / 2 + 6).contains(line) else { return paper }
            let isInk = numbers.contains(y) ? noise(number, y / 3, line / 3) % 2 == 0 : words.contains(y) && noise(y / 3, line / 3) % 2 == 0
            return isInk ? 30 : paper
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

    /// `noise` gives the same picture again a few rows further on. A film does not do that.
    static func hash(_ a: Int, _ b: Int, _ c: Int) -> Int {
        let mixed = a &* 374_761_393 &+ b &* 668_265_263 &+ c &* 2_147_483_647
        return ((mixed ^ mixed >> 13) &* 1_274_126_177) >> 16 & 0xffff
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
