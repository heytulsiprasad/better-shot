// Writes the library of a synthetic 0.3.7 install: originals, saved copies, base images, and history.json.
import AppKit
let library = URL(fileURLWithPath: CommandLine.arguments[1]), saves = URL(fileURLWithPath: CommandLine.arguments[2])
let count = Int(CommandLine.arguments[3])!
let bases = library.appendingPathComponent("bases"), fm = FileManager.default
for folder in [library, saves, bases] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
let hues = 36
var pictures: [Data] = []
for index in 0..<hues {
    let size = NSSize(width: 960, height: 600)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 960, pixelsHigh: 600, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let hue = CGFloat(index) / CGFloat(hues)
    NSGradient(starting: NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1),
               ending: NSColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.7, alpha: 1))!
        .draw(in: NSRect(origin: .zero, size: size), angle: 60)
    NSColor.white.withAlphaComponent(0.92).setFill()
    NSBezierPath(roundedRect: NSRect(x: 120, y: 100, width: 720, height: 400), xRadius: 24, yRadius: 24).fill()
    for line in 0..<5 {
        NSColor(hue: hue, saturation: 0.4, brightness: 0.6, alpha: line == 0 ? 0.9 : 0.35).setFill()
        NSBezierPath(roundedRect: NSRect(x: 170, y: 420 - line * 66, width: line == 0 ? 320 : 620 - (index * 37 + line * 53) % 240, height: 28), xRadius: 14, yRadius: 14).fill()
    }
    NSString(string: "Sample \(index + 1)").draw(at: NSPoint(x: 600, y: 116), withAttributes: [
        .font: NSFont.systemFont(ofSize: 40, weight: .bold), .foregroundColor: NSColor(hue: hue, saturation: 0.8, brightness: 0.5, alpha: 1)])
    pictures.append(rep.representation(using: .png, properties: [:])!)
}
let stamp = DateFormatter(); stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "yyyy-MM-dd 'at' HH-mm-ss"
var records: [[String: Any]] = []
for index in 0..<count {
    let date = Date().addingTimeInterval(-Double(index) * 5_400 - 600), data = pictures[index % hues]
    let original = "bettershot_\(Int(date.timeIntervalSince1970)).png", copy = "BetterShot \(stamp.string(from: date)).png"
    try data.write(to: library.appendingPathComponent(original))
    try data.write(to: saves.appendingPathComponent(copy))
    try data.write(to: bases.appendingPathComponent((copy as NSString).deletingPathExtension + ".base.png"))
    records.append(["id": UUID().uuidString, "createdAt": date.timeIntervalSinceReferenceDate, "filename": original, "pixelWidth": 960,
                    "pixelHeight": 600, "kind": "screenshot", "hasAnnotations": false, "beautifiedPath": saves.appendingPathComponent(copy).path])
}
try JSONSerialization.data(withJSONObject: records).write(to: library.appendingPathComponent("history.json"))
