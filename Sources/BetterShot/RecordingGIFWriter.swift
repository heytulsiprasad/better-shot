//
//  RecordingGIFWriter.swift
//  BetterShot
//
//  Puts rendered frames into a GIF on disk, one after another. ImageIO reduces
//  the colours and compresses each picture; only the area that changed is
//  stored, and a still screen only makes the picture before it stay longer.
//

import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated final class RecordingGIFWriter: @unchecked Sendable {
    /// Buffers of the right size and format to render into.
    let pixelBufferPool: CVPixelBufferPool

    private let file: FileHandle
    private let width: Int
    private let height: Int
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private var clock = RecordingGIFClock()
    /// The pixels a viewer sees after the last stored picture.
    private var shown: [UInt8] = []
    /// Held back until its delay is known, which is when the next change arrives.
    private var pending: (image: Data, delay: Int)?

    init(url: URL, width: Int, height: Int, loops: Bool) throws {
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ] as CFDictionary, &pool)
        guard let pool else { throw RecordingStudioExporter.ExportError.writerFailed(nil) }
        try RecordingGIFFile.header(width: width, height: height, loops: loops).write(to: url)
        let file = try FileHandle(forWritingTo: url)
        try file.seekToEnd()
        self.file = file
        self.width = width
        self.height = height
        pixelBufferPool = pool
    }

    /// Adds a frame that is on screen until `end`, counted from the start of the animation.
    func append(_ buffer: CVPixelBuffer, until end: TimeInterval) throws {
        let delay = clock.delay(until: end)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let pixels = CVPixelBufferGetBaseAddress(buffer) else {
            throw RecordingStudioExporter.ExportError.writerFailed(nil)
        }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)

        var area = CGRect(x: 0, y: 0, width: width, height: height)
        if pending != nil {
            let changed = shown.withUnsafeBytes { old in
                old.baseAddress.flatMap {
                    RecordingGIFFile.changedArea(from: $0, oldRowBytes: width * 4,
                                                 to: pixels, newRowBytes: rowBytes,
                                                 width: width, height: height)
                }
            }
            guard let changed else {
                pending?.delay += delay
                return
            }
            area = changed
            try writePending()
        } else {
            shown = [UInt8](repeating: 0, count: width * height * 4)
        }
        let image = try autoreleasepool { try encode(area, of: pixels, rowBytes: rowBytes) }
        pending = (image, delay)
    }

    /// Lets the last picture stay until the end of the recording and closes the file.
    func finish(at duration: TimeInterval) throws {
        guard pending != nil else { throw RecordingStudioExporter.ExportError.noVideoTrack }
        pending?.delay += clock.delay(until: duration)
        try writePending()
        try file.write(contentsOf: RecordingGIFFile.trailer)
        try file.close()
    }

    /// A delay has an upper limit. A picture that stays longer is stored again.
    private func writePending() throws {
        guard let pending else { return }
        var rest = pending.delay
        repeat {
            let delay = min(rest, RecordingGIFFile.maximumDelay)
            try file.write(contentsOf: RecordingGIFFile.control(delay: delay))
            try file.write(contentsOf: pending.image)
            rest -= delay
        } while rest > 0
        self.pending = nil
    }

    private func encode(_ area: CGRect, of pixels: UnsafeRawPointer, rowBytes: Int) throws -> Data {
        let left = Int(area.minX), top = Int(area.minY)
        let columns = Int(area.width), rows = Int(area.height)
        var cropped = Data(capacity: columns * rows * 4)
        shown.withUnsafeMutableBytes { shown in
            for y in top..<top + rows {
                let row = UnsafeRawBufferPointer(start: pixels + y * rowBytes + left * 4, count: columns * 4)
                cropped.append(contentsOf: row)
                let start = (y * width + left) * 4
                UnsafeMutableRawBufferPointer(rebasing: shown[start..<start + columns * 4]).copyMemory(from: row)
            }
        }

        let encoded = NSMutableData()
        guard let provider = CGDataProvider(data: cropped as CFData),
              let picture = CGImage(
                  width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                      | CGBitmapInfo.byteOrder32Little.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ),
              let destination = CGImageDestinationCreateWithData(encoded, UTType.gif.identifier as CFString, 1, nil)
        else { throw RecordingStudioExporter.ExportError.writerFailed(nil) }
        CGImageDestinationAddImage(destination, picture, nil)
        guard CGImageDestinationFinalize(destination),
              let image = RecordingGIFFile.image(from: encoded as Data, left: left, top: top) else {
            throw RecordingStudioExporter.ExportError.writerFailed(nil)
        }
        return image
    }
}
