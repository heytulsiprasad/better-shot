import CoreGraphics
import Foundation
import Vision

/// Finds the lines of text in a picture, for the highlighter to snap to.
nonisolated enum HighlighterTextRecognizer {
    /// - Parameter size: the picture's size in page units, which the result is measured in.
    /// - Returns: nothing when there is no text, or when the picture can't be read.
    static func lines(at url: URL, size: CGSize) async -> [HighlighterSnap.Line] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let request = VNRecognizeTextRequest()
                request.automaticallyDetectsLanguage = true
                // Only the places matter, not the spelling.
                request.usesLanguageCorrection = false
                try? VNImageRequestHandler(url: url).perform([request])
                continuation.resume(returning: (request.results ?? []).compactMap { line(from: $0, size: size) })
            }
        }
    }

    private static func line(from observation: VNRecognizedTextObservation, size: CGSize) -> HighlighterSnap.Line? {
        guard let candidate = observation.topCandidates(1).first else { return nil }
        let text = candidate.string
        var words: [CGRect] = []
        text.enumerateSubstrings(
            in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]
        ) { _, _, enclosing, _ in
            // The word with its punctuation, but without the space after it.
            let characters = text[enclosing]
            guard let first = characters.firstIndex(where: { !$0.isWhitespace }),
                  let last = characters.lastIndex(where: { !$0.isWhitespace }),
                  let box = try? candidate.boundingBox(for: first..<text.index(after: last)) else { return }
            words.append(pageRect(box.boundingBox, size: size))
        }
        return HighlighterSnap.Line(bounds: pageRect(observation.boundingBox, size: size), words: words)
    }

    /// Vision measures from 0 to 1, from the bottom left corner.
    private static func pageRect(_ box: CGRect, size: CGSize) -> CGRect {
        CGRect(
            x: box.minX * size.width,
            y: (1 - box.maxY) * size.height,
            width: box.width * size.width,
            height: box.height * size.height
        )
    }
}
