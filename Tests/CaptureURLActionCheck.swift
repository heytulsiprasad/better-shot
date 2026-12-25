import CoreGraphics
import Foundation

@main
struct CaptureURLActionCheck {
    /// The main display, one to its right that sits higher, and one to its left.
    static let displays = [
        CGRect(x: 0, y: 0, width: 1440, height: 900),
        CGRect(x: 1440, y: 200, width: 1920, height: 1080),
        CGRect(x: -1280, y: 0, width: 1280, height: 720),
    ]
    static let pages = ["home", "general", "capture", "overlay", "recording", "shortcuts", "sharing", "about"]

    static func command(_ link: String) -> CaptureURLCommand {
        do {
            return try CaptureURLCommand(url: URL(string: link)!, displays: displays, settingsPages: pages)
        } catch {
            preconditionFailure("\(link) must be accepted, got \(error)")
        }
    }

    static func expectRefusal(_ link: String, _ part: String) {
        do {
            _ = try CaptureURLCommand(url: URL(string: link)!, displays: displays, settingsPages: pages)
            preconditionFailure("\(link) must be refused")
        } catch let problem as CaptureURLCommand.Problem {
            precondition(problem.message.contains(part), "\(link) must be refused for “\(part)”, got “\(problem.message)”")
            precondition(problem.message.count < 160 && !problem.message.contains(where: \.isNewline), "\(link) makes a long message")
        } catch {
            preconditionFailure("\(link) failed with \(error)")
        }
    }

    static func main() throws {
        for action in CaptureURLAction.allCases {
            precondition(CaptureURLAction(url: URL(string: "bettershot://\(action.rawValue)")!) == action)
        }
        precondition(CaptureURLAction(url: URL(string: "BETTERSHOT://CAPTURE/region")!) == .region)
        for value in [
            "https://capture/region", "bettershot:record", "bettershot:///record",
            "bettershot://unknown", "bettershot://capture", "bettershot://capture/region/extra",
            "bettershot://capture/region?output=/tmp/test.png", "bettershot://record#start",
            "bettershot://user@record", "bettershot://user:password@record", "bettershot://record:123",
            "bettershot://capture/../region", "bettershot://settings/anything"
        ] {
            precondition(CaptureURLAction(url: URL(string: value)!) == nil, value)
            expectRefusal(value, value.contains("output") ? "“output” does not work with capture/region" : "is not a BetterShot command")
        }
        // Everything beyond the plain routes has to pass the switch in Settings, so no plain route may take it.
        for value in ["capture/region?", "capture/region?delay=1", "capture/previous", "record/stop", "history", "desktop-icons/toggle",
                      "desktop-icons/show", "desktop-icons/hide", "annotate/clipboard", "settings?", "settings?tab=about", "open", "pin?", "annotate"] {
            precondition(CaptureURLAction(url: URL(string: "bettershot://\(value)")!) == nil, value)
            _ = command("bettershot://\(value)")
        }

        let region = command("bettershot://capture/region?x=100&y=50.5&width=400&height=300&delay=60&cursor=true&action=copy,save")
        precondition(region.name == .region && region.area == CGRect(x: 100, y: 50.5, width: 400, height: 300) && region.display == 0)
        precondition(region.delay == 60 && region.includesCursor == true && region.actions == [.copy, .save])
        let open = command("bettershot://capture/region")
        precondition(open.area == nil && open.display == nil && open.delay == nil && open.includesCursor == nil && open.actions == nil)
        let fullscreen = command("BETTERSHOT://CAPTURE/fullscreen?display=2&delay=0&cursor=false&action=annotate,upload,pin")
        precondition(fullscreen.display == 1 && fullscreen.delay == 0 && fullscreen.includesCursor == false)
        precondition(fullscreen.actions == [.annotate, .upload, .pin])
        precondition(command("bettershot://ocr?linebreaks=false").keepsLineBreaks == false)
        precondition(["?autoscroll=true", "?autoscroll=false", "?delay=1"].map { command("bettershot://capture/scroll\($0)").autoScrolls } == [true, false, nil])
        precondition(command("bettershot://annotate/clipboard").name == .annotateClipboard)
        for page in pages { precondition(command("bettershot://settings?tab=\(page)").settingsPage == page) }
        precondition(command("bettershot://settings?").settingsPage == nil)
        for name in ["open", "pin", "annotate"] {
            precondition(command("bettershot://\(name)").file == nil, "Without a file \(name) asks for one")
        }

        // An area lies on one display as a whole. A part of it would be something that the link did not ask for.
        let across = "bettershot://record?x=1400&y=300&width=200&height=100"
        expectRefusal(across, "The area must lie on one display.")
        expectRefusal(across + "&display=1", "The area must lie on display 1.")
        for (index, frame) in displays.enumerated() {
            let whole = "bettershot://record?x=\(frame.minX)&y=\(frame.minY)&width=\(frame.width)&height=\(frame.height)"
            precondition(command(whole).display == index && command(whole).area == frame)
            precondition(command(whole + "&display=\(index + 1)").area == frame)
        }
        precondition(command("bettershot://record?display=3").display == 2)

        let area = "x=0&y=0&width=10&height=10"
        for (link, problem) in [
            "capture/everything": "is not a BetterShot command",
            "record/restart": "is not a BetterShot command",
            "capture/region?X=1": "“X” does not work with",
            "capture/region?filepath=/tmp/a.png": "“filepath” does not work with",
            "capture/fullscreen?x=1": "“x” does not work with",
            "capture/window?cursor=true": "“cursor” does not work with",
            "capture/region?cursor=true": "“cursor” also needs",
            "record/stop?display=1": "“display” does not work with",
            "record?\(area)&action=upload": "“action” does not work with",
            "history?%0Aevil%E2%80%AEtxt=1": "“eviltxt” does not work with",
            "history?\(String(repeating: "a", count: 5000))=1": "…” does not work with",
            "capture/region?delay=1&delay=2": "“delay” is there twice",
            "capture/region?x=1&y=1&width=5": "An area needs",
            "capture/region?x=nan&y=0&width=10&height=10": "“x” must be a number",
            "capture/region?x=0&y=inf&width=10&height=10": "“y” must be a number",
            "capture/region?x=0&y=0&width=1e9&height=10": "“width” must be a number",
            "capture/region?x=0&y=0&width=0x10&height=10": "“width” must be a number",
            "capture/region?x=0&y=0&width=10&height=": "“height” must be a number",
            "capture/region?x=0&y=0&width=10&height": "“height” must be a number",
            "capture/region?x=0&y=0&width=10&height=1-0": "“height” must be a number",
            "capture/region?x=0&y=0&width=٣&height=10": "“width” must be a number",
            "capture/region?x=0&y=0&width=0&height=10": "must be at least 1",
            "capture/region?x=0&y=0&width=10&height=-10": "must be at least 1",
            "capture/region?x=0&y=0&width=0.5&height=10": "must be at least 1",
            "capture/region?x=9999&y=0&width=10&height=10": "outside your displays",
            "capture/region?x=999999999999&y=0&width=10&height=10": "outside your displays",
            "capture/region?x=0&y=0&width=1441&height=10": "The area must lie on one display",
            "capture/region?\(area)&display=2": "The area must lie on display 2",
            "capture/region?display=0": "no display “0”",
            "capture/region?display=4": "no display “4”",
            "capture/region?display=1.5": "no display",
            "capture/region?display=-9223372036854775808": "no display",
            "capture/region?display=99999999999999999999": "no display",
            "capture/region?delay=-1": "“delay” must be",
            "capture/region?delay=61": "“delay” must be",
            "capture/region?delay=2.5": "“delay” must be",
            "capture/fullscreen?cursor=1": "“cursor” must be true or false",
            "ocr?linebreaks=TRUE": "“linebreaks” must be true or false",
            "capture/region?action=": "is not an action",
            "capture/region?action=copy,": "is not an action",
            "capture/region?action=copy,delete": "“delete” is not an action",
            "capture/region?action=copy;upload": "is not an action",
            "capture/scroll?autoscroll": "“autoscroll” must be true or false",
            "capture/scroll?autoscroll=1": "“autoscroll” must be true or false",
            "capture/scroll?autoscroll=true&autoscroll=false": "“autoscroll” is there twice",
            "capture/region?autoscroll=true": "“autoscroll” does not work with",
            "settings?tab": "“tab” must be one of home, general, capture, overlay, recording, shortcuts, sharing, about.",
            "settings?tab=Sharing": "“tab” must be one of",
            "settings?tab=sharing%00": "“tab” must be one of",
            "settings?tab=../sharing": "“tab” must be one of",
            "settings?tab=home&tab=about": "“tab” is there twice",
            "settings?page=sharing": "“page” does not work with settings",
            "settings/sharing": "is not a BetterShot command",
            "annotate/clipboard?filepath=/tmp/a.png": "“filepath” does not work with annotate/clipboard",
            "annotate/clipboard/": "is not a BetterShot command",
            "open/clipboard": "is not a BetterShot command",
            "desktop-icons": "is not a BetterShot command",
            "desktop-icons/hide?display=1": "“display” does not work with",
            "open?file=/tmp/a.png": "“file” does not work with open",
        ] {
            expectRefusal("bettershot://\(link)", problem)
        }

        // FILES

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CaptureURLActionCheck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("folder.png"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // The parser goes by names alone. `checkOpenedFiles` covers a file that is not what its name says.
        let picture = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
        for name in ["my shot.png", "clip.mov", "run.sh", "secret.png"] {
            try picture.write(to: folder.appendingPathComponent(name))
        }
        try FileManager.default.createDirectory(atPath: folder.appendingPathComponent("Plan.bettershotproj").path, withIntermediateDirectories: true)
        for (name, target) in ["link.png": "my shot.png", "script.png": "run.sh", "passwords.png": "/etc/passwd", "device.png": "/dev/null", "broken.png": "gone.png"] {
            try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent(name).path, withDestinationPath: target)
        }
        func link(_ command: String, _ path: String) -> String {
            "bettershot://\(command)?filepath=" + path.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        }
        func path(_ name: String) -> String { folder.appendingPathComponent(name).path }
        for (command, name, target) in [("open", "my shot.png", "my shot.png"), ("open", "clip.mov", "clip.mov"), ("open", "Plan.bettershotproj", "Plan.bettershotproj"), ("pin", "link.png", "my shot.png"), ("pin", "clip.mov", "clip.mov"),
                                        ("annotate", "folder.png/../my shot.png", "my shot.png"), ("ocr", "my shot.png", "my shot.png")] {
            precondition(Self.command(link(command, path(name))).file?.lastPathComponent == target, "\(command) must take \(name)")
        }
        for (command, path, problem) in [
            ("open", "", "absolute path"), ("open", "shot.png", "absolute path"), ("open", "~/shot.png", "absolute path"),
            ("open", "file://" + path("my shot.png"), "absolute path"), ("open", path("my shot.png") + "\0.txt", "absolute path"),
            ("open", path("missing.png"), "There is no file"), ("open", path("broken.png"), "There is no file"),
            ("open", path("folder.png"), "“folder.png” is not a file"), ("open", "/", "is not a file"), ("open", "/dev/null", "is not a file"),
            ("open", path("device.png"), "is not a file"), ("open", path("run.sh"), "“run.sh” is not an image, a movie, or a project."),
            ("open", path("script.png"), "“run.sh” is not an image"), ("open", path("passwords.png"), "“passwd” is not an image"),
            ("pin", path("run.sh"), "“run.sh” is not an image or a movie."), ("pin", path("Plan.bettershotproj"), "is not a file"), ("annotate", path("Plan.bettershotproj"), "is not a file"),
            ("annotate", path("clip.mov"), "“clip.mov” is not an image."), ("ocr", path("clip.mov"), "is not an image."),
        ] {
            expectRefusal(link(command, path), problem)
        }
        expectRefusal(link("ocr", path("my shot.png")) + "&" + area, "not both")
        expectRefusal(link("open", path("my shot.png")) + "&filepath=/tmp/a.png", "“filepath” is there twice")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path("secret.png"))
        expectRefusal(link("open", path("secret.png")), "BetterShot may not read “secret.png”")

        print("CaptureURLActionCheck: plain routes, commands with parameters, and hostile links verified")
    }
}
