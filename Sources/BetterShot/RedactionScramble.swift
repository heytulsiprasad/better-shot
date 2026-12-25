import CoreGraphics
import CryptoKit
import Foundation

/// Changes the blocks of a pixelated area at random, so that the original can't be calculated back
/// from them. Plain pixelation keeps the average of every block, which is enough to test guesses of
/// the covered text against. Random blocks make such a test unreliable, and only a solid color leaves
/// nothing to test.
nonisolated enum RedactionScramble {
    /// How many blocks cover an area. It depends on the picture's own pixels only, so that a zoomed
    /// canvas, a low-resolution preview, and the export all use the same blocks.
    static func grid(for size: CGSize, block: CGFloat) -> (columns: Int, rows: Int) {
        (max(1, Int((size.width / block).rounded())), max(1, Int((size.height / block).rounded())))
    }

    /// Gives every block the color of a random neighbour and a random brightness.
    /// - Parameter pixels: premultiplied RGBA, one pixel for each block.
    static func scramble(_ pixels: inout [UInt8], columns: Int, rows: Int, seed: UUID) {
        guard columns > 0, rows > 0, pixels.count == columns * rows * 4 else { return }
        let original = pixels
        // The noise follows the contrast of the area: it has to drown the text, not only dust it.
        let colors = original.indices.lazy.filter { $0 % 4 != 3 }.map { original[$0] }
        let contrast = Double(colors.max() ?? 0) - Double(colors.min() ?? 0)
        let strength = max(8, contrast * 0.18)

        for row in 0..<rows {
            let random = randomBytes(count: columns * 2, seed: seed, row: row)
            for column in 0..<columns {
                let step = Int(random[column * 2]) % 9
                let sourceColumn = min(max(column + step % 3 - 1, 0), columns - 1)
                let sourceRow = min(max(row + step / 3 - 1, 0), rows - 1)
                let source = (sourceRow * columns + sourceColumn) * 4, target = (row * columns + column) * 4
                let alpha = Double(original[source + 3])
                let shift = (Double(random[column * 2 + 1]) / 127.5 - 1) * strength * alpha / 255
                for channel in 0..<3 {
                    pixels[target + channel] = UInt8(min(max(Double(original[source + channel]) + shift, 0), alpha))
                }
                pixels[target + 3] = original[source + 3]
            }
        }
    }

    /// The same bytes for the same seed and row, so that every draw of an object looks the same. A hash
    /// rather than a simple generator: visible blocks must not lead back to the seed.
    private static func randomBytes(count: Int, seed: UUID, row: Int) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(count + 32)
        while bytes.count < count {
            bytes += SHA256.hash(data: Data("\(seed.uuidString) \(row) \(bytes.count)".utf8))
        }
        return bytes
    }
}
