import CoreGraphics
import Foundation

/// Turns the lines that recognition finds into the text a person wants to paste.
nonisolated enum RecognizedText {
    // MARK: - Paragraphs

    /// The lines of a page from top to bottom, with an empty one wherever the page leaves room for a line. Boxes have
    /// their origin at the lower left.
    static func text(of lines: [(text: String, box: CGRect)]) -> String {
        var result: [String] = []
        for (index, line) in lines.enumerated() {
            if index > 0 {
                let above = lines[index - 1].box
                if above.minY - line.box.maxY > min(above.height, line.box.height) { result.append("") }
            }
            result.append(line.text)
        }
        return result.joined(separator: "\n")
    }

    /// Joins lines that only ended because their column was full. Blank lines, list items, headings, and
    /// the short last line of a paragraph keep their line break.
    static func paragraphs(from text: String) -> String {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var result: [String] = []
        var column = 0
        for (index, line) in lines.enumerated() {
            let previous = index > 0 ? lines[index - 1] : ""
            if previous.isEmpty {
                // The longest line up to the next blank one shows how wide the column is.
                column = lines[index...].prefix { !$0.isEmpty }.map { width(of: $0) }.max() ?? 0
            }
            if isWrapped(previous, before: line, column: column) {
                result[result.count - 1] = join(result[result.count - 1], line)
            } else {
                result.append(line)
            }
        }
        return result.joined(separator: "\n")
    }

    /// Lines in a narrower column are a menu, an address, or a list of names, not a wrapped paragraph.
    private static let narrowestColumn = 24

    /// A line is wrapped when the first word of the next line did not fit behind it any more.
    private static func isWrapped(_ line: String, before next: String, column: Int) -> Bool {
        guard !line.isEmpty, !next.isEmpty, column >= narrowestColumn, !startsListItem(next) else { return false }
        let firstWord = isIdeographic(next.unicodeScalars.first) ? String(next.prefix(1)) : String(next.prefix { !$0.isWhitespace })
        // Letters differ in width, so a full line can have fewer of them than the longest one. A line
        // that ends a sentence before a new one starts is more often the end of its paragraph.
        let share = endsSentence(line) && startsSentence(next) ? 0.95 : 0.85
        return Double(width(of: line) + 1 + width(of: firstWord)) > Double(column) * share
    }

    private static func join(_ line: String, _ next: String) -> String {
        if let last = line.last, "-\u{2010}\u{AD}".contains(last), line.dropLast().last?.isLetter == true,
           next.first?.isLowercase == true {
            return line.dropLast() + next
        }
        return line + (isIdeographic(line.unicodeScalars.last) && isIdeographic(next.unicodeScalars.first) ? "" : " ") + next
    }

    private static func startsListItem(_ line: String) -> Bool {
        line.range(of: #"^(?:[•·◦‣▪▫■□●○◆◇➤→✓✔☐☑☒]|[-–—*+]\s|\(?(?:\d{1,3}|[A-Za-z])\)\s|\d{1,3}\.\s)"#,
                   options: .regularExpression) != nil
    }

    private static func endsSentence(_ line: String) -> Bool {
        line.last { !"\"'”’»)]".contains($0) }.map { ".!?:…。！？：".contains($0) } ?? false
    }

    private static func startsSentence(_ line: String) -> Bool {
        line.first { !"\"'“‘«([".contains($0) }.map { $0.isUppercase || $0.isNumber } ?? false
    }

    /// Chinese and Japanese letters, and Korean ones, are twice as wide as Latin letters.
    private static func width(of text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + (isIdeographic($1) || (0xAC00...0xD7A3).contains($1.value) ? 2 : 1) }
    }

    /// Chinese and Japanese are written without spaces, so their lines join without one.
    private static func isIdeographic(_ scalar: Unicode.Scalar?) -> Bool {
        switch scalar?.value ?? 0 {
        case 0x2E80...0xA4CF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60, 0x20000...0x3FFFD: true
        default: false
        }
    }

    // MARK: - Links

    /// The first web or mail address in recognized text or in the content of a QR code, which can also hold
    /// an address that starts an app. A bare name such as `main.py` looks like a domain, so an address
    /// without a scheme, a path, or `www.` counts only when there is no other text.
    static func link(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The detector would need a while for a long document, so it only gets the lines that can hold an address.
        let isWWW = { (part: Substring) in part.range(of: "www.", options: .caseInsensitive) != nil }
        let hasWWW = isWWW(whole[...])
        for line in whole.split(whereSeparator: \.isNewline) {
            guard line == whole || line.utf8.contains(where: { $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: "@") })
                || (hasWWW && isWWW(line)) else { continue }
            let line = String(line)
            for match in detector.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                guard let url = match.url, let range = Range(match.range, in: line), linkLabel(for: url) != nil else { continue }
                let written = line[range]
                if written.contains("/") || written.contains("@") || written.lowercased().hasPrefix("www.") || written == whole { return url }
            }
        }
        return nil
    }

    /// What a person has to see before opening the link: the host, or the mail address. Nil for a link that
    /// must not be offered, such as `https://bank.com@other.com`, which only looks like the bank. Foreign
    /// letters that imitate a known name show up as `xn--`, and a long name loses its start, because its end
    /// says who owns it.
    static func linkLabel(for url: URL) -> String? {
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        let label = switch url.scheme?.lowercased() {
        case "http", "https": parts?.user == nil ? parts?.encodedHost : nil
        case "mailto": parts?.path
        default: nil as String?
        }
        guard let label, !label.isEmpty else { return nil }
        return label.count > 40 ? "…" + label.suffix(40) : label
    }
}
