import CoreGraphics

/// A side of the picture on the editor's canvas.
nonisolated enum PictureSide: CaseIterable {
    case left, right, top, bottom
}

/// How far the content of a picture stands from each side, in pixels.
nonisolated struct PictureMargins: Equatable {
    var top: Int
    var left: Int
    var bottom: Int
    var right: Int
}

/// Geometry for a canvas that changes around its picture. Everything is in whole pixels, with the origin
/// at the top left.
nonisolated enum AnnotationPictureLayout {
    /// The most pixels an edited picture may have. It takes 1 GB of memory to draw one of this size.
    static let maximumPixels: CGFloat = 268_435_456

    struct Joined: Equatable {
        /// The new canvas.
        let size: CGSize
        /// Where the present picture lies on it.
        let picture: CGRect
        /// Where the second picture lies on it.
        let added: CGRect
    }

    /// The side of `frame` a drop belongs to, or nil in the middle, where the picture becomes an object.
    static func side(for point: CGPoint, in frame: CGRect) -> PictureSide? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        let x = (point.x - frame.minX) / frame.width
        let y = (point.y - frame.minY) / frame.height
        let distances: [(side: PictureSide, value: CGFloat)] = [(.left, x), (.right, 1 - x), (.top, y), (.bottom, 1 - y)]
        guard let nearest = distances.min(by: { $0.value < $1.value }), nearest.value < 0.2 else { return nil }
        return nearest.side
    }

    /// Puts a second picture beside the present one: as high as it (left and right) or as wide (top and
    /// bottom), or at its own size with the two centred on each other.
    static func joined(_ picture: CGSize, with other: CGSize, on side: PictureSide, keepingSize: Bool) -> Joined {
        let isBeside = side == .left || side == .right
        let fit = isBeside ? picture.height / other.height : picture.width / other.width
        let scale = keepingSize ? 1 : fit
        let added = CGSize(width: max(1, (other.width * scale).rounded()), height: max(1, (other.height * scale).rounded()))
        let size = isBeside
            ? CGSize(width: picture.width + added.width, height: max(picture.height, added.height))
            : CGSize(width: max(picture.width, added.width), height: picture.height + added.height)

        func centered(_ item: CGSize) -> CGPoint {
            CGPoint(x: ((size.width - item.width) / 2).rounded(.down), y: ((size.height - item.height) / 2).rounded(.down))
        }
        var pictureOrigin = centered(picture)
        var addedOrigin = centered(added)
        switch side {
        case .left: (addedOrigin.x, pictureOrigin.x) = (0, added.width)
        case .right: (pictureOrigin.x, addedOrigin.x) = (0, picture.width)
        case .top: (addedOrigin.y, pictureOrigin.y) = (0, added.height)
        case .bottom: (pictureOrigin.y, addedOrigin.y) = (0, picture.height)
        }
        return Joined(
            size: size,
            picture: CGRect(origin: pictureOrigin, size: picture),
            added: CGRect(origin: addedOrigin, size: added)
        )
    }

    /// The canvas on which every side has the same margin, and where the picture lies on it. The margin is
    /// never smaller than the smallest one now, and leaves the content some air when the others have it.
    /// Nil when the margins are even already.
    static func balanced(_ margins: PictureMargins, in size: CGSize) -> (size: CGSize, picture: CGRect)? {
        let sides = [margins.top, margins.left, margins.bottom, margins.right]
        guard let smallest = sides.min(), let largest = sides.max(), largest - smallest > 1 else { return nil }
        let content = CGSize(
            width: size.width - CGFloat(margins.left + margins.right),
            height: size.height - CGFloat(margins.top + margins.bottom)
        )
        guard content.width > 0, content.height > 0 else { return nil }
        let air = (min(content.width, content.height) * 0.04).rounded()
        let margin = max(CGFloat(smallest), min(air, CGFloat(largest)))
        return (
            CGSize(width: content.width + margin * 2, height: content.height + margin * 2),
            CGRect(x: margin - CGFloat(margins.left), y: margin - CGFloat(margins.top), width: size.width, height: size.height)
        )
    }
}

/// The sides in the resize sheet, tied to the picture's ratio or free.
nonisolated struct ImageResizeDraft: Equatable {
    /// The pixels the picture really has; 100 % is this size.
    let original: CGSize
    private(set) var width: Int
    private(set) var height: Int
    var keepsRatio: Bool {
        didSet { if keepsRatio, !oldValue { setWidth(width) } }
    }

    init(original: CGSize, current: CGSize) {
        self.original = original
        width = Int(current.width)
        height = Int(current.height)
        // A picture that was stretched on purpose is not pulled straight by opening the sheet.
        keepsRatio = abs(current.width * original.height / original.width - current.height) <= 1
    }

    var size: CGSize { CGSize(width: width, height: height) }
    var percent: Int { Int((CGFloat(width) / original.width * 100).rounded()) }
    var isTooLarge: Bool { size.width * size.height > AnnotationPictureLayout.maximumPixels }

    mutating func setWidth(_ value: Int) {
        if keepsRatio { scale(by: CGFloat(value) / original.width) } else { width = clamped(CGFloat(value)) }
    }

    mutating func setHeight(_ value: Int) {
        if keepsRatio { scale(by: CGFloat(value) / original.height) } else { height = clamped(CGFloat(value)) }
    }

    /// Both sides at once, so it works with a free ratio too.
    mutating func setPercent(_ value: Int) {
        scale(by: CGFloat(value) / 100)
    }

    /// The limit holds back both sides together. Cutting off one of them alone would distort the picture.
    private mutating func scale(by factor: CGFloat) {
        let factor = min(factor, limit / original.width, limit / original.height)
        width = clamped(original.width * factor)
        height = clamped(original.height * factor)
    }

    private func clamped(_ value: CGFloat) -> Int {
        Int(min(max(value.rounded(), 1), limit))
    }

    /// The longest side. A scrolling capture can be longer than this already.
    private var limit: CGFloat { max(32_768, original.width, original.height) }
}

/// A picture's pixels, to find even colours at its sides: 8-bit premultiplied RGBA, rows from the top.
nonisolated struct AnnotationPixels {
    /// How far a channel may be off and still count as the same colour. It hides compression noise.
    static let tolerance = 8
    /// A pixel with less alpha than this lets the background through.
    static let opaque = 250

    let width: Int
    let height: Int
    let bytes: [UInt8]
    let colorSpace: CGColorSpace

    init(width: Int, height: Int, bytes: [UInt8], colorSpace: CGColorSpace) {
        self.width = width
        self.height = height
        self.bytes = bytes
        self.colorSpace = colorSpace
    }

    /// Reads the picture, scaled down when its longer side has more than `maximumSide` pixels.
    init?(_ image: CGImage, maximumSide: Int = .max) {
        let scale = min(1, CGFloat(maximumSide) / CGFloat(max(image.width, image.height)))
        let width = max(1, Int(CGFloat(image.width) * scale)), height = max(1, Int(CGFloat(image.height) * scale))
        let space = image.colorSpace?.model == .rgb ? image.colorSpace! : CGColorSpaceCreateDeviceRGB()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        self.init(width: width, height: height, bytes: bytes, colorSpace: space)
    }

    /// Whether the picture has an alpha channel. It may still be opaque everywhere.
    static func hasAlpha(_ image: CGImage) -> Bool {
        ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    }

    var isSeeThrough: Bool {
        stride(from: 3, to: bytes.count, by: 4).contains { bytes[$0] < Self.opaque }
    }

    /// The colour of one pixel, counted along the rows, or nil when it lets the background through.
    func color(at pixel: Int) -> CGColor? {
        let channels = bytes[(pixel * 4)..<(pixel * 4 + 4)].map { CGFloat($0) }
        guard channels[3] >= CGFloat(Self.opaque) else { return nil }
        return CGColor(colorSpace: colorSpace, components: channels[..<3].map { min(1, $0 / channels[3]) } + [1])
    }

    /// The colour all the given sides have in common, or nil when they differ or are transparent.
    func evenColor(along sides: Set<PictureSide>) -> CGColor? {
        guard width > 0, height > 0, let first = sides.first else { return nil }
        let start = first == .right ? width - 1 : first == .bottom ? (height - 1) * width : 0
        let isEven = sides.allSatisfy { side in
            switch side {
            case .left: isColumn(0, in: 0..<height, like: start)
            case .right: isColumn(width - 1, in: 0..<height, like: start)
            case .top: isRow(0, like: start)
            case .bottom: isRow(height - 1, like: start)
            }
        }
        return isEven ? color(at: start) : nil
    }

    /// The margins around the content, when all four corners show the same colour and something else is
    /// between them.
    func margins() -> PictureMargins? {
        guard width > 0, height > 0 else { return nil }
        let corners = [width - 1, (height - 1) * width, height * width - 1]
        guard corners.allSatisfy({ matches($0, 0) }),
              let top = (0..<height).first(where: { !isRow($0, like: 0) }),
              let bottom = (0..<height).last(where: { !isRow($0, like: 0) }),
              let left = (0..<width).first(where: { !isColumn($0, in: top..<(bottom + 1), like: 0) }),
              let right = (0..<width).last(where: { !isColumn($0, in: top..<(bottom + 1), like: 0) })
        else { return nil }
        return PictureMargins(top: top, left: left, bottom: height - 1 - bottom, right: width - 1 - right)
    }

    private func isRow(_ y: Int, like reference: Int) -> Bool {
        (y * width..<(y + 1) * width).allSatisfy { matches($0, reference) }
    }

    private func isColumn(_ x: Int, in rows: Range<Int>, like reference: Int) -> Bool {
        rows.allSatisfy { matches($0 * width + x, reference) }
    }

    private func matches(_ pixel: Int, _ reference: Int) -> Bool {
        (0..<4).allSatisfy { abs(Int(bytes[pixel * 4 + $0]) - Int(bytes[reference * 4 + $0])) <= Self.tolerance }
    }
}
