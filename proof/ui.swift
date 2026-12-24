// ui size | key <code> [cmd,shift] | move x y | click x y | scroll dx dy  (points, origin at the top left)
import AppKit
let args = CommandLine.arguments, source = CGEventSource(stateID: .hidSystemState)
func number(_ index: Int) -> CGFloat { CGFloat(Double(args[index])!) }
switch args[1] {
case "size":
    let screen = NSScreen.main!
    print(Int(screen.frame.width), Int(screen.frame.height), Int(screen.frame.maxY - screen.visibleFrame.maxY), screen.backingScaleFactor)
case "key":
    var flags: CGEventFlags = []
    if args.count > 3 { if args[3].contains("cmd") { flags.insert(.maskCommand) }; if args[3].contains("shift") { flags.insert(.maskShift) } }
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(Int(args[2])!), keyDown: down)!
        event.flags = flags; event.post(tap: .cghidEventTap); usleep(60_000)
    }
case "move":
    let from = CGEvent(source: nil)!.location, to = CGPoint(x: number(2), y: number(3))
    for step in 1...24 {
        let t = CGFloat(step) / 24
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t),
                mouseButton: .left)!.post(tap: .cghidEventTap); usleep(12_000)
    }
case "click":
    let point = CGPoint(x: number(2), y: number(3))
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!.post(tap: .cghidEventTap); usleep(80_000)
    }
case "scroll":
    for _ in 0..<30 {
        CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(args[3])!, wheel2: Int32(args[2])!, wheel3: 0)!.post(tap: .cghidEventTap)
        usleep(25_000)
    }
default: exit(2)
}
