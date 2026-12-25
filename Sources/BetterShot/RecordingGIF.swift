//
//  RecordingGIF.swift
//  BetterShot
//
//  The parts of a GIF export that need no image framework: its settings, its
//  size, how long every frame stays, and the file layout around pictures that
//  ImageIO has compressed.
//

import CoreGraphics
import Foundation

nonisolated struct RecordingGIFSettings: Codable, Equatable, Sendable {
    static let frameRates = [10, 15, 20, 25]
    /// Zero keeps the width of the recording.
    static let widths = [0, 1_280, 960, 640, 480]
    static func widthTitle(_ width: Int) -> String { width == 0 ? "Original" : "\(width) pixels" }
    /// Longer animations get so large that the user should hear it first.
    static let longDuration: TimeInterval = 30

    var frameRate = 15
    var width = 960
    var loops = true

    /// Never enlarges. Like every export it has an even number of pixels.
    func canvasSize(for source: CGSize) -> CGSize {
        let scale = width > 0 ? min(1, CGFloat(width) / max(source.width, 1)) : 1
        func even(_ length: CGFloat) -> CGFloat { CGFloat(max(2, Int((length * scale).rounded()) & ~1)) }
        return CGSize(width: even(source.width), height: even(source.height))
    }

    /// Only an order of magnitude: the real size depends on how much of the picture moves.
    func estimatedBytes(for source: CGSize, duration: TimeInterval) -> Int {
        let canvas = canvasSize(for: source)
        let bytesPerPixel = 0.08
        return Int(canvas.width * canvas.height * max(0, duration) * Double(frameRate) * bytesPerPixel)
    }
}

/// GIF counts in hundredths of a second. Rounding where a frame ends, and not how long it is,
/// keeps the whole animation as long as the recording.
nonisolated struct RecordingGIFClock {
    private var elapsed = 0

    mutating func delay(until end: TimeInterval) -> Int {
        let next = max(elapsed, Int((end * 100).rounded()))
        defer { elapsed = next }
        return next - elapsed
    }
}

/// The GIF container. ImageIO keeps every frame of an animation in memory until the file is
/// finished, so each picture is compressed alone and its blocks are copied into the file.
nonisolated enum RecordingGIFFile {
    static let fileExtension = "gif"
    static let maximumDelay = Int(UInt16.max)
    static let trailer = Data([0x3B])

    /// Decoding a movie moves still pixels by a few levels; that is not a change worth storing.
    private static let tolerance: UInt32 = 6

    static func header(width: Int, height: Int, loops: Bool) -> Data {
        var data = Data("GIF89a".utf8)
        data.append(contentsOf: word(width) + word(height) + [0x70, 0, 0])
        if loops {
            data.append(contentsOf: [0x21, 0xFF, 11])
            data.append(contentsOf: "NETSCAPE2.0".utf8)
            data.append(contentsOf: [3, 1, 0, 0, 0])
        }
        return data
    }

    /// How long the picture after it stays. The next picture is drawn over it.
    static func control(delay: Int) -> Data {
        Data([0x21, 0xF9, 4, 0x04] + word(delay) + [0, 0])
    }

    /// The picture of a one-frame GIF file, moved to a place on a larger canvas.
    static func image(from file: Data, left: Int, top: Int) -> Data? {
        let bytes = [UInt8](file)
        guard bytes.count > 13, bytes.starts(with: "GIF8".utf8) else { return nil }
        var index = 13
        var colors: ArraySlice<UInt8> = []
        var colorBits: UInt8 = 0

        func readColors(_ flags: UInt8) -> Bool {
            guard flags & 0x80 != 0 else { return true }
            let end = index + 3 << (Int(flags & 7) + 1)
            guard end <= bytes.count else { return false }
            colors = bytes[index..<end]
            colorBits = flags & 7
            index = end
            return true
        }

        guard readColors(bytes[10]) else { return nil }
        while index + 9 < bytes.count {
            switch bytes[index] {
            case 0x21:
                guard let end = endOfBlocks(in: bytes, from: index + 2) else { return nil }
                index = end
            case 0x2C:
                let size = bytes[index + 5..<index + 9]
                let flags = bytes[index + 9]
                index += 10
                guard readColors(flags), !colors.isEmpty,
                      let end = endOfBlocks(in: bytes, from: index + 1) else { return nil }
                var data = Data([0x2C] + word(left) + word(top))
                data.append(contentsOf: size)
                data.append(0x80 | flags & 0x40 | colorBits)
                data.append(contentsOf: colors)
                data.append(contentsOf: bytes[index..<end])
                return data
            default:
                return nil
            }
        }
        return nil
    }

    /// The smallest area that holds every visible difference between two 32-bit pictures, or nil
    /// when they look the same.
    static func changedArea(
        from old: UnsafeRawPointer, oldRowBytes: Int,
        to new: UnsafeRawPointer, newRowBytes: Int,
        width: Int, height: Int
    ) -> CGRect? {
        func isApart(_ a: UInt32, _ b: UInt32) -> Bool { a > b + tolerance || b > a + tolerance }
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            let before = (old + y * oldRowBytes).assumingMemoryBound(to: UInt32.self)
            let after = (new + y * newRowBytes).assumingMemoryBound(to: UInt32.self)
            guard memcmp(before, after, width * 4) != 0 else { continue }

            func differs(_ x: Int) -> Bool {
                let (a, b) = (before[x], after[x])
                return a != b && (isApart(a & 255, b & 255) || isApart(a >> 8 & 255, b >> 8 & 255)
                    || isApart(a >> 16 & 255, b >> 16 & 255))
            }
            // Plain loops: with `first(where:)` a debug build needs a second for each picture.
            var first = 0, last = width - 1
            while first < width, !differs(first) { first += 1 }
            guard first < width else { continue }
            while !differs(last) { last -= 1 }
            left = min(left, first)
            right = max(right, last)
            top = min(top, y)
            bottom = y
        }
        guard right >= left else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    private static func word(_ value: Int) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
    }

    /// The index after a chain of length-prefixed blocks and its empty last block.
    private static func endOfBlocks(in bytes: [UInt8], from start: Int) -> Int? {
        var index = start
        while index < bytes.count {
            let length = Int(bytes[index])
            index += length + 1
            if length == 0 { return index }
        }
        return nil
    }
}
