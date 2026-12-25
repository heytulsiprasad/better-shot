import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// A `bettershot://` link that goes beyond the plain routes of `CaptureURLAction`. Any web page can open one,
/// so every value is checked here, and `LinkCommands` runs it only after the user has allowed such links.
nonisolated struct CaptureURLCommand {
    enum Name: String, CaseIterable {
        case region = "capture/region"
        case fullscreen = "capture/fullscreen"
        case window = "capture/window"
        case previous = "capture/previous"
        case scroll = "capture/scroll"
        case record
        case stopRecording = "record/stop"
        case pauseRecording = "record/pause"
        case ocr
        case pin
        case annotate
        case annotateClipboard = "annotate/clipboard"
        case open
        case history
        case restore
        case settings
        case showDesktopIcons = "desktop-icons/show"
        case hideDesktopIcons = "desktop-icons/hide"
        case toggleDesktopIcons = "desktop-icons/toggle"

        fileprivate var parameters: Set<String> {
            let area = Set(CaptureURLCommand.areaParameters)
            return switch self {
            case .region: area.union(["display", "delay", "cursor", "action"])
            case .fullscreen, .previous: ["display", "delay", "cursor", "action"]
            case .window: ["display", "delay", "action"]
            case .scroll: area.union(["display", "delay", "action", "autoscroll"])
            case .record: area.union(["display"])
            case .ocr: area.union(["linebreaks", "filepath"])
            case .pin, .annotate, .open: ["filepath"]
            case .settings: ["tab"]
            case .stopRecording, .pauseRecording, .annotateClipboard, .history, .restore,
                 .showDesktopIcons, .hideDesktopIcons, .toggleDesktopIcons: []
            }
        }
    }

    enum Action: String, CaseIterable { case copy, save, annotate, upload, pin }
    enum MediaKind { case image, movie }

    /// Why a link was refused, in words for the person who sees it.
    struct Problem: Error, Equatable {
        let message: String
        fileprivate init(_ message: String) { self.message = message }
    }

    let name: Name
    /// Global points with the origin at the lower left of the main display. It lies on `display` as a whole.
    private(set) var area: CGRect?
    /// Index into the displays that were passed in. Set for every `area`.
    private(set) var display: Int?
    private(set) var delay: Int?
    private(set) var includesCursor: Bool?
    private(set) var actions: Set<Action>?
    private(set) var autoScrolls: Bool?
    private(set) var keepsLineBreaks: Bool?
    private(set) var settingsPage: String?
    /// Without one, the commands that open or pin a file ask for it.
    private(set) var file: URL?

    private static let areaParameters = ["x", "y", "width", "height"]

    /// `displays` are the frames of all displays, the main one first, and `settingsPages` the names of the pages in Settings.
    init(url: URL, displays: [CGRect], settingsPages: [String]) throws {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "bettershot",
              components.user == nil, components.password == nil, components.port == nil, components.fragment == nil,
              let host = components.host, let name = Name(rawValue: host.lowercased() + components.path) else {
            throw Problem("“\(Self.excerpt(url.absoluteString))” is not a BetterShot command.")
        }
        self.name = name

        var values: [String: String] = [:]
        for item in components.queryItems ?? [] {
            guard name.parameters.contains(item.name) else {
                throw Problem("“\(Self.excerpt(item.name))” does not work with \(name.rawValue).")
            }
            guard values.updateValue(item.value ?? "", forKey: item.name) == nil else {
                throw Problem("“\(item.name)” is there twice.")
            }
        }

        if let value = values["display"] {
            guard let number = Int(value), number > 0, number <= displays.count else {
                throw Problem("There is no display “\(Self.excerpt(value))”.")
            }
            display = number - 1
        }
        let edges = Self.areaParameters.compactMap { name in values[name].map { (name, $0) } }
        if !edges.isEmpty {
            guard edges.count == 4 else { throw Problem("An area needs x, y, width, and height.") }
            try setArea(edges.map { try Self.number($0.1, named: $0.0) }, displays: displays)
        }
        if let value = values["delay"] {
            guard let seconds = Int(value), (0...60).contains(seconds) else {
                throw Problem("“delay” must be a whole number from 0 to 60.")
            }
            delay = seconds
        }
        includesCursor = try values["cursor"].map { try Self.flag($0, named: "cursor") }
        if name == .region, includesCursor != nil, area == nil {
            throw Problem("“cursor” also needs x, y, width, and height.")
        }
        autoScrolls = try values["autoscroll"].map { try Self.flag($0, named: "autoscroll") }
        keepsLineBreaks = try values["linebreaks"].map { try Self.flag($0, named: "linebreaks") }
        actions = try values["action"].map { list in
            try Set(list.split(separator: ",", omittingEmptySubsequences: false).map {
                guard let action = Action(rawValue: String($0)) else {
                    throw Problem("“\(Self.excerpt(String($0)))” is not an action. Use copy, save, annotate, upload, or pin.")
                }
                return action
            })
        }
        if let path = values["filepath"] {
            guard area == nil else { throw Problem("Use “filepath” or an area, not both.") }
            file = try Self.file(atPath: path, for: name)
        }
        settingsPage = values["tab"]
        if let settingsPage, !settingsPages.contains(settingsPage) {
            throw Problem("“tab” must be one of \(settingsPages.joined(separator: ", ")).")
        }
    }

    private mutating func setArea(_ edges: [Double], displays: [CGRect]) throws {
        guard edges[2] >= 1, edges[3] >= 1 else { throw Problem("“width” and “height” must be at least 1.") }
        let wanted = CGRect(x: edges[0], y: edges[1], width: edges[2], height: edges[3])
        // One capture or recording comes from one display. Part of an area would not be what the link asks for.
        guard let index = display ?? displays.firstIndex(where: { $0.contains(wanted) }), displays[index].contains(wanted) else {
            throw Problem(display.map { "The area must lie on display \($0 + 1)." }
                ?? (displays.contains { $0.intersects(wanted) } ? "The area must lie on one display." : "The area is outside your displays."))
        }
        area = wanted
        display = index
    }

    /// Only digits, a point, and a minus sign, so `nan`, `inf`, `0x10`, and `1e999` are no numbers here.
    private static func number(_ text: String, named name: String) throws -> Double {
        guard text.count <= 12, text.allSatisfy({ "0123456789.-".contains($0) }), let value = Double(text), value.isFinite else {
            throw Problem("“\(name)” must be a number.")
        }
        return value
    }

    private static func flag(_ text: String, named name: String) throws -> Bool {
        switch text {
        case "true": true
        case "false": false
        default: throw Problem("“\(name)” must be true or false.")
        }
    }

    /// The real file behind an absolute path: readable, not a folder or device, and of a type that the command shows.
    private static func file(atPath path: String, for command: Name) throws -> URL {
        guard path.hasPrefix("/"), !path.contains("\0") else { throw Problem("“filepath” must be an absolute path.") }
        guard let resolved = realpath(path, nil) else { throw Problem("There is no file at “\(excerpt(path, keepsEnd: true))”.") }
        defer { free(resolved) }
        let url = URL(fileURLWithPath: String(cString: resolved))
        let name = excerpt(url.lastPathComponent, keepsEnd: true)
        // A project is a folder that looks like a file. What is in it is checked when it opens.
        if command == .open, url.pathExtension.lowercased() == AnnotationProjectPackage.pathExtension { return url }
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw Problem("“\(name)” is not a file.") }
        guard let kind = mediaKind(of: url), kind == .image || command == .open || command == .pin else {
            let kinds = switch command {
            case .open: "an image, a movie, or a project"
            case .pin: "an image or a movie"
            default: "an image"
            }
            throw Problem("“\(name)” is not \(kinds).")
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw Problem("BetterShot may not read “\(name)”.") }
        return url
    }

    static func mediaKind(of url: URL) -> MediaKind? {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return nil }
        return type.conforms(to: .image) ? .image : type.conforms(to: .movie) ? .movie : nil
    }

    /// A link is foreign text: only a short piece without line breaks or invisible characters goes into a message.
    private static func excerpt(_ text: String, keepsEnd: Bool = false) -> String {
        let line = text.components(separatedBy: .controlCharacters).joined()
        guard line.count > 48 else { return line }
        return keepsEnd ? "…" + line.suffix(48) : line.prefix(48) + "…"
    }
}
