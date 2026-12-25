//
//  RecordingPressEffect.swift
//  BetterShot
//
//  The mark around the pointer when it is pressed. The studio preview and the
//  exporter draw the same circles, so both show the same mark.
//

import CoreGraphics
import Foundation

/// The sizes offered for click marks and shortcut captions.
nonisolated enum RecordingMarkSize: String, Codable, CaseIterable, Sendable {
    case small, medium, large

    var shortTitle: String { String(title.prefix(1)) }
    var title: String { rawValue.capitalized }

    var scale: CGFloat {
        switch self {
        case .small: 0.7
        case .medium: 1
        case .large: 1.5
        }
    }
}

/// How a click is marked. The defaults draw the mark of earlier versions.
nonisolated struct PointerPressLook: Codable, Equatable, Sendable {
    enum Style: String, Codable, CaseIterable, Sendable {
        case ring, filled, ripple

        var title: String { rawValue.capitalized }
    }

    /// macOS system blue.
    var red = 0.0
    var green = 122.0 / 255.0
    var blue = 1.0
    var size = RecordingMarkSize.medium
    var style = Style.ring
    var isAnimated = true
}

/// One circle of a click mark. Without a line width it is filled.
nonisolated struct PointerPressShape: Equatable, Sendable {
    var radius: CGFloat
    var opacity: Double
    var lineWidth: CGFloat?
}

/// Shared preview/export math for a crisp impact followed by a quieter mark.
/// The effect stays anchored to the recorded press coordinate rather than the
/// cursor spring, so the marked target is exact even during a fast movement.
nonisolated enum PointerPressEffectStyle {
    static let duration: TimeInterval = 0.4
    private static let impactDuration: TimeInterval = 0.12
    private static let ringDelay: TimeInterval = 0.06
    private static let rippleCount = 3

    /// `referenceHeight` is the unzoomed content height. Camera transforms move
    /// the effect but never inflate its on-screen size.
    static func shapes(
        for look: PointerPressLook,
        progress: Double,
        showsImpact: Bool,
        showsMark: Bool,
        referenceHeight: CGFloat,
        cursorScale: CGFloat
    ) -> [PointerPressShape] {
        let age = min(max(progress, 0), 1) * duration
        let base = referenceHeight * CGFloat(21.0 / 1_080.0) * cursorScale * look.size.scale
        var shapes: [PointerPressShape] = []

        /// Adds a circle that grows from `start` to `end` radius while it fades. Without movement
        /// it is there from the beginning, with the size halfway and its full strength.
        func add(
            from: TimeInterval, until: TimeInterval, start: Double, end: Double,
            opacity: Double, line: (start: Double, end: Double)? = nil
        ) {
            guard age >= (look.isAnimated ? from : 0), age <= until else { return }
            let eased = 1 - pow(1 - (age - from) / (until - from), 3)
            let growth = look.isAnimated ? eased : 0.5
            shapes.append(PointerPressShape(
                radius: base * CGFloat(start + (end - start) * growth),
                opacity: look.isAnimated ? opacity * (1 - eased) : opacity,
                lineWidth: line.map { max(1, base * CGFloat($0.start + ($0.end - $0.start) * growth)) }
            ))
        }

        if showsImpact {
            add(from: 0, until: impactDuration, start: 0.38, end: 0.72, opacity: 0.38)
        }
        guard showsMark else { return shapes }
        switch look.style {
        case .ring:
            add(from: ringDelay, until: duration, start: 0.62, end: 1.55, opacity: 0.44, line: (0.14, 0.07))
        case .filled:
            add(from: 0, until: duration, start: 0.5, end: 1.3, opacity: 0.5)
        case .ripple:
            // Still rings would lie on top of each other, so each one keeps its own size.
            for ring in 0..<rippleCount {
                let spread = look.isAnimated ? 0 : Double(ring - 1) * 0.55
                add(from: Double(ring) * 0.07, until: duration, start: 0.4 + spread, end: 2 + spread,
                    opacity: 0.5, line: (0.12, 0.05))
            }
        }
        return shapes
    }
}
