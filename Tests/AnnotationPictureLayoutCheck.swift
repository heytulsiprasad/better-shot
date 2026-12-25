import CoreGraphics

@main
enum AnnotationPictureLayoutCheck {
    static func main() {
        checkSides()
        checkJoining()
        checkBalance()
        checkResizing()
        checkPixels()
        print("AnnotationPictureLayoutCheck passed: drop sides, joined pictures, even margins, new sizes, edge colours")
    }

    private static func checkSides() {
        let frame = CGRect(x: 100, y: 50, width: 400, height: 200)
        func side(_ x: CGFloat, _ y: CGFloat) -> PictureSide? {
            AnnotationPictureLayout.side(for: CGPoint(x: x, y: y), in: frame)
        }
        precondition(side(300, 150) == nil, "the middle belongs to objects")
        precondition(side(110, 150) == .left && side(490, 150) == .right)
        precondition(side(300, 60) == .top && side(300, 240) == .bottom)
        precondition(side(90, 150) == .left && side(300, 400) == .bottom, "a drop beside the picture counts for the nearest side")
        precondition(side(140, 60) == .top, "near a corner the nearer edge wins, measured in parts of the picture")
        precondition(AnnotationPictureLayout.side(for: .zero, in: .zero) == nil)
    }

    private static func checkJoining() {
        let picture = CGSize(width: 1000, height: 500), other = CGSize(width: 300, height: 100)
        func joined(_ side: PictureSide, keepingSize: Bool = false) -> AnnotationPictureLayout.Joined {
            AnnotationPictureLayout.joined(picture, with: other, on: side, keepingSize: keepingSize)
        }
        let right = joined(.right)
        precondition(right.size == CGSize(width: 2500, height: 500), "a picture at the side gets the same height")
        precondition(right.picture == CGRect(x: 0, y: 0, width: 1000, height: 500))
        precondition(right.added == CGRect(x: 1000, y: 0, width: 1500, height: 500))
        precondition(joined(.left).added.minX == 0 && joined(.left).picture.minX == 1500)

        let bottom = joined(.bottom)
        precondition(bottom.size == CGSize(width: 1000, height: 833), "a picture below gets the same width")
        precondition(bottom.added == CGRect(x: 0, y: 500, width: 1000, height: 333))
        precondition(joined(.top).picture == CGRect(x: 0, y: 333, width: 1000, height: 500))

        let kept = joined(.right, keepingSize: true)
        precondition(kept.size == CGSize(width: 1300, height: 500))
        precondition(kept.added == CGRect(x: 1000, y: 200, width: 300, height: 100), "a picture that keeps its size is centred")

        for side in PictureSide.allCases {
            for keepingSize in [false, true] {
                let result = joined(side, keepingSize: keepingSize)
                precondition(result.picture.intersection(result.added).isEmpty, "the pictures must not overlap")
                precondition(result.picture.union(result.added).size == result.size, "the canvas must be no larger than needed")
                precondition(result.picture.size == picture, "the present picture keeps its pixels")
            }
        }
    }

    private static func checkBalance() {
        let size = CGSize(width: 1000, height: 600)
        func balanced(_ top: Int, _ left: Int, _ bottom: Int, _ right: Int) -> (size: CGSize, picture: CGRect)? {
            AnnotationPictureLayout.balanced(PictureMargins(top: top, left: left, bottom: bottom, right: right), in: size)
        }
        precondition(balanced(40, 40, 40, 41) == nil, "even margins are left alone")

        guard let result = balanced(20, 100, 60, 300) else { preconditionFailure("uneven margins must be found") }
        // The content is 600 x 520 at (100, 20). Its margin is the smallest one there is, or 4 % of the content.
        precondition(result.size == CGSize(width: 642, height: 562))
        precondition(result.picture == CGRect(x: -79, y: 1, width: 1000, height: 600))

        guard let bare = balanced(0, 0, 0, 200) else { preconditionFailure() }
        precondition(bare.size == CGSize(width: 848, height: 648), "content at an edge gets air when another side has it")
        guard let slim = balanced(0, 0, 0, 5) else { preconditionFailure() }
        precondition(slim.size == CGSize(width: 1005, height: 610), "but no more than the largest margin")
    }

    private static func checkResizing() {
        let original = CGSize(width: 1600, height: 900)
        var draft = ImageResizeDraft(original: original, current: original)
        precondition(draft.keepsRatio && draft.percent == 100)
        draft.setWidth(800)
        precondition(draft.size == CGSize(width: 800, height: 450) && draft.percent == 50)
        draft.setHeight(100)
        precondition(draft.size == CGSize(width: 178, height: 100))
        draft.setPercent(200)
        precondition(draft.size == CGSize(width: 3200, height: 1800))
        draft.setWidth(0)
        precondition(draft.size == CGSize(width: 1, height: 1), "a picture keeps one pixel at least")

        draft.keepsRatio = false
        draft.setWidth(1600)
        draft.setHeight(100)
        precondition(draft.size == CGSize(width: 1600, height: 100))
        draft.keepsRatio = true
        precondition(draft.size == original, "locking the ratio pulls the height back")

        draft.setPercent(1_000_000)
        precondition(draft.width == 32_768 && draft.height == 18_432, "the limit must not change the ratio")
        precondition(draft.isTooLarge)
        precondition(!ImageResizeDraft(original: original, current: CGSize(width: 1600, height: 100)).keepsRatio,
            "a stretched picture stays stretched")
        let scrolled = CGSize(width: 1200, height: 60_000)
        precondition(ImageResizeDraft(original: scrolled, current: scrolled).size == scrolled, "a long capture keeps its size")
    }

    private static func checkPixels() {
        typealias Pixel = [UInt8]
        let white: Pixel = [255, 255, 255, 255], ink: Pixel = [20, 40, 60, 255], clear: Pixel = [0, 0, 0, 0]
        func pixels(_ width: Int, _ height: Int, _ color: (Int, Int) -> Pixel) -> AnnotationPixels {
            AnnotationPixels(
                width: width, height: height,
                bytes: (0..<height).flatMap { y in (0..<width).flatMap { x in color(x, y) } },
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )
        }
        let page = pixels(20, 10) { x, y in (3...11).contains(x) && (2...4).contains(y) ? ink : white }
        precondition(page.margins() == PictureMargins(top: 2, left: 3, bottom: 5, right: 8))
        precondition(page.evenColor(along: Set(PictureSide.allCases))?.components == [1, 1, 1, 1])
        precondition(pixels(20, 10) { _, _ in white }.margins() == nil, "an empty picture has no content")
        precondition(pixels(20, 10) { x, _ in x == 19 ? ink : white }.margins() == nil, "uneven corners are no margin")
        precondition(pixels(20, 10) { x, y in (5...6).contains(x) && y == 5 ? ink : [UInt8(248 + (x + y) % 8), 255, 255, 255] }
            .margins() == PictureMargins(top: 5, left: 5, bottom: 4, right: 13), "noise is no content")

        let halves = pixels(20, 10) { x, _ in x < 10 ? ink : white }
        precondition(halves.evenColor(along: [.left]) != nil && halves.evenColor(along: [.right]) != nil)
        precondition(halves.evenColor(along: [.left, .right]) == nil, "two colours are not one")
        precondition(halves.evenColor(along: [.top]) == nil)
        precondition(halves.evenColor(along: []) == nil)

        let hole = pixels(20, 10) { x, y in x == 4 && y == 4 ? clear : white }
        precondition(hole.isSeeThrough && !halves.isSeeThrough)
        precondition(pixels(4, 4) { _, _ in clear }.evenColor(along: [.left]) == nil, "a transparent edge stays transparent")
    }
}
