import AppKit
import Foundation

/// The shape model, ported from the drawing-app's `Model/Shape.swift` and widened to cover the
/// tools BetterShot has that a whiteboard doesn't (redactions, the spotlight highlight, numbered
/// callouts).
///
/// Page space is the screenshot's own pixel space: y-down, origin at the image's top-left, one
/// unit per image pixel. That makes export a 1:1 draw and lets the canvas be a pure camera on top,
/// which is what gives every tool the same rotate/resize behaviour for free.
struct AnnoShapeID: Hashable, Codable {
    let raw: String
    init(_ raw: String = UUID().uuidString) { self.raw = raw }
}

// MARK: - Styles

/// Dash styles. BetterShot draws clean strokes, so `solid` is the default; the engine keeps the
/// others because arrows and geo share one stroke path.
enum DashStyle: String, CaseIterable, Codable {
    case draw
    case solid
    case dashed
    case dotted

    var label: String { self == .draw ? "Hand-Drawn" : rawValue.capitalized }
}

/// How a geo shape's interior is painted.
enum AnnoFillStyle: String, CaseIterable, Codable {
    case none
    case solid

    var label: String { self == .none ? "Outline" : "Solid" }
}

enum GeoKind: String, CaseIterable, Codable {
    case rectangle
    case ellipse

    var label: String { rawValue.capitalized }
}

// MARK: - Props

struct GeoProps: Codable, Equatable {
    var geo: GeoKind = .rectangle
    var w: Double = 100
    var h: Double = 100
    var swatch: AnnotationSwatch = .red
    /// Stroke width in page (image pixel) units, so resizing never changes it.
    var strokeWidth: Double = 8
    var fill: AnnoFillStyle = .none
    var dash: DashStyle = .solid
    /// Corner rounding for rectangles, in page units. Ellipses ignore it.
    var cornerRadius: Double = 0
}

struct DrawProps: Codable, Equatable {
    /// Points in the shape's local space; `z` carries pressure.
    var points: [Vec] = []
    var isComplete = false
    var isPen = false
    var isClosed = false
    var swatch: AnnotationSwatch = .red
    var strokeWidth: Double = 8
    /// Set for a highlighter stroke, which multiplies with the picture. Nil in older documents.
    var marker: Bool?
}

enum Arrowhead: String, CaseIterable, Codable {
    case none
    case arrow
    case triangle
    case square
    case dot
    case diamond
    case inverted
    case bar
}

struct ArrowProps: Codable, Equatable {
    /// Terminals in the shape's local space. When a terminal is bound to another shape, the bound
    /// position wins and this is only a fallback.
    var start = Vec(0, 0)
    var end = Vec(100, 0)
    /// How far the arrow bows out from the straight line between its terminals.
    var bend: Double = 0
    var arrowheadStart: Arrowhead = .none
    var arrowheadEnd: Arrowhead = .arrow
    var swatch: AnnotationSwatch = .red
    var strokeWidth: Double = 8
    var dash: DashStyle = .solid
    /// Set for an arrow that is one filled outline, thin at the tail. It has no dashes and no other
    /// heads. Nil in older documents.
    var tapered: Bool?
}

enum TextAlign: String, CaseIterable, Codable {
    case start
    case middle
    case end

    var nsTextAlignment: NSTextAlignment {
        switch self {
        case .start: .left
        case .middle: .center
        case .end: .right
        }
    }

    init(_ alignment: NSTextAlignment) {
        switch alignment {
        case .center: self = .middle
        case .right: self = .end
        default: self = .start
        }
    }
}

enum AnnoTextStyle: String, CaseIterable, Codable, Identifiable {
    case plain
    case outline
    case box
    case roundedBox
    case outlinedBox
    case shadow
    case typewriter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plain: "Plain"
        case .outline: "Bold Outline"
        case .box: "Box"
        case .roundedBox: "Rounded Box"
        case .outlinedBox: "Outlined Box"
        case .shadow: "Soft Shadow"
        case .typewriter: "Typewriter"
        }
    }

    var hasBox: Bool { self == .box || self == .roundedBox || self == .outlinedBox }
}

struct TextProps: Codable, Equatable, Hashable {
    var text: String = ""
    var swatch: AnnotationSwatch = .red
    /// Point size in page (image pixel) units.
    var fontSize: Double = 48
    var fontFamily: AnnoFontFamily = .pro
    var isBold = true
    var isItalic = false
    var isUnderline = false
    var align: TextAlign = .start
    /// The box's width. Meaningful only when `autoSize` is false, where text wraps into it.
    var w: Double = 16
    /// While true the box is exactly as wide as its text. Dragging a side handle turns it off,
    /// which is how text switches from growing to wrapping.
    var autoSize = true
    /// Nil in older documents, which only had plain text.
    var style: AnnoTextStyle?

    /// The color of the letters. A box takes the swatch, so its text needs a color that contrasts with it.
    var textColor: NSColor {
        style == .box || style == .roundedBox ? swatch.contrastNSColor : swatch.nsColor
    }
}

enum RedactionKind: String, CaseIterable, Codable {
    case blur
    case pixelate
    case blackout
}

struct RedactionProps: Codable, Equatable {
    var kind: RedactionKind = .blur
    var w: Double = 100
    var h: Double = 100
    /// How much larger the picture below is than when this was drawn; nil means 1. Radius and blocks grow
    /// with it, or they would show again what they hid.
    var scale: Double?
    /// 0...1; drives blur radius and pixel block size.
    var density: Double = 0.55
    /// Fixes the random change of the blocks, so that every draw of this object looks the same.
    /// Nil means none: a smooth blur, plain pixels, and every redaction of older documents.
    var seed: UUID?
    /// What a blackout covers the picture with; nil is black.
    var swatch: AnnotationSwatch?
}

struct HighlightProps: Codable, Equatable {
    var w: Double = 100
    var h: Double = 100
}

enum CounterStyle: String, CaseIterable, Codable {
    case filled
    case outline
    case pointer

    var title: String { rawValue.capitalized }
}

struct NumberedProps: Codable, Equatable {
    var value: Int = 1
    var diameter: Double = 64
    var swatch: AnnotationSwatch = .red
    /// Nil in older documents, which only had filled counters with numbers.
    var style: CounterStyle?
    var usesLetters: Bool?
    /// Where the pointer of a `.pointer` counter ends, from the disc's centre and in diameters.
    var tail: Vec?

    static let defaultTail = Vec(0, 0.95)

    var label: String { CounterNumbering.label(value, usesLetters: usesLetters == true) }

    /// The end of the pointer in the shape's local space, for the one style that has a pointer.
    var tailTip: Vec? {
        guard style == .pointer else { return nil }
        let end = tail ?? Self.defaultTail
        return Vec((0.5 + end.x) * diameter, (0.5 + end.y) * diameter)
    }
}

struct ImageProps: Codable, Equatable {
    var w: Double
    var h: Double
    var picture: AnnoPicture
}

// MARK: - Shape

enum AnnoShapeKind: Codable, Equatable {
    case geo(GeoProps)
    case draw(DrawProps)
    case arrow(ArrowProps)
    case text(TextProps)
    case redaction(RedactionProps)
    case highlight(HighlightProps)
    case numbered(NumberedProps)
    case image(ImageProps)
}

struct AnnoShape: Codable, Equatable, Identifiable {
    var id: AnnoShapeID
    /// Position of the shape's local origin, in page space.
    var x: Double
    var y: Double
    var rotation: Double = 0
    /// Optional for compatibility with existing documents. Reflection is in local X.
    var mirrored: Bool?
    var isMirrored: Bool { mirrored == true }
    /// 0...1, applied to the whole shape when drawn.
    var opacity: Double = 1
    var kind: AnnoShapeKind
    /// Whether the object throws a shadow. Nil in older documents.
    var shadow: Bool?

    init(
        id: AnnoShapeID = AnnoShapeID(),
        x: Double,
        y: Double,
        rotation: Double = 0,
        opacity: Double = 1,
        kind: AnnoShapeKind
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.rotation = rotation
        self.opacity = opacity
        self.kind = kind
    }

    var pageTransform: Mat {
        Mat.multiply(Mat.compose(x: x, y: y, rotation: rotation), .scale(isMirrored ? -1 : 1, 1))
    }

    var strokeWidth: Double {
        switch kind {
        case let .geo(p): p.strokeWidth
        case let .draw(p): p.strokeWidth
        case let .arrow(p): p.strokeWidth
        case .text, .redaction, .highlight, .numbered, .image: 0
        }
    }

    /// The tool this shape belongs to, for the inspector and the style presets.
    var tool: AnnotationTool {
        switch kind {
        case let .geo(p):
            switch (p.geo, p.fill) {
            case (.rectangle, .none): .rectangle
            case (.rectangle, .solid): .filledRectangle
            case (.ellipse, _): .ellipse
            }
        case let .draw(p): p.marker == true ? .highlighter : .freehand
        case let .arrow(p):
            p.arrowheadStart == .none && p.arrowheadEnd == .none ? .line : .arrow
        case .text: .text
        case let .redaction(p):
            switch p.kind {
            case .blur: .blur
            case .pixelate: .pixelate
            case .blackout: .blackout
            }
        case .highlight: .highlight
        case .numbered: .numberedCircle
        // No tool draws a picture; it is added from a file and then moved like everything else.
        case .image: .select
        }
    }

    var swatch: AnnotationSwatch? {
        switch kind {
        case let .geo(p): p.swatch
        case let .draw(p): p.swatch
        case let .arrow(p): p.swatch
        case let .text(p): p.swatch
        case let .numbered(p): p.swatch
        case .redaction, .highlight, .image: nil
        }
    }

    /// Whether a click anywhere inside the shape grabs it, as opposed to only its outline.
    var isFilled: Bool {
        switch kind {
        case let .geo(p): p.fill != .none
        case let .draw(p): p.isClosed || p.marker == true
        case .arrow: false
        // Text, redactions, the highlight, numbered callouts and pictures are solid objects.
        case .text, .redaction, .highlight, .numbered, .image: true
        }
    }

    /// A highlighter stroke, which multiplies with what is under it.
    var isMarker: Bool { drawProps?.marker == true }

    var isArrow: Bool {
        if case .arrow = kind { return true }
        return false
    }

    var isText: Bool {
        if case .text = kind { return true }
        return false
    }

    var isRedaction: Bool {
        if case .redaction = kind { return true }
        return false
    }

    var isHighlight: Bool {
        if case .highlight = kind { return true }
        return false
    }

    var geoProps: GeoProps? {
        if case let .geo(p) = kind { return p }
        return nil
    }

    var drawProps: DrawProps? {
        if case let .draw(p) = kind { return p }
        return nil
    }

    var arrowProps: ArrowProps? {
        if case let .arrow(p) = kind { return p }
        return nil
    }

    var textProps: TextProps? {
        if case let .text(p) = kind { return p }
        return nil
    }

    var redactionProps: RedactionProps? {
        if case let .redaction(p) = kind { return p }
        return nil
    }

    var numberedProps: NumberedProps? {
        if case let .numbered(p) = kind { return p }
        return nil
    }

    var imageProps: ImageProps? {
        if case let .image(p) = kind { return p }
        return nil
    }
}

extension [AnnoShape] {
    /// These shapes in the words of the versions before pictures. Those give up a whole document for one
    /// kind that they don't know, and then show its picture without any redaction.
    var forEarlierVersions: [AnnoShape] {
        compactMap { shape -> AnnoShape? in
            switch shape.kind {
            case .geo, .draw, .arrow, .text, .highlight, .numbered:
                return shape
            case var .redaction(props):
                var shape = shape
                if props.kind == .blackout {
                    // They have no such redaction, but a filled rectangle hides just as much.
                    shape.opacity = 1
                    shape.kind = .geo(GeoProps(w: props.w, h: props.h, swatch: props.swatch ?? .black, fill: .solid))
                    return shape
                }
                // They pass over the scale, so what needs one gets all the strength they have.
                if let scale = props.scale, scale > 1.01 { props.density = 1 }
                shape.kind = .redaction(props)
                return shape
            case .image:
                return nil
            }
        }
    }

    /// The files of the pictures among these shapes, once each, by hash.
    var pictureFiles: [String: Data]? {
        let pictures = compactMap(\.imageProps?.picture)
        return pictures.isEmpty ? nil : Dictionary(pictures.map { ($0.hash, $0.data) }) { first, _ in first }
    }

    /// Gives pictures that were read as a hash their files back. The hash is made from the bytes again,
    /// so damaged data is never drawn; a picture without its file is left out.
    func withPictures(from files: [String: Data]?) -> [AnnoShape] {
        let pictures = Dictionary((files ?? [:]).values.map { data -> (String, AnnoPicture) in
            let picture = AnnoPicture(data: data)
            return (picture.hash, picture)
        }) { first, _ in first }
        return compactMap { shape -> AnnoShape? in
            guard case var .image(props) = shape.kind else { return shape }
            guard let picture = pictures[props.picture.hash] else { return nil }
            props.picture = picture
            var shape = shape
            shape.kind = .image(props)
            return shape
        }
    }
}

// MARK: - Bindings

enum ArrowTerminal: String, Codable {
    case start
    case end
}

/// A binding between an arrow terminal and a shape.
struct ArrowBinding: Codable, Equatable {
    var arrowId: AnnoShapeID
    var toId: AnnoShapeID
    var terminal: ArrowTerminal
    /// Where on the bound shape's bounds the terminal points, in 0...1 of its width and height.
    var normalizedAnchor: Vec
    /// When false the terminal snaps to the shape's center rather than the anchor.
    var isPrecise: Bool
    /// When true the arrow stops exactly at the terminal rather than at the shape's edge.
    var isExact: Bool
}

// MARK: - Codable support

extension AnnotationSwatch: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, title, red, green, blue, alpha
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            try container.decode(String.self, forKey: .id),
            title: try container.decode(String.self, forKey: .title),
            red: try container.decode(CGFloat.self, forKey: .red),
            green: try container.decode(CGFloat.self, forKey: .green),
            blue: try container.decode(CGFloat.self, forKey: .blue),
            alpha: try container.decodeIfPresent(CGFloat.self, forKey: .alpha) ?? 1
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(red, forKey: .red)
        try container.encode(green, forKey: .green)
        try container.encode(blue, forKey: .blue)
        try container.encode(alpha, forKey: .alpha)
    }
}
