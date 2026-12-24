import AppKit

/// Only in the proof build. Writes down who has the keyboard while the selector is open.
@MainActor
enum ProofLog {
    private static var opened: TimeInterval?
    private static var last = ""
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    static func start() {
        setvbuf(stdout, nil, _IOLBF, 0)
        let timer = Timer(timeInterval: 0.01, repeats: true) { _ in MainActor.assumeIsolated { look() } }
        RunLoop.main.add(timer, forMode: .common)
        _ = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown]) { event in
            let window = event.window.map { "\(type(of: $0)) \($0.isKeyWindow ? "with" : "without") the key status" } ?? "no window"
            say("\(name(of: event)) reached the app \(Int((now - event.timestamp) * 1_000)) ms after it was sent, for \(window)")
            return event
        }
        _ = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { event in
            say("\(name(of: event)) went to another app, in front is \(front)")
        }
    }

    private static var front: String { NSWorkspace.shared.frontmostApplication?.localizedName ?? "no app" }

    private static func name(of event: NSEvent) -> String {
        switch event.type {
        case .keyDown: "key \(event.keyCode)"
        case .flagsChanged: "modifier \(event.keyCode)"
        default: "click"
        }
    }

    private static func say(_ text: String) {
        print("[proof] \(opened.map { String(format: "%5d ms", Int((now - $0) * 1_000)) } ?? "  closed") \(text)")
    }

    private static func look() {
        let selectors = NSApp.windows.filter { $0.isVisible && $0.level.rawValue == Int(CGWindowLevelForKey(.maximumWindow)) }
        guard let window = selectors.first(where: \.isKeyWindow) ?? selectors.first else {
            if opened != nil { say("the selector is closed") }
            opened = nil
            last = ""
            return
        }
        if opened == nil { opened = now }
        let content = window.contentView
        let view = content as? SelectionView ?? content?.subviews.compactMap { $0 as? SelectionView }.first
        let state = """
            the app is \(NSApp.isActive ? "active" : "not active"), the selector \(window.isKeyWindow ? "has" : "does not have") the key status, \
            key window \(NSApp.keyWindow.map { "\(type(of: $0))" } ?? "none"), first responder \(window.firstResponder.map { "\(type(of: $0))" } ?? "none"), \
            in front is \(front), window \(NSStringFromRect(window.frame)), area \(view?.selection.map(NSStringFromRect) ?? "none")
            """
        guard state != last else { return }
        last = state
        say(state)
    }
}
