import AppKit

/// What goes into the area that the crop frame adds around the picture.
enum CropFill: Hashable {
    /// The color at the picture's edges when it is even there, else nothing.
    case automatic
    case transparent
    case color(AnnotationSwatch)
}

/// Commands that give the image another canvas or another size. Each one is one undo step, writes a new
/// file, and takes the objects along.
extension AnnotationEditorModel {
    /// Makes the canvas as large as `crop`, which is normalized to the picture and reaches beyond it.
    func expandCanvas(to crop: CGRect, fill: CGColor?) {
        let left = (crop.minX * imageSize.width).rounded(), right = (crop.maxX * imageSize.width).rounded()
        let top = (crop.minY * imageSize.height).rounded(), bottom = (crop.maxY * imageSize.height).rounded()
        changeCanvas {
            try place(
                CGRect(origin: CGPoint(x: -left, y: -top), size: imageSize),
                on: CGSize(width: right - left, height: bottom - top),
                fill: fill
            )
        }
    }

    /// Puts another picture beside this one. What the two leave free stays transparent.
    func combine(_ picture: AnnoPicture, on side: PictureSide, keepingSize: Bool) {
        changeCanvas {
            guard let size = picture.pixelSize else { throw AnnotationImageComposer.Failure.unreadable }
            let joined = AnnotationPictureLayout.joined(imageSize, with: size, on: side, keepingSize: keepingSize)
            guard joined.size.width * joined.size.height <= AnnotationPictureLayout.maximumPixels else {
                throw AnnotationImageComposer.Failure.tooLarge
            }
            guard let image = picture.image(longEdge: max(joined.added.width, joined.added.height)) else {
                throw AnnotationImageComposer.Failure.unreadable
            }
            let added = AnnotationImageComposer.Layer(image: image, rect: joined.added)
            try place(joined.picture, beside: added, on: joined.size)
        }
    }

    /// Gives the content the same margin on every side, by taking from the picture's even margins and
    /// adding to them.
    func autoBalance() {
        changeCanvas {
            guard let baseImageURL else { return }
            let pixels = try AnnotationPixels(AnnotationImageComposer.image(at: baseImageURL))
            guard let pixels, var margins = pixels.margins() else {
                balanceMessage = "There is no even margin around the content."
                return
            }
            // An object that lies on the margin is content too.
            for bounds in shapes.compactMap({ engine.document.pageBounds($0.id) }) {
                margins.left = Int(min(Double(margins.left), max(0, bounds.minX)))
                margins.top = Int(min(Double(margins.top), max(0, bounds.minY)))
                margins.right = Int(min(Double(margins.right), max(0, engine.page.maxX - bounds.maxX)))
                margins.bottom = Int(min(Double(margins.bottom), max(0, engine.page.maxY - bounds.maxY)))
            }
            guard let balanced = AnnotationPictureLayout.balanced(margins, in: imageSize) else {
                balanceMessage = "The margins are even already."
                return
            }
            try place(balanced.picture, on: balanced.size, fill: pixels.color(at: 0))
        }
    }

    /// The size that counts as 100 % when the image is resized.
    var resizeOriginalSize: CGSize {
        resizeSourceURL.flatMap(ScreenshotImageLoader.imageSize(at:)) ?? imageSize
    }

    /// Always starts from the picture with all its pixels, so sizes that follow each other cost no quality.
    func resizeImage(to size: CGSize) {
        guard size != imageSize else { return }
        changeCanvas {
            guard let source = stableResizeSource() else { throw AnnotationImageComposer.Failure.notWritten }
            let isOriginal = ScreenshotImageLoader.imageSize(at: source) == size
            replaceImage(
                with: isOriginal ? source : try AnnotationImageComposer.resized(source, to: size),
                size: size,
                placing: CGRect(origin: .zero, size: size),
                resizedFrom: isOriginal ? nil : source
            )
        }
    }

    private func changeCanvas(_ change: () throws -> Void) {
        guard !isCropping, !isSmartRedacting, previewImage != nil else { return }
        commitTextEditing()
        errorMessage = nil
        balanceMessage = nil
        do { try change() } catch { errorMessage = error.localizedDescription }
    }

    private func place(
        _ picture: CGRect, beside added: AnnotationImageComposer.Layer? = nil, on size: CGSize, fill: CGColor? = nil
    ) throws {
        guard let baseImageURL else { return }
        let present = AnnotationImageComposer.Layer(image: try AnnotationImageComposer.image(at: baseImageURL), rect: picture)
        let url = try AnnotationImageComposer.compose(
            [present] + (added.map { [$0] } ?? []), on: size, fill: fill, keepingResolutionOf: baseImageURL
        )
        replaceImage(with: url, size: size, placing: picture)
    }
}
