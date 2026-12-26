//
//  AnnotationEditorModel.swift
//  BetterShot
//

import AppKit
import Observation
import SwiftUI

/// The editor window's model.
///
/// Annotations themselves live in `engine` - the ported drawing-app editor - which owns the
/// document, the selection and the pointer state machine. This type keeps the things that are
/// BetterShot's rather than the engine's: the image being edited, the background recipe, crop, zoom
/// and the inspector's current style.
@MainActor
@Observable
final class AnnotationEditorModel {
    /// The shape engine. Not observable itself, so `revision` stands in for it.
    @ObservationIgnored let engine = AnnoEditor()
    /// Bumped on every engine change. Views read this to pick up edits the engine made.
    private(set) var revision = 0

    /// The display/history image being edited. Used to match the preview item
    /// and to locate the sidecar document.
    var sourceURL: URL?
    /// The untouched image the annotations are rendered on top of. When
    /// re-editing an existing document this is the preserved base image;
    /// otherwise it is the same as `sourceURL`.
    var baseImageURL: URL?
    /// The picture at its own size, while `baseImageURL` is a resized copy of it. It stays the source of
    /// every later size, and it is what gets saved.
    private(set) var resizeSourceURL: URL?
    /// A new picture for the image that is still being made. For a long capture that takes a second or two.
    /// Nothing else may change, save, or copy the image until it is there.
    private(set) var imageChange: Task<Void, Never>?
    var isChangingImage: Bool { imageChange != nil }
    private var imageRevision = UUID()
    var previewImage: NSImage?
    /// The preview image's pixels, for the canvas's redaction passes to sample.
    @ObservationIgnored private(set) var previewCGImage: CGImage?
    /// Whether the checkerboard has to show through the picture.
    private(set) var hasTransparency = false
    /// Whether the currently displayed `previewImage` is a downscaled copy of
    /// the source (low-resolution preview preference). Exports are unaffected.
    var isPreviewDownscaled = false
    var imageSize: CGSize = .zero

    var selectedTool: AnnotationTool = .rectangle
    var selectedSwatch: AnnotationSwatch = .red
    var strokeWidth: CGFloat = 4
    var redactionDensity: CGFloat = 0.55
    /// The other styles of the tools. The engine keeps them, because it uses them for new objects.
    var toolOptions: AnnotationToolOptions {
        get {
            _ = revision
            return engine.options
        }
        set {
            engine.options = newValue
            revision &+= 1
        }
    }
    /// The picture that the engine's text lines belong to.
    @ObservationIgnored private var textLinesRevision: UUID?
    var backgroundSettings = AnnotationBackgroundSettings()
    var appliedBackgroundPresetID: AnnotationBackgroundPreset.ID?
    var errorMessage: String?
    var isSmartRedacting = false
    var smartRedactionMessage: String?
    /// What Auto Balance has to say when it changed nothing.
    var balanceMessage: String?

    // MARK: Crop
    /// Whether the modal crop overlay is currently active.
    var isCropping = false
    /// The working crop rectangle, normalized to the image (0...1, top-left
    /// origin). It can reach beyond the image, which makes the canvas larger.
    /// Only meaningful while `isCropping` is true.
    var cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// The image together with the crop frame, which is what the canvas keeps in view. It follows the
    /// frame when a drag ends, so the picture stands still under the pointer.
    private(set) var cropExtent = CropRectEditor.unit
    /// What goes into the area that the crop adds.
    var cropFill = CropFill.automatic
    /// The picture's pixels, to find an even color at its edges. Nil until the frame has grown and they are read.
    private(set) var cropPixels: AnnotationPixels?
    @ObservationIgnored private var cropPixelsTask: Task<Void, Never>?
    /// The aspect-ratio constraint applied while cropping.
    var cropAspect: CropAspectRatio = .freeform

    // MARK: Zoom & pan
    /// When `true` the canvas is scaled to fit the available viewport (default).
    var zoomToFit = true
    /// Absolute display scale used when `zoomToFit` is false.
    var manualZoomScale: CGFloat = 1
    /// Pan offset (in view points) applied when the zoomed content overflows the viewport.
    var panOffset: CGSize = .zero
    /// The live viewport size, published by `AnnotationCanvas`.
    var viewportSize: CGSize = .zero
    /// The backing scale factor of the canvas, published by `AnnotationCanvas`.
    var displayScale: CGFloat = 2

    static let minZoomPercent = 10
    static let maxZoomPercent = 400

    /// While cropping, the image is fit with this much breathing room (in
    /// points) on every side so the crop resize handles - which are centered on
    /// the crop edges - never spill outside the interactive canvas bounds.
    static let cropHandleMargin: CGFloat = 26

    // Text style defaults (applied to new text, updated when selecting existing text)
    var textFontFamily: AnnoFontFamily = .pro
    var textFontSize: CGFloat = 48
    var textIsBold = true
    var textIsItalic = false
    var textIsUnderline = false
    var textAlignment: NSTextAlignment = .left

    /// A full snapshot of the editor's image state, captured before a crop, rotation, or flip so
    /// the operation can be undone/redone.
    private struct ImageSnapshot {
        var baseImageURL: URL?
        var resizeSourceURL: URL?
        var imageSize: CGSize
        var history: AnnoEditor.HistorySnapshot
        var imageRevision: UUID
    }

    private var imageUndoStack: [ImageSnapshot] = []
    private var imageRedoStack: [ImageSnapshot] = []
    private var ownedImageURLs: Set<URL> = []

    /// Smallest crop dimension, in normalized units, derived from a pixel floor.
    private let minimumCropPixels: CGFloat = 24

    /// Longest-edge cap (in pixels) for the downscaled editing preview.
    private let previewImageMaxPixelSize: CGFloat = 2880

    init() {
        engine.onNewEdit = { [weak self] in self?.imageRedoStack.removeAll() }
        engine.onChange = { [weak self] in
            self?.revision &+= 1
        }
    }

    // MARK: - Engine surface

    var shapes: [AnnoShape] { engine.shapes }
    var bindings: [ArrowBinding] { engine.document.bindings }
    var hasAnnotations: Bool { !engine.shapes.isEmpty }
    var selectionCount: Int { engine.selectedIds.count }
    /// Whether the canvas shows a selection. A drawn object is selected too, but its tool stays on.
    var showsSelection: Bool { selectedTool == .select && selectionCount > 0 }
    var editingTextID: AnnoShapeID? { engine.editingTextId }

    var isTransformingExistingAnnotation: Bool {
        switch engine.interaction {
        case .pressing, .translating, .resizing, .rotating, .draggingArrowHandle: true
        default: false
        }
    }

    private var selectedShape: AnnoShape? {
        engine.selectedIds.count == 1 ? engine.selectedShapes.first : nil
    }

    var inspectedTool: AnnotationTool? {
        selectedShape?.tool
            ?? engine.selectedShapes.first?.tool
            ?? (selectedTool.createsAnnotation ? selectedTool : nil)
    }

    var isColorStyleAvailable: Bool { isStyleAvailable { $0.supportsColorStyle } }
    var isStrokeStyleAvailable: Bool { isStyleAvailable { $0.supportsStrokeStyle } }
    var isRedactionStyleAvailable: Bool { isStyleAvailable { $0.supportsRedactionDensityStyle } }
    var hasInspectorStyleControls: Bool { isStyleAvailable { $0.supportsColorStyle || $0.isRedactionTool } }

    private func isStyleAvailable(_ supportsStyle: (AnnotationTool) -> Bool) -> Bool {
        let selected = engine.selectedShapes
        if selected.isEmpty {
            return inspectedTool.map(supportsStyle) ?? false
        }
        return selected.contains { supportsStyle($0.tool) }
    }

    // MARK: - Loading

    /// What a capture without a saved edit opens with: its own background, the active preset, or Default Look.
    private func openingBackground(
        of capture: URL
    ) -> (settings: AnnotationBackgroundSettings, presetID: AnnotationBackgroundPreset.ID?) {
        if let look = HistoryStore.shared.look(ofCaptureAt: capture) { return (look.annotationBackgroundSettings, nil) }
        if let preset = AnnotationBackgroundPresetStore.shared.activePreset { return (preset.settings, preset.id) }
        return (AppPreferences.defaultBeautifierConfig.annotationBackgroundSettings, nil)
    }

    /// Whether a save has to render the picture and keep the edits, because it is not the plain capture any more.
    var hasContent: Bool {
        guard let sourceURL else { return false }
        if !shapes.isEmpty || backgroundSettings.hasRenderableContent || hasImageEdits
            || AppPreferences.captureFinish(for: baseImageURL ?? sourceURL).isActive { return true }
        // "No Background" is an edit too, when the capture would open with one again.
        let capture = ScreenshotHistoryStore.shared.capture(behind: sourceURL) ?? sourceURL
        return openingBackground(of: capture).settings.hasRenderableContent
    }

    func load(url: URL?, dismiss: DismissAction) {
        guard let url else {
            dismiss()
            return
        }

        load(url: url)
    }

    func load(url: URL) {
        setOpen(true)
        // An opened project lies in a folder of its own, with the picture as it was before any redaction.
        // The folder goes with the editor.
        let projectFolder = AnnotationProjectFile.workingFolder(of: url)
        dropImageChange()
        if let projectFolder { ownedImageURLs.remove(projectFolder) }
        removeOwnedImageFiles()
        if let projectFolder { ownedImageURLs.insert(projectFolder) }
        applyAnnotationPreset()
        resetZoom()
        sourceURL = url
        let document = ScreenshotHistoryStore.shared.loadEditDocument(for: url)
        let candidateBaseURL = ScreenshotHistoryStore.baseImageURL(for: url)
        let renderSourceURL: URL
        if let document,
           FileManager.default.fileExists(atPath: candidateBaseURL.path) {
            renderSourceURL = candidateBaseURL
            backgroundSettings = document.backgroundSettings
            appliedBackgroundPresetID = nil
        } else {
            renderSourceURL = url
            let opening = openingBackground(of: url)
            backgroundSettings = document?.backgroundSettings ?? opening.settings
            appliedBackgroundPresetID = document == nil ? opening.presetID : nil
        }

        imageRevision = UUID()
        baseImageURL = renderSourceURL
        resizeSourceURL = nil
        imageSize = ScreenshotImageLoader.imageSize(at: renderSourceURL) ?? .zero
        endCropping()
        imageUndoStack = []
        imageRedoStack = []
        RedactionImageProcessor.removeAllCachedPreviewImages()
        errorMessage = nil
        smartRedactionMessage = nil
        balanceMessage = nil

        let shapes = document?.shapes ?? [], bindings = document?.bindings ?? []
        guard let size = document?.imageSize, size != imageSize, imageSize != .zero else {
            return show(shapes, bindings: bindings)
        }
        showResized(to: size, with: shapes, bindings: bindings)
    }

    /// Shows the image at `baseImageURL` with these shapes, which is a state without unsaved changes.
    private func show(_ shapes: [AnnoShape], bindings: [ArrowBinding]) {
        updatePreview()
        engine.viewport = AnnoViewport(imageFrame: .zero, imageSize: imageSize)
        engine.replaceDocument(shapes: shapes, bindings: bindings)
        engine.tool = selectedTool
        if previewImage == nil || imageSize == .zero {
            errorMessage = "Unable to load screenshot."
        }
        markSaved()
    }

    /// Brings a saved image back to the size it was resized to. The saved picture itself has every pixel.
    private func showResized(to size: CGSize, with shapes: [AnnoShape], bindings: [ArrowBinding]) {
        previewImage = nil
        savedSnapshot = nil
        engine.replaceDocument(shapes: [], bindings: [])
        let source = stableResizeSource()
        makeImage {
            guard let source else { throw AnnotationImageComposer.Failure.notWritten }
            return AnnotationImageComposer.Canvas(
                url: try AnnotationImageComposer.resized(source, to: size), size: size, picture: .zero
            )
        } then: { [self] result in
            if let canvas = try? result.get() {
                ownedImageURLs.insert(canvas.url)
                resizeSourceURL = source
                baseImageURL = canvas.url
                imageSize = size
                show(shapes, bindings: bindings)
            } else {
                // The picture stays as large as it is, so everything on it has to go where it lies there.
                show(Self.moved(shapes, from: size, to: CGRect(origin: .zero, size: imageSize)), bindings: bindings)
            }
        }
    }

    /// Makes a picture in the background and hands it over, unless nobody waits for it any more.
    func makeImage(
        _ make: @escaping @Sendable () throws -> AnnotationImageComposer.Canvas,
        then use: @escaping @MainActor (Result<AnnotationImageComposer.Canvas, Error>) -> Void
    ) {
        imageChange = Task {
            let result = await Task.detached(priority: .userInitiated) { Result(catching: make) }.value
            guard !Task.isCancelled else {
                if let canvas = try? result.get() { try? FileManager.default.removeItem(at: canvas.url) }
                return
            }
            imageChange = nil
            use(result)
        }
    }

    private func dropImageChange() {
        imageChange?.cancel()
        imageChange = nil
    }

    /// Shows the image at `baseImageURL`.
    private func updatePreview() {
        previewImage = baseImageURL.flatMap(makePreviewImage(from:))
        previewCGImage = previewImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        hasTransparency = false
        guard let image = previewCGImage, AnnotationPixels.hasAlpha(image) else { return }
        // Most screenshots have an alpha channel and use none of it. Looking takes a full decode, so it
        // must not hold up the window.
        let revision = imageRevision
        Task {
            let isSeeThrough = await Task.detached(priority: .userInitiated) {
                AnnotationPixels(image, maximumSide: 1024)?.isSeeThrough == true
            }.value
            if revision == imageRevision { hasTransparency = isSeeThrough }
        }
    }

    private func makePreviewImage(from url: URL) -> NSImage? {
        if BetterShotPreferences.lowResolutionEditorPreview {
            isPreviewDownscaled = max(imageSize.width, imageSize.height) > previewImageMaxPixelSize
            return ScreenshotImageLoader.downsampledImage(at: url, maxPixelSize: previewImageMaxPixelSize)
        } else {
            isPreviewDownscaled = false
            return ScreenshotImageLoader.fullResolutionImage(at: url)
        }
    }

    func releaseEditorResources() {
        setOpen(false)
        dropImageChange()
        removeOwnedImageFiles()
        RedactionImageProcessor.removeAllCachedPreviewImages()
    }

    // MARK: - Unsaved changes

    /// Image revisions track pixel edits independently of private snapshot URLs, so undoing
    /// back to the saved pixels restores the clean state even after Save replaces the base.
    struct EditSnapshot: Equatable {
        var imageRevision: UUID
        var shapes: [AnnoShape]
        var bindings: [ArrowBinding]
        var background: StoredBackground
    }

    private var savedSnapshot: EditSnapshot?

    func currentSnapshot() -> EditSnapshot {
        EditSnapshot(
            imageRevision: imageRevision,
            shapes: shapes,
            bindings: bindings,
            background: StoredBackground(backgroundSettings)
        )
    }

    /// Whether closing now would throw work away. The baseline is taken at the
    /// end of `load` rather than from an empty document, so a background
    /// preset applied automatically on open is not mistaken for a user edit.
    var hasUnsavedChanges: Bool {
        // The engine isn't observable; touching `revision` is what makes this
        // recompute when a shape is drawn, moved, or deleted.
        _ = revision
        guard sourceURL != nil, let savedSnapshot else { return false }
        return isChangingImage || currentSnapshot() != savedSnapshot
    }

    /// Re-baselines after a successful commit, and at the end of a load. A commit takes a while, so it
    /// names the state that it saved.
    func markSaved(_ snapshot: EditSnapshot? = nil) {
        savedSnapshot = snapshot ?? currentSnapshot()
    }

    // MARK: - Pointer

    /// Keep the engine's camera in step with where the canvas is drawing the image.
    func updateViewport(imageFrame: CGRect) {
        engine.viewport = AnnoViewport(imageFrame: imageFrame, imageSize: imageSize)
        findTextLines()
    }

    /// Looks for lines of text once per picture, as soon as the highlighter needs them.
    private func findTextLines() {
        guard selectedTool == .highlighter, textLinesRevision != imageRevision,
              let url = baseImageURL ?? sourceURL else { return }
        let revision = imageRevision, size = imageSize
        textLinesRevision = revision
        engine.textLines = []
        Task {
            let lines = await HighlighterTextRecognizer.lines(at: url, size: size)
            if textLinesRevision == revision { engine.textLines = lines }
        }
    }

    private func pointer(at location: CGPoint) -> PointerInfo {
        let flags = NSEvent.modifierFlags
        let screenPoint = Vec(location)
        return PointerInfo(
            screenPoint: screenPoint,
            pagePoint: engine.screenToPage(screenPoint),
            shift: flags.contains(.shift),
            alt: flags.contains(.option),
            command: flags.contains(.command)
        )
    }

    func beginInteraction(at location: CGPoint, imageFrame: CGRect, boundaryFrame: CGRect) {
        guard !isCropping else { return }
        updateViewport(imageFrame: imageFrame)
        engine.pointerDown(pointer(at: location))
        selectedTool = engine.tool
        syncStyleFromSelection()
    }

    func updateInteraction(to location: CGPoint, imageFrame: CGRect, boundaryFrame: CGRect) {
        guard !isCropping else { return }
        updateViewport(imageFrame: imageFrame)
        engine.pointerMove(pointer(at: location))
        selectedTool = engine.tool
    }

    func endInteraction(at location: CGPoint, imageFrame: CGRect, boundaryFrame: CGRect) {
        guard !isCropping else { return }
        updateViewport(imageFrame: imageFrame)
        engine.pointerUp(pointer(at: location))
        selectedTool = engine.tool
        syncStyleFromSelection()
    }

    func hoveredAnnotation(at location: CGPoint, imageFrame: CGRect, boundaryFrame: CGRect) -> AnnoShape? {
        guard boundaryFrame.contains(location) else { return nil }
        updateViewport(imageFrame: imageFrame)
        return engine.hitShape(at: engine.screenToPage(Vec(location)))
    }

    /// Whether a selection handle sits under the pointer, so the canvas can show a resize cursor.
    func hoveredHandle(at location: CGPoint, imageFrame: CGRect) -> AnnoSelectionHandle? {
        updateViewport(imageFrame: imageFrame)
        return engine.handle(at: Vec(location))
    }

    func containsInteractionPoint(_ location: CGPoint, imageFrame: CGRect, boundaryFrame: CGRect) -> Bool {
        boundaryFrame.contains(location)
    }

    // MARK: - Tools and style

    func selectTool(_ tool: AnnotationTool) {
        // A larger canvas that is being made already ends the crop itself.
        if isCropping, !isChangingImage { cancelCrop() }
        selectedTool = selectedTool == tool ? .select : tool
        engine.tool = selectedTool
        saveAnnotationPreset()
        findTextLines()
    }

    func setSwatch(_ swatch: AnnotationSwatch) {
        switch inspectedTool {
        case .highlighter: toolOptions.markerSwatch = swatch
        case .blackout: toolOptions.blackoutSwatch = swatch
        default:
            selectedSwatch = swatch
            engine.currentSwatch = swatch
        }
        saveAnnotationPreset()

        engine.applyStyleToSelection { shape in
            switch shape.kind {
            case var .geo(p): p.swatch = swatch; shape.kind = .geo(p)
            case var .redaction(p) where p.kind == .blackout: p.swatch = swatch; shape.kind = .redaction(p)
            case var .draw(p): p.swatch = swatch; shape.kind = .draw(p)
            case var .arrow(p): p.swatch = swatch; shape.kind = .arrow(p)
            case var .text(p): p.swatch = swatch; shape.kind = .text(p)
            case var .numbered(p): p.swatch = swatch; shape.kind = .numbered(p)
            case .redaction, .highlight, .image: break
            }
        }
    }

    func setStrokeWidth(_ width: CGFloat) {
        strokeWidth = width
        engine.currentStrokeWidth = Double(width)
        saveAnnotationPreset()

        let pageWidth = engine.pageStrokeWidth(Double(width))
        engine.applyStyleToSelection { shape in
            switch shape.kind {
            case var .geo(p): p.strokeWidth = pageWidth; shape.kind = .geo(p)
            case var .draw(p) where p.marker != true: p.strokeWidth = pageWidth; shape.kind = .draw(p)
            case var .arrow(p): p.strokeWidth = pageWidth; shape.kind = .arrow(p)
            default: break
            }
        }
    }

    func setRedactionDensity(_ density: CGFloat) {
        redactionDensity = density
        engine.currentRedactionDensity = Double(density)
        saveAnnotationPreset()

        // The slider marks one undo step for its whole drag.
        engine.applyStyleToSelection(marksUndo: false) { shape in
            if case var .redaction(p) = shape.kind {
                p.density = Double(density)
                shape.kind = .redaction(p)
            }
        }
    }

    /// Pull the inspector's values from whatever is selected, so selecting a shape shows its style.
    func syncStyleFromSelection() {
        guard let shape = selectedShape else { return }
        rememberOptions(of: shape)
        if let swatch = shape.swatch, shape.tool.supportsColorStyle, !shape.isMarker {
            selectedSwatch = swatch
            engine.currentSwatch = swatch
        }
        if shape.tool.supportsStrokeStyle, shape.strokeWidth > 0 {
            strokeWidth = CGFloat(engine.sliderStrokeWidth(shape.strokeWidth))
            engine.currentStrokeWidth = Double(strokeWidth)
        }
        if let props = shape.redactionProps {
            redactionDensity = CGFloat(props.density)
            engine.currentRedactionDensity = props.density
        }
        if let props = shape.textProps {
            textFontFamily = props.fontFamily
            textFontSize = CGFloat(props.fontSize)
            textIsBold = props.isBold
            textIsItalic = props.isItalic
            textIsUnderline = props.isUnderline
            textAlignment = props.align.nsTextAlignment
        }
    }

    // MARK: - Editing commands

    func deleteSelectedAnnotation() {
        engine.deleteSelected()
    }

    func selectAllAnnotations() {
        selectedTool = .select
        engine.selectAll()
    }

    func nudgeSelection(dx: CGFloat, dy: CGFloat) {
        engine.nudgeSelected(dx: Double(dx), dy: Double(dy))
    }

    func commitTextEditing() {
        engine.stopEditingText()
    }

    func setText(_ text: String, for id: AnnoShapeID) {
        engine.updateEditingText(id, to: text)
    }

    var canUndo: Bool {
        !isCropping && !isChangingImage && (engine.canUndo || !imageUndoStack.isEmpty)
    }

    var canRedo: Bool {
        !isCropping && !isChangingImage && (engine.canRedo || !imageRedoStack.isEmpty)
    }

    func undo() {
        guard !isCropping, !isChangingImage else { return }
        if engine.canUndo {
            engine.undo()
            return
        }
        undoImageChange()
    }

    func redo() {
        guard !isCropping, !isChangingImage else { return }
        if engine.canRedo {
            engine.redo()
            return
        }
        redoImageChange()
    }

    // MARK: - Smart redaction

    func smartRedact(using tool: AnnotationTool) {
        guard tool.isRedactionTool,
              !isSmartRedacting, !isChangingImage,
              let imageURL = baseImageURL ?? sourceURL else {
            return
        }

        let loadedSourceURL = sourceURL
        // Pictures on the canvas can hold sensitive text too.
        let pictures = shapes.filter { $0.imageProps != nil }
        isSmartRedacting = true
        smartRedactionMessage = nil

        Task { @MainActor in
            defer { isSmartRedacting = false }
            var recognitionURL = imageURL
            defer { if recognitionURL != imageURL { try? FileManager.default.removeItem(at: recognitionURL) } }
            if !pictures.isEmpty {
                do {
                    recognitionURL = try await AnnotationRenderer.renderToTemporaryFileInBackground(
                        sourceURL: imageURL, shapes: pictures
                    )
                } catch {
                    errorMessage = "Unable to look for sensitive text: \(error.localizedDescription)"
                    return
                }
            }
            let regions = await SmartRedactionRecognizer.sensitiveRegions(at: recognitionURL)

            guard sourceURL == loadedSourceURL,
                  baseImageURL == imageURL || sourceURL == imageURL else { return }
            guard shapes.filter({ $0.imageProps != nil }) == pictures else {
                smartRedactionMessage = "A picture changed meanwhile. Try again."
                return
            }

            applySmartRedactionRegions(regions, tool: tool)
        }
    }

    private func applySmartRedactionRegions(_ regions: [SmartRedactionRegion], tool: AnnotationTool) {
        // Recognition reports normalized rects; page space is image pixels.
        let renderable = regions.compactMap { region -> AnnoShape? in
            let rect = CGRect(
                x: region.bounds.minX * imageSize.width,
                y: region.bounds.minY * imageSize.height,
                width: region.bounds.width * imageSize.width,
                height: region.bounds.height * imageSize.height
            )
            guard rect.width >= 2, rect.height >= 2 else { return nil }
            let props = engine.newRedaction(tool, width: Double(rect.width), height: Double(rect.height))
            return AnnoShape(x: Double(rect.minX), y: Double(rect.minY), kind: .redaction(props))
        }

        guard !renderable.isEmpty else {
            smartRedactionMessage = "No sensitive text found."
            return
        }

        engine.markUndo()
        for shape in renderable { engine.document.add(shape) }
        engine.selectedIds = Set(renderable.map(\.id))
        selectedTool = selectedTool == tool ? .select : tool
        engine.tool = selectedTool
        engine.notifyChanged()
        smartRedactionMessage = "Added \(renderable.count) redaction\(renderable.count == 1 ? "" : "s")."
    }

    // MARK: - Bounds

    func annotationBounds(for imageFrame: CGRect, boundaryFrame: CGRect) -> CGRect {
        guard imageFrame.width > 0, imageFrame.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        return CGRect(
            x: (boundaryFrame.minX - imageFrame.minX) / imageFrame.width,
            y: (boundaryFrame.minY - imageFrame.minY) / imageFrame.height,
            width: boundaryFrame.width / imageFrame.width,
            height: boundaryFrame.height / imageFrame.height
        )
    }

    // MARK: - Presets

    private func applyAnnotationPreset() {
        let preset = AnnotationPresetStore.load()
        selectedTool = preset.selectedTool
        selectedSwatch = preset.swatch
        strokeWidth = CGFloat(preset.strokeWidth)
        redactionDensity = CGFloat(preset.redactionDensity)
        textFontFamily = AnnoFontFamily(rawValue: preset.textFontName) ?? .pro
        textFontSize = CGFloat(preset.textFontSize)
        textIsBold = preset.textIsBold
        textIsItalic = preset.textIsItalic
        textIsUnderline = preset.textIsUnderline
        textAlignment = preset.textAlignment
        toolOptions = preset.options ?? AnnotationToolOptions()

        engine.tool = selectedTool
        engine.currentSwatch = selectedSwatch
        engine.currentStrokeWidth = Double(strokeWidth)
        engine.currentRedactionDensity = Double(redactionDensity)
        engine.currentFontFamily = textFontFamily
        engine.currentTextFontSize = Double(textFontSize)
        engine.currentTextIsBold = textIsBold
        engine.currentTextIsItalic = textIsItalic
        engine.currentTextIsUnderline = textIsUnderline
        engine.currentTextAlign = TextAlign(textAlignment)
    }

    func saveAnnotationPreset() {
        let customSwatch = AnnotationSwatch.allCases.contains(selectedSwatch) ? nil : CodableSwatch(swatch: selectedSwatch)
        let preset = AnnotationStylePreset(
            selectedToolRawValue: selectedTool.rawValue,
            swatchID: selectedSwatch.id,
            customSwatch: customSwatch,
            strokeWidth: Double(strokeWidth),
            redactionDensity: Double(redactionDensity),
            textFontName: textFontFamily.rawValue,
            textFontSize: Double(textFontSize),
            textIsBold: textIsBold,
            textIsItalic: textIsItalic,
            textIsUnderline: textIsUnderline,
            textAlignmentRawValue: textAlignment.rawValue,
            options: toolOptions
        )
        AnnotationPresetStore.save(preset)
    }

    /// Applies the complete reusable background recipe to this editor.
    func applyBackgroundPreset(_ preset: AnnotationBackgroundPreset) {
        backgroundSettings = preset.settings
        appliedBackgroundPresetID = preset.id
    }
}

// MARK: - Image transformations and crop

extension AnnotationEditorModel {
    /// Includes an undone image change after saving: the private snapshot must replace the saved base.
    var hasImageEdits: Bool {
        !imageUndoStack.isEmpty || baseImageURL.map { ownedImageURLs.contains($0) } == true
    }

    func transformImage(_ transform: AnnotationImageTransform) {
        guard !isCropping, !isSmartRedacting, !isChangingImage, previewImage != nil, let baseImageURL else { return }
        commitTextEditing()
        guard let result = transform.apply(to: baseImageURL) else {
            errorMessage = "Unable to transform the image. Your image is unchanged. Try again."
            return
        }
        guard var snapshot = currentImageSnapshot() else {
            try? FileManager.default.removeItem(at: result.url)
            errorMessage = "Unable to preserve the image for undo. Try again."
            return
        }
        snapshot.history.redo.removeAll()
        let transformed = engine.shapes.map { transform.applying(to: $0, imageSize: imageSize) }
        installImage(url: result.url, size: result.pixelSize, shapes: transformed, undo: snapshot)
    }

    /// Replaces the image as one undo step. `picture` is where the present image lies on the new one, and
    /// the objects go with it. `source` is the picture that a resized image was made from.
    func replaceImage(with url: URL, size: CGSize, placing picture: CGRect, resizedFrom source: URL? = nil) {
        guard var snapshot = currentImageSnapshot() else {
            if !ownedImageURLs.contains(url) { try? FileManager.default.removeItem(at: url) }
            errorMessage = "Unable to preserve the image for undo. Try again."
            return
        }
        snapshot.history.redo.removeAll()
        let shapes = Self.moved(engine.shapes, from: imageSize, to: picture)
        installImage(url: url, size: size, shapes: shapes, undo: snapshot, resizedFrom: source)
    }

    /// The shapes of an image of `size`, at their places when that image fills `frame`.
    static func moved(_ shapes: [AnnoShape], from size: CGSize, to frame: CGRect) -> [AnnoShape] {
        let scaleX = Double(frame.width / size.width), scaleY = Double(frame.height / size.height)
        return shapes.map { shape in
            var shape = shape
            shape.x = shape.x * scaleX + Double(frame.minX)
            shape.y = shape.y * scaleY + Double(frame.minY)
            scaleShapeContents(&shape, sx: scaleX, sy: scaleY)
            return shape
        }
    }

    private func installImage(
        url: URL, size: CGSize, shapes: [AnnoShape], undo: ImageSnapshot, resizedFrom source: URL? = nil
    ) {
        imageRevision = UUID()
        baseImageURL = url
        resizeSourceURL = source
        ownedImageURLs.insert(url)
        imageSize = size
        updatePreview()
        engine.viewport = AnnoViewport(imageFrame: engine.viewport.imageFrame, imageSize: imageSize)
        engine.replaceDocument(shapes: shapes, bindings: engine.document.bindings)
        imageUndoStack.append(undo)
        imageRedoStack.removeAll()
        RedactionImageProcessor.removeAllCachedPreviewImages()
        resetZoom()
        errorMessage = nil
        balanceMessage = nil
    }

    /// The picture that resizing starts from, as a file that no save can replace. Nil when it can't be kept.
    func stableResizeSource() -> URL? {
        resizeSourceURL ?? baseImageURL.flatMap(stableImageSnapshotURL(for:))
    }

    /// Pixel dimensions of the current crop selection.
    var cropPixelSize: CGSize {
        CGSize(
            width: (cropRect.width * imageSize.width).rounded(),
            height: (cropRect.height * imageSize.height).rounded()
        )
    }

    func beginCropping() {
        guard imageSize != .zero, !isCropping, !isChangingImage else { return }

        commitTextEditing()
        engine.selectedIds.removeAll()
        endCropping()
        fitCanvas()
        isCropping = true
    }

    func cancelCrop() {
        guard isCropping else { return }
        dropImageChange()
        endCropping()
    }

    private func endCropping() {
        isCropping = false
        cropRect = CropRectEditor.unit
        cropExtent = CropRectEditor.unit
        cropAspect = .freeform
        cropFill = .automatic
        cropPixelsTask?.cancel()
        cropPixelsTask = nil
        cropPixels = nil
    }

    func toggleCropping() {
        isCropping ? cancelCrop() : beginCropping()
    }

    func resetCrop() {
        guard isCropping, !isChangingImage else { return }
        if let ratio = cropAspect.normalizedRatio(imageSize: imageSize) {
            cropRect = CropRectEditor.applyAspect(to: CropRectEditor.unit, aspect: ratio)
        } else {
            cropRect = CropRectEditor.unit
        }
        updateCropExtent()
    }

    func setCropAspect(_ aspect: CropAspectRatio) {
        guard !isChangingImage else { return }
        cropAspect = aspect
        guard isCropping else { return }
        if let ratio = aspect.normalizedRatio(imageSize: imageSize) {
            let fitted = CropRectEditor.applyAspect(to: cropRect, aspect: ratio, within: Self.cropBounds)
            cropRect = holdsPicture(fitted) ? fitted : CropRectEditor.applyAspect(to: CropRectEditor.unit, aspect: ratio)
            updateCropExtent()
        }
    }

    func updateCrop(handle: CropHandle, toNormalized point: CGPoint) {
        guard isCropping, !isChangingImage else { return }
        let aspect = handle.isCorner ? cropAspect.normalizedRatio(imageSize: imageSize) : nil
        let resized = CropRectEditor.resize(
            cropRect,
            handle: handle,
            to: snappedToImageEdges(point),
            aspect: aspect,
            minWidth: minimumCropWidth,
            minHeight: minimumCropHeight,
            fromCenter: isCropCenterResizeModifierPressed,
            within: Self.cropBounds
        )
        guard holdsPicture(resized) else { return }
        cropRect = resized
        readCropPixels()
    }

    /// Whether the frame holds enough of the picture. Beside it, it would hold nothing.
    private func holdsPicture(_ crop: CGRect) -> Bool {
        let kept = crop.intersection(CropRectEditor.unit)
        return kept.width >= minimumCropWidth / 2 && kept.height >= minimumCropHeight / 2
    }

    /// The canvas can grow by one picture on each side.
    private static let cropBounds = CGRect(x: -1, y: -1, width: 3, height: 3)

    /// An edge that is dragged out stays at the picture's edge at first, because that is where it most
    /// often belongs. Nothing changes for a crop inside the picture.
    private func snappedToImageEdges(_ point: CGPoint) -> CGPoint {
        let frame = engine.viewport.imageFrame
        func snapped(_ value: CGFloat, over length: CGFloat) -> CGFloat {
            let reach = length > 0 ? 8 / length : 0
            if value < 0, value > -reach { return 0 }
            if value > 1, value < 1 + reach { return 1 }
            return value
        }
        return CGPoint(x: snapped(point.x, over: frame.width), y: snapped(point.y, over: frame.height))
    }

    func updateCropExtent() {
        cropExtent = CropRectEditor.unit.union(cropRect.standardized)
        readCropPixels()
    }

    /// For a long capture this takes about a second, which must not hold up the drag.
    private func readCropPixels() {
        guard cropPixelsTask == nil, !cropGrowingSides.isEmpty, let image = previewCGImage else { return }
        cropPixelsTask = Task {
            let pixels = await Task.detached(priority: .userInitiated) { AnnotationPixels(image) }.value
            if !Task.isCancelled { cropPixels = pixels }
        }
    }

    /// The sides at which the crop frame reaches beyond the picture.
    var cropGrowingSides: Set<PictureSide> {
        let crop = cropRect.standardized
        var sides: Set<PictureSide> = []
        if crop.minX < -0.0005 { sides.insert(.left) }
        if crop.maxX > 1.0005 { sides.insert(.right) }
        if crop.minY < -0.0005 { sides.insert(.top) }
        if crop.maxY > 1.0005 { sides.insert(.bottom) }
        return sides
    }

    /// The color of the area that the crop adds, or nil when it stays transparent or is not known yet.
    var cropFillColor: CGColor? {
        switch cropFill {
        case .automatic: cropPixels?.evenColor(along: cropGrowingSides)
        case .transparent: nil
        case .color(let swatch): swatch.nsColor.cgColor
        }
    }

    private var isCropCenterResizeModifierPressed: Bool {
        let flags = NSEvent.modifierFlags
        return flags.contains(.option) || (flags.contains(.command) && flags.contains(.shift))
    }

    func moveCrop(from start: CGRect, byNormalized delta: CGSize) {
        guard isCropping, !isChangingImage else { return }
        cropRect = CropRectEditor.move(start, by: delta, within: CropRectEditor.unit.union(start))
    }

    /// Bake the crop into a new full-resolution base image, move the shapes with it, and exit crop
    /// mode. Page space is image pixels, so a crop is a translation plus a scale on every shape.
    func applyCrop() {
        guard isCropping, !isChangingImage else { return }
        let frame = cropRect.standardized
        // The frame stays until the larger canvas is there, and for another try when it can't be made.
        guard cropGrowingSides.isEmpty else { return expandCanvas(to: frame) }
        endCropping()

        let crop = frame.intersection(CropRectEditor.unit)
        guard crop.width > 0.0001, crop.height > 0.0001 else { return }
        if crop.minX < 0.0005, crop.minY < 0.0005, crop.width > 0.999, crop.height > 0.999 { return }

        guard let baseURL = baseImageURL,
              let result = AnnotationImageCropper.crop(url: baseURL, normalizedRect: crop) else {
            errorMessage = "Unable to crop the image."
            return
        }

        // The whole old image in the new one's pixels, of which the crop shows a part.
        let whole = CGSize(
            width: result.pixelSize.width / result.normalizedRect.width,
            height: result.pixelSize.height / result.normalizedRect.height
        )
        replaceImage(with: result.url, size: result.pixelSize, placing: CGRect(
            x: -result.normalizedRect.minX * whole.width,
            y: -result.normalizedRect.minY * whole.height,
            width: whole.width,
            height: whole.height
        ))
    }

    /// Scale a shape's own dimensions, so a change of the image's resolution keeps annotations the
    /// same size relative to the picture. An uneven scale acts along the image's axes, so a turned
    /// shape gets the lengths and the angle that its sides have afterwards.
    private static func scaleShapeContents(_ shape: inout AnnoShape, sx: Double, sy: Double) {
        // The mean that uneven steps add up with, so a size that is taken back gives back every width.
        let uniform = (sx * sy).squareRoot()
        var sx = sx, sy = sy
        // How far the bottom edge moves along the top one, for each unit of the height that it was. A
        // turned rectangle becomes such a leaning shape, which a rectangle can only follow roughly.
        var lean = 0.0
        if sx != sy, shape.rotation != 0 {
            let c = cos(shape.rotation), s = sin(shape.rotation)
            shape.rotation = atan2(s * sy, c * sx)
            lean = c * s * (sy * sy - sx * sx) / hypot(c * sx, s * sy)
            (sx, sy) = (hypot(c * sx, s * sy), hypot(s * sx, c * sy))
        }
        switch shape.kind {
        case var .geo(p):
            p.w *= sx; p.h *= sy
            p.strokeWidth *= uniform
            p.cornerRadius *= uniform
            shape.kind = .geo(p)
        case var .redaction(p):
            // It has to cover all that it covered, so it reaches over the leaning shape on both sides.
            let shift = lean * p.h
            let start = shape.isMirrored ? max(0, shift) : min(0, shift)
            shape.x += start * cos(shape.rotation)
            shape.y += start * sin(shape.rotation)
            p.w = p.w * sx + abs(shift)
            p.h *= sy
            if uniform != 1 { p.scale = (p.scale ?? 1) * uniform }
            shape.kind = .redaction(p)
        case var .highlight(p):
            p.w *= sx; p.h *= sy
            shape.kind = .highlight(p)
        case var .numbered(p):
            p.diameter *= uniform
            shape.kind = .numbered(p)
        case var .draw(p):
            p.points = p.points.map { Vec($0.x * sx, $0.y * sy, $0.z) }
            p.strokeWidth *= uniform
            shape.kind = .draw(p)
        case var .arrow(p):
            p.start = Vec(p.start.x * sx, p.start.y * sy)
            p.end = Vec(p.end.x * sx, p.end.y * sy)
            p.bend *= uniform
            p.strokeWidth *= uniform
            shape.kind = .arrow(p)
        case var .text(p):
            p.fontSize *= uniform
            p.w *= sx
            shape.kind = .text(p)
        case var .image(p):
            p.w *= sx; p.h *= sy
            shape.kind = .image(p)
        }
    }

    private func undoImageChange() {
        guard let previous = imageUndoStack.last else { return }
        guard let current = currentImageSnapshot() else {
            errorMessage = "Unable to preserve the image for redo. Try again."
            return
        }
        imageUndoStack.removeLast()
        imageRedoStack.append(current)
        restore(previous)
    }

    private func redoImageChange() {
        guard let next = imageRedoStack.last else { return }
        guard let current = currentImageSnapshot() else {
            errorMessage = "Unable to preserve the image for undo. Try again."
            return
        }
        imageRedoStack.removeLast()
        imageUndoStack.append(current)
        restore(next)
    }

    private func currentImageSnapshot() -> ImageSnapshot? {
        let stableBaseURL: URL?
        if let baseImageURL {
            guard let snapshotURL = stableImageSnapshotURL(for: baseImageURL) else { return nil }
            stableBaseURL = snapshotURL
        } else {
            stableBaseURL = nil
        }

        return ImageSnapshot(
            baseImageURL: stableBaseURL,
            resizeSourceURL: resizeSourceURL,
            imageSize: imageSize,
            history: engine.historySnapshot(),
            imageRevision: imageRevision
        )
    }

    /// Image history must never point at a History display URL, because annotation commits can
    /// replace that file while this editor stays open.
    private func stableImageSnapshotURL(for url: URL) -> URL? {
        if ownedImageURLs.contains(url) { return url }

        let destinationURL = ScreenshotFileNaming.scratchURL("ImageSnapshot", extension: url.pathExtension)

        do {
            try FileManager.default.copyItem(at: url, to: destinationURL)
            ownedImageURLs.insert(destinationURL)
            return destinationURL
        } catch {
            try? FileManager.default.removeItem(at: destinationURL)
            return nil
        }
    }

    private func restore(_ snapshot: ImageSnapshot) {
        baseImageURL = snapshot.baseImageURL
        resizeSourceURL = snapshot.resizeSourceURL
        imageSize = snapshot.imageSize
        imageRevision = snapshot.imageRevision
        updatePreview()
        engine.viewport = AnnoViewport(imageFrame: engine.viewport.imageFrame, imageSize: imageSize)
        engine.restoreHistory(snapshot.history)
        resetZoom()
        balanceMessage = nil
    }

    private func removeOwnedImageFiles() {
        for url in ownedImageURLs {
            try? FileManager.default.removeItem(at: url)
        }
        ownedImageURLs.removeAll()
    }

    private var minimumCropWidth: CGFloat {
        guard imageSize.width > 0 else { return 0.05 }
        return min(0.5, max(0.01, minimumCropPixels / imageSize.width))
    }

    private var minimumCropHeight: CGFloat {
        guard imageSize.height > 0 else { return 0.05 }
        return min(0.5, max(0.01, minimumCropPixels / imageSize.height))
    }
}
