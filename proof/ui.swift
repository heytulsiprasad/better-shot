// Drives the real app on a test Mac. Points, origin at the top left of the main display.
//   ui size                                   width height menu-bar-height scale
//   ui key <code> [cmd,shift,opt,ctrl]        one key press (53 Escape, 36 Return, 49 Space, 123-126 arrows)
//   ui modifiers                              the modifier keys that are down now: none, or a number
//   ui type <text>
//   ui hold <code|cmd|shift|opt|ctrl> <ms>    holds one key down; run it in the background while you drag
//   ui move x y | click x y [mods] | double x y | right x y | middle x y
//   ui drag x1 y1 x2 y2 [mods] [ms to wait before letting go]
//   ui scroll dx dy [mods] [events]           pixel scrolling, negative dy scrolls down
//   ui place <app name> x y w h               moves the window in front to that place and prints its frame
//   ui windows [owner]                        on-screen windows: number level x y w h owner | title
//   ui wait <owner> <min w> <min h> [ms] [max w]  waits for a window of that size, prints the milliseconds; fails after 10 s
//   ui gone <owner> <min w> <min h> [ms]      waits until no window of that size is left
//   ui answers <app name>                     fails when the app has not answered for 3 s, which means that it is stuck
//   ui item <app name>                        its icon in the menu bar: x y w h names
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
// Presses the modifiers as real keys and lets them go again. An event without flags of its own takes over the ones that
// are down, so a modifier that stays down would turn the next Escape into Command-Shift-Escape.
func holding(_ flags: CGEventFlags, _ body: () -> Void) {
    let keys: [(code: CGKeyCode, flag: CGEventFlags)] = [(55, .maskCommand), (56, .maskShift), (58, .maskAlternate), (59, .maskControl)]
        .filter { flags.contains($0.1) }
    var held: CGEventFlags = []
    func press(_ code: CGKeyCode, down: Bool) {
        let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        event?.flags = held
        post(event, wait: 20_000)
    }
    for key in keys { held.insert(key.flag); press(key.code, down: true) }
    body()
    for key in keys.reversed() { held.remove(key.flag); press(key.code, down: false) }
}
func mouse(_ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton = .left) -> CGEvent? {
    CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
}
// A slow Mac works through the events long after they were sent.
func arrive(at point: CGPoint) {
    for _ in 0..<60 {
        let now = CGEvent(source: nil)!.location
        if abs(now.x - point.x) < 2, abs(now.y - point.y) < 2 { return }
        usleep(50_000)
    }
}
func glide(to: CGPoint, as type: CGEventType = .mouseMoved, flags: CGEventFlags = []) {
    let from = CGEvent(source: nil)!.location
    for step in 1...30 {
        let t = CGFloat(step) / 30
        post(mouse(type, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)), flags, wait: 14_000)
    }
    arrive(at: to)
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
    // Some elements have no real place, and a number without an end stops the whole program.
    return [point.x, point.y, size.width, size.height].allSatisfy { abs($0) < 100_000 } ? CGRect(origin: point, size: size) : .zero
}
func children(_ element: AXUIElement) -> [AXUIElement] {
    var all = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    // Asking the Apple menu for its entries fills it. Once an app has opened a file it has recent items, whose icons
    // come from the icon service, and that never answers on these machines: the app would hang for ever.
    if let first = all.first, attribute(element, kAXRoleAttribute) as? String == kAXMenuBarRole,
       attribute(first, kAXTitleAttribute) as? String == "Apple" { all.removeFirst() }
    // A menu bar extra is not among the application's children.
    if let extras = attribute(element, "AXExtrasMenuBar") { all.append(extras as! AXUIElement) }
    return all
}
/// Role, names, and children with one request. The app answers each request on its main thread, which takes long there.
func look(at element: AXUIElement) -> (role: String, names: [String], children: [AXUIElement]) {
    let wanted = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute, kAXIdentifierAttribute,
                  kAXRoleAttribute, kAXChildrenAttribute, "AXExtrasMenuBar"] as [String]
    var found: CFArray?
    guard AXUIElementCopyMultipleAttributeValues(element, wanted as CFArray, [], &found) == .success,
          let values = found as? [AnyObject], values.count == wanted.count else { return ("", [], []) }
    let role = values[5] as? String ?? ""
    var all = values[6] as? [AXUIElement] ?? []
    // See `children`.
    if role == kAXMenuBarRole, let first = all.first, attribute(first, kAXTitleAttribute) as? String == "Apple" { all.removeFirst() }
    if CFGetTypeID(values[7]) == AXUIElementGetTypeID() { all.append(values[7] as! AXUIElement) }
    return (role, values[..<5].compactMap { $0 as? String }.filter { !$0.isEmpty }, all)
}
func application(_ name: String) -> AXUIElement {
    guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.lowercased() == name.lowercased() }) else {
        print("no running app named \(name)"); exit(3)
    }
    return AXUIElementCreateApplication(app.processIdentifier)
}
func find(_ name: String, in root: AXUIElement) -> AXUIElement? {
    // Exact names win over partial ones, controls over their labels, and windows over the many entries of the menus.
    var queue = [root], menus: [AXUIElement] = [], label: AXUIElement?, partial: AXUIElement?, seen = 0
    while seen < 20_000 {
        if queue.isEmpty { (queue, menus) = (menus, []) }
        guard !queue.isEmpty else { break }
        let element = queue.removeFirst(), now = look(at: element); seen += 1
        if now.names.contains(name) {
            if now.role != kAXStaticTextRole { return element }
            if label == nil { label = element }
        }
        if partial == nil, now.names.contains(where: { $0.localizedCaseInsensitiveContains(name) }) { partial = element }
        if now.role == kAXMenuBarRole { menus.append(contentsOf: now.children) } else { queue.append(contentsOf: now.children) }
    }
    return label ?? partial
}

func windows(_ owner: String?) -> [(info: [String: Any], bounds: CGRect)] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { window in
        guard owner == nil || (window[kCGWindowOwnerName as String] as? String)?.lowercased() == owner!.lowercased() else { return nil }
        return (window, CGRect(dictionaryRepresentation: window[kCGWindowBounds as String] as! CFDictionary) ?? .zero)
    }
}

switch args.count > 1 ? args[1] : "" {
case "size":
    let screen = NSScreen.main!
    print(Int(screen.frame.width), Int(screen.frame.height), Int(screen.frame.maxY - screen.visibleFrame.maxY), screen.backingScaleFactor)
case "front":
    // The app in front, and the app that gets the keys.
    var focused: CFTypeRef?
    AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &focused)
    var pid: pid_t = 0
    if let focused { AXUIElementGetPid(focused as! AXUIElement, &pid) }
    print("front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none") keys=\(NSRunningApplication(processIdentifier: pid)?.localizedName ?? "none")")
case "key":
    holding(flags(3)) {
        for down in [true, false] { post(CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(Int(args[2])!), keyDown: down), flags(3)) }
    }
case "type":
    for character in args[2] {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
            let units = Array(String(character).utf16)
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            post(event, wait: 25_000)
        }
    }
    usleep(300_000)   // macOS drops what this has not delivered yet when it ends
case "hold":
    let modifiers: [String: (CGKeyCode, CGEventFlags)] = ["cmd": (55, .maskCommand), "shift": (56, .maskShift), "opt": (58, .maskAlternate), "ctrl": (59, .maskControl)]
    let (code, mask) = modifiers[args[2]] ?? (CGKeyCode(Int(args[2])!), [])
    post(CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true), mask, wait: useconds_t(Int(args[3])! * 1_000))
    let release = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
    release?.flags = []
    post(release)
case "modifiers":
    let state = CGEventSource.flagsState(.hidSystemState)
    print(state.isDisjoint(with: [.maskCommand, .maskShift, .maskAlternate, .maskControl]) ? "none" : "\(state.rawValue)")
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
case "place":
    let app = application(args[2])
    guard let window = attribute(app, kAXFocusedWindowAttribute) ?? (attribute(app, kAXWindowsAttribute) as? [AXUIElement])?.first else {
        print("no window"); exit(4)
    }
    var origin = CGPoint(x: number(3), y: number(4)), size = CGSize(width: number(5), height: number(6))
    let position = AXValueCreate(.cgPoint, &origin)!, extent = AXValueCreate(.cgSize, &size)!
    // Twice, because a window that is too large for its present place does not take the whole size at first.
    for _ in 1...2 {
        AXUIElementSetAttributeValue(window as! AXUIElement, kAXPositionAttribute as CFString, position)
        AXUIElementSetAttributeValue(window as! AXUIElement, kAXSizeAttribute as CFString, extent)
    }
    print(frame(window as! AXUIElement))
case "windows":
    for (window, bounds) in windows(args.count > 2 ? args[2] : nil) {
        print(window[kCGWindowNumber as String] ?? 0, window[kCGWindowLayer as String] ?? 0, Int(bounds.minX), Int(bounds.minY), Int(bounds.width), Int(bounds.height),
              window[kCGWindowOwnerName as String] as? String ?? "", "|", window[kCGWindowName as String] as? String ?? "")
    }
case "wait", "gone":
    let start = Date(), limit = args.count > 5 ? Double(args[5])! : 10_000
    let maximum = args.count > 6 ? number(6) : .infinity
    while windows(args[2]).contains(where: { $0.bounds.width >= number(3) && $0.bounds.width <= maximum && $0.bounds.height >= number(4) }) != (args[1] == "wait") {
        if -start.timeIntervalSinceNow * 1_000 > limit { print("not within \(Int(limit))"); exit(6) }
        usleep(15_000)
    }
    print(Int(-start.timeIntervalSinceNow * 1_000))
case "answers":
    let app = application(args[2])
    AXUIElementSetMessagingTimeout(app, 3)
    var role: CFTypeRef?
    exit(AXUIElementCopyAttributeValue(app, kAXRoleAttribute as CFString, &role) == .success ? 0 : 6)
case "item":
    guard let bar = attribute(application(args[2]), "AXExtrasMenuBar"), let item = children(bar as! AXUIElement).first else { exit(4) }
    let place = frame(item)
    print(Int(place.minX), Int(place.minY), Int(place.width), Int(place.height), names(item).joined(separator: " | "))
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
