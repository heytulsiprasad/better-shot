import Foundation

/// The naming template is free text that reaches the file system, so the two
/// things worth pinning are that every token resolves and that nothing a person
/// can type produces an illegal, hidden, or over-long name.
@main @MainActor
enum FileNamingCheck {
    static func main() {
        let date = Date(timeIntervalSince1970: 1_758_115_802)
        let context = ScreenshotFileNaming.Context(date: date, kind: .screenshot, counter: 7)

        checkDefaultIsUnchanged(date: date)
        checkStaticTextAndTokens(context: context)
        checkExtensionHandling(context: context)
        checkUnknownTokensSurvive(context: context)
        checkIllegalCharactersAreStripped(context: context)
        checkEmptyTemplateFallsBack(date: date)
        checkCounter(context: context)
        checkKind(date: date)
        checkCounterSpending()
        checkUniqueURL()
        checkAppAndWindow(date: date)
        checkUTC(context: context)
        checkSuffix(context: context)
        checkTypedNames()

        print("file naming: 14 groups checked")
    }

    /// Any app can put any text into its window's title, and that text becomes part of a path.
    private static func checkAppAndWindow(date: Date) {
        func name(_ template: String, app: String = "Safari", window: String) -> String {
            ScreenshotFileNaming.fileName(template: template, extension: "png",
                context: .init(date: date, subject: .init(app: app, window: window)))
        }
        assert(name("{app} {window}", window: "Start Page") == "Safari Start Page.png")
        assert(name("{window}", window: "..//../etc:\u{0}\u{202E}pass\nwd") == "etcpasswd.png",
               "a title must not carry separators, control characters, or leading dots, got \(name("{window}", window: "..//../etc:\u{0}\u{202E}pass\nwd"))")
        assert(name("a-{window}", window: ".hidden") == "a-hidden.png", "leading dots go before the title joins the name")
        assert(name("{window}", window: String(repeating: "x", count: 300)) == String(repeating: "x", count: 80) + ".png",
               "a title gives at most 80 characters")
        assert(name("{window}", window: "{uuid}") == "{uuid}.png", "a title is text, never a template")

        let japanese = name("{window} {date}", window: String(repeating: "\u{65E5}", count: 300))
        assert(japanese.hasSuffix(" 2025-09-17.png") || japanese.hasSuffix(" 2025-09-18.png"),
               "a long title must leave room for the rest, got \(japanese)")
        let widest = name(String(repeating: "\u{65E5}", count: 300), window: "")
        assert(widest.utf8.count <= 204, "the file system counts bytes, got \(widest.utf8.count)")

        // Finder without a window, an app that hides its titles, and nothing known at all.
        for empty in ["", "   ", "...", "/"] {
            assert(name("{window}", window: empty) == "Safari.png", "an empty title falls back to the app")
            assert(name("{window}", app: empty, window: empty) == "Screenshot.png", "nothing known falls back to the kind")
            assert(name("{app}", app: empty, window: "Title") == "Screenshot.png", "an empty app falls back to the kind")
        }
        assert(ScreenshotFileNaming.tokenNames(in: "{app}{window}") == ["app", "window"])
    }

    private static func checkUTC(context: ScreenshotFileNaming.Context) {
        assert(ScreenshotFileNaming.render("{utcdate} {utctime}", context: context) == "2025-09-17 13-30-02",
               "UTC does not depend on this Mac's time zone, got \(ScreenshotFileNaming.render("{utcdate} {utctime}", context: context))")
        assert(ScreenshotFileNaming.render("{utcdate:yyyyMMdd}T{utctime:HHmm}Z", context: context) == "20250917T1330Z")
    }

    private static func checkSuffix(context: ScreenshotFileNaming.Context) {
        func name(_ template: String) -> String {
            ScreenshotFileNaming.fileName(template: template, extension: "png", suffix: "@2x", context: context)
        }
        assert(name("shot") == "shot@2x.png", "the suffix goes before the extension, got \(name("shot"))")
        assert(name("shot.png") == "shot@2x.png", "also when the template brings the extension, got \(name("shot.png"))")
        assert(name("shot.{ext}") == "shot@2x.png")
        assert(name(String(repeating: "x", count: 500)).hasSuffix("x@2x.png"), "a long name keeps the suffix")
    }

    private static func checkTypedNames() {
        func name(_ text: String) -> String? { ScreenshotFileNaming.fileName(typed: text, extension: "png") }
        assert(name("Invoice 12") == "Invoice 12.png")
        assert(name("Invoice.png") == "Invoice.png", "a typed extension is not doubled")
        assert(name("v2.1") == "v2.1.png", "a dot does not make an extension")
        assert(name("../a/b") == "ab.png", "a typed name stays in its folder")
        assert(name("{date}") == "{date}.png", "tokens belong to the template")
        assert(name("  ") == nil && name("/") == nil, "nothing usable is no name")
        for typed in ["Invoice 1", "Invoice 1@2x", "Invoice 1@2x.png"] {
            let retina = ScreenshotFileNaming.fileName(typed: typed, extension: "png", suffix: "@2x")
            assert(retina == "Invoice 1@2x.png", "a typed name gets the suffix once, got \(retina ?? "nil")")
        }
    }

    /// Two captures can render the same name; the second must not overwrite the first.
    private static func checkUniqueURL() {
        let directory = FileManager.default.temporaryDirectory
        let taken = directory.appendingPathComponent("FileNamingCheck-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: taken) }
        FileManager.default.createFile(atPath: taken.appendingPathComponent("a.png").path, contents: Data())
        assert(ScreenshotFileNaming.uniqueURL(for: "b.png", in: taken).lastPathComponent == "b.png")
        assert(ScreenshotFileNaming.uniqueURL(for: "a.png", in: taken).lastPathComponent == "a 1.png")
        assert(ScreenshotFileNaming.uniqueURL(for: "a.png", in: taken, separator: "-").lastPathComponent == "a-1.png")
        // A leftover companion (`c.preview.png`) reserves its name too.
        FileManager.default.createFile(atPath: taken.appendingPathComponent("c.preview.png").path, contents: Data())
        let companionFree = ScreenshotFileNaming.uniqueURL(for: "c.png", in: taken, separator: "-") { url in
            [url, url.deletingPathExtension().appendingPathExtension("preview.png")]
                .contains { FileManager.default.fileExists(atPath: $0.path) }
        }
        assert(companionFree.lastPathComponent == "c-1.png", "a name whose companion exists is taken, got \(companionFree.lastPathComponent)")

        // An edited picture has its base and its edits beside it, and nothing may take their place.
        for existing in ["shot@2x.png", "d.base.webp", "e.base.png", "f.png.bettershot"] {
            FileManager.default.createFile(atPath: taken.appendingPathComponent(existing).path, contents: Data())
        }
        for (wanted, expected) in [
            ("shot@2x.png", "shot-1@2x.png"), ("d.webp", "d-1.webp"), ("e.webp", "e-1.webp"), ("f.png", "f-1.png"),
            ("Report.base.png", "Report.base-1.png"), ("Report.BASE.png", "Report.BASE-1.png"), ("database.png", "database.png"),
        ] {
            let name = ScreenshotFileNaming.uniqueURL(for: wanted, in: taken, separator: "-").lastPathComponent
            assert(name == expected, "\(wanted) must become \(expected), got \(name)")
        }
    }

    /// `currentFileName` has a side effect, which is why it is a function and
    /// not a property. Pin the contract: one call spends exactly one number,
    /// and a template without `{counter}` spends none.
    private static func checkCounterSpending() {
        // A fixed suite, cleared first: a UUID name left one plist per run behind.
        let suite = "BetterShotTests-file-naming"
        guard let defaults = UserDefaults(suiteName: suite) else {
            fatalError("could not open a scratch defaults suite")
        }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        assert(ScreenshotFileNaming.counter(in: defaults) == 1, "an untouched counter starts at 1")
        assert(
            ScreenshotFileNaming.template(in: defaults) == ScreenshotFileNaming.defaultTemplate,
            "an untouched template is the default"
        )

        defaults.set("shot-{counter:3}", forKey: ScreenshotFileNaming.templateKey)
        let first = ScreenshotFileNaming.currentFileName(extension: "png", in: defaults)
        assert(first == "shot-001.png", "the first file takes number 1, got \(first)")
        assert(ScreenshotFileNaming.counter(in: defaults) == 2, "one call must spend exactly one number")

        let second = ScreenshotFileNaming.currentFileName(extension: "png", in: defaults)
        assert(second == "shot-002.png", "the next file takes the next number, got \(second)")
        assert(ScreenshotFileNaming.counter(in: defaults) == 3, "a second call spends a second number")

        // Settings previews through `fileName`, which reads a counter it is
        // handed and stores nothing.
        _ = ScreenshotFileNaming.fileName(
            template: "shot-{counter:3}",
            extension: "png",
            context: ScreenshotFileNaming.Context(counter: ScreenshotFileNaming.counter(in: defaults))
        )
        assert(ScreenshotFileNaming.counter(in: defaults) == 3, "previewing must not spend a number")

        defaults.set("shot-{hex:8}", forKey: ScreenshotFileNaming.templateKey)
        _ = ScreenshotFileNaming.currentFileName(extension: "png", in: defaults)
        assert(ScreenshotFileNaming.counter(in: defaults) == 3, "a template without {counter} spends nothing")

        defaults.set(0, forKey: ScreenshotFileNaming.counterKey)
        assert(ScreenshotFileNaming.counter(in: defaults) == 1, "a stored 0 or negative reads as 1")
    }

    /// Upgrading must not rename anything. The default template has to render
    /// byte-for-byte what the hardcoded 0.4.x formatter produced.
    private static func checkDefaultIsUnchanged(date: Date) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HH-mm-ss"
        let legacy = "BetterShot_\(formatter.string(from: date)).png"

        let rendered = ScreenshotFileNaming.fileName(
            template: ScreenshotFileNaming.defaultTemplate,
            extension: "png",
            context: ScreenshotFileNaming.Context(date: date)
        )
        assert(rendered == legacy, "default template must match the pre-0.5.0 name, got \(rendered)")
    }

    private static func checkStaticTextAndTokens(context: ScreenshotFileNaming.Context) {
        let name = ScreenshotFileNaming.fileName(template: "hello-{hex:8}", extension: "png", context: context)
        assert(name.hasPrefix("hello-"), "static text must survive verbatim, got \(name)")
        assert(name.hasSuffix(".png"), "extension must be appended, got \(name)")

        let random = name.dropFirst("hello-".count).dropLast(".png".count)
        assert(random.count == 8, "{hex:8} must render 8 characters, got \(random.count)")
        assert(random.allSatisfy { $0.isHexDigit && !$0.isUppercase }, "{hex:8} must be lowercase hex, got \(random)")

        let base62 = ScreenshotFileNaming.render("{base62:6}", context: context)
        assert(base62.count == 6, "{base62:6} must render 6 characters")
        assert(base62.allSatisfy { $0.isLetter || $0.isNumber }, "{base62} must stay alphanumeric, got \(base62)")

        let digits = ScreenshotFileNaming.render("{digits:4}", context: context)
        assert(digits.count == 4 && digits.allSatisfy(\.isNumber), "{digits:4} must render 4 digits, got \(digits)")

        // An out-of-range length is clamped rather than rejected: a template is
        // typed by hand and must never fail to produce a name.
        assert(ScreenshotFileNaming.render("{hex:0}", context: context).count == 1, "{hex:0} must clamp to 1")
        assert(ScreenshotFileNaming.render("{hex:999}", context: context).count == 32, "{hex:999} must clamp to 32")
        assert(ScreenshotFileNaming.render("{hex:abc}", context: context).count == 8, "a non-numeric length falls back to 8")

        let custom = ScreenshotFileNaming.render("{date:yyyy}", context: context)
        assert(custom.count == 4 && custom.allSatisfy(\.isNumber), "{date:yyyy} must render a year, got \(custom)")

        let uuid = ScreenshotFileNaming.render("{uuid}", context: context)
        assert(uuid.count == 36 && uuid == uuid.lowercased(), "{uuid} must be a lowercase UUID, got \(uuid)")
    }

    private static func checkExtensionHandling(context: ScreenshotFileNaming.Context) {
        let explicit = ScreenshotFileNaming.fileName(template: "shot.{ext}", extension: "png", context: context)
        assert(explicit == "shot.png", "{ext} must render the extension once, got \(explicit)")

        let implicit = ScreenshotFileNaming.fileName(template: "shot", extension: "png", context: context)
        assert(implicit == "shot.png", "a template without {ext} still gets one, got \(implicit)")

        let video = ScreenshotFileNaming.fileName(template: "clip", extension: "mp4", context: context)
        assert(video == "clip.mp4", "the extension comes from the caller, got \(video)")

        let already = ScreenshotFileNaming.fileName(template: "shot.png", extension: "png", context: context)
        assert(already == "shot.png", "a matching extension must not be doubled, got \(already)")
    }

    /// A brace that means nothing to BetterShot is far likelier to be a typo
    /// than an instruction, so it stays visible instead of vanishing.
    private static func checkUnknownTokensSurvive(context: ScreenshotFileNaming.Context) {
        let name = ScreenshotFileNaming.fileName(template: "a{nope}b", extension: "png", context: context)
        assert(name == "a{nope}b.png", "an unknown token must be left alone, got \(name)")

        let unclosed = ScreenshotFileNaming.fileName(template: "a{date", extension: "png", context: context)
        assert(unclosed == "a{date.png", "an unclosed brace must be left alone, got \(unclosed)")

        let nested = ScreenshotFileNaming.render("{x{kind}", context: context)
        assert(nested == "{xScreenshot", "a real token after a bad one must still render, got \(nested)")

        assert(ScreenshotFileNaming.tokenNames(in: "a{nope}{kind}") == ["kind"], "only known tokens are counted")
    }

    private static func checkIllegalCharactersAreStripped(context: ScreenshotFileNaming.Context) {
        let slashes = ScreenshotFileNaming.fileName(template: "a/b:c", extension: "png", context: context)
        assert(slashes == "abc.png", "separators must never reach the file system, got \(slashes)")

        let hidden = ScreenshotFileNaming.fileName(template: "...secret", extension: "png", context: context)
        assert(hidden == "secret.png", "a template must not be able to write a hidden file, got \(hidden)")

        let padded = ScreenshotFileNaming.fileName(template: "  spaced  ", extension: "png", context: context)
        assert(padded == "spaced.png", "surrounding whitespace must be trimmed, got \(padded)")

        let long = ScreenshotFileNaming.fileName(
            template: String(repeating: "x", count: 500),
            extension: "png",
            context: context
        )
        assert(long.count == 204, "a long name must be truncated with room for the extension, got \(long.count)")
    }

    private static func checkEmptyTemplateFallsBack(date: Date) {
        let context = ScreenshotFileNaming.Context(date: date)
        for template in ["", "   ", "///", "..."] {
            let name = ScreenshotFileNaming.fileName(template: template, extension: "png", context: context)
            assert(name.hasPrefix("BetterShot_"), "\"\(template)\" must fall back to the default, got \(name)")
            assert(name != ".png", "a template can never produce an extension-only name")
        }
    }

    private static func checkCounter(context: ScreenshotFileNaming.Context) {
        assert(ScreenshotFileNaming.render("{counter}", context: context) == "7", "{counter} renders the current number")
        assert(ScreenshotFileNaming.render("{counter:3}", context: context) == "007", "{counter:3} zero-pads")
        assert(ScreenshotFileNaming.render("{counter:1}", context: context) == "7", "a narrow width does not truncate")

        assert(ScreenshotFileNaming.usesCounter("shot-{counter}"), "a counter template must be detected")
        assert(!ScreenshotFileNaming.usesCounter("shot-{hex:8}"), "random tokens are not a counter")
        assert(!ScreenshotFileNaming.usesCounter("shot-{uuid}"), "a UUID is not a counter")
        assert(!ScreenshotFileNaming.usesCounter(ScreenshotFileNaming.defaultTemplate), "the default spends no numbers")
    }

    private static func checkKind(date: Date) {
        let shot = ScreenshotFileNaming.Context(date: date, kind: .screenshot)
        let clip = ScreenshotFileNaming.Context(date: date, kind: .recording)
        assert(ScreenshotFileNaming.render("{kind}", context: shot) == "Screenshot", "{kind} names a screenshot")
        assert(ScreenshotFileNaming.render("{kind}", context: clip) == "Recording", "{kind} names a recording")
    }
}
