import AppKit
import CoreImage
import ImageIO
import Vision
import VisionKit

@main
enum TextRecognitionCheck {
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TextRecognitionCheck-\(UUID().uuidString)")

    static func fixture(_ lines: [String], qr: String? = nil) throws -> URL {
        let size = NSSize(width: 900, height: 160 + 60 * lines.count)
        let image = NSImage(size: size, flipped: false) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: NSPoint(x: qr == nil ? 20 : 220, y: bounds.height - 80 - CGFloat(index) * 60),
                                        withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
            }
            if let qr, let filter = CIFilter(name: "CIQRCodeGenerator") {
                filter.setValue(Data(qr.utf8), forKey: "inputMessage")
                let code = NSImage(size: NSSize(width: 180, height: 180))
                code.addRepresentation(NSCIImageRep(ciImage: filter.outputImage!.transformed(by: .init(scaleX: 6, y: 6))))
                code.draw(in: NSRect(x: 20, y: 20, width: 180, height: 180))
            }
            return true
        }
        let url = directory.appendingPathComponent("\(UUID().uuidString).png")
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    /// The same picture as a camera stores it: turned by a quarter, with a note that says so.
    static func turned(_ url: URL) throws -> URL {
        let image = CIImage(contentsOf: url)!.oriented(.left)
        let result = url.deletingPathExtension().appendingPathExtension("jpg")
        let destination = CGImageDestinationCreateWithURL(result as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, CIContext().createCGImage(image, from: image.extent)!,
                                   [kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue] as CFDictionary)
        assert(CGImageDestinationFinalize(destination))
        return result
    }

    static func main() async throws {
        setbuf(stdout, nil)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        // Drawn before the stalls are measured: loading the CJK fonts alone can hold the main actor for a second.
        let latinImage = try fixture(["OCR PROBE 4711 Hello", "Second line here"])
        let cjkImage = try fixture(["你好，世界", "日本語のテキスト"])
        let cyrillicImage = try fixture(["Привет мир", "Grüße aus München"])
        let codeImage = try fixture(["Scan me please"], qr: "https://bettershot.app/qr")
        let blankImage = try fixture([])
        let sidewaysImage = try turned(latinImage)
        let paragraphLines = ["The quick brown fox jumps over the lazy dog", "and then it runs along the river until it is",
                              "tired and sleeps."]
        let paragraphImage = try fixture(paragraphLines)
        let germanImage = try fixture(["Grüße aus München"])

        // A Mac that has just started loads macOS's own services first, which took 38 s on a slow one. They get their
        // first picture straight from here, so that the first scan below shows only what BetterShot adds.
        let coldStart = Date()
        _ = try? await ImageAnalyzer().analyze(imageAt: latinImage, orientation: .up, configuration: .init(.text))
        try VNImageRequestHandler(url: latinImage).perform([VNDetectBarcodesRequest()])
        let systemStart = Date().timeIntervalSince(coldStart)

        let begin = Date()
        var longestMainActorStall: TimeInterval = 0
        let heartbeat = Task { @MainActor in
            Task { @MainActor in
                while !Task.isCancelled { let tick = await Task.detached { try? await Task.sleep(for: .milliseconds(20)); return Date() }.value
                    let s = Date().timeIntervalSince(tick); if s > 0.05 { print(String(format: "  beside: %.2f s at %.2f", s, Date().timeIntervalSince(begin))) } } }
            var last = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
                let s = Date().timeIntervalSince(last); if s > 0.1 { print(String(format: "  on main: %.2f s at %.2f", s, Date().timeIntervalSince(begin))) }
                longestMainActorStall = max(longestMainActorStall, s)
                last = Date()
            }
        }

        let start = Date()
        let latin = try await ImageTextRecognizer.recognizeContent(at: latinImage)
        assert(latin == "OCR PROBE 4711 Hello\nSecond line here", "Latin lines keep their order, got \(latin.debugDescription)")
        let firstScan = Date().timeIntervalSince(start)
        assert(firstScan < 10, "the first scan must not wait on model compilation, took \(firstScan)s")

        print(String(format: "cjk at %.2f", Date().timeIntervalSince(begin)))
        let cjk = try await ImageTextRecognizer.recognizeContent(at: cjkImage)
        assert(cjk.contains("你好") && cjk.contains("日本語"), "CJK text needs no language setting, got \(cjk.debugDescription)")

        print(String(format: "cyrillic at %.2f", Date().timeIntervalSince(begin)))
        let cyrillic = try await ImageTextRecognizer.recognizeContent(at: cyrillicImage)
        assert(cyrillic.contains("Привет") && cyrillic.contains("München"), "Cyrillic and accented Latin, got \(cyrillic.debugDescription)")

        print(String(format: "code at %.2f", Date().timeIntervalSince(begin)))
        let code = try await ImageTextRecognizer.recognizeContent(at: codeImage)
        assert(code == "https://bettershot.app/qr\nScan me please", "barcode payload comes before text, got \(code.debugDescription)")

        print(String(format: "blank at %.2f", Date().timeIntervalSince(begin)))
        let blank = try await ImageTextRecognizer.recognizeContent(at: blankImage)
        assert(blank.isEmpty, "a blank image yields no text, got \(blank.debugDescription)")

        print(String(format: "sideways at %.2f", Date().timeIntervalSince(begin)))
        let sideways = try await ImageTextRecognizer.recognizeContent(at: sidewaysImage)
        assert(sideways == latin, "a photo that is stored on its side reads like an upright one, got \(sideways.debugDescription)")

        print(String(format: "paragraph at %.2f", Date().timeIntervalSince(begin)))
        let paragraph = try await ImageTextRecognizer.recognizeContent(at: paragraphImage, options: .init(joinsLines: true))
        assert(paragraph == paragraphLines.joined(separator: " "), "wrapped lines become one paragraph, got \(paragraph.debugDescription)")

        print(String(format: "german at %.2f", Date().timeIntervalSince(begin)))
        let german = try await ImageTextRecognizer.recognizeContent(at: germanImage, options: .init(languages: ["de-DE", "en-US"]))
        assert(german.contains("Grüße") && german.contains("München"), "chosen languages are used, got \(german.debugDescription)")

        let missing = directory.appendingPathComponent("missing.png")
        do {
            _ = try await ImageTextRecognizer.recognizeContent(at: missing)
            assertionFailure("an unreadable image must throw")
        } catch {}

        heartbeat.cancel()
        assert(longestMainActorStall < 0.5, "recognition must not block the main actor, stalled \(longestMainActorStall)s")

        // The lists of languages load on the main actor, so they come after the measurement.
        let chosen = Array(ImageAnalyzer.supportedTextRecognitionLanguages.prefix(2))
        assert(!chosen.isEmpty && ImageTextRecognizer.liveTextConfiguration(for: chosen)?.locales == chosen, "Live Text gets the languages \(chosen)")
        assert(ImageTextRecognizer.liveTextConfiguration(for: chosen + ["tlh"]) == nil, "Live Text must not read a language it does not know")
        assert(ImageTextRecognizer.supportedLanguages.contains("de-DE"), "got \(ImageTextRecognizer.supportedLanguages)")
        print("TextRecognitionCheck: Latin, CJK, Cyrillic, barcode, blank, sideways, paragraph, chosen language, and missing files; macOS alone \(String(format: "%.2f", systemStart))s, first scan \(String(format: "%.2f", firstScan))s, main actor stall \(String(format: "%.2f", longestMainActorStall))s")
    }
}
