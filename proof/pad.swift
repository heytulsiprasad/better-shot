// Pad: another app for the scenarios, because TextEdit and Finder wait for the icon service on GitHub's Macs and show nothing.
//   Pad <text file> <x> <y> <width> <height> [file to drag, or folder]...
// One window at that place (points from the top left). The upper half is a text field; everything typed goes to <text file>.
// The lower half offers each file as a 90 x 60 box that can be dragged: box n has its middle at x + 60 + n * 110, y + height - 50.
// A folder covers the text field. It takes the files that another app promises, as the Finder does, and shows the last one.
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
    // The drag of another app can come by. It did not begin here.
    private var isDown = false
    override func mouseDown(with event: NSEvent) { isDown = true }
    override func mouseUp(with event: NSEvent) { isDown = false }
    override func mouseDragged(with event: NSEvent) {
        guard isDown else { return }
        isDown = false
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(bounds, contents: NSImage(size: bounds.size, flipped: false) { NSColor.systemTeal.setFill(); $0.fill(); return true })
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}

final class FolderField: NSView {
    let folder: URL, queue = OperationQueue()
    var received: (image: NSImage, line: String)?
    init(_ folder: URL, _ frame: NSRect) {
        self.folder = folder; super.init(frame: frame)
        registerForDraggedTypes(NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemTeal.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 12, dy: 12), xRadius: 10, yRadius: 10).fill()
        let line = received?.line ?? "Another app: drop a file here"
        line.draw(at: NSPoint(x: 26, y: 26), withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor])
        guard let image = received?.image else { return }
        let room = bounds.insetBy(dx: 26, dy: 52), scale = min(room.width / image.size.width, room.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height))
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let promises = sender.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: queue) { file, error in
                print("promised file \(file.lastPathComponent):", error.map { "\($0)" } ?? "it is there"); fflush(stdout)
                DispatchQueue.main.async {
                    guard let data = try? Data(contentsOf: file), let bitmap = NSBitmapImageRep(data: data), let image = NSImage(data: data) else { return }
                    self.received = (image, "\(file.lastPathComponent), \(bitmap.pixelsWide) x \(bitmap.pixelsHigh)")
                    self.needsDisplay = true
                }
            }
        }
        return !promises.isEmpty
    }
}

final class Pad: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    var window: NSWindow!
    let text = NSTextView()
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
            if URL(fileURLWithPath: path).hasDirectoryPath { content.addSubview(FolderField(URL(fileURLWithPath: path), text.frame)); continue }
            content.addSubview(FileBox(URL(fileURLWithPath: path), NSRect(x: 15 + Double(index) * 110, y: 20, width: 90, height: 60)))
        }
        // Without this menu ⌘A and ⌘C do nothing.
        let main = NSMenu(), edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] {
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
