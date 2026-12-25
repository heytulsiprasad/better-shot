import CoreGraphics
import CryptoKit
import Foundation

/// Changes the blocks of a pixelated area at random. Plain pixelation keeps the average of every block,
/// and somebody with a list of possible texts can find the covered one by comparing these averages.
///
/// Here, all that shows comes from eight colors for each part of the area. Each of them is the color of a
/// random block of that part, made lighter or darker and tinted at random. So neither the place of a block
/// nor their number helps with a guess. The colors still say a little about the text: only a solid color
/// says nothing.
nonisolated enum RedactionScramble {
    /// How many blocks cover an area. It depends on the picture's own pixels only, so that a zoomed
    /// canvas, a low-resolution preview, and the export all use the same blocks.
    static func grid(for size: CGSize, block: CGFloat) -> (columns: Int, rows: Int) {
        (max(1, Int((size.width / block).rounded())), max(1, Int((size.height / block).rounded())))
    }

    /// - Parameters:
    ///   - pixels: premultiplied RGBA, one pixel for each block.
    ///   - key: names the object and how it lies on the picture. The same key gives the same noise, and two
    ///     different pictures with the same noise would cancel it.
    /// - Returns: the changed pixels, or nil when that failed. The given ones must not be shown then.
    static func scrambled(_ pixels: [UInt8], columns: Int, rows: Int, key: String) -> [UInt8]? {
        guard columns > 0, rows > 0, pixels.count == columns * rows * 4 else { return nil }
        // Every part gives a guess something to work with. A line of text is one part, and a photo has up
        // to 4 x 4 of them, which keep its large shapes.
        let side = max(13, max(columns, rows) / 4)
        let wide = max(columns * min(rows, side) / (side * side), 1)
        let high = max(rows * min(columns, side) / (side * side), 1)

        let colorsPerPart = 8, rollsPerColor = 7, rollsPerBlock = 3
        let rolls = wide * high * colorsPerPart * rollsPerColor + columns * rows * rollsPerBlock
        guard let random = keyStream("\(columns) \(rows) \(key)", count: rolls * 2) else { return nil }
        var position = 0
        /// The next random number from 0 to 1, without 1.
        func roll() -> Double {
            position += 2
            return Double(Int(random[position - 2]) << 8 + Int(random[position - 1])) / 65_536
        }

        // Strong enough that the colors of a text and its paper overlap. Gray stays gray, because three
        // different channels would tell its brightness three times. Colors get tints as strong as their own.
        let strength = 36.0
        let tint = min(strength, stride(from: 0, to: pixels.count, by: 4).lazy.map { pixel in
            let color = pixels[pixel..<pixel + 3]
            return Double(color.max()!) - Double(color.min()!)
        }.max()!)

        var colors: [UInt8] = []
        for part in 0..<wide * high {
            let left = part % wide * columns / wide, right = (part % wide + 1) * columns / wide
            let top = part / wide * rows / high, bottom = (part / wide + 1) * rows / high
            for _ in 0..<colorsPerPart {
                let column = left + Int(roll() * Double(right - left)), row = top + Int(roll() * Double(bottom - top))
                let source = (row * columns + column) * 4
                let shift = (roll() * 2 - 1) * strength
                // Text on a transparent background is in the transparency too.
                let alpha = min(Double(pixels[source + 3]) + roll() * 2 * strength, 255)
                for channel in 0..<3 {
                    let value = Double(pixels[source + channel]) + shift + (roll() * 2 - 1) * tint
                    colors.append(UInt8(min(max(value, 0), alpha)))
                }
                colors.append(UInt8(alpha))
            }
        }

        var result: [UInt8] = []
        result.reserveCapacity(pixels.count)
        for row in 0..<rows {
            for column in 0..<columns {
                // Up to half a part away, so that no border shows between two parts.
                let x = (Double(column) + 0.5) * Double(wide) / Double(columns) + roll() - 0.5
                let y = (Double(row) + 0.5) * Double(high) / Double(rows) + roll() - 0.5
                let part = min(max(Int(y), 0), high - 1) * wide + min(max(Int(x), 0), wide - 1)
                let color = (part * colorsPerPart + Int(roll() * Double(colorsPerPart))) * 4
                result += colors[color..<color + 4]
            }
        }
        return result
    }

    /// The same bytes for the same key, so that every draw of an object looks the same. They come from a
    /// cipher: no visible block must lead back to the key.
    private static func keyStream(_ key: String, count: Int) -> [UInt8]? {
        let secret = SymmetricKey(data: SHA256.hash(data: Data(key.utf8)))
        guard let nonce = try? ChaChaPoly.Nonce(data: Data(count: 12)),
              let box = try? ChaChaPoly.seal(Data(count: count), using: secret, nonce: nonce) else { return nil }
        return [UInt8](box.ciphertext)
    }
}
