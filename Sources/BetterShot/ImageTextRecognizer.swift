//
//  ImageTextRecognizer.swift
//  BetterShot
//

import Foundation
import ImageIO
import Vision
import VisionKit

/// Reads barcode payloads and text from images without blocking the main actor.
nonisolated enum ImageTextRecognizer {
    struct Options: Sendable {
        /// Language codes, the most important one first. Empty lets macOS detect the language.
        var languages: [String] = []
        /// Joins the wrapped lines of a paragraph instead of keeping every line break.
        var joinsLines = false
    }

    private static let analyzer = ImageAnalyzer()

    /// What recognition can read on this Mac, as codes such as `en-US`.
    static var supportedLanguages: [String] {
        (try? VNRecognizeTextRequest().supportedRecognitionLanguages()) ?? []
    }

    /// Returns barcode payloads first, then the recognized text, joined by newlines. Runs beside the caller, because
    /// macOS loads Live Text on its first use.
    @concurrent
    static func recognizeContent(at url: URL, options: Options = Options()) async throws -> String {
        let orientation = storedOrientation(of: url)
        async let barcodes = barcodePayloads(at: url, orientation: orientation)
        var text = try await recognizeText(at: url, orientation: orientation, options: options)
        if options.joinsLines { text = RecognizedText.paragraphs(from: text) }
        return (try await barcodes + [text]).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// What Live Text gets, or nil when it does not support a chosen language. Without a choice it is not even
    /// asked for its languages, so the first scan waits for nothing else.
    static func liveTextConfiguration(for languages: [String]) -> ImageAnalyzer.Configuration? {
        var configuration = ImageAnalyzer.Configuration(.text)
        guard !languages.isEmpty else { return configuration }
        guard Set(languages).isSubset(of: ImageAnalyzer.supportedTextRecognitionLanguages) else { return nil }
        configuration.locales = languages
        return configuration
    }

    /// Live Text runs in a system service with precompiled models; Vision's own models compile on first use.
    private static func recognizeText(at url: URL, orientation: CGImagePropertyOrientation, options: Options) async throws -> String {
        let languages = options.languages
        if ImageAnalyzer.isSupported, let configuration = liveTextConfiguration(for: languages),
           let analysis = try? await analyzer.analyze(imageAt: url, orientation: orientation, configuration: configuration) {
            return analysis.transcript
        }
        return try await perform {
            let request = VNRecognizeTextRequest()
            request.automaticallyDetectsLanguage = languages.isEmpty
            if !languages.isEmpty { request.recognitionLanguages = languages }
            try VNImageRequestHandler(url: url, orientation: orientation).perform([request])
            let lines = (request.results ?? []).compactMap { result in
                result.topCandidates(1).first.map { (text: $0.string, box: result.boundingBox) }
            }
            // Vision reports no empty lines, and without them the end of a paragraph would be lost.
            return options.joinsLines ? [RecognizedText.text(of: lines)] : lines.map { $0.text }
        }.joined(separator: "\n")
    }

    private static func barcodePayloads(at url: URL, orientation: CGImagePropertyOrientation) async throws -> [String] {
        try await perform {
            let request = VNDetectBarcodesRequest()
            try VNImageRequestHandler(url: url, orientation: orientation).perform([request])
            return (request.results ?? []).compactMap(\.payloadStringValue)
        }
    }

    /// A photo can be stored on its side. Captures carry no orientation and are upright.
    private static func storedOrientation(of url: URL) -> CGImagePropertyOrientation {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let value = properties[kCGImagePropertyOrientation] as? UInt32 else { return .up }
        return CGImagePropertyOrientation(rawValue: value) ?? .up
    }

    private static func perform(_ work: @escaping @Sendable () throws -> [String]) async throws -> [String] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(with: Result(catching: work)) }
        }
    }
}
