import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
@testable import BetterShot

/// Drawing tools and their styles.
@MainActor
func checkAnnotationTools(image: CGImage, source: URL, directory: URL) async throws {
    // The tools remember their styles in the settings that all checks share.
    let preset = AnnotationPresetStore.load(), savedColors = AppPreferences.savedColors
    defer {
        AnnotationPresetStore.save(preset)
        AppPreferences.savedColors = savedColors
    }
    AnnotationPresetStore.reset()
    let url = directory.appendingPathComponent("tools.png")
    try TestPage.write(TestPage.picture, to: url)

    try checkOldEdits()
    try checkEveryStyle(pictureURL: url, directory: directory)
    try checkRedactions(pictureURL: url, directory: directory)
    checkTyping()
    checkArrows()
    try checkCounters(pictureURL: url, directory: directory)
    checkHighlighter()
    checkRememberedStyles(pictureURL: url)
    checkSavedColors()
    try snapshotToolOptions(pictureURL: url)
    try await checkTextLines(pictureURL: url)
    precondition(problems.isEmpty, "\n" + problems.joined(separator: "\n"))
    print("PASS drawing tools: old edits, all styles on the canvas and in exports, counters, highlighter, redactions, colors")
}

/// Everything that is wrong, because one run takes a long time.
@MainActor private var problems: [String] = []

@MainActor
private func expect(_ condition: Bool, _ problem: @autoclosure () -> String = "is false", line: Int = #line) {
    if !condition { problems.append("Line \(line): \(problem())") }
}

// MARK: - The page

/// A picture to draw on, and the ways to draw on it.
@MainActor
private enum TestPage {
    static let size = CGSize(width: 1200, height: 900)
    static let lineHeight: CGFloat = 40

    /// Six lines of text on white, and colors from light to dark below them.
    static let picture: CGImage = {
        let context = bitmap(size)
        context.setFillColor(.white)
        context.fill(CGRect(origin: .zero, size: size))
        for column in 0..<12 {
            let part = CGFloat(column) / 11
            context.setFillColor(CGColor(srgbRed: 0.97 - 0.85 * part, green: 0.97 - 0.75 * part, blue: 1 - 0.55 * part, alpha: 1))
            context.fill(CGRect(x: CGFloat(column) * 100, y: 0, width: 100, height: 630))
        }
        drawText(in: context)
        return context.makeImage()!
    }()

    static func drawText(in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for line in 1...6 {
            ("The quick brown fox jumps over the lazy dog and then sleeps for 1234 hours in the sun" as NSString).draw(
                at: NSPoint(x: 20, y: size.height - 14 - CGFloat(line) * lineHeight),
                withAttributes: [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.black]
            )
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    static func bitmap(_ size: CGSize) -> CGContext {
        CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: Int(size.width) * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
    }

    static func resized(_ image: CGImage, by scale: CGFloat) -> CGImage {
        let area = CGRect(x: 0, y: 0, width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let context = bitmap(area.size)
        context.interpolationQuality = .high
        context.draw(image, in: area)
        return context.makeImage()!
    }

    static func write(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    static func export(
        _ shapes: [AnnoShape], bindings: [ArrowBinding] = [], of picture: URL, in directory: URL
    ) throws -> CGImage {
        let url = directory.appendingPathComponent("tools-\(UUID().uuidString).png")
        try AnnotationRenderer.render(
            sourceURL: picture, shapes: shapes, bindings: bindings, destinationURL: url, contentType: .png
        )
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }

    /// What the editor shows: the canvas on a layer of its own, above the picture.
    static func canvas(
        _ shapes: [AnnoShape], bindings: [ArrowBinding] = [], over picture: CGImage, scale: CGFloat = 1
    ) -> CGImage {
        let editor = AnnoEditor()
        editor.replaceDocument(shapes: shapes, bindings: bindings)
        let area = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        let view = AnnoCanvasNSView(frame: area)
        view.configure(editor: editor, sourceImage: picture, imageFrame: area, imageSize: size, spotlightClip: nil)

        let layer = bitmap(area.size)
        layer.translateBy(x: 0, y: area.height)
        layer.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: layer, flipped: true)
        view.draw(area)
        NSGraphicsContext.restoreGraphicsState()

        let screen = bitmap(area.size)
        screen.interpolationQuality = .high
        screen.draw(picture, in: area)
        screen.draw(layer.makeImage()!, in: area)
        return screen.makeImage()!
    }

    /// An editor that shows the page at its own size.
    static func editor(tool: AnnotationTool) -> AnnoEditor {
        let editor = AnnoEditor()
        editor.viewport = AnnoViewport(imageFrame: CGRect(origin: .zero, size: size), imageSize: size)
        editor.tool = tool
        return editor
    }

    static func model(of url: URL, tool: AnnotationTool) -> AnnotationEditorModel {
        let model = AnnotationEditorModel()
        model.load(url: url)
        // Choosing the active tool again would leave it.
        if model.selectedTool != tool { model.selectTool(tool) }
        model.updateViewport(imageFrame: CGRect(origin: .zero, size: size))
        return model
    }
}

/// The colors of a picture in sRGB, row by row from the top.
private struct Pixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    @MainActor
    init(_ image: CGImage) {
        width = image.width
        height = image.height
        let context = TestPage.bitmap(CGSize(width: image.width, height: image.height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        bytes = withExtendedLifetime(context) {
            Array(UnsafeRawBufferPointer(start: context.data!, count: context.bytesPerRow * context.height))
        }
    }

    subscript(x: Int, y: Int) -> [Int] {
        bytes[(y * width + x) * 4..<(y * width + x + 1) * 4].map(Int.init)
    }

    /// How far two pictures are apart in an area: on average over all colors, and the number of pixels
    /// where one can see it.
    func difference(from other: Pixels, in area: CGRect) -> (mean: Double, visible: Int) {
        let places = offsets(in: area)
        var sum = 0, visible = 0
        for place in places {
            let red = abs(Int(bytes[place]) - Int(other.bytes[place]))
            let green = abs(Int(bytes[place + 1]) - Int(other.bytes[place + 1]))
            let blue = abs(Int(bytes[place + 2]) - Int(other.bytes[place + 2]))
            sum += red + green + blue
            if max(red, green, blue) > 10 { visible += 1 }
        }
        return (Double(sum) / Double(max(1, places.count) * 3), visible)
    }

    func colors(in area: CGRect) -> Set<[UInt8]> {
        Set(offsets(in: area).map { Array(bytes[$0..<$0 + 4]) })
    }

    /// The smallest area around everything that is nearly opaque.
    var inkBounds: CGRect {
        var bounds = CGRect.null
        for y in 0..<height {
            let columns = (0..<width).filter { bytes[(y * width + $0) * 4 + 3] > 150 }
            guard let first = columns.first, let last = columns.last else { continue }
            bounds = bounds.union(CGRect(x: first, y: y, width: last - first + 1, height: 1))
        }
        return bounds
    }

    private func offsets(in area: CGRect) -> [Int] {
        let area = area.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !area.isEmpty else { return [] }
        return (Int(area.minY)..<Int(area.maxY)).flatMap { y in
            (Int(area.minX)..<Int(area.maxX)).map { (y * width + $0) * 4 }
        }
    }
}

// MARK: - Objects in every style

/// One object in every style, spread over the page.
@MainActor
private func styledObjects() -> [(name: String, shape: AnnoShape)] {
    let seed = UUID(uuidString: "5B0F2A9E-4C1D-4E7A-9B53-0D6C8A1F2E37")!
    var objects: [(name: String, shape: AnnoShape)] = []
    func add(
        _ name: String, x: Double, y: Double, _ kind: AnnoShapeKind,
        rotation: Double = 0, opacity: Double = 1, shadow: Bool? = nil, mirrored: Bool? = nil
    ) {
        var shape = AnnoShape(id: AnnoShapeID(name), x: x, y: y, rotation: rotation, opacity: opacity, kind: kind)
        shape.shadow = shadow
        shape.mirrored = mirrored
        objects.append((name, shape))
    }

    // On the first three lines of text.
    func stroke(_ points: [Vec], width: Double, color: Int) -> AnnoShapeKind {
        .draw(DrawProps(
            points: points, isComplete: true, swatch: AnnotationSwatch.markers[color], strokeWidth: width, marker: true
        ))
    }
    add("straight highlight", x: 40, y: 38, stroke([Vec(0, 0), Vec(420, 0)], width: 36, color: 0))
    add("freehand highlight", x: 560, y: 62, stroke(
        (0...24).map { Vec(Double($0) * 16, sin(Double($0) / 2) * 10, 0.5) }, width: 30, color: 1
    ))
    add("crossing highlight", x: 300, y: 24, stroke([Vec(0, 0), Vec(60, 100)], width: 40, color: 3), opacity: 0.6)

    // On the other three.
    func redaction(
        _ kind: RedactionKind, seed: UUID? = nil, swatch: AnnotationSwatch? = nil, width: Double = 132, height: Double = 96
    ) -> AnnoShapeKind {
        .redaction(RedactionProps(kind: kind, w: width, h: height, seed: seed, swatch: swatch))
    }
    add("smooth blur", x: 20, y: 152, redaction(.blur))
    add("scrambled blur", x: 166, y: 152, redaction(.blur, seed: seed))
    add("plain blocks", x: 312, y: 152, redaction(.pixelate))
    add("random blocks", x: 458, y: 152, redaction(.pixelate, seed: seed))
    add("black out", x: 604, y: 152, redaction(.blackout))
    add("red black out", x: 750, y: 152, redaction(.blackout, swatch: .red))
    add("turned random blocks", x: 910, y: 160, redaction(.pixelate, seed: seed, height: 60), rotation: 0.15)
    add("scrambled blur at the edge", x: 1050, y: 650, redaction(.blur, seed: seed, width: 200))

    func arrow(to end: Vec? = nil, _ change: (inout ArrowProps) -> Void = { _ in }) -> AnnoShapeKind {
        var props = ArrowProps()
        props.end = end ?? Vec(110, -80)
        props.strokeWidth = 7
        change(&props)
        return .arrow(props)
    }
    add("standard arrow", x: 24, y: 386, arrow())
    add("curved arrow", x: 172, y: 386, arrow { $0.setStyle(.curved) })
    add("double arrow", x: 320, y: 386, arrow { $0.setStyle(.double) })
    add("tapered arrow", x: 468, y: 386, arrow { $0.setStyle(.tapered) })
    add("bent tapered arrow", x: 616, y: 386, arrow {
        $0.setStyle(.curved)
        $0.setStyle(.tapered)
    }, shadow: true)
    add("dashed arrow", x: 764, y: 386, arrow {
        $0.setStyle(.curved)
        $0.dash = .dashed
    }, shadow: true)
    add("dotted line", x: 912, y: 386, arrow {
        $0.arrowheadEnd = .none
        $0.dash = .dotted
    })
    add("hand-drawn arrow", x: 1060, y: 386, arrow { $0.dash = .draw }, opacity: 0.5)
    for (index, head) in Arrowhead.allCases.dropFirst().enumerated() {
        add("arrow with \(head.rawValue) heads", x: 24 + Double(index) * 168, y: 430, arrow(to: Vec(120, 0)) {
            $0.arrowheadStart = head
            $0.arrowheadEnd = head
        })
    }

    func text(
        _ string: String, _ style: AnnoTextStyle, _ swatch: AnnotationSwatch, _ change: (inout TextProps) -> Void = { _ in }
    ) -> AnnoShapeKind {
        var props = TextProps()
        props.text = string
        props.swatch = swatch
        props.fontSize = 36
        props.style = style == .plain ? nil : style
        change(&props)
        return .text(props)
    }
    let swatches: [AnnotationSwatch] = [.red, .yellow, .blue, .green, .red, .white, .black]
    for (index, style) in AnnoTextStyle.allCases.enumerated() {
        add("\(style.title) text", x: 24 + Double(index % 4) * 296, y: 470 + Double(index / 4) * 70,
            text(style.title, style, swatches[index]))
    }
    add("wrapped text", x: 912, y: 540, text("Wraps inside of its box", .roundedBox, .yellow) {
        $0.autoSize = false
        $0.w = 250
        $0.align = .middle
    })
    add("turned text", x: 40, y: 690, text("Turned", .outlinedBox, .purple), rotation: -0.12, opacity: 0.7, shadow: true)
    add("mirrored text", x: 480, y: 640, text("Mirrored", .outline, .yellow), mirrored: true)
    add("two lines of text", x: 600, y: 625, text("Two\nlines of it", .box, .orange) { $0.align = .end })

    func counter(
        _ value: Int, _ swatch: AnnotationSwatch, _ style: CounterStyle? = nil, letters: Bool? = nil, tail: Vec? = nil
    ) -> AnnoShapeKind {
        .numbered(NumberedProps(value: value, diameter: 64, swatch: swatch, style: style, usesLetters: letters, tail: tail))
    }
    add("filled counter", x: 30, y: 780, counter(1, .red))
    add("outline counter", x: 130, y: 780, counter(12, .blue, .outline))
    add("counter with a pointer", x: 230, y: 770, counter(3, .green, .pointer), shadow: true)
    add("counter with letters", x: 330, y: 780, counter(28, .purple, letters: true))
    add("counter with a long pointer", x: 430, y: 800, counter(3, .yellow, .pointer, letters: true, tail: Vec(1.6, -0.9)))
    add("faint counter", x: 590, y: 780, counter(4, .black), opacity: 0.4)

    add("rectangle", x: 690, y: 780, .geo(GeoProps(w: 100, h: 64)), shadow: true)
    add("filled rectangle", x: 820, y: 780, .geo(GeoProps(w: 100, h: 64, swatch: .green, fill: .solid)), opacity: 0.5)
    add("ellipse", x: 950, y: 780, .geo(GeoProps(geo: .ellipse, w: 100, h: 64, swatch: .yellow, fill: .solid)),
        opacity: 0.6, shadow: true)
    add("freehand", x: 1080, y: 810, .draw(DrawProps(
        points: (0...20).map { Vec(Double($0) * 5, sin(Double($0) / 2) * 24, 0.5) }, isComplete: true
    )), shadow: true)
    return objects
}

/// The canvas, the export and the low-resolution preview have to show the same thing.
@MainActor
private func checkEveryStyle(pictureURL: URL, directory: URL) throws {
    let objects = styledObjects(), shapes = objects.map(\.shape)
    let reopened = try JSONDecoder().decode([AnnoShape].self, from: JSONEncoder().encode(shapes))
    expect(reopened == shapes, "Every style must survive saving and opening")

    let exported = try TestPage.export(shapes, of: pictureURL, in: directory)
    let canvas = TestPage.canvas(shapes, over: TestPage.picture)
    try TestPage.write(exported, to: snapshotURL("annotation-styles-export"))
    try TestPage.write(canvas, to: snapshotURL("annotation-styles-canvas"))

    let small = Pixels(TestPage.canvas(shapes, over: TestPage.resized(TestPage.picture, by: 0.5), scale: 0.5))
    let smallExport = Pixels(TestPage.resized(exported, by: 0.5))
    let large = Pixels(TestPage.canvas(shapes, over: TestPage.picture, scale: 1.5))
    let largeExport = Pixels(TestPage.resized(exported, by: 1.5))
    let before = Pixels(TestPage.picture), after = Pixels(exported), onCanvas = Pixels(canvas)

    let document = AnnoDocument()
    document.restore(AnnoDocument.Snapshot(shapes: shapes, bindings: []))
    for (name, shape) in objects {
        let area = document.pageBounds(shape.id)!.cgRect.insetBy(dx: -20, dy: -20)
        expect(after.difference(from: before, in: area).visible > 100, "\(name): nothing is drawn")
        let full = onCanvas.difference(from: after, in: area)
        expect(full.visible < 20, "\(name): \(full.visible) pixels differ between canvas and export, \(full.mean) on average")

        let preview = small.difference(from: smallExport, in: area.applying(CGAffineTransform(scaleX: 0.5, y: 0.5))).mean
        expect(preview < 5, "\(name): the low-resolution preview is off by \(preview) on average")
        if shape.redactionProps?.seed != nil {
            let zoomed = large.difference(from: largeExport, in: area.applying(CGAffineTransform(scaleX: 1.5, y: 1.5))).mean
            expect(zoomed < 5, "\(name): the zoomed canvas is off by \(zoomed) on average")
        }
    }

    // An arrow that holds on to an object, and one that starts on it.
    let editor = TestPage.editor(tool: .filledRectangle)
    drag(editor, through: [Vec(100, 500), Vec(260, 620)])
    editor.tool = .arrow
    for style in [ArrowStyle.tapered, .curved] {
        editor.options.arrow.style = style
        drag(editor, through: [Vec(180, 560), Vec(600, 700)])
    }
    expect(editor.document.bindings.count == 2, "Both arrows must hold on to the rectangle")
    let bindings = editor.document.bindings
    let bound = Pixels(try TestPage.export(editor.shapes, bindings: bindings, of: pictureURL, in: directory))
        .difference(from: Pixels(TestPage.canvas(editor.shapes, bindings: bindings, over: TestPage.picture)),
                    in: CGRect(origin: .zero, size: TestPage.size))
    expect(bound.visible < 20, "Bound arrows: \(bound.visible) pixels differ between canvas and export")
}

/// Drags the pointer, in page units.
@MainActor
private func drag(_ editor: AnnoEditor, through points: [Vec], shift: Bool = false, command: Bool = false) {
    func pointer(_ point: Vec) -> PointerInfo {
        PointerInfo(screenPoint: editor.pageToScreen(point), pagePoint: point, shift: shift, command: command)
    }
    editor.pointerDown(pointer(points[0]))
    for point in points.dropFirst() { editor.pointerMove(pointer(point)) }
    editor.pointerUp(pointer(points[points.count - 1]))
}

// MARK: - Redactions

/// What the safe redactions leave of the picture under them.
@MainActor
private func checkRedactions(pictureURL: URL, directory: URL) throws {
    let area = CGRect(x: 100, y: 60, width: 200, height: 96)
    let seed = UUID(uuidString: "5B0F2A9E-4C1D-4E7A-9B53-0D6C8A1F2E37")!
    let random = RedactionProps(kind: .pixelate, seed: seed)
    func shape(_ props: RedactionProps) -> AnnoShape {
        var props = props
        props.w = Double(area.width)
        props.h = Double(area.height)
        return AnnoShape(id: AnnoShapeID("one"), x: Double(area.minX), y: Double(area.minY), kind: .redaction(props))
    }
    func redacted(_ props: RedactionProps, of url: URL = pictureURL) throws -> Pixels {
        Pixels(try TestPage.export([shape(props)], of: url, in: directory))
    }

    let plain = try redacted(RedactionProps(kind: .pixelate)), blocks = try redacted(random)
    expect(blocks.difference(from: plain, in: area).mean > 8, "Random blocks must not keep the averages of the picture")
    expect(blocks.colors(in: area).count <= 8, "Random blocks show \(blocks.colors(in: area).count) colors")
    let smooth = try redacted(RedactionProps(kind: .blur)), scrambled = try redacted(RedactionProps(kind: .blur, seed: seed))
    expect(scrambled.difference(from: smooth, in: area).mean > 5, "A scrambled blur must not keep the averages of the picture")

    // Two exports with the same noise would cancel it, so every change of the object gives other noise.
    for (name, change) in [
        ("moved", { $0.x += 1 }), ("turned", { $0.rotation = 0.005 }), ("copied", { $0.id = AnnoShapeID("two") }),
        ("resized", {
            guard case var .redaction(props) = $0.kind else { return }
            props.w += 1
            $0.kind = .redaction(props)
        }),
        ("stronger", {
            guard case var .redaction(props) = $0.kind else { return }
            props.density += 0.01
            $0.kind = .redaction(props)
        }),
    ] as [(String, (inout AnnoShape) -> Void)] {
        var changed = shape(random)
        change(&changed)
        let other = Pixels(try TestPage.export([changed], of: pictureURL, in: directory))
        let mean = other.difference(from: blocks, in: area.insetBy(dx: 4, dy: 4)).mean
        expect(mean > 4, "A \(name) redaction keeps its noise: \(mean)")
    }

    // A redaction over others works on what they leave, on the canvas as in the export.
    func redaction(_ kind: RedactionKind, _ area: CGRect, seed: UUID? = nil, rotation: Double = 0) -> AnnoShape {
        AnnoShape(x: Double(area.minX), y: Double(area.minY), rotation: rotation, kind: .redaction(RedactionProps(
            kind: kind, w: Double(area.width), h: Double(area.height), seed: seed
        )))
    }
    let mixed = [
        redaction(.blackout, CGRect(x: 120, y: 60, width: 160, height: 60), rotation: 0.1),
        redaction(.blur, CGRect(x: 100, y: 40, width: 300, height: 70)),
        redaction(.pixelate, CGRect(x: 200, y: 50, width: 300, height: 90), seed: UUID()),
    ]
    // The work must not double with every redaction, or this pile never ends.
    let pile = (0..<30).map {
        redaction(.pixelate, CGRect(x: 100 + CGFloat($0) * 4, y: 40, width: 200, height: 90), seed: UUID())
    }
    for (name, stack) in [("Three redactions", mixed), ("A pile of redactions", pile)] {
        let stacked = Pixels(try TestPage.export(stack, of: pictureURL, in: directory)).difference(
            from: Pixels(TestPage.canvas(stack, over: TestPage.picture)), in: CGRect(x: 80, y: 20, width: 440, height: 160)
        )
        expect(stacked.visible < 20, "\(name): \(stacked.visible) pixels differ, \(stacked.mean) on average")
    }

    // The text of a transparent picture must not stay in its transparency.
    let context = TestPage.bitmap(TestPage.size)
    TestPage.drawText(in: context)
    let transparentURL = directory.appendingPathComponent("tools-transparent.png")
    try TestPage.write(context.makeImage()!, to: transparentURL)
    let transparent = try redacted(random, of: transparentURL)
    expect(transparent.colors(in: area).count <= 8, "Random blocks must replace transparent pixels too")

    // A gray picture has no colors to work with, but it must not end as a black area.
    let gray = CGContext(
        data: nil, width: Int(TestPage.size.width), height: Int(TestPage.size.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!, bitmapInfo: CGImageAlphaInfo.none.rawValue
    )!
    gray.draw(TestPage.picture, in: CGRect(origin: .zero, size: TestPage.size))
    let grayColors = Pixels(TestPage.canvas([shape(random)], over: gray.makeImage()!)).colors(in: area)
    expect(grayColors.count <= 8 && !grayColors.contains([0, 0, 0, 255]), "Random blocks of a gray picture: \(grayColors)")

    let translucent = AnnotationSwatch.custom(from: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.2))
    for (swatch, color) in [(nil, [5, 5, 6, 255]), (translucent, [255, 0, 0, 255])] as [(AnnotationSwatch?, [Int])] {
        let covered = try redacted(RedactionProps(kind: .blackout, swatch: swatch))
        let isColor = zip(covered[150, 100], color).allSatisfy { abs($0 - $1) <= 1 }
        expect(isColor && covered.colors(in: area).count == 1, "Black out must be one solid color, got \(covered[150, 100])")
    }
}

// MARK: - Text

/// The text view has to show the letters where the canvas draws them afterwards.
@MainActor
private func checkTyping() {
    for zoom in [1, 1.6] as [CGFloat] {
        for align in TextAlign.allCases {
            for wraps in [false, true] {
                var plainOffset = CGVector.zero
                for style in AnnoTextStyle.allCases {
                    var props = TextProps()
                    props.text = "Type a few words\nhere"
                    props.fontSize = 40
                    props.swatch = .blue
                    props.align = align
                    props.style = style == .plain ? nil : style
                    if wraps {
                        props.autoSize = false
                        props.w = 240
                    }
                    let shape = AnnoShape(x: 40, y: 30, kind: .text(props))
                    let drawn = letters(of: shape).applying(CGAffineTransform(scaleX: zoom, y: zoom))
                    let typed = typedLetters(of: shape, zoom: zoom)
                    let offset = CGVector(dx: typed.midX - drawn.midX, dy: typed.midY - drawn.midY)
                    if style == .plain { plainOffset = offset }
                    let name = "\(style.title), \(align.rawValue)\(wraps ? ", wrapped" : ""), zoom \(zoom)"
                    expect(abs(typed.width - drawn.width) < 4 && abs(typed.height - drawn.height) < 4,
                           "\(name): typed letters take \(typed.size), drawn ones \(drawn.size)")
                    expect(abs(offset.dx) < 4 && abs(offset.dy) < 4, "\(name): the letters jump by \(offset) after typing")
                    expect(abs(offset.dx - plainOffset.dx) < 1.5 && abs(offset.dy - plainOffset.dy) < 1.5,
                           "\(name): the letters jump by \(offset), those of plain text by \(plainOffset)")
                }
            }
        }
    }

    for swatch in AnnotationSwatch.allCases + AnnotationSwatch.markers {
        let box = TextProps(text: "A", swatch: swatch, style: .box)
        let ratio = contrast(box.textColor, swatch.nsColor)
        expect(ratio >= 3, "Text on a \(swatch.title) box has a contrast of \(ratio)")
    }

    func width(_ text: String) -> CGFloat { TextMeasure.measure(TextProps(text: text, style: .typewriter)).width }
    expect(width("iiiiiiii") == width("MMMMMMMM"), "All letters of a typewriter are equally wide")
}

/// The area of the letters as the canvas and the export draw them, in page units.
@MainActor
private func letters(of shape: AnnoShape) -> CGRect {
    let document = AnnoDocument()
    document.add(shape)
    guard case let .glyphs(path)? = document.renderElements(shape.id).last?.content else { return .null }
    var transform = shape.pageTransform.cgAffineTransform
    return path.copy(using: &transform)?.boundingBoxOfPath ?? .null
}

/// The same area in the text view that is there while one types.
@MainActor
private func typedLetters(of shape: AnnoShape, zoom: CGFloat) -> CGRect {
    let editor = AnnoEditor()
    editor.replaceDocument(shapes: [shape])
    let frame = CGRect(x: 0, y: 0, width: TestPage.size.width * zoom, height: TestPage.size.height * zoom)
    let view = AnnoCanvasNSView(frame: frame)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = view
    defer {
        window.contentView = nil
        window.close()
    }
    view.configure(editor: editor, sourceImage: nil, imageFrame: frame, imageSize: TestPage.size, spotlightClip: nil)
    editor.startEditingText(shape.id)
    guard let textView = view.subviews.first as? AnnoTextEditorOverlay,
          let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(textView.bounds.width.rounded(.up)),
            pixelsHigh: Int(textView.bounds.height.rounded(.up)), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
          ) else { return .null }
    memset(bitmap.bitmapData!, 0, bitmap.bytesPerRow * bitmap.pixelsHigh)
    textView.cacheDisplay(in: CGRect(origin: .zero, size: bitmap.size), to: bitmap)
    return Pixels(bitmap.cgImage!).inkBounds.offsetBy(dx: textView.frame.minX, dy: textView.frame.minY)
}

private func contrast(_ first: NSColor, _ second: NSColor) -> Double {
    func luminance(_ color: NSColor) -> Double {
        let color = color.usingColorSpace(.sRGB)!
        func linear(_ value: CGFloat) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
    }
    let values = [luminance(first), luminance(second)].sorted()
    return (values[1] + 0.05) / (values[0] + 0.05)
}

// MARK: - Arrows

@MainActor
private func checkArrows() {
    let editor = TestPage.editor(tool: .arrow)
    func drawn(_ style: ArrowStyle) -> ArrowProps {
        editor.options.arrow.style = style
        drag(editor, through: [Vec(200, 500), Vec(230, 495), Vec(500, 400)])
        return editor.selectedShapes.first?.arrowProps ?? ArrowProps(end: Vec(0, 0))
    }
    expect(drawn(.standard).look == ArrowLook(), "The standard arrow is the one from before")
    let curved = drawn(.curved)
    expect(abs(curved.bend) > 40 && curved.look.style == .curved, "A curved arrow starts with a visible bend, got \(curved.bend)")
    let double = drawn(.double)
    expect(double.arrowheadStart == .arrow && double.arrowheadEnd == .arrow && double.bend == 0, "A double arrow has two heads")
    let tapered = drawn(.tapered)
    let elements = editor.selectedIds.first.map { editor.document.renderElements($0) } ?? []
    expect(tapered.look.style == .tapered && elements.count == 1 && elements[0].fill != nil, "A tapered arrow is one filled outline")

    let along = Vec(300, -100).uni
    let barb = Vec.add(Vec.sub(Vec(500, 400), Vec.mul(along, 26)), Vec.mul(along.per, 11))
    expect(editor.hitShape(at: barb)?.id == editor.selectedIds.first, "A click on the wide head of a tapered arrow reaches it")

    // A style changes what is there, but keeps a bend that somebody made by hand.
    var arrow = curved
    arrow.setStyle(.double)
    expect(arrow.bend == curved.bend && arrow.look.style == .double, "Two heads work with a bend")
    arrow.setStyle(.tapered)
    expect(arrow.bend == curved.bend && arrow.arrowheadStart == .none, "A tapered body works with a bend, but has one head")
    arrow.setStyle(.standard)
    expect(arrow.bend == 0 && arrow.look == ArrowLook(), "The standard arrow is straight")

    editor.options.arrow = ArrowLook(start: .dot, dash: .dashed, isCurved: true)
    editor.tool = .line
    drag(editor, through: [Vec(200, 700), Vec(500, 700)])
    let line = editor.selectedShapes.first
    expect(line?.tool == .line && line?.arrowProps?.dash == .dashed && line?.arrowProps?.bend == 0,
           "A line takes the dashes, but no heads and no bend")
}

// MARK: - Counters

@MainActor
private func checkCounters(pictureURL: URL, directory: URL) throws {
    let editor = TestPage.editor(tool: .numberedCircle)
    var x = 60.0
    func click() -> String? {
        x += 80
        drag(editor, through: [Vec(x, 300)])
        return editor.selectedShapes.first?.numberedProps?.label
    }
    var values: [Int] { editor.shapes.compactMap { $0.numberedProps?.value } }

    expect(click() == "1", "Counters start at 1")
    editor.undo()
    editor.options.counterStart = 0
    expect([click(), click(), click(), click()] == ["0", "1", "2", "3"], "Counters can start at 0, got \(values)")
    editor.selectedIds = [editor.shapes[1].id]
    editor.deleteSelected()
    expect(values == [0, 2, 3], "Deleting a counter leaves the others alone, got \(values)")
    editor.renumberCounters()
    expect(values == [0, 1, 2], "Renumbering closes the gap, got \(values)")
    editor.undo()
    expect(values == [0, 2, 3], "Renumbering is one step to undo, got \(values)")

    editor.options.counterUsesLetters = true
    expect([click(), click()] == ["A", "B"], "Letters are a sequence of their own")
    editor.options.counterUsesLetters = false
    editor.options.counterContinues = false
    editor.options.counterStart = 7
    editor.counterSeries = []
    expect([click(), click()] == ["7", "8"], "A new series starts at its own number")
    editor.options.counterContinues = true
    expect(click() == "9", "The next counter follows the highest one")

    editor.options.counterStyle = .pointer
    expect(click() != nil)
    let tip = editor.pointerTip ?? Vec(0, 0)
    expect(Vec.dist(tip, Vec(x, 300)) < 0.01, "The pointer ends where the click was, got \(tip)")
    expect(editor.handle(at: editor.pageToScreen(tip)) == .pointerTip, "The end of the pointer is a handle")
    editor.tool = .select
    let pointer = editor.shapes[editor.shapes.count - 1].id
    editor.selectedIds = [pointer]
    drag(editor, through: [tip, Vec(tip.x + 90, tip.y + 40)])
    expect(Vec.dist(editor.pointerTip ?? Vec(0, 0), Vec(tip.x + 90, tip.y + 40)) < 0.01, "The pointer follows its handle")

    // An object that is drawn later still lies under a counter.
    let first = editor.shapes[0]
    editor.tool = .filledRectangle
    editor.currentSwatch = .green
    drag(editor, through: [Vec(20, 250), Vec(1100, 420)])
    let place = Vec(first.x + 8, first.y + 23)
    let color = Pixels(try TestPage.export(editor.shapes, of: pictureURL, in: directory))[Int(place.x), Int(place.y)]
    expect(color[0] > 200 && color[1] < 90, "Counters lie above other objects, got \(color) instead of red")
    expect(editor.hitShape(at: place)?.id == first.id, "A click on a counter reaches it through the object above")
}

// MARK: - Highlighter

@MainActor
private func checkHighlighter() {
    let editor = TestPage.editor(tool: .highlighter)
    let words = [100.0, 200, 300, 400].map { CGRect(x: $0, y: 200, width: 80, height: 30) }
    editor.textLines = [HighlighterSnap.Line(bounds: CGRect(x: 100, y: 200, width: 380, height: 30), words: words)]
    let trail = [Vec(230, 210), Vec(300, 240), Vec(330, 205)]
    func stroke(_ points: [Vec], shift: Bool = false, command: Bool = false) -> AnnoShape? {
        let count = editor.shapes.count
        drag(editor, through: points, shift: shift, command: command)
        return editor.shapes.count > count ? editor.shapes.last : nil
    }

    let snapped = stroke(trail)
    expect(snapped?.x == 200 && snapped?.y == 215 && snapped?.strokeWidth == 30
           && snapped?.drawProps?.points.map(\.x) == [0, 180], "On text, a stroke runs from word to word, got \(String(describing: snapped))")
    expect(snapped?.tool == .highlighter && snapped?.swatch == AnnotationSwatch.markers[0], "The first color is yellow")
    let backwards = stroke(trail.reversed())
    expect(backwards?.x == 200 && backwards?.drawProps?.points.last?.x == 180, "The direction makes no difference")

    let width = editor.pageStrokeWidth(editor.options.markerWidth)
    let free = stroke(trail, command: true)
    expect(free?.drawProps?.points.count == 3 && free?.strokeWidth == width, "⌘ draws freehand on text too")
    let straight = stroke([Vec(230, 210), Vec(300, 240), Vec(430, 215)], shift: true)
    expect(straight?.drawProps?.points.count == 2 && abs(straight?.drawProps?.points.last?.y ?? 9) < 0.01,
           "⇧ draws a straight line")
    let besideText = stroke([Vec(100, 500), Vec(150, 520), Vec(200, 500)])
    expect(besideText?.drawProps?.points.count == 3 && besideText?.strokeWidth == width, "Beside text, a stroke is freehand")
    expect(stroke([Vec(700, 500)]) == nil, "A click beside text marks nothing")
    expect(stroke([Vec(330, 210)])?.drawProps?.points.last?.x == 80, "A click on a word marks the word")
}

/// The way from a picture's file to a stroke that covers its text.
@MainActor
private func checkTextLines(pictureURL: URL) async throws {
    let model = TestPage.model(of: pictureURL, tool: .highlighter)
    defer { model.releaseEditorResources() }
    let start = Date()
    while model.engine.textLines.isEmpty, Date().timeIntervalSince(start) < 120 {
        try await Task.sleep(for: .milliseconds(100))
    }
    print("Text lines found after \(Date().timeIntervalSince(start)) s")
    guard model.engine.textLines.count == 6 else {
        return expect(false, "The picture has 6 lines of text, found \(model.engine.textLines.count)")
    }
    let frame = CGRect(origin: .zero, size: TestPage.size)
    model.beginInteraction(at: CGPoint(x: 120, y: 80), imageFrame: frame, boundaryFrame: frame)
    model.updateInteraction(to: CGPoint(x: 300, y: 95), imageFrame: frame, boundaryFrame: frame)
    model.endInteraction(at: CGPoint(x: 400, y: 90), imageFrame: frame, boundaryFrame: frame)
    let stroke = model.shapes.last
    let points = stroke?.drawProps?.points ?? []
    expect(points.count == 2 && abs((stroke?.y ?? 0) - 80) < 12 && (18...48).contains(stroke?.strokeWidth ?? 0),
           "A stroke on the second line covers that line, got \(String(describing: stroke))")
}

// MARK: - Styles of the inspector

@MainActor
private func checkRememberedStyles(pictureURL: URL) {
    let model = TestPage.model(of: pictureURL, tool: .arrow)
    let frame = CGRect(origin: .zero, size: TestPage.size)
    defer { model.releaseEditorResources() }
    func draw(from start: CGPoint, to end: CGPoint) -> AnnoShape? {
        model.beginInteraction(at: start, imageFrame: frame, boundaryFrame: frame)
        model.updateInteraction(to: end, imageFrame: frame, boundaryFrame: frame)
        model.endInteraction(at: end, imageFrame: frame, boundaryFrame: frame)
        return model.engine.selectedShapes.first
    }
    func selected() -> AnnoShape? { model.engine.selectedShapes.first }

    expect(model.toolOptions == AnnotationToolOptions(), "Without a stored preset, everything looks as before")
    let arrow = draw(from: CGPoint(x: 100, y: 500), to: CGPoint(x: 400, y: 450))
    expect(arrow?.opacity == 1 && arrow?.shadow == nil, "A new object is opaque and has no shadow")

    // A drag of a slider is one step to undo, and so is a click.
    model.beginStyleDrag()
    for opacity in [0.8, 0.6, 0.4] { model.setOpacity(opacity) }
    expect(selected()?.opacity == 0.4 && model.inspectedOptions.opacity == 0.4)
    model.undo()
    expect(selected()?.opacity == 1, "A slider's drag is one step to undo")
    model.setShadow(true)
    model.setArrowStyle(.double)
    model.setDash(.dotted)
    expect(selected()?.shadow == true && selected()?.arrowProps?.look == ArrowLook(start: .arrow, dash: .dotted))
    let next = draw(from: CGPoint(x: 100, y: 600), to: CGPoint(x: 400, y: 550))
    expect(next?.opacity == 0.4 && next?.shadow == true && next?.arrowProps?.look == ArrowLook(start: .arrow, dash: .dotted),
           "The next object gets the same style")

    // Colors of their own for the highlighter and the black out.
    let color = model.selectedSwatch
    model.selectTool(.blackout)
    model.setSwatch(.blue)
    model.selectTool(.highlighter)
    expect(model.inspectedSwatch == AnnotationSwatch.markers[0])
    model.setSwatch(AnnotationSwatch.markers[2])
    model.setMarkerWidth(22)
    expect(model.selectedSwatch == color, "The other tools keep their color")

    // An old redaction shows what it is, but must not make new ones less safe.
    let old = AnnoShape(x: 700, y: 500, kind: .redaction(RedactionProps(kind: .pixelate)))
    model.engine.document.add(old)
    model.selectTool(.select)
    _ = draw(from: CGPoint(x: 740, y: 540), to: CGPoint(x: 740, y: 540))
    expect(selected()?.id == old.id && !model.inspectedOptions.isPixelateRandom && model.toolOptions.isPixelateRandom,
           "Selecting an old redaction")
    model.setRandomBlocks(true, for: .pixelate)
    expect(selected()?.redactionProps?.seed != nil, "An old redaction can get random blocks")
    model.selectTool(.blur)
    model.setRandomBlocks(true, for: .blur)
    expect(draw(from: CGPoint(x: 700, y: 700), to: CGPoint(x: 800, y: 760))?.redactionProps?.seed != nil, "A scrambled blur")

    // The letters stay where they are when a box appears around them.
    for wraps in [false, true] {
        var props = TextProps(text: "Letters stay in place", swatch: .blue, fontSize: 40, align: .middle)
        props.autoSize = !wraps
        props.w = 230
        let text = AnnoShape(x: 300, y: 300, rotation: 0.3, kind: .text(props))
        model.engine.document.add(text)
        model.engine.selectedIds = [text.id]
        for style in [AnnoTextStyle.box, .outline, .outlinedBox, .shadow, .plain] {
            model.setTextStyle(style)
            let before = letters(of: text), after = selected().map(letters) ?? .null
            expect(abs(before.minX - after.minX) < 0.01 && abs(before.maxX - after.maxX) < 0.01
                   && abs(before.minY - after.minY) < 0.01 && abs(before.maxY - after.maxY) < 0.01,
                   "\(style.title)\(wraps ? ", wrapped" : ""): the letters moved from \(before) to \(after)")
        }
    }

    // The next editor starts with all of it.
    let remembered = model.toolOptions
    let reopened = TestPage.model(of: pictureURL, tool: .select)
    defer { reopened.releaseEditorResources() }
    expect(reopened.toolOptions == remembered && remembered.markerWidth == 22 && remembered.isBlurRandom
           && remembered.blackoutSwatch == .blue && remembered.markerSwatch == AnnotationSwatch.markers[2],
           "The styles of the tools are remembered, got \(reopened.toolOptions)")
}

@MainActor
private func checkSavedColors() {
    AppPreferences.savedColors = []
    let colors = (0..<20).map { AnnotationSwatch.custom(from: NSColor(srgbRed: CGFloat($0) / 20, green: 0.5, blue: 0.2, alpha: 1)) }
    for color in colors { AppPreferences.saveColor(color) }
    expect(AppPreferences.savedColors == Array(colors.prefix(16)), "At most 16 colors are kept, got \(AppPreferences.savedColors.count)")
    expect(!AppPreferences.canSaveColor(colors[19], to: AppPreferences.savedColors))
    AppPreferences.removeSavedColor(colors[3])
    AppPreferences.saveColor(colors[0])
    expect(AppPreferences.savedColors.count == 15 && !AppPreferences.savedColors.contains(colors[3]), "No color is saved twice")
    expect(AppPreferences.savedColors(in: Data("[{}]".utf8)).isEmpty, "Unreadable colors count as none")
    expect(colors[0].accessibilityTitle != "Custom" && !colors[0].accessibilityTitle.isEmpty, "VoiceOver names a custom color")
    expect(AnnotationSwatch.red.accessibilityTitle == "Red")

    let ids: [ShortcutService.Action: UInt32] = [.imageHighlighter: 114, .imageBlackout: 115, .imageRenumberCounters: 138]
    expect(ids.allSatisfy { $0.key.rawValue == $0.value }, "Shortcut ids are saved on disk")
}

// MARK: - Snapshots

@MainActor
private func snapshotToolOptions(pictureURL: URL) throws {
    AppPreferences.savedColors = [.turquoise, .custom(from: NSColor(srgbRed: 0.6, green: 0.2, blue: 0.5, alpha: 1)), .orange]
    typealias Example = (tool: AnnotationTool, change: (AnnotationEditorModel) -> Void)
    let groups: [(name: String, examples: [Example])] = [
        ("lines", [
            (.arrow, { $0.setArrowStyle(.double) }), (.arrow, { $0.setArrowStyle(.tapered) }),
            (.line, { $0.setDash(.dashed) }), (.freehand, { $0.setShadow(true) }),
        ]),
        ("objects", [
            (.text, { $0.setTextStyle(.roundedBox) }), (.numberedCircle, { $0.setCounterStart(0, continues: true) }),
            (.highlighter, { $0.setMarkerWidth(20) }), (.filledRectangle, { $0.setOpacity(0.5) }),
        ]),
        ("redactions", [
            (.blur, { $0.setRandomBlocks(false, for: .blur) }), (.blur, { $0.setRandomBlocks(true, for: .blur) }),
            (.pixelate, { $0.setRandomBlocks(true, for: .pixelate) }), (.blackout, { _ in }),
        ]),
    ]
    let editor = TestPage.model(of: pictureURL, tool: .select)
    defer { editor.releaseEditorResources() }
    let objects = styledObjects()
    editor.engine.replaceDocument(shapes: objects.map(\.shape))
    editor.engine.selectedIds = Set(objects.filter { $0.name == "counter with a pointer" }.map(\.shape.id))

    for scheme in [ColorScheme.light, .dark] {
        let mode = scheme == .light ? "light" : "dark"
        for group in groups {
            AnnotationPresetStore.reset()
            let models = group.examples.map { example in
                let model = TestPage.model(of: pictureURL, tool: example.tool)
                example.change(model)
                return model
            }
            defer { models.forEach { $0.releaseEditorResources() } }
            try snapshot(HStack(alignment: .top, spacing: 12) {
                ForEach(models.indices, id: \.self) { index in
                    // The inspector is a section and a divider, as the sidebar stacks them.
                    VStack(spacing: 0) { AnnotationToolInspector(model: models[index], onEditorAction: {}) }
                        .frame(width: 260)
                        .background(EditorChrome.panel)
                }
            }, scheme: scheme, width: 1096, to: snapshotURL("tool-options-\(group.name)-\(mode)"), height: 470)
        }
        try snapshot(AnnotationSmartRedactionControls(model: editor, onEditorAction: {}).padding(20).background(EditorChrome.panel),
                     scheme: scheme, width: 340, to: snapshotURL("smart-redaction-\(mode)"), height: 110)
        try snapshot(AnnotationEditorWindow(url: .constant(nil), model: editor),
                     scheme: scheme, width: 1280, to: snapshotURL("annotation-tools-editor-\(mode)"), height: 860)
    }
}

// MARK: - Edits of older versions

@MainActor
private func checkOldEdits() throws {
    let data = Data(oldEdit.utf8)
    let document = try JSONDecoder().decode(AnnotationDocument.self, from: data)
    expect(document.shapes.map(\.tool) == [
        .rectangle, .ellipse, .freehand, .arrow, .line, .text, .blur, .pixelate, .highlight, .numberedCircle, .rectangle,
    ], "An old edit keeps its objects, got \(document.shapes.map(\.tool))")
    expect(document.bindings.count == 1)
    // The same keys and values come out again, so the look has not changed, and an older version can
    // still open an edit that uses nothing new.
    let before = try JSONSerialization.jsonObject(with: data) as? NSDictionary
    let after = try JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? NSDictionary
    expect(before != nil && before == after, "An old edit is saved as it was")

    let preset = try JSONDecoder().decode(AnnotationStylePreset.self, from: Data(oldPreset.utf8))
    expect(preset.selectedTool == .arrow && preset.swatch == .blue && preset.strokeWidth == 8 && preset.options == nil,
           "The remembered styles of an old version stay")
}

/// Written by the version before the highlighter, with one object of every kind.
private let oldEdit = #"""
{"version":2,"baseImageFileName":"base.png",
"background":{
"alignment":"center","aspectRatio":"auto",
"border":{"color":{"alpha":1,"blue":0.96,"green":0.96,"id":"white","red":0.96,"title":"White"},"isEnabled":false,"opacity":1,"thickness":0.012},
"camera":{"fieldOfViewDegrees":24,"panX":0,"panY":0,"projectionVersion":2,"rollDegrees":0,"rotationXDegrees":0,"rotationYDegrees":0,"tiltXDegrees":0,"tiltYDegrees":0,"zoom":1},
"cornerRadius":0.018,"padding":0.08,
"progressiveBlur":{"directionDegrees":0,"edgeMode":"bleed","falloff":0.55,"focusSize":0.45,"focusX":0.5,"focusY":0.5,"isBokehEnabled":false,"isEnabled":false,"mode":"radial","strength":18},
"shadow":0.36,"shadowStyle":"soft","style":{"none":{}},
"watermark":{"color":{"alpha":1,"blue":0.9,"green":0.9,"red":0.9},"density":4,"fontSize":72,"isEnabled":false,"opacity":0.18,"rotationDegrees":45,"text":""}},
"bindings":[{"arrowId":{"raw":"arrow"},"isExact":false,"isPrecise":true,"normalizedAnchor":{"x":0.8,"y":0.5,"z":1},"terminal":"start","toId":{"raw":"rectangle"}}],
"shapes":[
{"id":{"raw":"rectangle"},"x":100,"y":100,"rotation":0,"opacity":1,"kind":{"geo":{"_0":{"cornerRadius":12,"dash":"solid","fill":"none","geo":"rectangle","h":180,"strokeWidth":8,"swatch":{"alpha":1,"blue":0.2,"green":0.22,"id":"red","red":0.97,"title":"Red"},"w":320}}}},
{"id":{"raw":"ellipse"},"x":500,"y":100,"rotation":0,"opacity":1,"kind":{"geo":{"_0":{"cornerRadius":0,"dash":"dashed","fill":"solid","geo":"ellipse","h":120,"strokeWidth":8,"swatch":{"alpha":1,"blue":1,"green":0.48,"id":"blue","red":0.18,"title":"Blue"},"w":200}}}},
{"id":{"raw":"freehand"},"x":100,"y":400,"rotation":0,"opacity":1,"kind":{"draw":{"_0":{"isClosed":false,"isComplete":true,"isPen":false,"points":[{"x":0,"y":0,"z":0.5},{"x":30,"y":40,"z":0.5},{"x":90,"y":20,"z":0.5}],"strokeWidth":8,"swatch":{"alpha":1,"blue":0.2,"green":0.22,"id":"red","red":0.97,"title":"Red"}}}}},
{"id":{"raw":"arrow"},"x":420,"y":190,"rotation":0,"opacity":1,"kind":{"arrow":{"_0":{"arrowheadEnd":"arrow","arrowheadStart":"none","bend":24,"dash":"solid","end":{"x":300,"y":40,"z":1},"start":{"x":0,"y":0,"z":1},"strokeWidth":8,"swatch":{"alpha":1,"blue":0.2,"green":0.22,"id":"red","red":0.97,"title":"Red"}}}}},
{"id":{"raw":"line"},"x":100,"y":600,"rotation":0,"opacity":1,"kind":{"arrow":{"_0":{"arrowheadEnd":"none","arrowheadStart":"none","bend":0,"dash":"solid","end":{"x":200,"y":0,"z":1},"start":{"x":0,"y":0,"z":1},"strokeWidth":8,"swatch":{"alpha":1,"blue":0.2,"green":0.22,"id":"red","red":0.97,"title":"Red"}}}}},
{"id":{"raw":"text"},"x":100,"y":700,"rotation":0,"opacity":1,"kind":{"text":{"_0":{"align":"middle","autoSize":true,"fontFamily":"pro","fontSize":48,"isBold":true,"isItalic":false,"isUnderline":false,"swatch":{"alpha":1,"blue":0.2,"green":0.22,"id":"red","red":0.97,"title":"Red"},"text":"Old text","w":16}}}},
{"id":{"raw":"blur"},"x":900,"y":100,"rotation":0,"opacity":1,"kind":{"redaction":{"_0":{"density":0.55,"h":60,"kind":"blur","w":160}}}},
{"id":{"raw":"pixelate"},"x":900,"y":300,"rotation":0,"opacity":1,"kind":{"redaction":{"_0":{"density":0.8,"h":60,"kind":"pixelate","w":160}}}},
{"id":{"raw":"spotlight"},"x":1200,"y":400,"rotation":0,"opacity":1,"kind":{"highlight":{"_0":{"h":200,"w":400}}}},
{"id":{"raw":"counter"},"x":1300,"y":800,"rotation":0,"opacity":1,"kind":{"numbered":{"_0":{"diameter":64,"swatch":{"alpha":1,"blue":0.2,"green":0.22,"id":"red","red":0.97,"title":"Red"},"value":3}}}},
{"id":{"raw":"turned"},"x":700,"y":500,"rotation":0.4,"mirrored":true,"opacity":1,"kind":{"geo":{"_0":{"cornerRadius":12,"dash":"solid","fill":"none","geo":"rectangle","h":180,"strokeWidth":8,"swatch":{"alpha":1,"blue":0.2,"green":0.22,"id":"red","red":0.97,"title":"Red"},"w":320}}}}
]}
"""#

private let oldPreset = #"""
{"redactionDensity":0.7,"selectedToolRawValue":"arrow","strokeWidth":8,"swatchID":"blue","textAlignmentRawValue":0,"textFontName":"SF Pro","textFontSize":64,"textIsBold":true,"textIsItalic":false,"textIsUnderline":false}
"""#
