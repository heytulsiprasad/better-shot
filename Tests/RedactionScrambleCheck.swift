import CoreGraphics
import Foundation

@main
enum RedactionScrambleCheck {
    static func main() {
        precondition(RedactionScramble.grid(for: CGSize(width: 240, height: 49), block: 24) == (10, 2))
        precondition(RedactionScramble.grid(for: CGSize(width: 3, height: 3), block: 40) == (1, 1), "There is always one block")

        // Dark text blocks on white, with one half-transparent row.
        let columns = 24, rows = 6
        var picture: [UInt8] = []
        for row in 0..<rows {
            for column in 0..<columns {
                let alpha: UInt8 = row == 5 ? 100 : 255
                let value = (column / 2 + row) % 3 == 0 ? UInt8(30) : alpha
                picture += [min(value, alpha), min(value, alpha), min(value, alpha), alpha]
            }
        }
        func scrambled(_ key: String) -> [UInt8] {
            RedactionScramble.scrambled(picture, columns: columns, rows: rows, key: key)!
        }
        let result = scrambled("one object")
        precondition(result == scrambled("one object"), "Canvas and export draw the same blocks")
        precondition(result.count == picture.count && result != scrambled("another object"), "Another object gets other blocks")
        for pixel in stride(from: 0, to: result.count, by: 4) {
            precondition(result[pixel..<pixel + 3].allSatisfy { $0 <= result[pixel + 3] }, "Colors stay premultiplied")
            precondition(Set(result[pixel..<pixel + 3]).count == 1, "Gray stays gray")
        }
        precondition(blocks(in: result).count <= 8, "A small area shows eight colors")
        precondition(RedactionScramble.scrambled([1, 2, 3], columns: 4, rows: 4, key: "") == nil, "No blocks is better than plain ones")

        // A large picture keeps its large shapes: dark at the top, light at the bottom.
        let large = (0..<120 * 80).flatMap { [UInt8](repeating: $0 < 120 * 40 ? 60 : 200, count: 3) + [255] }
        let shown = RedactionScramble.scrambled(large, columns: 120, rows: 80, key: "photo")!
        func mean(_ rows: Range<Int>) -> Int {
            let part = shown[rows.lowerBound * 480..<rows.upperBound * 480]
            return stride(from: part.startIndex, to: part.endIndex, by: 4).reduce(0) { $0 + Int(part[$1]) } / (part.count / 4)
        }
        precondition(mean(0..<20) + 80 < mean(60..<80), "\(mean(0..<20)) at the top, \(mean(60..<80)) at the bottom")

        let guessed = max(guess("Black", ink: [0, 0, 0]), guess("Blue", ink: [0, 102, 204]))
        precondition(guessed < 33, "The blocks give a covered number away")
        print("RedactionScrambleCheck passed, a covered number is in the best tenth of a list in at most \(guessed) % of the trials")
    }

    private static func blocks(in pixels: [UInt8]) -> Set<[UInt8]> {
        Set(stride(from: 0, to: pixels.count, by: 4).map { Array(pixels[$0..<$0 + 4]) })
    }

    // MARK: - Guessing a covered number

    private static let area = (width: 272, height: 36)
    private static let grid = RedactionScramble.grid(for: CGSize(width: area.width, height: area.height), block: 23.8)

    /// Somebody has a list of numbers and knows that one of them is under the blocks. They know how the
    /// blocks are changed, and everything about the picture besides the number. The right number must not
    /// be near the top of their list much more often than by chance.
    /// - Returns: in how many percent of the trials the best attack had it in the best tenth.
    private static func guess(_ name: String, ink: [Double]) -> Int {
        var state: UInt64 = 7
        func random(_ count: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % count
        }
        let list = (0..<100).map { _ in (0..<16).map { _ in random(10) } }, trials = 50
        // Two exports: the area was moved by five pixels before the second one.
        let levels = [0, 5].map { move in list.map { inkLevels(of: $0, movedBy: move) } }
        let colors = (0...255).map { level in ink.map { (255 + ($0 - 255) * Double(level) / 255).rounded() } }
        let blocks = Array(0..<grid.columns * grid.rows)
        let neighbours = blocks.map { block in
            (0..<9).map { step in
                let row = min(max(block / grid.columns + step / 3 - 1, 0), grid.rows - 1)
                return row * grid.columns + min(max(block % grid.columns + step % 3 - 1, 0), grid.columns - 1)
            }
        }

        var places: [String: [Int]] = [:]
        for truth in 0..<trials {
            var near = [Double](repeating: 0, count: list.count), anywhere = near
            for (export, levels) in levels.enumerated() {
                let average: [UInt8] = levels[truth].flatMap { level in colors[level].map { UInt8($0) } + [255] }
                let pixels = RedactionScramble.scrambled(
                    average, columns: grid.columns, rows: grid.rows, key: "\(truth) \(export)"
                )!
                let shown = stride(from: 0, to: pixels.count, by: 4).map { pixels[$0..<$0 + 3].map(Double.init) }
                // Blocks that stay near their origin, with one shift for all channels that follows the contrast.
                let contrasts = levels.map { max(8, Double($0.max()!) * 0.18) }
                near = zip(near, scores(shown, levels, colors, sources: neighbours, shifts: contrasts, tint: 1)).map(+)
                // A few colors from anywhere, each with one shift and a tint.
                let distinct = Array(Set(shown)), spread = colors[levels[truth].max()!]
                anywhere = zip(anywhere, scores(
                    distinct, levels, colors, sources: distinct.map { _ in blocks },
                    shifts: levels.map { _ in 36 }, tint: min(36, spread.max()! - spread.min()!) + 1
                )).map(+)
                for (attack, scores) in [("near blocks", near), ("all colors", anywhere)] {
                    let better = scores.count { $0 > scores[truth] }, equal = scores.count { $0 == scores[truth] } - 1
                    places["\(export + 1)x, \(attack)", default: []].append(better + equal / 2)
                }
            }
        }
        return places.sorted { $0.key < $1.key }.map { attack, places in
            let first = places.count { $0 == 0 } * 100 / trials, top = places.count { $0 < list.count / 10 } * 100 / trials
            print("\(name) number, exported \(attack): the first guess in \(first) %, in the best tenth in \(top) %")
            return top
        }.max()!
    }

    /// How well each number of the list explains the visible colors: the logarithm of the probability.
    /// - Parameters:
    ///   - levels: how much ink each number has in every block.
    ///   - colors: the color of each level.
    ///   - sources: the blocks that each visible color can come from.
    ///   - shifts: how far all channels may be off together, for each number.
    ///   - tint: how far a channel may be off on its own.
    private static func scores(
        _ shown: [[Double]], _ levels: [[Int]], _ colors: [[Double]], sources: [[Int]], shifts: [Double], tint: Double
    ) -> [Double] {
        // The shifts that turn each level into each visible color.
        var low = [Double](repeating: -1e9, count: shown.count * 256), high = low.map { -$0 }
        for entry in low.indices {
            for channel in 0..<3 {
                let color = shown[entry / 256][channel], shift = color - colors[entry % 256][channel]
                if color > 0, shift - tint > low[entry] { low[entry] = shift - tint }
                if color < 255, shift + tint < high[entry] { high[entry] = shift + tint }
            }
        }
        return zip(levels, shifts).map { levels, most in
            var sum = 0.0
            for (index, sources) in sources.enumerated() {
                var probability = 1e-3
                for block in sources {
                    let entry = index * 256 + levels[block]
                    var from = low[entry], to = high[entry]
                    if from < -most { from = -most }
                    if to > most { to = most }
                    if to > from { probability += to - from }
                }
                sum += log(probability / most / Double(sources.count))
            }
            return sum
        }
    }

    /// How much of every block a number covers, from 0 to 255. Its digits are 3 x 5 squares of 4 pixels.
    private static func inkLevels(of number: [Int], movedBy move: Int) -> [Int] {
        // One octal digit for each row of squares.
        let shapes = [0o75557, 0o26227, 0o71747, 0o71717, 0o55711, 0o74717, 0o74757, 0o71111, 0o75757, 0o75717]
        var pixels = [Int](repeating: 0, count: grid.columns * grid.rows)
        for (index, digit) in number.enumerated() {
            for y in 0..<20 {
                for x in 0..<12 where shapes[digit] >> (14 - y / 4 * 3 - x / 4) & 1 == 1 {
                    let row = (y + 8 - move) * grid.rows / area.height
                    pixels[row * grid.columns + (x + 8 + index * 16 - move) * grid.columns / area.width] += 1
                }
            }
        }
        return pixels.map { min($0 * 255 * pixels.count / (area.width * area.height), 255) }
    }
}
