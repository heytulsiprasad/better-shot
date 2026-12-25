// Two or three panels like those of the app, moved by commands on the standard input. It prints who has the keyboard.
import AppKit
let rule = CommandLine.arguments[1]   // always: as in the app now; front: only while the app is in front, or when asked for
final class Panel: NSPanel {
    var asked = false
    override var canBecomeKey: Bool { rule == "always" || title == "bar" || title == "pin" || NSApp.isActive || asked }
    override var canBecomeMain: Bool { false }
    init(_ title: String, _ frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        self.title = title; backgroundColor = .systemTeal; level = .floating; hidesOnDeactivate = false; isFloatingPanel = true
        becomesKeyOnlyIfNeeded = title != "pin"; isReleasedWhenClosed = false; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let field = NSButton(title: title, target: nil, action: nil); field.frame = NSRect(x: 10, y: 10, width: 100, height: 30); contentView!.addSubview(field)
    }
    override func resignKey() { super.resignKey(); asked = false }
}
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
var previous: NSRunningApplication?
let bar = Panel("bar", NSRect(x: 600, y: 60, width: 400, height: 60)), deck = Panel("deck", NSRect(x: 1600, y: 60, width: 200, height: 150))
let pin = Panel("pin", NSRect(x: 1300, y: 600, width: 200, height: 150))
func say(_ what: String) { print(what, "| active \(NSApp.isActive), key \(NSApp.keyWindow?.title ?? "none"), front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")"); fflush(stdout) }
func run(_ command: String) {
    switch command {
    case "deck": deck.orderFrontRegardless()
    case "pick": previous = NSWorkspace.shared.frontmostApplication; NSApp.activate(ignoringOtherApps: true); bar.orderFrontRegardless(); bar.makeKey()
    case "bar": bar.orderFrontRegardless()
    case "key bar": bar.makeKey()                       // what a click does while another app stays in front
    case "start": previous?.activate(); bar.orderFrontRegardless()
    case "out and in": bar.orderOut(nil); bar.orderFrontRegardless()
    case "stop": bar.orderOut(nil)
    case "card": deck.setFrame(NSRect(x: 1600, y: 60, width: 200, height: 300), display: true); deck.orderFrontRegardless()
    case "pin": pin.orderFront(nil)
    case "key pin": pin.makeKey()
    case "escape": pin.orderOut(nil); pin.orderFront(nil)
    case "share": NSApp.activate(ignoringOtherApps: true); deck.asked = true; deck.makeKey()
    case "state": break
    default: print("?", command)
    }
    say(command)
}
Thread.detachNewThread {
    while let line = readLine() { DispatchQueue.main.async { run(line) } }
    DispatchQueue.main.async { exit(0) }
}
app.run()
