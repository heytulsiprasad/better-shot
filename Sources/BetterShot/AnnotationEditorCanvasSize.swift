import AppKit

/// What goes into the area that the crop frame adds around the picture.
enum CropFill: Hashable {
    /// The color at the picture's edges when it is even there, else nothing.
    case automatic
    case transparent
    case color(AnnotationSwatch)
}

/// Why Auto Balance left the image as it is, which is no error.
private nonisolated enum BalanceNotice: String, Error {
    case noMargin = "There is no even margin around the content."
    case even = "The margins are even already."
}

/// Commands that give the image another canvas or another size. Each one is one undo step, writes a new
/// file, and takes the objects along.
extension AnnotationEditorModel {
    /// Makes the canvas as large as `crop`, which is normalized to the picture and reaches beyond it.
    func expandCanvas(to crop: CGRect) {
        guard let baseImageURL else { return }
        let left = (crop.minX * imageSize.width).rounded(), right = (crop.maxX * imageSize.width).rounded()
        let top = (crop.minY * imageSize.height).rounded(), bottom = (crop.maxY * imageSize.height).rounded()
        let picture = CGRect(origin: CGPoint(x: -left, y: -top), size: imageSize)
        let fill = cropFillColor
        // Right after the drag the color at the edges may not be known yet.
        let unknownSides = cropFill == .automatic && cropPixels == nil ? cropGrowingSides : []
        changeCanvas {
            let found = try unknownSides.isEmpty ? nil : AnnotationPixels(AnnotationImageComposer.image(at: baseImageURL))
            return try AnnotationImageComposer.canvas(
                with: baseImageURL, in: picture, on: CGSize(width: right - left, height: bottom - top),
                fill: found?.evenColor(along: unknownSides) ?? fill
            )
        }
    }

    /// Puts another picture beside this one. What the two leave free stays transparent.
    func combine(_ picture: AnnoPicture, on side: PictureSide, keepingSize: Bool) {
        guard !isCropping, let baseImageURL else { return }
        let imageSize = imageSize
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
            return try AnnotationImageComposer.canvas(with: baseImageURL, in: joined.picture, beside: added, on: joined.size)
        }
    }

    /// Gives the content the same margin on every side, by taking from the picture's even margins and
    /// adding to them.
    func autoBalance() {
        guard !isCropping, let baseImageURL else { return }
        commitTextEditing()
        let imageSize = imageSize
        let objects = shapes.compactMap { engine.document.pageBounds($0.id)?.cgRect }
        changeCanvas {
            let pixels = try AnnotationPixels(AnnotationImageComposer.image(at: baseImageURL))
            guard let pixels, var margins = pixels.margins() else { throw BalanceNotice.noMargin }
            // An object that lies on the margin is content too.
            for bounds in objects {
                margins.left = Int(min(CGFloat(margins.left), max(0, bounds.minX)))
                margins.top = Int(min(CGFloat(margins.top), max(0, bounds.minY)))
                margins.right = Int(min(CGFloat(margins.right), max(0, imageSize.width - bounds.maxX)))
                margins.bottom = Int(min(CGFloat(margins.bottom), max(0, imageSize.height - bounds.maxY)))
            }
            guard let balanced = AnnotationPictureLayout.balanced(margins, in: imageSize) else { throw BalanceNotice.even }
            return try AnnotationImageComposer.canvas(
                with: baseImageURL, in: balanced.picture, on: balanced.size, fill: pixels.color(at: 0)
            )
        }
    }

    /// The size that counts as 100 % when the image is resized.
    var resizeOriginalSize: CGSize {
        resizeSourceURL.flatMap(ScreenshotImageLoader.imageSize(at:)) ?? imageSize
    }

    /// Always starts from the picture with all its pixels, so sizes that follow each other cost no quality.
    func resizeImage(to size: CGSize) {
        guard !isCropping, size != imageSize else { return }
        guard let source = stableResizeSource() else {
            errorMessage = AnnotationImageComposer.Failure.notWritten.localizedDescription
            return
        }
        let isOriginal = ScreenshotImageLoader.imageSize(at: source) == size
        changeCanvas(resizedFrom: isOriginal ? nil : source) {
            try AnnotationImageComposer.Canvas(
                url: isOriginal ? source : AnnotationImageComposer.resized(source, to: size),
                size: size, picture: CGRect(origin: .zero, size: size)
            )
        }
    }

    /// Shows a new picture as the image, as soon as it is made. When that fails the image stays as it is, and
    /// so does the crop frame that asked for it.
    private func changeCanvas(
        resizedFrom source: URL? = nil, _ make: @escaping @Sendable () throws -> AnnotationImageComposer.Canvas
    ) {
        guard !isChangingImage, !isSmartRedacting, previewImage != nil else { return }
        commitTextEditing()
        errorMessage = nil
        balanceMessage = nil
        makeImage(make) { [self] result in
            do {
                let canvas = try result.get()
                commitTextEditing()
                replaceImage(with: canvas.url, size: canvas.size, placing: canvas.picture, resizedFrom: source)
                if errorMessage == nil { cancelCrop() }
            } catch let notice as BalanceNotice {
                balanceMessage = notice.rawValue
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
