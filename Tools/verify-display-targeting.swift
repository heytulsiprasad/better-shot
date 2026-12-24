#!/usr/bin/env swift
//
// Verifies the assumption BetterShot's multi-display capture rests on:
// `screencapture -D <n>` indexes CGGetActiveDisplayList (1 = main), which is NOT
// the same order as NSScreen.screens. For every connected display it captures via
// the mapped index and asserts the pixel dimensions match that display.
//
// Run: swift Tools/verify-display-targeting.swift
//
import AppKit

// Mirrors ActiveDisplayResolver.screencaptureDisplayIndex(for:) in Sources/BetterShot/ActiveDisplayResolver.swift
func screencaptureIndex(for displayID: CGDirectDisplayID) -> Int? {
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return nil }
    return ids.firstIndex(of: displayID).map { $0 + 1 }
}

func capture(displayIndex: Int, to path: String) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-D", String(displayIndex), "-t", "png", path]
    try? p.run()
    p.waitUntilExit()
    return p.terminationStatus == 0
}

func pixelSize(of path: String) -> (Int, Int)? {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    return (img.width, img.height)
}

let screens = NSScreen.screens
print("Verifying display targeting across \(screens.count) display(s)\n")

var failures = screens.isEmpty ? 1 : 0
var indices: Set<Int> = []
for screen in screens {
    let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    guard let index = screencaptureIndex(for: id), indices.insert(index).inserted else {
        print("FAIL  \(screen.localizedName): no capture index of its own")
        failures += 1
        continue
    }
    let scale = screen.backingScaleFactor
    let expected = (Int(screen.frame.width * scale), Int(screen.frame.height * scale))

    let path = NSTemporaryDirectory() + "verify_display_\(index).png"
    defer { try? FileManager.default.removeItem(atPath: path) }

    guard capture(displayIndex: index, to: path), let actual = pixelSize(of: path) else {
        print("FAIL  \(screen.localizedName): capture with -D \(index) produced no image")
        failures += 1
        continue
    }

    let ok = actual == expected
    if !ok { failures += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(screen.localizedName) (-D \(index)) "
        + "expected \(expected.0)x\(expected.1), got \(actual.0)x\(actual.1)")
}

print("")
if failures == 0 {
    print("All displays captured correctly.")
} else {
    print("\(failures) display(s) captured the wrong screen.")
    exit(1)
}
