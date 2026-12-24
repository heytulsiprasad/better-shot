import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Settings > General > File Format drives every screenshot save. A format the
/// picker offers but this Mac cannot write makes every capture and editor Save
/// fail, so pin that each offered format keeps a picture's size and
/// transparency, and that a stored value it cannot use falls back to lossless PNG.
@main @MainActor
enum ExportFormatCheck {
    static func main() throws {
        // AppPreferences reads UserDefaults.standard. A bare test executable has
        // no bundle identifier, so this is the check's own domain, never the app's.
        guard Bundle.main.bundleIdentifier == nil else {
            fatalError("refusing to touch a bundled app's defaults")
        }

        try checkEveryOfferedFormatKeepsThePicture()
        checkStoredChoiceFallsBackToPNG()

        let names = ExportFormat.available.map(\.title).joined(separator: ", ")
        print("export format: \(names) keep size and transparency, stale values fall back to PNG")
    }

    private static func checkEveryOfferedFormatKeepsThePicture() throws {
        // Odd sizes, because some encoders work on blocks of pixels. Blue on the left, clear on the right.
        let (width, height) = (101, 77)
        let canvas = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        canvas.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 50, height: height))
        let image = canvas.makeImage()!

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportFormatCheck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        precondition(ExportFormat.available.starts(with: [.png, .jpeg]), "Every Mac writes PNG and JPEG")
        for format in ExportFormat.available {
            let url = directory.appendingPathComponent("capture.\(format.fileExtension)")
            // The same call CaptureOrchestrator.saveImage makes.
            try ImageFileWriter.write(image, to: url, as: format.contentType, quality: 0.9, dpi: 72)

            let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
            let type = CGImageSourceGetType(source) as String?
            precondition(type == format.contentType.identifier, "\(format.title): the file is \(type ?? "unreadable")")
            let read = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            precondition(read.width == width && read.height == height,
                         "\(format.title): the size changed to \(read.width) x \(read.height)")

            let blue = pixel(of: read, x: 20, y: 40), clear = pixel(of: read, x: 80, y: 40)
            precondition(isClose(blue, [51, 102, 204, 255]), "\(format.title): the color changed to \(blue)")
            // JPEG has no transparency and gets a white ground instead.
            precondition(isClose(clear, format == .jpeg ? [255, 255, 255, 255] : [0, 0, 0, 0]),
                         "\(format.title): the clear part became \(clear)")

            // Editor Save picks the encoder from the export's file extension.
            precondition(UTType(filenameExtension: format.fileExtension)?.conforms(to: format.contentType) == true,
                         "\(format.title): .\(format.fileExtension) does not map back to \(format.contentType)")
        }

        do {
            try ImageFileWriter.write(image, to: directory.appendingPathComponent("capture.svg"), as: .svg, quality: 1)
            fatalError("A format without an encoder must fail, so that the caller can fall back to PNG")
        } catch let error as ImageFileWriter.FormatError {
            precondition(error.localizedDescription.contains("SVG"), "got \(error.localizedDescription)")
        }
    }

    private static func isClose(_ pixel: [Int], _ expected: [Int]) -> Bool {
        zip(pixel, expected).allSatisfy { abs($0 - $1) <= 12 }
    }

    /// Red, green, blue, and alpha in sRGB.
    private static func pixel(of image: CGImage, x: Int, y: Int) -> [Int] {
        let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        defer { withExtendedLifetime(context) {} }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self) + y * context.bytesPerRow + x * 4
        return (0..<4).map { Int(bytes[$0]) }
    }

    private static func checkStoredChoiceFallsBackToPNG() {
        let key = "bs_exportFormat"
        defer { UserDefaults.standard.removeObject(forKey: key) }

        // The standalone checks are built without the WebP encoder, like a Mac that has none for a format.
        let unusable = ["tiff", ""] + ExportFormat.allCases.filter { !ExportFormat.available.contains($0) }.map(\.rawValue)
        for stored in unusable {
            UserDefaults.standard.set(stored, forKey: key)
            precondition(AppPreferences.exportFormat == .png, "a choice that this Mac cannot write resolves to PNG: \(stored)")
        }
        for format in ExportFormat.available {
            UserDefaults.standard.set(format.rawValue, forKey: key)
            precondition(AppPreferences.exportFormat == format, "a valid stored choice is kept")
        }
        UserDefaults.standard.removeObject(forKey: key)
        precondition(AppPreferences.exportFormat == .png, "no stored choice is PNG")
    }
}
