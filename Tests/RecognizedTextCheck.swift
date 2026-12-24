import Foundation

@main
enum RecognizedTextCheck {
    static func expectParagraphs(_ lines: [String], _ expected: [String], _ message: String) {
        let result = RecognizedText.paragraphs(from: lines.joined(separator: "\n"))
        precondition(result == expected.joined(separator: "\n"), "\(message), got \(result.debugDescription)")
    }

    static func main() {
        let fox = ["The quick brown fox jumps over the lazy dog and", "then runs across the wide green field until it", "reaches the river."]
        let foxParagraph = fox.joined(separator: " ")
        expectParagraphs(fox, [foxParagraph], "wrapped lines join")
        expectParagraphs(fox + ["The next day was quiet, so the fox stayed home", "and slept."],
                         [foxParagraph, "The next day was quiet, so the fox stayed home and slept."], "a short last line ends its paragraph")
        expectParagraphs(fox + ["", "", "The end."], [foxParagraph, "", "", "The end."], "blank lines stay")
        expectParagraphs(["The fox"] + fox, ["The fox", foxParagraph], "a heading keeps its own line")
        expectParagraphs(["Before the journey starts, the fox packs a bag:", "• a map of the river, the field, and the forest", "behind it", "- bread", "2. water", "3) a rope"],
                         ["Before the journey starts, the fox packs a bag:", "• a map of the river, the field, and the forest behind it", "- bread", "2. water", "3) a rope"],
                         "list items stay apart and their own lines join")
        expectParagraphs(["The camera reads the page and starts the recog-", "nition of every line, which takes a well-", "Known amount of time."],
                         ["The camera reads the page and starts the recognition of every line, which takes a well- Known amount of time."],
                         "a word divided at the line end becomes whole again")
        for short in [["File", "Edit", "View", "Window"], ["Ada Lovelace", "12 Example Street", "London"], [""], []] {
            expectParagraphs(short, short, "short lines stay as they are")
        }
        expectParagraphs(["敏捷的棕色狐狸跳过了那只懒惰的狗，", "然后穿过宽阔的绿色田野，一直跑到河边，", "才停下来。"],
                         ["敏捷的棕色狐狸跳过了那只懒惰的狗，然后穿过宽阔的绿色田野，一直跑到河边，才停下来。"], "Chinese lines join without a space")
        precondition(RecognizedText.paragraphs(from: fox.joined(separator: "\r\n")) == foxParagraph, "Windows line ends count once")

        // LINKS

        let offered = [
            "https://example.com/path?x=1": "example.com",
            "See https://docs.example.com/a and https://other.example": "docs.example.com",
            "HTTPS://EXAMPLE.COM/A": "example.com",
            "Open www.example.com now": "www.example.com",
            "Clone github.com/owner/project today": "github.com",
            "example.com": "example.com",
            "Mail me at ada@example.com, please": "ada@example.com",
            "mailto:ada@example.com": "ada@example.com",
            "https://\u{430}pple.com/login": "xn--pple-43d.com",
            "https://\(String(repeating: "www.example.com.", count: 6))evil.example/": "…example.com.www.example.com.evil.example",
        ]
        var wrong: [String] = []
        for (text, label) in offered {
            let link = RecognizedText.link(in: text)
            let found = link.flatMap(RecognizedText.linkLabel(for:))?.lowercased()
            if found != label { wrong.append("\(text) must offer \(label), got \(found ?? "nothing") for \(link?.absoluteString ?? "no link")") }
        }
        for text in ["", "No link here", "Run main.py and read notes.md", "bettershot://capture/region?action=upload", "file:///etc/passwd",
                     "javascript:alert(1)", "tel:+15551234567", "Call +1 555 123 4567", "ftp://example.com/file", "ssh://example.com",
                     "https://bank.example.com@evil.example/login"] {
            if let link = RecognizedText.link(in: text) { wrong.append("\(text) must offer nothing, got \(link)") }
        }
        for link in ["https://bank.example.com@evil.example/login", "https://ada:secret@example.com", "bettershot://settings", "https:"] {
            if let label = RecognizedText.linkLabel(for: URL(string: link)!) { wrong.append("\(link) must have no label, got \(label)") }
        }
        precondition(wrong.isEmpty, wrong.joined(separator: "\n"))
        print("RecognizedTextCheck: paragraphs, lists, headings, divided words, Chinese text, and offered links verified")
    }
}
