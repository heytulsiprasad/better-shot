// Stands in for the desktop icons of the Finder, which waits for the icon service on GitHub's Macs: a clear window at their level.
//   Icons <name>...
import AppKit

final class Icons: NSView {
    override func draw(_ dirtyRect: NSRect) {
        for (index, name) in CommandLine.arguments.dropFirst().enumerated() {
            let left = bounds.maxX - 110, bottom = bounds.maxY - 150 - CGFloat(index) * 110
            let page = NSBezierPath(roundedRect: NSRect(x: left + 16, y: bottom + 24, width: 48, height: 60), xRadius: 5, yRadius: 5)
            NSColor.white.setFill(); page.fill()
            NSColor.systemTeal.setFill(); NSRect(x: left + 24, y: bottom + 62, width: 32, height: 12).fill()
            NSColor.lightGray.setFill()
            for line in 0..<3 { NSRect(x: left + 24, y: bottom + 34 + CGFloat(line) * 8, width: 32, height: 3).fill() }
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 3
            let text = NSAttributedString(string: name, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
                                                                     .foregroundColor: NSColor.white, .shadow: shadow])
            text.draw(at: NSPoint(x: left + 40 - text.size().width / 2, y: bottom + 4))
        }
    }
}
NSApplication.shared.setActivationPolicy(.accessory)
let screen = NSScreen.screens[0].frame
let window = NSWindow(contentRect: screen, styleMask: .borderless, backing: .buffered, defer: false)
window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)))
window.isOpaque = false
window.backgroundColor = .clear
window.ignoresMouseEvents = true
window.contentView = Icons(frame: screen)
window.orderFrontRegardless()
NSApp.run()
