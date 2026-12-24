// Drives the real app on a test Mac. Points, origin at the top left of the main display.
//   ui size                                   width height menu-bar-height scale
//   ui key <code> [cmd,shift,opt,ctrl]        one key press (53 Escape, 36 Return, 49 Space, 123-126 arrows)
//   ui type <text>
//   ui hold <code|cmd|shift|opt|ctrl> <ms>    holds one key down; run it in the background while you drag
//   ui move x y | click x y [mods] | double x y | right x y | middle x y
//   ui drag x1 y1 x2 y2 [mods] [ms to wait before letting go]
//   ui scroll dx dy [mods] [events]           pixel scrolling, negative dy scrolls down
//   ui windows [owner]                        on-screen windows: number level x y w h owner | title
//   ui ax tree <app name> [depth]             accessibility tree with roles, names, frames
//   ui ax press <app name> <name>             presses the first element with that title, description, or help text
//   ui ax center <app name> <name>            x y of that element, for click, drag, or move
import AppKit

let args = CommandLine.arguments
let source = CGEventSource(stateID: .hidSystemState)
func number(_ index: Int) -> CGFloat { CGFloat(Double(args[index])!) }
func flags(_ index: Int) -> CGEventFlags {
    guard args.count > index else { return [] }
    let names: [String: CGEventFlags] = ["cmd": .maskCommand, "shift": .maskShift, "opt": .maskAlternate, "ctrl": .maskControl]
    return args[index].split(separator: ",").reduce(into: []) { $0.formUnion(names[String($1)] ?? []) }
}
func post(_ event: CGEvent?, _ flags: CGEventFlags = [], wait: useconds_t = 60_000) {
    if !flags.isEmpty { event?.flags = flags }
    event?.post(tap: .cghidEventTap)
    usleep(wait)
}
func mouse(_ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton = .left) -> CGEvent? {
    CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
}
func glide(to: CGPoint, as type: CGEventType = .mouseMoved, flags: CGEventFlags = []) {
    let from = CGEvent(source: nil)!.location
    for step in 1...30 {
        let t = CGFloat(step) / 30
        post(mouse(type, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)), flags, wait: 14_000)
    }
}
func click(_ point: CGPoint, down: CGEventType, up: CGEventType, button: CGMouseButton = .left, count: Int64 = 1, flags: CGEventFlags = []) {
    for number in 1...count {
        for type in [down, up] {
            let event = mouse(type, point, button)
            event?.setIntegerValueField(.mouseEventClickState, value: number)
            post(event, flags, wait: 50_000)
        }
    }
}

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
func names(_ element: AXUIElement) -> [String] {
    [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute, kAXIdentifierAttribute]
        .compactMap { attribute(element, $0 as String) as? String }.filter { !$0.isEmpty }
}
func frame(_ element: AXUIElement) -> CGRect {
    var point = CGPoint.zero, size = CGSize.zero
    if let value = attribute(element, kAXPositionAttribute) { AXValueGetValue(value as! AXValue, .cgPoint, &point) }
    if let value = attribute(element, kAXSizeAttribute) { AXValueGetValue(value as! AXValue, .cgSize, &size) }
    return CGRect(origin: point, size: size)
}
func children(_ element: AXUIElement) -> [AXUIElement] {
    var all = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    // A menu bar extra is not among the application's children.
    if let extras = attribute(element, "AXExtrasMenuBar") { all.append(extras as! AXUIElement) }
    return all
}
func application(_ name: String) -> AXUIElement {
    guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.lowercased() == name.lowercased() }) else {
        print("no running app named \(name)"); exit(3)
    }
    return AXUIElementCreateApplication(app.processIdentifier)
}
func find(_ name: String, in root: AXUIElement) -> AXUIElement? {
    // Exact names win over partial ones.
    for matches in [{ (text: String) in text == name }, { $0.localizedCaseInsensitiveContains(name) }] {
        var queue = [root], seen = 0
        while !queue.isEmpty, seen < 20_000 {
            let element = queue.removeFirst(); seen += 1
            if names(element).contains(where: matches) { return element }
            queue.append(contentsOf: children(element))
        }
    }
    return nil
}

switch args.count > 1 ? args[1] : "" {
case "size":
    let screen = NSScreen.main!
    print(Int(screen.frame.width), Int(screen.frame.height), Int(screen.frame.maxY - screen.visibleFrame.maxY), screen.backingScaleFactor)
case "key":
    for down in [true, false] { post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(Int(args[2])!), keyDown: down), flags(3)) }
case "type":
    for character in args[2] {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
            let units = Array(String(character).utf16)
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            post(event, wait: 25_000)
        }
    }
case "hold":
    let modifiers: [String: (CGKeyCode, CGEventFlags)] = ["cmd": (55, .maskCommand), "shift": (56, .maskShift), "opt": (58, .maskAlternate), "ctrl": (59, .maskControl)]
    let (code, mask) = modifiers[args[2]] ?? (CGKeyCode(Int(args[2])!), [])
    post(CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true), mask, wait: useconds_t(Int(args[3])! * 1_000))
    post(CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false))
case "move": glide(to: CGPoint(x: number(2), y: number(3)))
case "click", "double":
    let point = CGPoint(x: number(2), y: number(3))
    post(mouse(.mouseMoved, point), wait: 120_000)
    click(point, down: .leftMouseDown, up: .leftMouseUp, count: args[1] == "double" ? 2 : 1, flags: flags(4))
case "right":
    let point = CGPoint(x: number(2), y: number(3))
    post(mouse(.mouseMoved, point), wait: 120_000)
    click(point, down: .rightMouseDown, up: .rightMouseUp, button: .right)
case "middle":
    let point = CGPoint(x: number(2), y: number(3))
    post(mouse(.mouseMoved, point), wait: 120_000)
    click(point, down: .otherMouseDown, up: .otherMouseUp, button: .center)
case "drag":
    let start = CGPoint(x: number(2), y: number(3)), end = CGPoint(x: number(4), y: number(5))
    post(mouse(.mouseMoved, start), wait: 150_000)
    post(mouse(.leftMouseDown, start), flags(6), wait: 120_000)
    glide(to: end, as: .leftMouseDragged, flags: flags(6))
    usleep(useconds_t((args.count > 7 ? Int(args[7])! : 150) * 1_000))
    post(mouse(.leftMouseUp, CGEvent(source: nil)!.location), flags(6))
case "scroll":
    for _ in 0..<(args.count > 5 ? Int(args[5])! : 30) {
        post(CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(args[3])!, wheel2: Int32(args[2])!, wheel3: 0),
             flags(4), wait: 20_000)
    }
case "windows":
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in list {
        let owner = window[kCGWindowOwnerName as String] as? String ?? ""
        guard args.count < 3 || owner.lowercased() == args[2].lowercased() else { continue }
        let bounds = CGRect(dictionaryRepresentation: window[kCGWindowBounds as String] as! CFDictionary) ?? .zero
        print(window[kCGWindowNumber as String] ?? 0, window[kCGWindowLayer as String] ?? 0, Int(bounds.minX), Int(bounds.minY), Int(bounds.width), Int(bounds.height),
              owner, "|", window[kCGWindowName as String] as? String ?? "")
    }
case "ax":
    let app = application(args[3])
    switch args[2] {
    case "tree":
        func walk(_ element: AXUIElement, _ depth: Int) {
            guard depth <= (args.count > 4 ? Int(args[4])! : 12) else { return }
            let box = frame(element)
            print(String(repeating: "  ", count: depth) + "\(attribute(element, kAXRoleAttribute) as? String ?? "?") \(names(element)) \(Int(box.minX)),\(Int(box.minY)) \(Int(box.width))x\(Int(box.height))")
            children(element).forEach { walk($0, depth + 1) }
        }
        walk(app, 0)
    case "press", "center":
        guard let element = find(args[4], in: app) else { print("not found: \(args[4])"); exit(4) }
        if args[2] == "center" { print(Int(frame(element).midX), Int(frame(element).midY)); break }
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        guard result == .success else { print("press failed: \(result.rawValue)"); exit(5) }
    default: exit(2)
    }
default:
    print("unknown command"); exit(2)
}
