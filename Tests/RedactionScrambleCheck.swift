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
        let seed = UUID(uuidString: "5B0F2A9E-4C1D-4E7A-9B53-0D6C8A1F2E37")!
        func scrambled(_ seed: UUID) -> [UInt8] {
            var pixels = picture
            RedactionScramble.scramble(&pixels, columns: columns, rows: rows, seed: seed)
            return pixels
        }
        let result = scrambled(seed)
        precondition(result == scrambled(seed), "Canvas and export draw the same blocks")
        precondition(result != scrambled(UUID()), "Another object gets other blocks")
        for pixel in stride(from: 0, to: result.count, by: 4) {
            precondition(result[pixel..<pixel + 3].allSatisfy { $0 <= result[pixel + 3] }, "Colors stay premultiplied")
        }

        // Someone who guesses the covered text compares its blocks with the visible ones.
        let changed = stride(from: 0, to: result.count, by: 4).filter { abs(Int(result[$0]) - Int(picture[$0])) > 8 }.count
        precondition(changed > columns * rows / 2, "Most blocks no longer hold their own average, only \(changed) changed")

        // A taller or wider area keeps the noise of the blocks that it had, so it does not flicker while it is resized.
        var flat = [UInt8](repeating: 200, count: 8 * 2 * 4), taller = [UInt8](repeating: 200, count: 8 * 3 * 4)
        RedactionScramble.scramble(&flat, columns: 8, rows: 2, seed: seed)
        RedactionScramble.scramble(&taller, columns: 8, rows: 3, seed: seed)
        precondition(Array(taller.prefix(flat.count)) == flat && Set(flat).count > 4)

        var wrongSize: [UInt8] = [1, 2, 3]
        RedactionScramble.scramble(&wrongSize, columns: 4, rows: 4, seed: seed)
        precondition(wrongSize == [1, 2, 3])
        print("RedactionScrambleCheck passed")
    }
}
