// Stage: a picture on every desktop. The wallpaper of GitHub's Intel Macs stays black, whatever picture it is given, and on
// black nobody sees a shadow, a dark area, or a covered icon.
//   Stage <picture>        run it in the background; it stays until it is killed
// One window for each display lies directly on the wallpaper, below the desktop icons.
import AppKit

let picture = NSImage(contentsOfFile: CommandLine.arguments[1])!
NSApplication.shared.setActivationPolicy(.accessory)
let windows = NSScreen.screens.map { screen in
    let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    window.ignoresMouseEvents = true
    let view = NSView()
    view.wantsLayer = true
    view.layer?.contents = picture
    view.layer?.contentsGravity = .resizeAspectFill
    window.contentView = view
    window.orderFrontRegardless()
    return window
}
NSApplication.shared.run()
