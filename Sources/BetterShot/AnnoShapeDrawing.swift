import AppKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Draws a document's shapes into a `CGContext`.
///
/// The canvas and the exporter both come through here, differing only in the transform they pass
/// and the resolution of the screenshot they hand over - which is what makes the preview a true
/// reduction of the export rather than a second implementation that happens to agree.
///
/// On the canvas, the screenshot first goes under every highlighter stroke, for the stroke to multiply
/// with. Then come three passes, in this order:
///  1. Redactions, which transform screenshot pixels and so must sit under everything.
///  2. The spotlight: one dimming layer over the image with a hole punched per highlight shape.
///  3. Every other shape, in z-order. Pictures are part of what a redaction covers and the spotlight
///     dims, but they are drawn in this pass, so each one gets its share of both here.
enum AnnoShapeDrawing {
    /// Everything a draw needs to know about where the page sits and what it is drawn over.
    struct Target {
        /// Page space -> context space.
        var transform: CGAffineTransform
        /// The image's extent in page units.
        var pageSize: CGSize
        /// The pixels currently under a context-space rect, for redactions to process.
        ///
        /// A closure rather than an image because the two callers sample different things: the
        /// canvas hands back a crop of the screenshot, while the exporter snapshots the composed
        /// context so a blur picks up the background behind a transparent screenshot too.
        var sample: ((CGRect) -> CGImage?)?
        /// The pixels of `sample` for one page unit. Blurs and blocks are measured in page units, so
        /// that a low-resolution preview shows what the export will have.
        var sampleScale: CGFloat = 1
        /// The part of the page that `sample` can read, nil for all of it.
        var sampleLimit: CGRect?
        /// The added picture that `sample` reads, nil for the screenshot.
        var sampledPicture: AnnoShape?
        /// Clip applied to the spotlight layer and the highlighter, so they follow a rounded
        /// screenshot frame.
        var spotlightClip: CGPath?
        /// True for the canvas, whose `NSView` is flipped, false for the export bitmap. Core
        /// Graphics lays an image into the rect it is given the same way up either way, so the
        /// flipped case has to invert it back.
        var isFlippedContext = false
        /// True where a redaction must replace the pixels it was made from, because they are drawn in
        /// the same layer and would show through its transparent parts.
        var replacesPixels = false

        /// The screenshot when it lies under this context instead of in it. A highlighter needs its
        /// pixels to multiply with.
        var backdrop: CGImage?
        /// The text that is being typed into. A text view shows its letters, the rest is drawn here.
        var editedText: AnnoShapeID?

        var pageRect: CGRect { CGRect(origin: .zero, size: pageSize) }
        /// Context units per page unit.
        var scale: CGFloat { hypot(transform.a, transform.b) }
    }

    nonisolated(unsafe) private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    static func draw(
        _ document: AnnoDocument,
        in context: CGContext,
        target: Target
    ) {
        let shapes = document.paintOrder

        for shape in shapes where shape.isMarker {
            drawBackdrop(under: shape, in: context, target: target)
        }

        var covers: [Cover] = []
        for shape in shapes where shape.isRedaction {
            var layered = target
            if target.backdrop != nil {
                layered.sample = { [covers] in sample($0, under: covers, target: target) }
                // The next samples are made with the same pixels, and the export has one layer for all.
                layered.replacesPixels = true
            }
            guard let paint = drawRedaction(shape, in: context, target: layered),
                  let bounds = document.pageBounds(shape.id) else { continue }
            covers.append((bounds.cgRect.applying(target.transform), paint))
        }

        let highlights = shapes.filter { $0.isHighlight }
        drawSpotlight(highlights, in: context, target: target)

        for (index, shape) in shapes.enumerated() where !shape.isRedaction && !shape.isHighlight {
            if shape.imageProps != nil, let bounds = document.pageBounds(shape.id) {
                let covering = shapes[index...].filter { above in
                    above.isRedaction && document.pageBounds(above.id)?.collides(bounds) == true
                }
                if !covering.isEmpty || !highlights.isEmpty {
                    drawPicture(
                        shape, bounds: bounds, under: covering, highlights: highlights,
                        document: document, in: context, target: target
                    )
                    continue
                }
            }
            drawShape(shape, document: document, in: context, target: target)
        }
    }

    // MARK: - One shape

    static func drawShape(
        _ shape: AnnoShape,
        document: AnnoDocument,
        in context: CGContext,
        target: Target
    ) {
        let elements = document.renderElements(shape.id)
        guard !elements.isEmpty else { return }
        let full = shape.pageTransform.cgAffineTransform.concatenating(target.transform)
        // One layer for the whole object, so that its parts neither show through each other nor
        // throw shadows on each other.
        let isLayered = !shape.isMarker && (shape.opacity < 1 || shape.shadow == true)

        context.saveGState()
        if shape.isMarker {
            clipToPicture(in: context, target: target)
            context.setBlendMode(.multiply)
        }
        if shape.opacity < 1 { context.setAlpha(shape.opacity) }
        if isLayered {
            beginLayer(for: shape, elements: elements, document: document, in: context, target: target)
        }
        context.concatenate(full)

        for element in elements {
            switch element.content {
            // The text view never mirrors its letters, so an outline would not fit behind them then.
            case .glyphs where shape.id == target.editedText && (element.fill != nil || shape.isMirrored):
                break
            case let .path(path), let .glyphs(path):
                if let fill = element.fill {
                    context.saveGState()
                    if element.softShadow > 0 { apply(softShadow(size: element.softShadow * target.scale), to: context) }
                    context.addPath(path)
                    context.setFillColor(fill.cgColor)
                    context.fillPath(using: element.usesEvenOddFill ? .evenOdd : .winding)
                    context.restoreGState()
                }
                if let stroke = element.stroke {
                    context.addPath(path)
                    context.setStrokeColor(stroke.cgColor)
                    context.setLineWidth(element.strokeWidth)
                    context.setLineCap(.round)
                    context.setLineJoin(.round)
                    if element.dashes.isEmpty {
                        context.setLineDash(phase: 0, lengths: [])
                    } else {
                        context.setLineDash(phase: element.dashPhase, lengths: element.dashes)
                    }
                    context.strokePath()
                    context.setLineDash(phase: 0, lengths: [])
                }
            case let .numbered(props):
                drawNumbered(props, in: context)
            case let .picture(props):
                drawPicture(props, in: context, isCanvas: target.isFlippedContext)
            case .redaction, .spotlight:
                // Handled by their own passes, which need the screenshot underneath.
                break
            }
        }
        if isLayered { context.endTransparencyLayer() }
        context.restoreGState()
    }

    // MARK: - Picture

    private static func drawPicture(_ props: ImageProps, in context: CGContext, isCanvas: Bool) {
        let rect = CGRect(x: 0, y: 0, width: props.w, height: props.h)
        let device = context.userSpaceToDeviceSpaceTransform
        let longEdge = Swift.max(rect.width * hypot(device.a, device.b), rect.height * hypot(device.c, device.d))
        guard let image = props.picture.image(
            longEdge: isCanvas ? Swift.min(longEdge, AnnoPicture.maximumCanvasPixels) : longEdge
        ) else { return }

        context.saveGState()
        // Core Graphics draws an image upwards, and shape space points down in every target.
        context.translateBy(x: 0, y: rect.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        context.restoreGState()
    }

    /// A picture with redactions above it, or in a page with a spotlight. Both work on the picture's own
    /// pixels in a layer of its own. So nothing sharp is left under the covered parts, other shapes don't
    /// bleed into them, and what shows through the picture is not dimmed twice.
    private static func drawPicture(
        _ shape: AnnoShape,
        bounds: Box,
        under redactions: [AnnoShape],
        highlights: [AnnoShape],
        document: AnnoDocument,
        in context: CGContext,
        target: Target
    ) {
        var layer = target
        layer.replacesPixels = true
        layer.sampleScale = 1
        layer.sampleLimit = bounds.cgRect
        layer.sampledPicture = shape
        // The redactions above find the ones below them too: a weak one must not show again what a strong
        // one hides.
        var covers: [Cover] = []

        context.saveGState()
        context.beginTransparencyLayer(in: bounds.cgRect.applying(target.transform), auxiliaryInfo: nil)
        drawShape(shape, document: document, in: context, target: target)
        for redaction in redactions {
            layer.sample = { [covers] in pixels(of: shape, at: $0, under: covers, document: document, target: target) }
            guard let paint = drawRedaction(redaction, in: context, target: layer),
                  let bounds = document.pageBounds(redaction.id) else { continue }
            covers.append((bounds.cgRect.applying(target.transform), paint))
        }
        drawSpotlight(highlights, in: context, target: target, blendMode: .sourceAtop)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private static let maximumSamplePixels: CGFloat = 67_108_864

    /// One picture's pixels at a context rect, upright and at the page's own resolution, which is what a
    /// redaction finds when it samples the screenshot. `covers` are the redactions that lie between the two.
    private static func pixels(
        of shape: AnnoShape, at rect: CGRect, under covers: [Cover], document: AnnoDocument, target: Target
    ) -> CGImage? {
        guard target.scale > 0, rect.width > 0, rect.height > 0 else { return nil }
        // A picture can be enlarged beyond any bitmap. A redaction made from fewer pixels is only coarser.
        let unitsPerPixel = Swift.max(target.scale, (rect.width * rect.height / maximumSamplePixels).squareRoot())
        guard let bitmap = CGContext(
            data: nil,
            width: Swift.max(1, Int((rect.width / unitsPerPixel).rounded())),
            height: Swift.max(1, Int((rect.height / unitsPerPixel).rounded())),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        setCoordinates(of: rect, in: bitmap, target: target)
        drawShape(shape, document: document, in: bitmap, target: target)
        for cover in covers where cover.bounds.intersects(rect) { cover.paint(bitmap) }
        return bitmap.makeImage()
    }

    /// Lets a bitmap take what is drawn at a context rect.
    private static func setCoordinates(of rect: CGRect, in bitmap: CGContext, target: Target) {
        let width = CGFloat(bitmap.width) / rect.width, height = CGFloat(bitmap.height) / rect.height
        // The origin of a bitmap is at the bottom, where the canvas has its largest y.
        bitmap.scaleBy(x: width, y: target.isFlippedContext ? -height : height)
        bitmap.translateBy(x: -rect.minX, y: target.isFlippedContext ? -rect.maxY : -rect.minY)
    }

    // MARK: - Numbered callout

    private static func drawNumbered(_ props: NumberedProps, in context: CGContext) {
        let rect = CGRect(x: 0, y: 0, width: props.diameter, height: props.diameter)
        let isOutline = props.style == .outline
        let outlineWidth = Swift.max(1, props.diameter * (isOutline ? 0.08 : 0.055))
        let fill = isOutline ? props.swatch.contrastNSColor : props.swatch.nsColor

        context.setFillColor(fill.cgColor)
        context.setStrokeColor((isOutline ? props.swatch.nsColor : props.swatch.numberedCircleOutlineNSColor).cgColor)
        context.setLineWidth(outlineWidth)
        if let tip = props.tailTip {
            let radius = props.diameter / 2
            let outline = CGMutablePath()
            outline.addLines(
                between: CounterNumbering.pointer(
                    radius: radius,
                    tip: CGPoint(x: tip.x - radius, y: tip.y - radius),
                    inset: outlineWidth / 2
                ),
                transform: CGAffineTransform(translationX: radius, y: radius)
            )
            outline.closeSubpath()
            context.setLineJoin(.round)
            // The fill reaches under the line, and gets the line's round corners.
            context.saveGState()
            context.setStrokeColor(fill.cgColor)
            context.addPath(outline)
            context.drawPath(using: .fillStroke)
            context.restoreGState()
            context.addPath(outline)
            context.strokePath()
        } else {
            context.fillEllipse(in: rect)
            context.strokeEllipse(in: rect.insetBy(dx: outlineWidth / 2, dy: outlineWidth / 2))
        }

        // The digits go through the same glyph-outline path text uses, so a rotated callout's
        // number rotates with it and needs no flipped graphics context.
        let text = props.label
        // Two letters are wider than two digits.
        let digits = props.usesLetters == true && text.count > 1 ? text.count + 1 : text.count
        var textProps = TextProps()
        textProps.text = text
        textProps.swatch = props.swatch
        textProps.fontSize = props.diameter * numberedFontScale(digits: digits)
        textProps.fontFamily = .pro
        textProps.isBold = true
        textProps.align = .start

        let path = TextMeasure.glyphPath(textProps)
        let glyphBounds = path.boundingBoxOfPath
        var transform = CGAffineTransform(
            // Centre the visible outlines rather than their TextKit line box. The line box carries
            // asymmetric ascent/descent padding, which makes digits appear slightly low.
            translationX: props.diameter / 2 - glyphBounds.midX,
            y: props.diameter / 2 - glyphBounds.midY
        )
        guard let positioned = path.copy(using: &transform) else { return }
        context.addPath(positioned)
        context.setFillColor((isOutline ? props.swatch.nsColor : props.swatch.numberedCircleTextNSColor).cgColor)
        context.fillPath(using: .winding)
    }

    private static func numberedFontScale(digits: Int) -> Double {
        if digits <= 2 { return 0.54 }
        if digits == 3 { return 0.44 }
        return 0.34
    }

    // MARK: - Shadow and opacity

    /// Starts the layer that an object is drawn into, only as large as the object and its shadow.
    private static func beginLayer(
        for shape: AnnoShape,
        elements: [RenderElement],
        document: AnnoDocument,
        in context: CGContext,
        target: Target
    ) {
        var bounds = document.geometry(shape).bounds.cgRect
        for element in elements {
            guard let path = element.cgPath else { continue }
            let reach = element.softShadow * 0.6 + (element.stroke == nil ? 0 : element.strokeWidth / 2)
            bounds = bounds.union(path.boundingBoxOfPath.insetBy(dx: -reach, dy: -reach))
        }

        // The size follows the object rather than the picture, so cropping or enlarging the picture
        // leaves the shadow as it is.
        let size: Double = switch shape.kind {
        case let .text(props): props.fontSize
        case let .numbered(props): props.diameter * 0.8
        case .geo, .draw, .arrow: shape.strokeWidth * 5
        default: Double(Swift.min(bounds.width, bounds.height)) * 0.16
        }
        let shadow = shape.shadow == true ? objectShadow(size: size * target.scale) : nil
        let reach = (shadow?.shadowBlurRadius ?? 0) * 1.5 + 2
        context.clip(to: bounds
            .applying(shape.pageTransform.cgAffineTransform)
            .applying(target.transform)
            .insetBy(dx: -reach, dy: -reach))
        if let shadow { apply(shadow, to: context) }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
    }

    /// The shadow of the letters while a text view shows them. A box and an outline still come from
    /// here, with their shadow.
    static func letterShadow(of shape: AnnoShape, scale: Double) -> NSShadow? {
        guard let props = shape.textProps else { return nil }
        switch props.style ?? .plain {
        case .shadow: return softShadow(size: props.fontSize * scale)
        case .plain, .typewriter: return shape.shadow == true ? objectShadow(size: props.fontSize * scale) : nil
        case .outline, .box, .roundedBox, .outlinedBox: return nil
        }
    }

    private static func objectShadow(size: Double) -> NSShadow {
        shadow(offset: size * 0.09, blur: size * 0.25, opacity: 0.45)
    }

    private static func softShadow(size: Double) -> NSShadow {
        shadow(offset: size * 0.06, blur: size * 0.22, opacity: 0.55)
    }

    /// A black shadow that falls downwards. It is measured in the context's own units, whatever the
    /// current transform is, and upwards is positive on the flipped canvas too.
    private static func shadow(offset: Double, blur: Double, opacity: Double) -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -offset)
        shadow.shadowBlurRadius = blur
        shadow.shadowColor = .black.withAlphaComponent(opacity)
        return shadow
    }

    private static func apply(_ shadow: NSShadow, to context: CGContext) {
        context.setShadow(
            offset: shadow.shadowOffset, blur: shadow.shadowBlurRadius, color: shadow.shadowColor?.cgColor
        )
    }

    // MARK: - Highlighter

    /// Puts the screenshot into this context under a highlighter stroke, where it isn't already.
    private static func drawBackdrop(under shape: AnnoShape, in context: CGContext, target: Target) {
        guard let backdrop = target.backdrop, let props = shape.drawProps, target.scale > 0 else { return }
        context.saveGState()
        clipToPicture(in: context, target: target)
        var transform = shape.pageTransform.cgAffineTransform.concatenating(target.transform)
        // A little more than the stroke, so that its soft edge has the screenshot under it as well.
        let path = AnnoShapeRenderer.markerPath(props, outset: 2 / target.scale)
        if let placed = path.copy(using: &transform) {
            context.addPath(placed)
            context.clip()
            // Two strokes can overlap, and a transparent screenshot must not get denser there.
            context.setBlendMode(.copy)
            context.interpolationQuality = .medium
            drawUpright(backdrop, in: target.pageRect.applying(target.transform), context: context, target: target)
        }
        context.restoreGState()
    }

    /// Keeps the spotlight and the highlighter on the screenshot.
    private static func clipToPicture(in context: CGContext, target: Target) {
        if let clip = target.spotlightClip {
            context.addPath(clip)
            context.clip()
        } else {
            context.clip(to: target.pageRect.applying(target.transform))
        }
    }

    private static func drawUpright(_ image: CGImage, in rect: CGRect, context: CGContext, target: Target) {
        if target.isFlippedContext {
            context.translateBy(x: 0, y: rect.midY)
            context.scaleBy(x: 1, y: -1)
            context.translateBy(x: 0, y: -rect.midY)
        }
        context.draw(image, in: rect)
    }

    // MARK: - Spotlight

    private static func drawSpotlight(
        _ shapes: [AnnoShape], in context: CGContext, target: Target, blendMode: CGBlendMode = .normal
    ) {
        guard !shapes.isEmpty else { return }

        context.saveGState()
        clipToPicture(in: context, target: target)

        context.setBlendMode(blendMode)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.setBlendMode(.normal)
        context.setFillColor(
            NSColor.black.withAlphaComponent(AnnotationHighlightMetrics.overlayOpacity).cgColor
        )
        context.fill(target.pageRect.applying(target.transform))

        context.saveGState()
        context.setBlendMode(.clear)
        for shape in shapes {
            guard case let .highlight(props) = shape.kind else { continue }
            var transform = shape.pageTransform.cgAffineTransform.concatenating(target.transform)
            // Built with the transform baked in, so a rotated highlight punches a rotated hole.
            context.addPath(CGPath(
                rect: CGRect(x: 0, y: 0, width: props.w, height: props.h),
                transform: &transform
            ))
            context.fillPath()
        }
        context.restoreGState()

        context.endTransparencyLayer()
        context.restoreGState()
    }

    // MARK: - Redaction

    /// A drawn redaction: the part of the context that it covers, and how to draw its pixels again.
    private typealias Cover = (bounds: CGRect, paint: (CGContext) -> Void)

    @discardableResult
    private static func drawRedaction(
        _ shape: AnnoShape,
        in context: CGContext,
        target: Target
    ) -> ((CGContext) -> Void)? {
        if let props = shape.redactionProps, props.kind == .blackout || props.seed != nil {
            return drawReplacement(props, of: shape, in: context, target: target)
        }
        guard case let .redaction(props) = shape.kind, let sample = target.sample else { return nil }

        // Sample the axis-aligned bounding box in context space, process it upright, then lay it
        // back down clipped to the shape's own rotated rect. A rotated blur then blurs the pixels
        // it actually covers rather than smearing along the screen axes.
        let localRect = CGRect(x: 0, y: 0, width: props.w, height: props.h)
        let full = shape.pageTransform.cgAffineTransform.concatenating(target.transform)
        let limit = target.sampleLimit?.applying(target.transform) ?? .infinite
        let contextBounds = localRect.applying(full).intersection(limit).integral
        guard contextBounds.width >= 1, contextBounds.height >= 1 else { return nil }

        guard let sampled = sample(contextBounds) else { return nil }
        let scale = target.sampleScale * CGFloat(props.scale ?? 1)
        let processed: CGImage? = switch props.kind {
        case .blur: blurred(sampled, density: props.density, scale: scale)
        case .pixelate: pixelated(sampled, density: props.density, scale: scale)
        case .blackout: nil
        }
        guard let processed else { return nil }

        let paint = { (context: CGContext) in
            context.saveGState()
            context.concatenate(full)
            context.clip(to: localRect)
            // Back to context space, where the sampled rect is axis-aligned.
            context.concatenate(full.inverted())
            context.interpolationQuality = props.kind == .pixelate ? .none : .high
            if target.replacesPixels { context.setBlendMode(.copy) }
            drawUpright(processed, in: contextBounds, context: context, target: target)
            context.restoreGState()
        }
        paint(context)
        return paint
    }

    /// On the canvas, a sample is a part of the screenshot itself. The redactions further down belong into
    /// it: the export finds them in its picture, and nobody should see again what they hide.
    private static func sample(_ rect: CGRect, under covers: [Cover], target: Target) -> CGImage? {
        guard let image = target.sample?(rect) else { return nil }
        let reached = covers.filter { $0.bounds.intersects(rect) }
        guard !reached.isEmpty else { return image }
        guard let bitmap = reduced(image, width: image.width, height: image.height) else { return nil }
        setCoordinates(of: rect, in: bitmap, target: target)
        for cover in reached { cover.paint(bitmap) }
        return bitmap.makeImage()
    }

    private static func blurred(_ image: CGImage, density: Double, scale: CGFloat) -> CGImage? {
        let radius = RedactionImageProcessor.blurRadius(for: CGFloat(density))
        // Nothing is left to see before the radius is as long as the sample, whatever the scale says.
        let limit = Swift.max(radius, CGFloat(Swift.max(image.width, image.height)))
        return blurred(CIImage(cgImage: image), radius: Swift.min(radius * scale, limit))
    }

    private static func blurred(_ input: CIImage, radius: CGFloat) -> CGImage? {
        let filter = CIFilter.gaussianBlur()
        filter.inputImage = input.clampedToExtent()
        filter.radius = Float(radius)
        guard let output = filter.outputImage else { return nil }
        return ciContext.createCGImage(output, from: input.extent)
    }

    private static func pixelated(_ image: CGImage, density: Double, scale: CGFloat) -> CGImage? {
        let block = Swift.max(1, RedactionImageProcessor.pixelBlockSize(for: CGFloat(density)) * scale)
        return reduced(
            image,
            width: Swift.max(1, Int(CGFloat(image.width) / block)),
            height: Swift.max(1, Int(CGFloat(image.height) / block))
        )?.makeImage()
    }

    /// An image scaled down to one pixel per block.
    private static func reduced(_ image: CGImage, width: Int, height: Int) -> CGContext? {
        // Core Graphics draws RGBA only in an RGB space, and a gray screenshot has another one.
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.interpolationQuality = .medium
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    /// The redactions that don't show the averages of the original: one solid color, or blocks that are
    /// changed at random before anything else happens to them.
    private static func drawReplacement(
        _ props: RedactionProps,
        of shape: AnnoShape,
        in context: CGContext,
        target: Target
    ) -> (CGContext) -> Void {
        let pageTransform = shape.pageTransform.cgAffineTransform
        let localRect = CGRect(x: 0, y: 0, width: props.w, height: props.h)
        let full = pageTransform.concatenating(target.transform)

        // Whole page units, so that every zoom and every resolution has the same blocks.
        let region = localRect.applying(pageTransform).integral.intersection(target.sampleLimit ?? target.pageRect)
        let contextRegion = region.applying(target.transform)
        let hasBlocks = props.kind != .blackout && region.width >= 1 && region.height >= 1
        let blocks = hasBlocks
            ? target.sample?(contextRegion).flatMap { image in
                scrambled(image, of: shape, props: props, size: region.size, picture: target.sampledPicture)
            } : nil

        let paint = { (context: CGContext) in
            context.saveGState()
            if let picture = target.sampledPicture, let props = picture.imageProps {
                // Beside a turned picture there is nothing to cover. Its soft edge belongs to it.
                var transform = picture.pageTransform.cgAffineTransform.concatenating(target.transform)
                let frame = CGRect(x: 0, y: 0, width: props.w, height: props.h).insetBy(dx: -1, dy: -1)
                context.addPath(CGPath(rect: frame, transform: &transform))
                context.clip()
            }
            context.concatenate(full)
            if props.kind == .blackout {
                context.setFillColor((props.swatch ?? .black).nsColor.withAlphaComponent(1).cgColor)
                context.fill(localRect)
            } else if hasBlocks {
                context.clip(to: localRect)
                context.concatenate(full.inverted())
                // A transparent screenshot must not show its own pixels through the blocks.
                context.setBlendMode(.copy)
                if let blocks {
                    context.interpolationQuality = props.kind == .pixelate ? .none : .high
                    drawUpright(blocks, in: contextRegion, context: context, target: target)
                } else {
                    // Whatever went wrong, the original must not stay readable.
                    context.setFillColor(NSColor.black.cgColor)
                    context.fill(contextRegion)
                }
            }
            context.restoreGState()
        }
        paint(context)
        return paint
    }

    /// - Parameters:
    ///   - size: the size of the covered area in page units.
    ///   - picture: the added picture that `image` is a part of.
    private static func scrambled(
        _ image: CGImage, of shape: AnnoShape, props: RedactionProps, size: CGSize, picture: AnnoShape?
    ) -> CGImage? {
        let density = RedactionImageProcessor.pixelBlockSize(for: CGFloat(props.density)), scale = props.scale ?? 1
        let block = (props.kind == .blur ? Swift.max(12, density) : density) * CGFloat(scale)
        let (columns, rows) = RedactionScramble.grid(for: size, block: Swift.max(1, block))
        guard let seed = props.seed,
              let small = reduced(image, width: columns, height: rows),
              let data = small.data else { return nil }

        let bytes = data.bindMemory(to: UInt8.self, capacity: columns * rows * 4)
        let averages = [UInt8](UnsafeBufferPointer(start: bytes, count: columns * rows * 4))
        // A copy, every change of the object, and every picture under it gets noise of its own.
        let geometry = [shape.x, shape.y, shape.rotation, props.w, props.h, props.density, scale]
        let key = "\(seed) \(shape.id.raw) \(geometry) \(shape.isMirrored) \(picture?.id.raw ?? "")"
        guard let changed = RedactionScramble.scrambled(averages, columns: columns, rows: rows, key: key) else { return nil }
        bytes.update(from: changed, count: changed.count)
        guard let blocks = small.makeImage() else { return nil }
        guard props.kind == .blur else { return blocks }

        let enlarged = CIImage(cgImage: blocks).samplingNearest().transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        return blurred(enlarged, radius: 6)
    }
}
