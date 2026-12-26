import CoreGraphics

/// Where the cards lie on the screen. The newest card is the lowest one.
nonisolated struct DeckGeometry {
    static let spacing: CGFloat = 10

    /// The deck's window, in screen coordinates.
    let panel: CGRect
    let card: CGSize
    let margin: CGFloat
    let isLeft: Bool
    let count: Int

    /// `index` follows the order of the deck, so 0 is the oldest card.
    func frame(ofCardAt index: Int) -> CGRect {
        CGRect(x: isLeft ? panel.minX + margin : panel.maxX - margin - card.width,
               y: panel.minY + margin + CGFloat(count - 1 - index) * (card.height + Self.spacing),
               width: card.width, height: card.height)
    }

    func card(at point: CGPoint) -> Int? {
        (0..<count).first { frame(ofCardAt: $0).contains(point) }
    }
}
