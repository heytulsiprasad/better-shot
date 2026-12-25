// What scenario.sh needs besides ui.swift.
//   pictures draw <folder>     draws the pictures into the folder. Nothing in them is real.
//   pictures copy <file> [data] copies the file, as the Finder does, or only its data, as a browser does
//   pictures icon <file>...    asks for the icons of the files, and prints the milliseconds
//   pictures late <folder>     prints what a picture shows after its file was replaced and removed
import AppKit

let args = CommandLine.arguments
switch args[1] {
case "copy":
    let file = URL(fileURLWithPath: args[2]), board = NSPasteboard.general
    board.clearContents()
    let png = try Data(contentsOf: file)
    let written = args.count > 3 ? board.setData(png, forType: .png) : board.writeObjects([file as NSURL])
    // The app asks in the same way.
    let read = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: ["public.image"]])
    print("written: \(written), picture files on it: \(read?.count ?? 0), types: \(board.types?.count ?? 0)")
case "icon":
    let start = Date()
    for file in args.dropFirst(2) { _ = NSWorkspace.shared.icon(forFile: file).tiffRepresentation }
    print(Int(-start.timeIntervalSinceNow * 1_000))
case "late":
    // Does a picture that is decoded late read its file again? Red was there first, blue took its place.
    func fill(_ color: NSColor, _ file: URL) throws {
        let context = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: file)
    }
    func shown(_ image: CGImage) -> String {
        let context = CGContext(data: nil, width: 16, height: 9, bitsPerComponent: 8, bytesPerRow: 64,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 9))
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        return bytes[3] == 0 ? "nothing" : bytes[0] > bytes[2] ? "red" : "blue"
    }
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    for (name, source) in [("from the file", { CGImageSourceCreateWithURL($0 as CFURL, options)! }),
                           ("from memory", { CGImageSourceCreateWithData(try! Data(contentsOf: $0) as CFData, options)! })] as [(String, (URL) -> CGImageSource)] {
        for drawsFirst in [true, false] {
            let file = URL(fileURLWithPath: args[2]).appendingPathComponent("late-\(UUID().uuidString).png")
            let other = file.deletingPathExtension().appendingPathExtension("other.png")
            try fill(.red, file); try fill(.blue, other)
            let image = CGImageSourceCreateImageAtIndex(source(file), 0, options)!
            var steps = drawsFirst ? ["first " + shown(image)] : ["not drawn yet"]
            _ = try FileManager.default.replaceItemAt(file, withItemAt: other)
            steps.append("replaced " + shown(image))
            try FileManager.default.removeItem(at: file)
            steps.append("removed " + shown(image))
            print(name + ": " + steps.joined(separator: ", "))
        }
    }
default: break
}
if args[1] != "draw" { exit(0) }

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ hex: Int, radius: CGFloat = 0) {
    color(hex).setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius).fill()
}
func text(_ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ hex: Int = 0x1B2333, _ weight: NSFont.Weight = .regular) {
    string.draw(at: NSPoint(x: x, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color(hex)])
}
func picture(_ name: String, _ width: Int, _ height: Int, _ draw: () -> Void) {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    draw()
    try! NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: args[2]).appendingPathComponent(name))
}

picture("Report.png", 1600, 1000) {
    box(0, 0, 1600, 1000, 0xF3F5F9)
    text("Weekly Report", 80, 56, 46, 0x1B2333, .bold)
    text("Visitors, orders, and returns", 82, 116, 24, 0x6B7588)
    text("Account 4417 2208 9913", 1150, 84, 28, 0x1B2333, .medium)
    for (index, card) in [("Visitors", "18,240", 0x2F6BFF), ("Orders", "1,312", 0x12A07A), ("Returns", "47", 0xE2632B)].enumerated() {
        let x = 80 + CGFloat(index) * 490
        box(x, 190, 460, 210, 0xFFFFFF, radius: 18)
        box(x + 30, 222, 8, 146, card.2, radius: 4)
        text(card.0, x + 62, 216, 26, 0x6B7588)
        text(card.1, x + 60, 256, 72, 0x1B2333, .bold)
    }
    box(80, 440, 1440, 480, 0xFFFFFF, radius: 18)
    text("Orders by day", 120, 468, 28, 0x1B2333, .semibold)
    for (index, height) in [150, 210, 180, 290, 250, 320, 230, 270, 340, 300, 260, 330, 280, 310].enumerated() {
        box(124 + CGFloat(index) * 97, 880 - CGFloat(height), 58, CGFloat(height), index == 8 ? 0x2F6BFF : 0xBCD0FF, radius: 8)
    }
}

picture("Harbor.png", 1200, 800) {
    NSGradient(colors: [color(0x24346B), color(0xE8705A), color(0xFFD08A)])!.draw(in: NSRect(x: 0, y: 0, width: 1200, height: 520), angle: 90)
    color(0xFFF1C9).setFill(); NSBezierPath(ovalIn: NSRect(x: 780, y: 330, width: 170, height: 170)).fill()
    NSGradient(colors: [color(0xC9606A), color(0x1C2A57)])!.draw(in: NSRect(x: 0, y: 500, width: 1200, height: 300), angle: 90)
    for row in 0..<7 { box(690 + CGFloat(row * 17 % 60), 520 + CGFloat(row) * 34, 340 - CGFloat(row) * 34, 9, 0xFFDFA0, radius: 4) }
    color(0x151D3B).setFill()
    let hills = NSBezierPath()
    hills.move(to: NSPoint(x: 0, y: 505))
    for (x, y) in [(0, 400), (150, 330), (300, 420), (430, 370), (600, 505)] { hills.line(to: NSPoint(x: x, y: y)) }
    hills.fill()
    let boat = NSBezierPath()
    for (index, point) in [(300, 600), (560, 600), (510, 660), (350, 660)].enumerated() {
        let to = NSPoint(x: point.0, y: point.1)
        if index == 0 { boat.move(to: to) } else { boat.line(to: to) }
    }
    boat.fill()
    color(0xFFF7EA).setFill()
    let sail = NSBezierPath()
    sail.move(to: NSPoint(x: 430, y: 420)); sail.line(to: NSPoint(x: 540, y: 585)); sail.line(to: NSPoint(x: 430, y: 585)); sail.fill()
}

picture("Phone.png", 600, 1200) {
    box(0, 0, 600, 1200, 0x141B2D)
    text("Today", 48, 70, 54, 0xFFFFFF, .bold)
    for (index, row) in [("Pack the samples", 0x2F6BFF), ("Call the printer", 0x12A07A), ("Check the stock", 0xE2632B), ("Send the report", 0x9A62F5), ("Plan the week", 0xF0B429)].enumerated() {
        let y = 190 + CGFloat(index) * 180
        box(40, y, 520, 150, 0x202A42, radius: 22)
        box(70, y + 45, 60, 60, row.1, radius: 30)
        text(row.0, 160, y + 38, 32, 0xFFFFFF, .medium)
        text("\(9 + index):30", 160, y + 82, 24, 0x93A0BD)
    }
}

// The content stands far to the right and high.
picture("Uneven.png", 1500, 940) {
    box(0, 0, 1500, 940, 0xE9EEF8)
    box(560, 60, 860, 620, 0xFFFFFF, radius: 24)
    text("New Message", 610, 100, 40, 0x1B2333, .bold)
    for (index, width) in [640, 700, 520, 680, 430].enumerated() { box(612, 190 + CGFloat(index) * 56, CGFloat(width), 18, 0xD5DCEA, radius: 9) }
    box(612, 560, 190, 66, 0x2F6BFF, radius: 16)
    text("Send", 668, 574, 30, 0xFFFFFF, .semibold)
}
