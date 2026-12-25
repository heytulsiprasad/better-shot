import CoreGraphics
import Foundation

/// Two fingers on a card: sideways to the near screen edge closes the card, down hides the deck.
/// Every other direction is left alone.
nonisolated struct CardSwipe {
    enum Direction { case toEdge, down }
    enum Outcome { case closeCard, hideDeck, springBack }

    /// The fingers go this far before the swipe takes a direction.
    static let lockDistance: CGFloat = 6
    /// A quick flick needs less distance. In points and points per second.
    static let flickDistance: CGFloat = 24
    static let flickSpeed: CGFloat = 600

    let card: CGSize
    let edgeIsLeft: Bool
    private(set) var direction: Direction?
    private(set) var isIgnored = false
    private var travel = CGSize.zero
    private var speed: CGFloat = 0
    private var lastMove: TimeInterval?

    init(card: CGSize, edgeIsLeft: Bool) {
        self.card = card
        self.edgeIsLeft = edgeIsLeft
    }

    /// How far the fingers went toward the goal. Going back past the start counts as nothing.
    private var distance: CGFloat {
        switch direction {
        case .toEdge: max(0, edgeIsLeft ? -travel.width : travel.width)
        case .down: max(0, travel.height)
        case nil: 0
        }
    }

    /// What follows the fingers: the card for a swipe to the edge, the deck for a swipe down.
    var offset: CGSize {
        direction == .down ? CGSize(width: 0, height: distance)
            : CGSize(width: edgeIsLeft ? -distance : distance, height: 0)
    }

    /// `delta` follows the fingers, positive to the right and down.
    mutating func move(by delta: CGSize, at time: TimeInterval) {
        guard !isIgnored else { return }
        travel.width += delta.width
        travel.height += delta.height
        if direction == nil, hypot(travel.width, travel.height) >= Self.lockDistance {
            if abs(travel.width) > abs(travel.height) {
                if edgeIsLeft == (travel.width < 0) { direction = .toEdge } else { isIgnored = true }
            } else {
                if travel.height > 0 { direction = .down } else { isIgnored = true }
            }
        }
        if let lastMove, time > lastMove {
            let step = direction == .down ? delta.height : edgeIsLeft ? -delta.width : delta.width
            speed = step / (time - lastMove)
        }
        lastMove = time
    }

    /// Fingers that rest before they lift do not flick.
    func outcome(at time: TimeInterval) -> Outcome {
        guard let direction, let lastMove else { return .springBack }
        let length = direction == .down ? card.height : card.width
        let isFlick = time - lastMove < 0.1 && speed >= Self.flickSpeed && distance >= Self.flickDistance
        guard distance >= length / 3 || isFlick else { return .springBack }
        return direction == .down ? .hideDeck : .closeCard
    }
}
