//
//  AnnotationTool.swift
//  BetterShot
//

enum AnnotationTool: String, CaseIterable, Identifiable, Codable {
    case select
    case rectangle
    case filledRectangle
    case ellipse
    case line
    case arrow
    case freehand
    case highlighter
    case numberedCircle
    case text
    case highlight
    case pixelate
    case blur
    case blackout

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select:
            "Select"
        case .rectangle:
            "Rectangle"
        case .filledRectangle:
            "Solid rectangle"
        case .ellipse:
            "Circle"
        case .line:
            "Straight line"
        case .arrow:
            "Arrow"
        case .freehand:
            "Freehand"
        case .highlighter:
            "Highlighter"
        case .numberedCircle:
            "Numbered circle"
        case .pixelate:
            "Pixelate"
        case .blur:
            "Blur"
        case .blackout:
            "Black out"
        case .text:
            "Text"
        case .highlight:
            "Highlight"
        }
    }

    var systemImage: String {
        switch self {
        case .select:
            "hand.point.up.left"
        case .rectangle:
            "rectangle"
        case .filledRectangle:
            "square.fill"
        case .ellipse:
            "circle"
        case .line:
            "line.diagonal"
        case .arrow:
            "arrow.up.right"
        case .freehand:
            "scribble"
        case .highlighter:
            "highlighter"
        case .numberedCircle:
            "1.circle.fill"
        case .pixelate:
            "squareshape.split.3x3"
        case .blur:
            "drop.fill"
        case .blackout:
            "text.redaction"
        case .text:
            "textformat"
        case .highlight:
            "square.dashed.inset.filled"
        }
    }

    var helpText: String {
        switch self {
        case .highlight: "Draw an area to keep visible; everything outside is dimmed"
        case .highlighter: "Highlighter: marks a line of text; hold ⌘ for freehand, ⇧ for a straight line"
        default: title
        }
    }

    var isFilledShape: Bool {
        self == .filledRectangle
    }

    var usesEndpoints: Bool {
        self == .line || self == .arrow
    }

    var isRedactionTool: Bool {
        self == .pixelate || self == .blur || self == .blackout
    }

    var supportsColorStyle: Bool {
        switch self {
        case .rectangle, .filledRectangle, .ellipse, .line, .arrow, .freehand, .highlighter, .numberedCircle, .text:
            true
        case .select, .pixelate, .blur, .blackout, .highlight:
            false
        }
    }

    var supportsStrokeStyle: Bool {
        switch self {
        case .rectangle, .ellipse, .line, .arrow, .freehand:
            true
        // The highlighter has a width of its own, because it is as tall as a line of text.
        case .select, .filledRectangle, .highlighter, .numberedCircle, .pixelate, .blur, .blackout, .text, .highlight:
            false
        }
    }

    var supportsRedactionDensityStyle: Bool {
        self == .pixelate || self == .blur
    }

    var supportsAspectLock: Bool {
        switch self {
        case .rectangle, .filledRectangle, .ellipse, .highlight:
            true
        case .select, .line, .arrow, .freehand, .highlighter, .numberedCircle, .pixelate, .blur, .blackout, .text:
            false
        }
    }

    var createsAnnotation: Bool {
        self != .select
    }
}
