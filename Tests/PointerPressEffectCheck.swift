import CoreGraphics
import Foundation

@main
struct PointerPressEffectCheck {
    static func shapes(
        _ look: PointerPressLook = PointerPressLook(), at progress: Double, impact: Bool = true, mark: Bool = true
    ) -> [PointerPressShape] {
        PointerPressEffectStyle.shapes(
            for: look, progress: progress, showsImpact: impact, showsMark: mark,
            referenceHeight: 1_080, cursorScale: 2
        )
    }

    static func main() throws {
        // The default mark is the one of earlier versions: a filled impact, then a fading ring.
        let base = 42.0
        for progress in [0.0, 0.1, 0.2, 0.3, 0.5, 0.9, 1] {
            let age = progress * 0.4
            var expected: [(radius: Double, opacity: Double, line: Double?)] = []
            if age <= 0.12 {
                let eased = 1 - pow(1 - age / 0.12, 3)
                expected.append((base * (0.38 + 0.34 * eased), 0.38 * (1 - eased), nil))
            }
            if age >= 0.06 {
                let eased = 1 - pow(1 - (age - 0.06) / 0.34, 3)
                expected.append((base * (0.62 + 0.93 * eased), 0.44 * (1 - eased), max(1, base * (0.14 - 0.07 * eased))))
            }
            let drawn = shapes(at: progress)
            precondition(drawn.count == expected.count, "circles at \(progress)")
            for (shape, old) in zip(drawn, expected) {
                precondition(abs(shape.radius - old.radius) < 0.001 && abs(shape.opacity - old.opacity) < 0.001)
                precondition((shape.lineWidth == nil) == (old.line == nil))
                precondition(abs((shape.lineWidth ?? 0) - (old.line ?? 0)) < 0.001)
            }
        }

        // The two toggles of the inspector still work apart from each other.
        precondition(shapes(at: 0.2, impact: true, mark: false).allSatisfy { $0.lineWidth == nil })
        precondition(shapes(at: 0.2, impact: false, mark: true).count == 1)
        precondition(shapes(at: 0.5, impact: false, mark: false).isEmpty)

        // Size scales every circle, and each style has its own shape.
        var look = PointerPressLook()
        look.size = .large
        precondition(abs(shapes(look, at: 0.5)[0].radius / shapes(at: 0.5)[0].radius - 1.5) < 0.001)
        look = PointerPressLook(style: .filled)
        precondition(shapes(look, at: 0.5, impact: false).map(\.lineWidth) == [nil], "a filled mark is one disc")
        look.style = .ripple
        precondition(shapes(look, at: 0.9, impact: false).count == 3, "a ripple has three rings")
        precondition(shapes(look, at: 0.1, impact: false).count == 1, "the rings start one after another")

        // Without movement a mark keeps its size and strength until it goes.
        for style in PointerPressLook.Style.allCases {
            let still = PointerPressLook(style: style, isAnimated: false)
            let first = shapes(still, at: 0, impact: false)
            precondition(first.count == (style == .ripple ? 3 : 1), "\(style.title) is whole from the beginning")
            precondition([0.1, 0.5, 0.95].allSatisfy { shapes(still, at: $0, impact: false) == first }, "\(style.title) moved")
            precondition(Set(first.map(\.radius)).count == first.count, "\(style.title) circles must not cover each other")
            precondition(first.allSatisfy { $0.radius > 0 && $0.opacity > 0.3 })
        }

        let stored = try JSONDecoder().decode(PointerPressLook.self, from: JSONEncoder().encode(look))
        precondition(stored == look, "a look survives saving")
        print("the default click mark is unchanged; styles, sizes and still marks draw as chosen")
    }
}
