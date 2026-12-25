import CoreGraphics

@main
enum DeckGeometryCheck {
    static func main() {
        let card = CGSize(width: 180, height: 130)
        // The window of the deck: the cards, one margin, and room for the shadows on the inner side.
        func deck(_ count: Int, isLeft: Bool) -> DeckGeometry {
            let height = 130 * CGFloat(count) + 10 * CGFloat(count - 1) + 20 + 24 + (count > 1 ? 26 : 0)
            let x: CGFloat = isLeft ? 0 : 1440 - 224
            return DeckGeometry(panel: CGRect(x: x, y: 80, width: 224, height: height), card: card,
                                margin: 20, isLeft: isLeft, count: count)
        }

        let single = deck(1, isLeft: false)
        precondition(single.frame(ofCardAt: 0) == CGRect(x: 1240, y: 100, width: 180, height: 130),
                     "A card keeps the margin to the right and to the bottom")
        precondition(deck(1, isLeft: true).frame(ofCardAt: 0).minX == 20, "On the left it keeps the margin to the left")

        for isLeft in [false, true] {
            let deck = deck(5, isLeft: isLeft)
            precondition(deck.frame(ofCardAt: 4).minY == 100, "The newest card is the lowest")
            for index in 0..<5 {
                let frame = deck.frame(ofCardAt: index)
                precondition(deck.panel.contains(frame), "Every card lies inside the window")
                precondition(deck.card(at: CGPoint(x: frame.midX, y: frame.midY)) == index)
                precondition(deck.card(at: CGPoint(x: frame.midX, y: frame.maxY + 5)) == nil, "The gap belongs to no card")
            }
            precondition(deck.card(at: CGPoint(x: deck.panel.midX, y: deck.panel.minY + 5)) == nil, "The margin belongs to no card")
            precondition(deck.card(at: CGPoint(x: deck.panel.midX, y: deck.panel.maxY - 5)) == nil, "The deck's buttons are no card")
        }
        precondition(deck(0, isLeft: false).card(at: CGPoint(x: 1300, y: 150)) == nil)
        print("DeckGeometryCheck: card frames on both sides, order, gaps, margins, and an empty deck")
    }
}
