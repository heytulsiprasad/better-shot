import CoreGraphics
import Foundation

@main
enum CardSwipeCheck {
    static let card = CGSize(width: 180, height: 130)

    /// Moves in equal steps, 60 of them a second, and says how the swipe ends.
    static func swipe(_ total: CGSize, steps: Int = 30, edgeIsLeft: Bool = false, rest: TimeInterval = 0) -> (CardSwipe, CardSwipe.Outcome) {
        var swipe = CardSwipe(card: card, edgeIsLeft: edgeIsLeft)
        var time: TimeInterval = 100
        for _ in 0..<steps {
            time += 1.0 / 60
            swipe.move(by: CGSize(width: total.width / CGFloat(steps), height: total.height / CGFloat(steps)), at: time)
        }
        return (swipe, swipe.outcome(at: time + rest))
    }

    static func main() {
        // To the near edge, on both sides of the screen.
        for (edgeIsLeft, sign) in [(false, CGFloat(1)), (true, -1)] {
            let (toEdge, outcome) = swipe(CGSize(width: 70 * sign, height: 8), edgeIsLeft: edgeIsLeft)
            precondition(toEdge.direction == .toEdge && outcome == .closeCard)
            precondition(abs(toEdge.offset.width - 70 * sign) < 0.01 && toEdge.offset.height == 0, "The card follows the fingers sideways only")
            let (away, ignored) = swipe(CGSize(width: -70 * sign, height: 8), edgeIsLeft: edgeIsLeft)
            precondition(away.isIgnored && ignored == .springBack && away.offset == .zero, "Away from the edge does nothing")
        }

        let (down, hides) = swipe(CGSize(width: 5, height: 60))
        precondition(down.direction == .down && hides == .hideDeck)
        precondition(down.offset.width == 0 && abs(down.offset.height - 60) < 0.01)
        precondition(swipe(CGSize(width: 0, height: -90)).0.isIgnored, "Up does nothing")

        // A short or slow swipe goes back.
        precondition(swipe(CGSize(width: 40, height: 0)).1 == .springBack)
        precondition(swipe(CGSize(width: 0, height: 30)).1 == .springBack)
        precondition(swipe(CGSize(width: 4, height: 1)).0.direction == nil, "A resting finger takes no direction")
        precondition(swipe(.zero).1 == .springBack)

        // A quick flick counts before it has gone far, but not when the fingers rest first.
        precondition(swipe(CGSize(width: 40, height: 0), steps: 3).1 == .closeCard)
        precondition(swipe(CGSize(width: 40, height: 0), steps: 3, rest: 0.4).1 == .springBack)
        precondition(swipe(CGSize(width: 12, height: 0), steps: 1).1 == .springBack, "A twitch is no flick")

        // The way back to the start cancels, and never pulls the card past its place.
        var undone = CardSwipe(card: card, edgeIsLeft: false)
        undone.move(by: CGSize(width: 100, height: 0), at: 1)
        undone.move(by: CGSize(width: -130, height: 0), at: 1.2)
        precondition(undone.offset == .zero && undone.outcome(at: 1.2) == .springBack)
        print("CardSwipeCheck: both edges, down, ignored directions, thresholds, flicks, and changed minds")
    }
}
