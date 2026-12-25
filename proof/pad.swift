// Pad: another app for the scenarios, because TextEdit and Finder wait for the icon service on GitHub's Macs and show nothing.
//   Pad <text file> <x> <y> <width> <height> [file to drag]...
// One window at that place (points from the top left). The upper half is a text field; everything typed goes to <text file>.
// The lower half offers each file as a 90 x 60 box that can be dragged: box n has its middle at x + 60 + n * 110, y + height - 50.
import AppKit

let args = CommandLine.arguments, place = args[2...5].map { Double($0)! }

final class FileBox: NSView, NSDraggingSource {
    let file: URL
    init(_ file: URL, _ frame: NSRect) { self.file = file; super.init(frame: frame) }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemTeal.setFill(); NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
        file.lastPathComponent.draw(at: NSPoint(x: 6, y: 22), withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.white])
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(bounds, contents: NSImage(size: bounds.size, flipped: false) { NSColor.systemTeal.setFill(); $0.fill(); return true })
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}

/// Says what a drag brings, and writes the path of a file that lands here, also of one that is only promised.
final class Field: NSTextView {
    /// Everything that a program could offer, so that no drag goes by unseen.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + (NSFilePromiseReceiver.readableDraggedTypes + ["public.data", "public.item", "public.content", "public.url", "public.file-url", "public.image", "public.png"])
            .map { NSPasteboard.PasteboardType($0) }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let answer = super.draggingEntered(sender)
        print("drag enters with", (sender.draggingPasteboard.types ?? []).map(\.rawValue), "mask", sender.draggingSourceOperationMask.rawValue, "answer", answer.rawValue); fflush(stdout)
        return answer
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let board = sender.draggingPasteboard
        print("drop: url", board.string(forType: .fileURL) ?? "nil", "objects", board.readObjects(forClasses: [NSURL.self]) ?? [],
              "promises", (board.readObjects(forClasses: [NSFilePromiseReceiver.self]) ?? []).count)
        let answer = super.performDragOperation(sender)
        print("answer", answer, "text now", string.suffix(120)); fflush(stdout)
        return answer
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { print("drag leaves"); fflush(stdout); super.draggingExited(sender) }
}

final class Pad: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    var window: NSWindow!
    let text = Field()
    func applicationDidFinishLaunching(_ notification: Notification) {
        let top = NSScreen.screens[0].frame.maxY
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Pad"
        window.setFrame(NSRect(x: place[0], y: top - place[1] - place[3], width: place[2], height: place[3]), display: true)
        let content = window.contentView!, lower = args.count > 6 ? 90.0 : 0
        text.frame = NSRect(x: 0, y: lower, width: content.bounds.width, height: content.bounds.height - lower)
        text.autoresizingMask = [.width, .height]
        text.isVerticallyResizable = false   // else it shrinks to one line, and clicks and drops miss it
        text.font = .systemFont(ofSize: 18)
        text.delegate = self
        content.addSubview(text)
        for (index, path) in args.dropFirst(6).enumerated() {
            content.addSubview(FileBox(URL(fileURLWithPath: path), NSRect(x: 15 + Double(index) * 110, y: 20, width: 90, height: 60)))
        }
        // Without this menu ⌘A and ⌘C do nothing.
        let main = NSMenu(), edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a"),
                                     ("Close", #selector(NSWindow.performClose(_:)), "w")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        for menu in [NSMenu(title: "Pad"), edit] { main.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu }
        NSApp.mainMenu = main
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(text)
        NSApp.activate(ignoringOtherApps: true)
        textDidChange(Notification(name: NSText.didChangeNotification))
    }
    func textDidChange(_ notification: Notification) { try? text.string.write(toFile: args[1], atomically: true, encoding: .utf8) }
}
let pad = Pad()
NSApplication.shared.setActivationPolicy(.regular)
NSApp.delegate = pad
NSApp.run()
