import AppKit
import SwiftUI
import UniformTypeIdentifiers
@testable import BetterShot

/// Objects, canvas, and project files of the image editor.
@MainActor
func checkCanvas(image: CGImage, source: URL, directory: URL) async throws {
    let folder = directory.appendingPathComponent("canvas", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let capture = folder.appendingPathComponent("Capture.png")
    try FileManager.default.copyItem(at: source, to: capture)
    let untouched = try Data(contentsOf: capture)
    // Even stripes show at once where a redaction leaves something sharp.
    let stripes = AnnoPicture(data: try png(width: 300, height: 200) { context in
        for x in stride(from: 0, to: 300, by: 2) {
            context.setFillColor(CGColor(gray: x % 4 == 0 ? 0 : 1, alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 2, height: 200))
        }
    })

    try checkOldDocument()
    checkDragging()
    checkCopies()
    checkPictureObjects(AnnoPicture(data: untouched))
    checkRedactions(picture: stripes)
    try checkClipboard(capture: capture, picture: stripes)
    try await checkCanvasSizes(capture: capture, picture: stripes, folder: folder)
    try await checkEarlierVersions(capture: capture, picture: stripes, folder: folder)
    try await checkProjects(capture: capture, picture: stripes, folder: folder)
    try checkCommandKeys()

    try await checkPixels(capture: capture, picture: stripes, folder: folder)
    let bars = folder.appendingPathComponent("Bars.png")
    try png(width: 200, height: 200) { context in
        for (index, gray) in ([0, 1, 0.3, 0.8, 0.1, 0.6, 1, 0.2, 0.9, 0.4] as [CGFloat]).enumerated() {
            context.setFillColor(CGColor(gray: gray, alpha: 1))
            context.fill(CGRect(x: index * 20, y: 0, width: 20, height: 200))
        }
    }.write(to: bars)
    try await checkRedactionStrength(bars: bars, folder: folder)
    try checkSpotlight(capture: capture, folder: folder)
    try await checkBalance(folder: folder)
    try await checkReopening(capture: capture, folder: folder)
    try await checkClearedEdits(bars: bars, folder: folder)
    try await checkSmartRedaction(capture: capture, folder: folder)
    try await checkLongCapture(folder: folder)
    try await checkFilePromise(capture: capture, folder: folder)
    try await snapshotCanvas(capture: capture, picture: stripes, folder: folder)
    expect(try Data(contentsOf: capture) == untouched, "Nothing may change the capture itself")
    print("PASS image editor objects, pictures, redactions, canvas sizes, projects, earlier versions, and file promises")
}

// MARK: - Logic

private func expect(_ condition: Bool, _ message: String = "", line: UInt = #line) {
    precondition(condition, message, line: line)
}

/// Waits for the new picture that the last command asked for.
@MainActor
private func settle(_ model: AnnotationEditorModel) async {
    await model.imageChange?.value
}

/// Looks every few milliseconds, for some seconds at most.
@MainActor
private func waitUntil(_ isTrue: () -> Bool) async {
    for _ in 0..<1000 {
        if isTrue() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
}

/// Where a shape lies and how large it is, to a thousandth of a pixel.
@MainActor
private func frame(of shape: AnnoShape) -> [Double] {
    var size: [Double] = []
    switch shape.kind {
    case .geo(let props): size = [props.w, props.h]
    case .redaction(let props): size = [props.w, props.h]
    case .image(let props): size = [props.w, props.h]
    case .arrow(let props): size = [props.start.x, props.start.y, props.end.x, props.end.y, props.bend]
    default: break
    }
    return ([shape.x, shape.y, shape.rotation] + size).map { ($0 * 1000).rounded() / 1000 }
}

/// An editor without the look that Settings give to new screenshots.
@MainActor
private func openEditor(_ url: URL) -> AnnotationEditorModel {
    let model = AnnotationEditorModel()
    model.load(url: url)
    model.backgroundSettings = AnnotationBackgroundSettings()
    model.markSaved()
    return model
}

@MainActor
private func add(_ shapes: [AnnoShape], bindings: [ArrowBinding] = [], to model: AnnotationEditorModel) {
    model.engine.markUndo()
    for shape in shapes { model.engine.document.add(shape) }
    for binding in bindings { model.engine.document.setBinding(binding) }
    model.engine.notifyChanged()
}

/// Two solid shapes with a curved arrow bound to both.
@MainActor
private func connectedShapes() -> (shapes: [AnnoShape], bindings: [ArrowBinding]) {
    let box = AnnoShape(x: 100, y: 100, kind: .geo(GeoProps(w: 100, h: 60, fill: .solid)))
    let circle = AnnoShape(x: 400, y: 300, kind: .geo(GeoProps(geo: .ellipse, w: 80, h: 80, fill: .solid)))
    let arrow = AnnoShape(x: 0, y: 0, kind: .arrow(ArrowProps(start: Vec(150, 130), end: Vec(440, 340), bend: 40)))
    func binding(_ terminal: ArrowTerminal, to shape: AnnoShape) -> ArrowBinding {
        ArrowBinding(arrowId: arrow.id, toId: shape.id, terminal: terminal,
                     normalizedAnchor: Vec(0.5, 0.5), isPrecise: false, isExact: false)
    }
    return ([box, circle, arrow], [binding(.start, to: box), binding(.end, to: circle)])
}

/// An engine that shows a page of 800 x 600 with one point for each pixel.
@MainActor
private func engine(with shapes: [AnnoShape] = [], bindings: [ArrowBinding] = []) -> AnnoEditor {
    let engine = AnnoEditor()
    let size = CGSize(width: 800, height: 600)
    engine.viewport = AnnoViewport(imageFrame: CGRect(origin: .zero, size: size), imageSize: size)
    engine.tool = .select
    engine.replaceDocument(shapes: shapes, bindings: bindings)
    return engine
}

/// Presses, moves in two steps, and lets go.
@MainActor
private func drag(_ engine: AnnoEditor, _ start: Vec, _ end: Vec, shift: Bool = false, alt: Bool = false) {
    func pointer(_ point: Vec) -> PointerInfo {
        PointerInfo(screenPoint: engine.pageToScreen(point), pagePoint: point, shift: shift, alt: alt)
    }
    engine.pointerDown(pointer(start))
    engine.pointerMove(pointer(Vec((start.x + end.x) / 2, (start.y + end.y) / 2)))
    engine.pointerMove(pointer(end))
    engine.pointerUp(pointer(end))
}

@MainActor
private func position(_ id: AnnoShapeID, in engine: AnnoEditor) -> Vec {
    engine.document.shape(id).map { Vec($0.x, $0.y) } ?? Vec(-1, -1)
}

@MainActor
private func checkDragging() {
    let (shapes, bindings) = connectedShapes()
    let editor = engine(with: shapes, bindings: bindings)
    let box = shapes[0].id, circle = shapes[1].id

    drag(editor, Vec(110, 110), Vec(160, 310), alt: true)
    let copy = editor.selectedShapes
    expect(editor.shapes.count == 4 && copy.count == 1 && copy[0].id != box, "⌥-drag makes a copy")
    expect(Vec.equals(position(copy[0].id, in: editor), Vec(150, 300)), "The copy follows the pointer")
    expect(Vec.equals(position(box, in: editor), Vec(100, 100)), "The original stays where it was")
    editor.undo()
    expect(editor.shapes == shapes && !editor.canUndo, "⌥-drag is one undo step")

    drag(editor, Vec(110, 110), Vec(110, 110), alt: true)
    drag(editor, Vec(110, 110), Vec(112, 110))
    expect(editor.shapes == shapes && !editor.canUndo, "A click copies and moves nothing")

    drag(editor, Vec(110, 110), Vec(160, 125), shift: true)
    expect(Vec.equals(position(box, in: editor), Vec(150, 100)), "⇧ locks a move to one axis")
    expect(editor.selectedIds == [box], "A move with ⇧ keeps the selection")
    editor.undo()
    expect(editor.shapes == shapes && !editor.canUndo, "A move is one undo step")

    drag(editor, Vec(440, 340), Vec(445, 380), shift: true)
    expect(editor.selectedIds == [box, circle], "⇧ adds to the selection")
    expect(Vec.equals(position(box, in: editor), Vec(100, 140))
        && Vec.equals(position(circle, in: editor), Vec(400, 340)), "and moves all of it")
    editor.undo()
    drag(editor, Vec(110, 110), Vec(110, 110), shift: true)
    expect(editor.selectedIds == [circle], "A click with ⇧ takes a shape out of the selection")
}

@MainActor
private func checkCopies() {
    let (shapes, bindings) = connectedShapes()
    let editor = engine(with: shapes, bindings: bindings)
    let arrow = shapes[2].id

    editor.selectAll()
    editor.duplicateSelected()
    let copies = editor.selectedShapes
    expect(copies.count == 3 && Set(copies.map(\.id)).isDisjoint(with: Set(shapes.map(\.id))))
    expect(copies.map(\.kind) == shapes.map(\.kind), "Copies keep the order and the look")
    expect(copies[0].x == 116 && copies[0].y == 116, "Copies are a little further down")
    let copiedArrow = copies[2].id
    expect(Set(editor.document.bindings(from: copiedArrow).map(\.toId)) == [copies[0].id, copies[1].id],
           "A copied arrow holds on to the copied shapes")
    expect(editor.document.bindings.count == 4, "The first arrow keeps its shapes")
    editor.duplicateSelected()
    expect(editor.selectedShapes[0].x == 132, "The next copy goes further")
    editor.undo()
    editor.undo()
    expect(editor.shapes == shapes && editor.document.bindings == bindings && !editor.canUndo)

    // Without its shapes an arrow is free, but it has to look the same.
    for bend in [40.0, -40, 0] {
        editor.document.update(arrow) { shape in
            guard var props = shape.arrowProps else { return }
            props.bend = bend
            shape.kind = .arrow(props)
        }
        let before = editor.document.arrowInfo(arrow)!
        editor.selectedIds = [arrow]
        editor.duplicateSelected()
        let free = editor.selectedShapes[0].id
        let after = editor.document.arrowInfo(free)!
        expect(editor.document.bindings(from: free).isEmpty)
        for (a, b) in [(before.start.point, after.start.point), (before.end.point, after.end.point),
                       (before.middle, after.middle)] {
            expect(Vec.dist(a, b) < 1.5, "A copied arrow keeps its ends and its curve: \(a) \(b), bend \(bend)")
        }
        editor.undo()
    }

    // A group from a larger picture still arrives inside this one.
    var far = shapes[0]
    far.x = 5000
    editor.paste(AnnoDocument.Snapshot(shapes: [far], bindings: []))
    expect(editor.selectedShapes[0].x == 350 && editor.selectedShapes[0].y == 270, "What lies outside is centred")
    editor.undo()
    expect(editor.shapes.count == 3 && !editor.canUndo)
}

/// `picture` has 1920 x 1080 pixels.
@MainActor
private func checkPictureObjects(_ picture: AnnoPicture) {
    let (shapes, bindings) = connectedShapes()
    let editor = engine(with: shapes, bindings: bindings)
    func frame() -> [Double] {
        guard let shape = editor.selectedShapes.first, let props = shape.imageProps else { return [] }
        return [shape.x, shape.y, props.w, props.h].map { ($0 * 1000).rounded() / 1000 }
    }

    editor.addPicture(picture, size: picture.pixelSize!, at: Vec(400, 300))
    expect(frame() == [80, 120, 640, 360], "A large picture leaves some of the image free: \(frame())")
    expect(editor.shapes.count == 4 && editor.tool == .select, "A new picture is selected and can be moved")
    drag(editor, Vec(720, 480), Vec(400, 420))
    expect(frame() == [80, 120, 533.333, 300], "A corner keeps the ratio: \(frame())")
    editor.undo()
    drag(editor, Vec(720, 300), Vec(400, 300))
    expect(frame() == [80, 210, 320, 180], "An edge keeps the ratio too: \(frame())")
    editor.undo()
    drag(editor, Vec(400, 300), Vec(420, 330))
    expect(frame() == [100, 150, 640, 360], "A picture moves like every object: \(frame())")
    editor.undo()

    let id = editor.selectedShapes[0].id
    editor.orderSelected(toFront: false)
    expect(editor.shapes.first?.id == id, "Send to Back")
    editor.orderSelected(toFront: true)
    expect(editor.shapes.last?.id == id, "Bring to Front")
    editor.undo()
    editor.undo()
    editor.deleteSelected()
    expect(editor.shapes == shapes)
    editor.undo()
    expect(editor.shapes.last?.imageProps?.picture.data == picture.data, "Undo brings a deleted picture back")
    editor.undo()
    expect(editor.shapes == shapes && !editor.canUndo, "Adding a picture is one undo step")
}

/// A redaction has to hide what it hid, whatever happens to the picture below it.
@MainActor
private func checkRedactions(picture: AnnoPicture) {
    let photo = AnnoShape(x: 100, y: 100, kind: .image(ImageProps(w: 300, h: 200, picture: picture)))
    let redaction = AnnoShape(x: 150, y: 120, kind: .redaction(RedactionProps(w: 100, h: 80)))
    let editor = engine(with: [photo, redaction])
    var props: RedactionProps { editor.document.shape(redaction.id)!.redactionProps! }

    editor.selectAll()
    drag(editor, Vec(400, 300), Vec(700, 500))
    expect(props.w == 200 && props.scale == 2, "It gets stronger with the picture that grows below it: \(props)")
    drag(editor, Vec(700, 500), Vec(400, 300))
    expect(props.w == 100 && props.scale == 2, "It never gets weaker, because the screenshot stays as it is: \(props)")
    editor.undo()
    editor.undo()
    editor.selectedIds = [redaction.id]
    drag(editor, Vec(250, 200), Vec(350, 280))
    expect(props.w == 200 && props.scale == nil, "Alone it only covers more: \(props)")

    // An uneven size makes a leaning shape of a turned rectangle. All that was covered stays covered.
    let old = CGSize(width: 1920, height: 1080)
    for (width, height) in [(960.0, 1080.0), (1920, 270), (480, 2160)] {
        for rotation in [0, 0.3, 1.2, 2.5, -0.7, -2] {
            for isMirrored in [false, true] {
                var shape = AnnoShape(x: 700, y: 400, rotation: rotation, kind: .redaction(RedactionProps(w: 300, h: 80)))
                shape.mirrored = isMirrored
                let new = AnnotationEditorModel.moved(
                    [shape], from: old, to: CGRect(x: 0, y: 0, width: width, height: height))[0]
                for corner in [Vec(0, 0), Vec(300, 0), Vec(300, 80), Vec(0, 80)] {
                    let place = shape.pageTransform.applyToPoint(corner)
                    let inside = new.pageTransform.applyInverseToPoint(
                        Vec(place.x * width / 1920, place.y * height / 1080))
                    let props = new.redactionProps!
                    expect(inside.x > -0.01 && inside.x < props.w + 0.01 && inside.y > -0.01 && inside.y < props.h + 0.01,
                           "\(width) x \(height), turned by \(rotation), mirrored \(isMirrored): \(inside) in \(props)")
                }
            }
        }
    }

    // An arrow points at a detail of a picture, as it does in the screenshot. It holds on to drawings only.
    let (shapes, _) = connectedShapes()
    let pointing = engine(with: [shapes[0], AnnoShape(x: 400, y: 300, kind: photo.kind)])
    pointing.tool = .arrow
    drag(pointing, Vec(150, 130), Vec(500, 400))
    let arrow = pointing.shapes.last!
    expect(arrow.isArrow && pointing.document.bindings(from: arrow.id).map(\.toId) == [shapes[0].id])
}

@MainActor
private func checkClipboard(capture: URL, picture: AnnoPicture) throws {
    // Never the general pasteboard: it belongs to whoever sits at the Mac.
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let first = openEditor(capture), second = openEditor(capture)
    defer {
        first.releaseEditorResources()
        second.releaseEditorResources()
    }
    expect(!first.copySelection(to: board), "Without a selection there is no object to copy")

    let (shapes, bindings) = connectedShapes()
    let photo = AnnoShape(x: 600, y: 500, kind: .image(ImageProps(w: 300, h: 200, picture: picture)))
    add(shapes + [photo, photoCopy(of: photo)], bindings: bindings, to: first)
    first.selectAllAnnotations()
    expect(first.copySelection(to: board))
    second.paste(from: board)
    expect(second.errorMessage == nil && second.shapes.count == 5 && second.bindings.count == 2, "\(second.errorMessage ?? "")")
    expect(second.shapes.map(\.kind) == first.shapes.map(\.kind), "Another window gets the same objects")
    expect(second.shapes.compactMap(\.imageProps?.picture.data) == [picture.data, picture.data])
    expect(second.selectionCount == 5 && second.selectedTool == .select)
    second.undo()
    expect(second.shapes.isEmpty && !second.canUndo && !second.hasUnsavedChanges, "Paste is one undo step")

    let before = first.shapes
    first.cutSelection(to: board)
    expect(first.shapes.isEmpty)
    first.undo()
    expect(first.shapes == before, "Cut is one undo step")

    // An object that was just drawn is selected, but its tool stays on, so nobody can see that. ⌘C means the
    // finished picture then, and the clipboard keeps what it has until that is ready.
    let copied = board.data(forType: .annotationObjects)
    first.updateViewport(imageFrame: CGRect(origin: .zero, size: first.imageSize))
    first.selectTool(.rectangle)
    drag(first.engine, Vec(900, 100), Vec(1000, 200))
    expect(first.selectionCount == 1 && !first.showsSelection)
    expect(!first.copySelection(to: board) && board.data(forType: .annotationObjects) == copied)
    first.selectTool(.rectangle)
    expect(first.showsSelection && first.copySelection(to: board))
    first.undo()
    expect(first.shapes == before)

    // Equal pictures are kept once, and a picture without its file is left out.
    let document = first.editDocument
    expect(document.pictures == [picture.hash: picture.data] && document.imageSize == nil)
    let data = try JSONEncoder().encode(document)
    expect(try JSONDecoder().decode(AnnotationDocument.self, from: data) == document)
    var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    json["pictures"] = nil
    let incomplete = try JSONDecoder().decode(
        AnnotationDocument.self, from: JSONSerialization.data(withJSONObject: json))
    expect(incomplete.shapes == shapes)

    board.clearContents()
    second.paste(from: board)
    expect(second.errorMessage != nil && !second.canUndo, "An empty clipboard is explained")
    _ = board.setData(Data("{}".utf8), forType: .annotationObjects)
    second.paste(from: board)
    expect(second.errorMessage != nil && !second.canUndo, "Damaged objects are refused")
}

@MainActor
private func photoCopy(of shape: AnnoShape) -> AnnoShape {
    AnnoShape(x: shape.x + 40, y: shape.y, rotation: 0.5, kind: shape.kind)
}

/// The capture has 1920 x 1080 pixels, red on the left and blue on the right. The picture has 300 x 200.
@MainActor
private func checkCanvasSizes(capture: URL, picture: AnnoPicture, folder: URL) async throws {
    let model = openEditor(capture)
    defer { model.releaseEditorResources() }
    let full = CGSize(width: 1920, height: 1080)
    add([AnnoShape(x: 100, y: 200, kind: .geo(GeoProps(w: 300, h: 100)))], to: model)
    let shapes = model.shapes, undone = model.engine.historySnapshot().undo.count
    func box() -> [Double] {
        guard let shape = model.shapes.first, case .geo(let props) = shape.kind else { return [] }
        return [shape.x, shape.y, props.w, props.h].map { $0.rounded() }
    }
    func undoOnce(line: UInt = #line) {
        model.undo()
        expect(model.imageSize == full && model.shapes == shapes, "One undo step brings everything back", line: line)
        expect(model.engine.historySnapshot().undo.count == undone, "The steps before it are still there", line: line)
    }

    // The crop frame goes beyond the picture.
    model.beginCropping()
    expect(model.cropGrowingSides.isEmpty && model.cropFillColor == nil)
    model.updateCrop(handle: .left, toNormalized: CGPoint(x: -0.1, y: 0.5))
    model.updateCropExtent()
    expect(model.cropGrowingSides == [.left] && model.cropPixelSize == CGSize(width: 2112, height: 1080))
    expect(model.cropExtent == CGRect(x: -0.1, y: 0, width: 1.1, height: 1), "The canvas shows the whole frame")
    model.updateCrop(handle: .bottom, toNormalized: CGPoint(x: 0.5, y: 1.25))
    expect(model.cropGrowingSides == [.left, .bottom])
    expect(!model.canUndo, "A crop that is not applied yet can only be cancelled")
    model.applyCrop()
    expect(model.isChangingImage && model.isCropping && model.hasUnsavedChanges, "The frame stays until the canvas is there")
    model.undo()
    model.resizeImage(to: CGSize(width: 100, height: 100))
    await settle(model)
    expect(!model.isCropping && model.imageSize == CGSize(width: 2112, height: 1350) && model.errorMessage == nil,
           "Nothing else changes the image meanwhile")
    expect(box() == [292, 200, 300, 100], "Objects stay on the picture: \(box())")
    undoOnce()

    // What is drawn while the new canvas is made goes with the picture, and a cancelled crop changes nothing.
    model.beginCropping()
    model.updateCrop(handle: .left, toNormalized: CGPoint(x: -0.1, y: 0.5))
    model.applyCrop()
    let dropped = model.imageChange
    model.cancelCrop()
    await dropped?.value
    expect(model.imageSize == full && !model.isCropping && !model.isChangingImage && model.shapes == shapes)
    model.combine(picture, on: .left, keepingSize: true)
    add([AnnoShape(x: 700, y: 300, kind: .geo(GeoProps(w: 50, h: 50)))], to: model)
    await settle(model)
    expect(frame(of: model.shapes[1]) == [1000, 300, 0, 50, 50], "\(frame(of: model.shapes[1]))")
    model.undo()
    undoOnce()

    model.beginCropping()
    model.updateCrop(handle: .right, toNormalized: CGPoint(x: 1.2, y: 0.5))
    model.cancelCrop()
    expect(model.imageSize == full && model.cropFill == .automatic && model.cropGrowingSides.isEmpty)
    model.beginCropping()
    model.updateCrop(handle: .right, toNormalized: CGPoint(x: 0.5, y: 0.5))
    model.applyCrop()
    expect(model.imageSize == CGSize(width: 960, height: 1080) && box() == [100, 200, 300, 100], "A crop inside is as before")
    undoOnce()

    // A second picture beside this one: 300 x 200 becomes 1620 x 1080, or 1920 x 1280.
    for (side, keepsSize, size, corner) in [
        (PictureSide.left, false, CGSize(width: 3540, height: 1080), [1720.0, 200]),
        (.right, false, CGSize(width: 3540, height: 1080), [100, 200]),
        (.top, false, CGSize(width: 1920, height: 2360), [100, 1480]),
        (.bottom, false, CGSize(width: 1920, height: 2360), [100, 200]),
        (.left, true, CGSize(width: 2220, height: 1080), [400, 200]),
        (.bottom, true, CGSize(width: 1920, height: 1280), [100, 200])
    ] {
        model.combine(picture, on: side, keepingSize: keepsSize)
        await settle(model)
        expect(model.errorMessage == nil && model.imageSize == size, "\(side): \(model.imageSize)")
        expect(box() == corner + [300, 100], "\(side): \(box())")
        undoOnce()
    }

    // Sizes that follow each other start from the whole picture every time.
    expect(model.resizeOriginalSize == full)
    model.resizeImage(to: CGSize(width: 960, height: 540))
    await settle(model)
    expect(model.imageSize == CGSize(width: 960, height: 540) && box() == [50, 100, 150, 50], "\(box())")
    expect(model.resizeOriginalSize == full && model.editDocument.imageSize == model.imageSize)
    model.resizeImage(to: CGSize(width: 480, height: 540))
    await settle(model)
    expect(model.imageSize == CGSize(width: 480, height: 540) && box() == [25, 100, 75, 50], "\(box())")
    model.resizeImage(to: full)
    await settle(model)
    expect(try Data(contentsOf: model.baseImageURL!) == Data(contentsOf: capture), "100 % is the picture itself")
    expect(model.resizeSourceURL == nil && model.editDocument.imageSize == nil)
    expect(box() == [100, 200, 300, 100] && abs(model.shapes[0].strokeWidth - shapes[0].strokeWidth) < 0.001,
           "An uneven size that is taken back leaves no trace")
    model.undo()
    model.undo()
    undoOnce()
    expect(model.canRedo)
    model.redo()
    expect(model.imageSize == CGSize(width: 960, height: 540) && model.resizeOriginalSize == full)
    undoOnce()
    model.resizeImage(to: full)
    expect(!model.isChangingImage && model.shapes == shapes && model.engine.historySnapshot().undo.count == undone,
           "The present size changes nothing")

    // When the larger canvas can't be made, the frame stays for another try.
    let copy = folder.appendingPathComponent("Movable.png"), away = folder.appendingPathComponent("Away.png")
    try FileManager.default.copyItem(at: capture, to: copy)
    let movable = openEditor(copy)
    defer { movable.releaseEditorResources() }
    movable.beginCropping()
    movable.cropFill = .transparent
    movable.updateCrop(handle: .right, toNormalized: CGPoint(x: 1.5, y: 0.5))
    try FileManager.default.moveItem(at: copy, to: away)
    movable.applyCrop()
    await settle(movable)
    expect(movable.errorMessage != nil && movable.isCropping && movable.cropGrowingSides == [.right])
    expect(movable.imageSize == full && !movable.isChangingImage)
    try FileManager.default.moveItem(at: away, to: copy)
    movable.applyCrop()
    await settle(movable)
    expect(movable.errorMessage == nil && !movable.isCropping && movable.imageSize == CGSize(width: 2880, height: 1080))
}

/// Versions before pictures and sizes know two keys, `shapes` and `background`. With one kind of object that
/// they can't read they give up the whole edit, and show and save the picture without its redactions.
@MainActor
private func checkEarlierVersions(capture: URL, picture: AnnoPicture, folder: URL) async throws {
    let model = openEditor(capture)
    defer { model.releaseEditorResources() }
    let full = model.imageSize
    let (shapes, bindings) = connectedShapes()
    let turned = AnnoShape(x: 900, y: 500, rotation: 0.6, kind: .redaction(RedactionProps(w: 300, h: 80)))
    let drawn = shapes + [AnnoShape(x: 400, y: 300, kind: .redaction(RedactionProps(w: 200, h: 100))), turned]
    func json(_ document: AnnotationDocument) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as! [String: Any]
    }
    func document(_ json: [String: Any]) throws -> AnnotationDocument {
        try JSONDecoder().decode(AnnotationDocument.self, from: JSONSerialization.data(withJSONObject: json))
    }

    add(drawn, bindings: bindings, to: model)
    let plain = try json(model.editDocument)
    expect(plain["objects"] == nil && plain["imageSize"] == nil, "What every version can read is written once")

    add([AnnoShape(x: 600, y: 500, kind: .image(ImageProps(w: 300, h: 200, picture: picture)))], to: model)
    model.resizeImage(to: CGSize(width: 960, height: 270))
    await settle(model)
    let edit = model.editDocument
    let reread = try JSONDecoder().decode(AnnotationDocument.self, from: JSONEncoder().encode(edit))
    expect(reread == edit && reread.shapes == model.shapes && reread.imageSize == model.imageSize, "Nothing is lost here")

    var written = try json(edit)
    let kinds = (written["shapes"] as! [[String: Any]]).compactMap { ($0["kind"] as? [String: Any])?.keys.first }
    expect(kinds == ["geo", "geo", "arrow", "redaction", "redaction"], "\(kinds)")
    var unknown = written
    for key in ["objects", "imageSize", "pictures"] { written[key] = nil }
    let earlier = try document(written).shapes
    expect(earlier.prefix(4).map { frame(of: $0) } == drawn.prefix(4).map { frame(of: $0) },
           "They lie on the saved picture, which has all its pixels: \(earlier.map { frame(of: $0) })")
    expect(earlier[3].redactionProps?.density == drawn[3].redactionProps?.density)
    let covered = earlier[4].pageTransform, props = earlier[4].redactionProps!
    for corner in [Vec(0, 0), Vec(300, 0), Vec(300, 80), Vec(0, 80)] {
        let inside = covered.applyInverseToPoint(turned.pageTransform.applyToPoint(corner))
        expect(inside.x > -0.01 && inside.x < props.w + 0.01 && inside.y > -0.01 && inside.y < props.h + 0.01, "\(inside)")
    }

    // They pass over the scale of a redaction, so one that was drawn on the smaller picture gets full strength.
    add([AnnoShape(x: 10, y: 10, kind: .redaction(RedactionProps(w: 50, h: 20)))], to: model)
    expect(model.editDocument.earlierShapes.last?.redactionProps?.density == 1)
    expect(model.editDocument.shapes.last?.redactionProps?.density == RedactionProps().density)

    // They would give up the whole document for a blackout, so they get a filled rectangle in its place.
    let blackout = RedactionProps(kind: .blackout, w: 50, h: 20, swatch: .blue)
    add([AnnoShape(x: 10, y: 40, opacity: 0.4, kind: .redaction(blackout))], to: model)
    let covering = model.editDocument.earlierShapes.last!
    guard case let .geo(box) = covering.kind else { fatalError("\(covering.kind)") }
    expect(box.geo == .rectangle && box.fill == .solid && box.swatch == .blue && covering.opacity == 1)
    expect(model.editDocument.shapes.last?.redactionProps?.kind == .blackout)

    // A later version can write kinds that this one doesn't know. Then the other list counts here too.
    var objects = unknown["objects"] as! [[String: Any]]
    objects[0]["kind"] = ["hologram": ["_0": [String: Any]()]]
    unknown["objects"] = objects
    let rest = try document(unknown)
    expect(rest.shapes == earlier && rest.imageSize == nil, "Its places belong to the picture at its full size")
    unknown["shapes"] = [[String: Any]]()
    expect(try document(unknown).imageSize == edit.imageSize, "A size without any place can stay")

    // The same places count when the size can't be made any more.
    let displayed = folder.appendingPathComponent("Huge.png"), huge = CGSize(width: 38_400, height: 21_600)
    try FileManager.default.copyItem(at: capture, to: displayed)
    try FileManager.default.copyItem(at: capture, to: ScreenshotHistoryStore.baseImageURL(for: displayed))
    try JSONEncoder().encode(AnnotationDocument(
        shapes: AnnotationEditorModel.moved(drawn, from: full, to: CGRect(origin: .zero, size: huge)), bindings: bindings,
        background: AnnotationBackgroundSettings(), imageSize: huge, originalSize: full
    )).write(to: ScreenshotHistoryStore.editDocumentURL(for: displayed))
    let reopened = AnnotationEditorModel()
    defer { reopened.releaseEditorResources() }
    reopened.load(url: displayed)
    expect(reopened.isChangingImage && reopened.shapes.isEmpty && !reopened.hasUnsavedChanges)
    await settle(reopened)
    expect(reopened.imageSize == full && reopened.editDocument.imageSize == nil && !reopened.hasUnsavedChanges)
    expect(reopened.shapes.map { frame(of: $0) } == drawn.map { frame(of: $0) }, "\(reopened.shapes.map { frame(of: $0) })")
}

@MainActor
private func checkProjects(capture: URL, picture: AnnoPicture, folder: URL) async throws {
    let model = openEditor(capture)
    defer { model.releaseEditorResources() }
    let (shapes, bindings) = connectedShapes()
    add(shapes + [AnnoShape(x: 600, y: 500, kind: .image(ImageProps(w: 300, h: 200, picture: picture)))],
        bindings: bindings, to: model)
    model.resizeImage(to: CGSize(width: 960, height: 540))
    await settle(model)
    model.backgroundSettings.style = .solid(.mint)
    model.backgroundSettings.customWallpaper = AnnotationCustomWallpaper(url: folder.appendingPathComponent("Private.png"))

    let project = folder.appendingPathComponent("Plan.bettershotproj")
    try await AnnotationProjectFile.write(model.editDocument, original: model.resizeSourceURL!, to: project)
    expect(try Data(contentsOf: project.appendingPathComponent("original.png")) == Data(contentsOf: capture),
           "The project holds the picture with all its pixels")
    let json = try Data(contentsOf: project.appendingPathComponent("project.json"))
    let written = String(decoding: json, as: UTF8.self)
    expect(!written.contains("Private.png") && !written.contains(folder.lastPathComponent), "No path of this Mac goes along")

    // The way of a double click in Finder.
    var handed: [URL] = []
    let handler = PreviewPanelPresenter.shared.onAnnotate
    PreviewPanelPresenter.shared.onAnnotate = { handed.append($0) }
    await OpenedFile.open(project)
    PreviewPanelPresenter.shared.onAnnotate = handler
    expect(handed.map(\.lastPathComponent) == ["Plan.png"], "A project opens in the image editor, got \(handed)")

    let opened = try await AnnotationProjectFile.unpack(project)
    expect(opened.lastPathComponent == "Plan.png")
    let reopened = AnnotationEditorModel()
    defer { reopened.releaseEditorResources() }
    reopened.load(url: opened)
    await settle(reopened)
    expect(reopened.errorMessage == nil && !reopened.hasUnsavedChanges)
    expect(reopened.shapes == model.shapes && reopened.bindings == model.bindings)
    expect(reopened.shapes.last?.imageProps?.picture.data == picture.data)
    expect(reopened.imageSize == model.imageSize && reopened.resizeOriginalSize == CGSize(width: 1920, height: 1080))
    expect(reopened.backgroundSettings.style == .solid(.mint) && reopened.backgroundSettings.customWallpaper == nil)

    // The folder of an opened project has the picture without its redactions, so it goes with the editor.
    let workingFolder = opened.deletingLastPathComponent()
    reopened.load(url: opened)
    await settle(reopened)
    expect(reopened.errorMessage == nil && reopened.shapes == model.shapes, "The same project can be loaded again")
    reopened.releaseEditorResources()
    expect(!FileManager.default.fileExists(atPath: workingFolder.path))
    expect(AnnotationProjectFile.workingFolder(of: capture) == nil && FileManager.default.fileExists(atPath: capture.path))

    // What can't be opened again is not saved. A wallpaper that is gone is no reason for that.
    var bare = model.editDocument
    bare.background.style = .customWallpaper(path: folder.appendingPathComponent("Gone.png").path)
    let another = folder.appendingPathComponent("Another.bettershotproj")
    try await AnnotationProjectFile.write(bare, original: capture, to: another)
    reopened.load(url: try await AnnotationProjectFile.unpack(another))
    await settle(reopened)
    expect(reopened.backgroundSettings.style == .none && reopened.shapes == model.shapes)
    let text = folder.appendingPathComponent("Text.png"), refused = folder.appendingPathComponent("Refused.bettershotproj")
    try Data("no picture".utf8).write(to: text)
    do {
        try await AnnotationProjectFile.write(model.editDocument, original: text, to: refused)
        expect(false, "A project without a picture must not be saved")
    } catch {
        expect(!FileManager.default.fileExists(atPath: refused.path))
    }

    // Everything in a project can be wrong.
    typealias Package = AnnotationProjectPackage
    func refusal(_ change: (inout [String: Any]) -> Void) async throws -> Package.Failure? {
        var contents = try JSONSerialization.jsonObject(with: json) as! [String: Any]
        change(&contents)
        try JSONSerialization.data(withJSONObject: contents).write(to: project.appendingPathComponent("project.json"))
        do {
            _ = try await AnnotationProjectFile.unpack(project)
            return nil
        } catch {
            return error as? Package.Failure
        }
    }
    func changeDocument(_ contents: inout [String: Any], _ change: (inout [String: Any]) -> Void) {
        var document = contents["document"] as! [String: Any]
        change(&document)
        contents["document"] = document
    }
    let same = try await refusal { _ in }
    expect(same == nil)
    let newer = try await refusal { $0["formatVersion"] = Package.formatVersion + 1 }
    expect(newer == .newerVersion)
    let newerDocument = try await refusal { changeDocument(&$0) { $0["version"] = 99 } }
    expect(newerDocument == .newerVersion)
    let huge = try await refusal { changeDocument(&$0) { $0["imageSize"] = [1_000_000, 1_000_000] } }
    expect(huge == .damaged)
    let far = try await refusal { changeDocument(&$0) { document in
        var shapes = document["shapes"] as! [[String: Any]]
        shapes[0]["x"] = 1e300
        document["shapes"] = shapes
    } }
    expect(far == .damaged)
    let twice = try await refusal { changeDocument(&$0) { document in
        let objects = document["objects"] as! [[String: Any]]
        document["objects"] = objects + objects
    } }
    expect(twice == .damaged, "Two objects with one id")
    let missing = try await refusal { $0["document"] = nil }
    expect(missing == .damaged)

    // A picture that is none, in the place of the original and of an object.
    try json.write(to: project.appendingPathComponent("project.json"))
    for name in ["original.png", picture.hash] {
        let file = project.appendingPathComponent(name), good = try Data(contentsOf: file)
        try Data("no picture".utf8).write(to: file)
        if name == picture.hash {
            // The hash is made from the bytes, so this file belongs to no object. The rest still opens.
            let rest = AnnotationEditorModel()
            defer { rest.releaseEditorResources() }
            rest.load(url: try await AnnotationProjectFile.unpack(project))
            await settle(rest)
            expect(rest.shapes.count == 3)
        } else {
            do {
                _ = try await AnnotationProjectFile.unpack(project)
                expect(false, "A project without a picture must not open")
            } catch {
                expect(error is AnnotationImageComposer.Failure)
            }
        }
        try good.write(to: file)
    }
}

/// Written by the version before pictures, projects, and sizes were part of a document.
@MainActor
private func checkOldDocument() throws {
    let old = Data(#"""
    {"baseImageFileName":"a.base.png","version":2,
     "background":{"alignment":"center","aspectRatio":"auto",
      "border":{"color":{"alpha":1,"blue":0.96,"green":0.96,"id":"white","red":0.96,"title":"White"},"isEnabled":true,"opacity":1,"thickness":0.012},
      "camera":{"fieldOfViewDegrees":24,"panX":0,"panY":0,"projectionVersion":2,"rollDegrees":0,"rotationXDegrees":0,"rotationYDegrees":0,"tiltXDegrees":0,"tiltYDegrees":0,"zoom":1},
      "cornerRadius":0.018,"padding":0.1,
      "progressiveBlur":{"directionDegrees":0,"edgeMode":"bleed","falloff":0.55,"focusSize":0.45,"focusX":0.5,"focusY":0.5,"isBokehEnabled":false,"isEnabled":false,"mode":"radial","strength":18},
      "shadow":0.36,"shadowStyle":"soft","style":{"solid":{"_0":{"alpha":1,"blue":0.73,"green":0.9,"id":"mint","red":0.66,"title":"Mint"}}},
      "watermark":{"color":{"alpha":1,"blue":0.9,"green":0.9,"red":0.9},"density":4,"fontSize":72,"isEnabled":true,"opacity":0.18,"rotationDegrees":45,"text":"Draft"}},
     "bindings":[{"arrowId":{"raw":"arrow"},"isExact":false,"isPrecise":true,"normalizedAnchor":{"x":0.25,"y":0.75,"z":1},"terminal":"end","toId":{"raw":"target"}}],
     "shapes":[
      {"id":{"raw":"target"},"kind":{"geo":{"_0":{"cornerRadius":0,"dash":"solid","fill":"solid","geo":"ellipse","h":80,"strokeWidth":8,"swatch":{"alpha":1,"blue":0.2,"green":0.22,"id":"red","red":0.97,"title":"Red"},"w":120}}},"opacity":0.5,"rotation":0.25,"x":300,"y":200},
      {"id":{"raw":"arrow"},"kind":{"arrow":{"_0":{"arrowheadEnd":"arrow","arrowheadStart":"none","bend":20,"dash":"solid","end":{"x":200,"y":100,"z":1},"start":{"x":0,"y":0,"z":1},"strokeWidth":8,"swatch":{"alpha":1,"blue":0.2,"green":0.22,"id":"red","red":0.97,"title":"Red"}}}},"opacity":1,"rotation":0,"x":20,"y":30},
      {"id":{"raw":"draw"},"kind":{"draw":{"_0":{"isClosed":false,"isComplete":true,"isPen":false,"points":[{"x":1,"y":2,"z":0.5},{"x":40,"y":60,"z":0.5}],"strokeWidth":8,"swatch":{"alpha":1,"blue":0.2,"green":0.22,"id":"red","red":0.97,"title":"Red"}}}},"mirrored":true,"opacity":1,"rotation":0,"x":5,"y":6},
      {"id":{"raw":"text"},"kind":{"text":{"_0":{"align":"start","autoSize":true,"fontFamily":"pro","fontSize":48,"isBold":true,"isItalic":false,"isUnderline":false,"swatch":{"alpha":1,"blue":1,"green":0.48,"id":"blue","red":0.18,"title":"Blue"},"text":"Old","w":16}}},"opacity":1,"rotation":0,"x":7,"y":8},
      {"id":{"raw":"blur"},"kind":{"redaction":{"_0":{"density":0.55,"h":100,"kind":"blur","w":100}}},"opacity":1,"rotation":0,"x":9,"y":10},
      {"id":{"raw":"spot"},"kind":{"highlight":{"_0":{"h":100,"w":100}}},"opacity":1,"rotation":0,"x":11,"y":12},
      {"id":{"raw":"count"},"kind":{"numbered":{"_0":{"diameter":64,"swatch":{"alpha":1,"blue":0.2,"green":0.22,"id":"red","red":0.97,"title":"Red"},"value":1}}},"opacity":1,"rotation":0,"x":13,"y":14}]}
    """#.utf8)
    let document = try JSONDecoder().decode(AnnotationDocument.self, from: old)
    expect(document.version == 2 && document.shapes.count == 7 && document.bindings.count == 1)
    expect(document.pictures == nil && document.imageSize == nil)
    expect(document.shapes.map(\.tool)
        == [.ellipse, .arrow, .freehand, .text, .blur, .highlight, .numberedCircle] as [AnnotationTool])
    expect(document.shapes[0].rotation == 0.25 && document.shapes[0].opacity == 0.5 && document.shapes[2].isMirrored)
    expect(document.shapes[3].textProps?.text == "Old" && document.shapes[3].swatch == .blue)
    expect(document.backgroundSettings.style == .solid(.mint) && document.backgroundSettings.watermark.text == "Draft")
    expect(try document.validated().shapes == document.shapes, "What an editor wrote is always accepted")

    // Written again, it has the same keys and values, so that the older version can read it too.
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let before = try JSONSerialization.jsonObject(with: old) as! NSDictionary
    let after = try JSONSerialization.jsonObject(with: encoder.encode(document)) as! NSDictionary
    expect(before == after, "An old document stays the same document")
}

// MARK: - Pixels

private func png(width: Int, height: Int, draw: (CGContext) -> Void) throws -> Data {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(context)
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

private struct Shown {
    let pixels: AnnotationPixels

    init(_ url: URL) throws {
        pixels = AnnotationPixels(try AnnotationImageComposer.image(at: url))!
    }

    /// Red, green, blue, and alpha, counted from the top left.
    subscript(x: Int, y: Int) -> [Int] {
        let start = (y * pixels.width + x) * 4
        return pixels.bytes[start..<(start + 4)].map { Int($0) }
    }
}

private func isClose(_ a: [Int], _ b: [Int], within tolerance: Int = 6) -> Bool {
    zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
}

@MainActor
private func export(_ model: AnnotationEditorModel, to url: URL) throws -> Shown {
    try AnnotationRenderer.render(
        sourceURL: model.baseImageURL!, shapes: model.shapes, bindings: model.bindings,
        backgroundSettings: model.backgroundSettings, destinationURL: url, contentType: .png)
    return try Shown(url)
}

@MainActor
private func checkPixels(capture: URL, picture: AnnoPicture, folder: URL) async throws {
    let model = openEditor(capture)
    defer { model.releaseEditorResources() }
    let original = try Shown(capture)
    let red = original[10, 10], blue = original[1900, 10]
    let clear = [0, 0, 0, 0], black = [0, 0, 0, 255]

    // The new area takes the colour of the sides that grow when it is even, else it stays transparent. The
    // colour is looked for in the background, and Expand can come before it is found.
    func expanded(
        _ handle: CropHandle, to point: CGPoint, fill: CropFill, waitsForColor: Bool = false
    ) async throws -> Shown {
        model.beginCropping()
        model.cropFill = fill
        model.updateCrop(handle: handle, toNormalized: point)
        if waitsForColor { await waitUntil { model.cropFillColor != nil } }
        expect((model.cropFillColor != nil) == (waitsForColor || fill == .color(.black)))
        model.applyCrop()
        await settle(model)
        defer { model.undo() }
        return try export(model, to: folder.appendingPathComponent("expanded.png"))
    }
    for waitsForColor in [true, false] {
        let left = try await expanded(
            .left, to: CGPoint(x: -0.1, y: 0.5), fill: .automatic, waitsForColor: waitsForColor)
        expect(left[5, 500] == red && left[191, 500] == red && left[192, 500] == red && left[2111, 500] == blue)
    }
    let top = try await expanded(.top, to: CGPoint(x: 0.5, y: -0.1), fill: .automatic)
    expect(top[5, 5] == clear && top[5, 107] == clear && top[5, 108] == red, "Two colours at the side: nothing fits")
    let empty = try await expanded(.right, to: CGPoint(x: 1.1, y: 0.5), fill: .transparent)
    expect(empty[1919, 5] == blue && empty[1920, 5] == clear)
    let painted = try await expanded(.right, to: CGPoint(x: 1.1, y: 0.5), fill: .color(.black))
    expect(painted[1919, 5] == blue && isClose(painted[2000, 5], black, within: 8), "\(painted[2000, 5])")

    // Side by side: no pixel of the present picture changes, and what is free stays transparent.
    model.combine(picture, on: .left, keepingSize: true)
    await settle(model)
    let joined = try export(model, to: folder.appendingPathComponent("joined.png"))
    expect(joined[300, 500] == red && joined[2219, 500] == blue && joined[10, 5] == clear)
    expect(joined[0, 540] == black && joined[2, 540] == [255, 255, 255, 255] && joined[4, 540] == black)
    expect(AnnotationPixels(model.previewCGImage!)?.bytes == joined.pixels.bytes, "The canvas shows the joined picture")
    model.undo()

    // A picture among the objects, with a redaction over a part of it and of the screenshot.
    var cover = RedactionProps()
    cover.kind = .pixelate
    cover.density = 1
    (cover.w, cover.h) = (200.5, 120.5)
    let photo = AnnoShape(x: 200, y: 300, kind: .image(ImageProps(w: 300, h: 200, picture: picture)))
    let label = AnnoShape(x: 420, y: 330, kind: .geo(GeoProps(w: 20, h: 20, swatch: .green, fill: .solid)))
    let redaction = AnnoShape(x: 380.25, y: 320.25, kind: .redaction(cover))
    add([photo, label, redaction], to: model)
    let covered = try export(model, to: folder.appendingPathComponent("covered.png"))
    expect(covered[204, 310] == black && covered[206, 310] == [255, 255, 255, 255], "A picture at its own size is not resampled")
    expect(isClose(covered[430, 340], [46, 184, 92, 255], within: 12), "A redaction leaves drawings alone: \(covered[430, 340])")
    for x in stride(from: 384, to: 416, by: 1) {
        let gray = covered[x, 400]
        expect(gray[3] == 255 && gray[0] > 40 && gray[0] < 215, "Nothing sharp is left under a redaction: \(x) \(gray)")
    }
    for x in 384..<496 {
        let gray = covered[x, 320]
        expect(abs(gray[0] - gray[1]) < 12 && abs(gray[1] - gray[2]) < 12,
               "The red screenshot must not show through where a redaction ends: \(x) \(gray)")
    }

    // A weak redaction above a strong one must not show again what the strong one hides.
    let bars = AnnoPicture(data: try png(width: 200, height: 200) { context in
        for x in stride(from: 0, to: 200, by: 20) {
            context.setFillColor(CGColor(gray: x % 40 == 0 ? 0 : 1, alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 20, height: 200))
        }
    })
    (cover.w, cover.h) = (200, 200)
    let strong = AnnoShape(x: 1100, y: 700, kind: .redaction(cover))
    cover.kind = .blur
    cover.density = 0
    add([AnnoShape(x: 1100, y: 700, kind: .image(ImageProps(w: 200, h: 200, picture: bars))),
         strong, AnnoShape(x: 1100, y: 700, kind: .redaction(cover))], to: model)
    let hidden = try export(model, to: folder.appendingPathComponent("hidden.png"))
    for x in 1105..<1295 {
        expect(isClose(hidden[x, 800], [128, 128, 128, 255], within: 20), "The bars show again: \(x) \(hidden[x, 800])")
    }

    // The canvas draws what the export writes.
    add([photoCopy(of: photo), AnnoShape(x: 900, y: 300, kind: .arrow(ArrowProps(end: Vec(300, 200), bend: 60))),
         AnnoShape(x: 150, y: 250, kind: .highlight(HighlightProps(w: 200, h: 150)))], to: model)
    model.engine.selectedIds = []
    let exported = try export(model, to: folder.appendingPathComponent("parity.png"))
    let size = model.imageSize
    let context = CGContext(
        data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: exported.pixels.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let page = CGRect(origin: .zero, size: size)
    context.draw(model.previewCGImage!, in: page)
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)
    let canvas = AnnoCanvasNSView(frame: page)
    canvas.configure(editor: model.engine, sourceImage: model.previewCGImage, imageFrame: page, imageSize: size, spotlightClip: nil)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    canvas.draw(page)
    NSGraphicsContext.restoreGraphicsState()
    let drawn = AnnotationPixels(context.makeImage()!)!
    let different = stride(from: 0, to: drawn.bytes.count, by: 4).count { start in
        (0..<4).contains { abs(Int(drawn.bytes[start + $0]) - Int(exported.pixels.bytes[start + $0])) > 24 }
    }
    expect(different < 400, "Canvas and export differ in \(different) pixels")
}

@MainActor
private func rendered(_ shapes: [AnnoShape], on image: URL, to url: URL) throws -> Shown {
    try AnnotationRenderer.render(sourceURL: image, shapes: shapes, destinationURL: url, contentType: .png)
    return try Shown(url)
}

/// `bars` is a picture of 200 x 200 with ten bars of different grays.
@MainActor
private func checkRedactionStrength(bars: URL, folder: URL) async throws {
    // With four times the pixels it hides just as much: the same picture comes out, only larger.
    for kind in [RedactionKind.blur, .pixelate] {
        let model = openEditor(bars)
        defer { model.releaseEditorResources() }
        add([AnnoShape(x: 0, y: 0, kind: .redaction(RedactionProps(kind: kind, w: 200, h: 200, density: 0.5)))], to: model)
        let small = try export(model, to: folder.appendingPathComponent("small.png"))
        model.resizeImage(to: CGSize(width: 800, height: 800))
        await settle(model)
        expect(model.imageSize.width == 800 && model.shapes[0].redactionProps?.scale == 4)
        let large = try export(model, to: folder.appendingPathComponent("large.png"))
        // The middle of every block. Nine of them lie side by side.
        for x in (0..<9).map({ ($0 * 2 + 1) * 200 / 18 }) {
            expect(isClose(large[x * 4 + 2, 402], small[x, 100], within: 16),
                   "\(kind) at \(x): \(large[x * 4 + 2, 402]) from \(small[x, 100])")
        }
    }

    // One that is larger than any bitmap still covers the picture below it.
    let photo = AnnoShape(x: 20, y: 20, kind: .image(
        ImageProps(w: 160, h: 160, picture: AnnoPicture(data: try Data(contentsOf: bars)))))
    let cover = AnnoShape(x: -30_000, y: -30_000, kind: .redaction(
        RedactionProps(kind: .pixelate, w: 60_000, h: 60_000, density: 1)))
    let covered = try rendered([photo, cover], on: bars, to: folder.appendingPathComponent("enormous.png"))
    for x in 24..<176 { expect((60...215).contains(covered[x, 100][0]), "A bar shows at \(x): \(covered[x, 100])") }
}

/// The spotlight dims the pictures on the canvas together with the screenshot.
@MainActor
private func checkSpotlight(capture: URL, folder: URL) throws {
    let half = AnnoPicture(data: try png(width: 300, height: 200) { context in
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 150, height: 200))
    })
    let box = AnnoShape(x: 330, y: 420, kind: .geo(GeoProps(w: 60, h: 40, swatch: .green, fill: .solid)))
    let photo = AnnoShape(x: 200, y: 300, kind: .image(ImageProps(w: 300, h: 200, picture: half)))
    let light = AnnoShape(x: 220, y: 320, kind: .highlight(HighlightProps(w: 60, h: 60)))
    let with = try rendered([box, photo, light], on: capture, to: folder.appendingPathComponent("spotlight.png"))
    let without = try rendered([box, light], on: capture, to: folder.appendingPathComponent("spotlight-without.png"))
    let original = try Shown(capture)
    let gray = Int(255 * (1 - AnnotationHighlightMetrics.overlayOpacity))
    expect(isClose(with[210, 400], [gray, gray, gray, 255]), "The picture is dimmed: \(with[210, 400])")
    expect(with[250, 350] == [255, 255, 255, 255], "The light falls on the picture too: \(with[250, 350])")
    expect(isClose(with[340, 440], [gray, gray, gray, 255]), "The picture lies above the box: \(with[340, 440])")
    expect(isClose(with[375, 440], without[375, 440]) && isClose(with[450, 350], without[450, 350]),
           "What shows through the picture is dimmed once: \(with[375, 440]) \(with[450, 350])")
    expect(!isClose(without[450, 350], original[450, 350]), "The spotlight is on")
}

@MainActor
private func checkBalance(folder: URL) async throws {
    let url = folder.appendingPathComponent("Uneven.png")
    try png(width: 400, height: 300) { context in
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        // 30 pixels from the top, 20 from the left.
        context.fill(CGRect(x: 20, y: 70, width: 200, height: 200))
    }.write(to: url)
    let model = openEditor(url)
    defer { model.releaseEditorResources() }
    model.autoBalance()
    await settle(model)
    let balanced = try export(model, to: folder.appendingPathComponent("balanced.png"))
    expect(model.imageSize == CGSize(width: 240, height: 240), "\(model.imageSize)")
    expect(balanced.pixels.margins() == PictureMargins(top: 20, left: 20, bottom: 20, right: 20))
    expect(balanced[5, 5] == [255, 255, 255, 255])
    model.autoBalance()
    await settle(model)
    expect(model.balanceMessage == "The margins are even already." && model.imageSize == CGSize(width: 240, height: 240))
    model.undo()
    expect(model.imageSize == CGSize(width: 400, height: 300) && !model.canUndo && !model.hasUnsavedChanges)
    expect(model.balanceMessage == nil, "The message was about the other picture")
    // An object on the margin belongs to the content.
    add([AnnoShape(x: 350, y: 100, kind: .geo(GeoProps(w: 40, h: 40, fill: .solid)))], to: model)
    model.autoBalance()
    await settle(model)
    expect(model.imageSize.width == 390, "\(model.imageSize)")
}

/// A resized image is saved with every pixel and opens at the size it had.
@MainActor
private func checkReopening(capture: URL, folder: URL) async throws {
    let displayed = folder.appendingPathComponent("Resized.png")
    try FileManager.default.copyItem(at: capture, to: displayed)
    let model = openEditor(displayed)
    defer { model.releaseEditorResources() }
    add([AnnoShape(x: 100, y: 200, kind: .geo(GeoProps(w: 300, h: 100)))], to: model)
    model.resizeImage(to: CGSize(width: 640, height: 360))
    await settle(model)
    let rendered = folder.appendingPathComponent("rendered.png")
    let before = try export(model, to: rendered)
    let saved = ScreenshotHistoryStore.shared.commitAnnotations(
        displayURL: displayed, baseURL: model.resizeSourceURL!, renderedURL: rendered, document: model.editDocument)
    expect(try Data(contentsOf: ScreenshotHistoryStore.baseImageURL(for: saved)) == Data(contentsOf: capture))
    expect(ScreenshotImageLoader.imageSize(at: saved) == CGSize(width: 640, height: 360))
    model.markSaved()
    expect(!model.hasUnsavedChanges)
    model.undo()
    expect(model.imageSize == CGSize(width: 1920, height: 1080) && model.hasUnsavedChanges, "Undo still works after a save")

    let reopened = AnnotationEditorModel()
    defer { reopened.releaseEditorResources() }
    reopened.load(url: saved)
    await settle(reopened)
    expect(reopened.imageSize == CGSize(width: 640, height: 360) && !reopened.hasUnsavedChanges)
    expect(reopened.resizeOriginalSize == CGSize(width: 1920, height: 1080))
    let after = try export(reopened, to: folder.appendingPathComponent("reopened.png"))
    expect(before.pixels.bytes == after.pixels.bytes, "The same picture comes out again")
}

/// Saving an edit without any object brings back the picture as it was, unless the objects can't be read. Then
/// nobody took them away, and the picture has to go on hiding what they hid.
@MainActor
private func checkClearedEdits(bars: URL, folder: URL) async throws {
    let store = ScreenshotHistoryStore.shared
    let output = folder.appendingPathComponent("edit.png")
    let model = openEditor(bars)
    defer { model.releaseEditorResources() }
    add([AnnoShape(x: 40, y: 40, kind: .redaction(RedactionProps(kind: .pixelate, w: 120, h: 120, density: 1)))], to: model)
    func hidesBars(_ shown: Shown) -> Bool { (44..<156).allSatisfy { (50...210).contains(shown[$0, 100][0]) } }
    let untouched = try Shown(bars)
    expect(try hidesBars(export(model, to: output)) && !hidesBars(untouched))

    // An opened project is no file of the history, and its picture has the objects in it.
    let project = folder.appendingPathComponent("Cleared.bettershotproj")
    try await AnnotationProjectFile.write(model.editDocument, original: bars, to: project)
    let opened = try await AnnotationProjectFile.unpack(project)
    defer { try? FileManager.default.removeItem(at: opened.deletingLastPathComponent()) }
    expect(try hidesBars(Shown(opened)))
    let cleared = store.removeAnnotations(displayURL: opened)
    expect(try cleared != opened && Data(contentsOf: cleared) == Data(contentsOf: bars), "\(cleared.lastPathComponent)")

    let displayed = folder.appendingPathComponent("Unreadable.png")
    try FileManager.default.copyItem(at: bars, to: displayed)
    let saved = store.commitAnnotations(
        displayURL: displayed, baseURL: bars, renderedURL: output, document: model.editDocument)
    let base = ScreenshotHistoryStore.baseImageURL(for: saved)
    expect(try hidesBars(Shown(saved)) && Data(contentsOf: base) == Data(contentsOf: bars))
    try Data("damaged".utf8).write(to: ScreenshotHistoryStore.editDocumentURL(for: saved))
    let damaged = openEditor(saved)
    defer { damaged.releaseEditorResources() }
    expect(damaged.shapes.isEmpty && damaged.baseImageURL == saved)
    let before = try [saved, base].map { try Data(contentsOf: $0) }
    expect(store.removeAnnotations(displayURL: saved) == saved)
    expect(try [saved, base].map { try Data(contentsOf: $0) } == before, "Saving it as it is changes nothing")

    add([AnnoShape(x: 10, y: 10, kind: .arrow(ArrowProps(end: Vec(20, 160))))], to: damaged)
    _ = try export(damaged, to: output)
    let again = store.commitAnnotations(
        displayURL: saved, baseURL: saved, renderedURL: output, document: damaged.editDocument)
    let reopened = openEditor(again)
    defer { reopened.releaseEditorResources() }
    expect(reopened.shapes == damaged.shapes && reopened.shapes.count == 1)
    expect(try hidesBars(export(reopened, to: output)), "What was covered stays covered")
}

/// Smart Redaction reads the pictures on the canvas too.
@MainActor
private func checkSmartRedaction(capture: URL, folder: URL) async throws {
    let letter = folder.appendingPathComponent("Letter.png")
    try png(width: 900, height: 200) { context in
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 200))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("Write to someone@example.com" as NSString).draw(
            at: NSPoint(x: 40, y: 80), withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
    }.write(to: letter)
    let regions = await SmartRedactionRecognizer.sensitiveRegions(at: letter)
    expect(regions.count == 1, "The address can be read on this Mac: \(regions)")

    let model = openEditor(capture)
    defer { model.releaseEditorResources() }
    func redact() async throws {
        model.smartRedact(using: .blur)
        while model.isSmartRedacting { try await Task.sleep(for: .milliseconds(20)) }
    }
    try await redact()
    expect(model.shapes.isEmpty && model.smartRedactionMessage == "No sensitive text found.")
    add([AnnoShape(x: 300, y: 400, kind: .image(
        ImageProps(w: 900, h: 200, picture: AnnoPicture(data: try Data(contentsOf: letter)))))], to: model)
    try await redact()
    let found = model.shapes.filter(\.isRedaction)
    expect(found.count == 1, model.smartRedactionMessage ?? model.errorMessage ?? "")
    expect(found[0].x > 400 && found[0].x < 700 && found[0].y > 400 && found[0].y < 600, "\(frame(of: found[0]))")
}

/// A scrolling capture can have 30 million pixels. A new canvas for it takes seconds, in which the window has to
/// go on working.
@MainActor
private func checkLongCapture(folder: URL) async throws {
    let displayed = folder.appendingPathComponent("Long.png"), size = CGSize(width: 1500, height: 20_000)
    // Noise is what costs time in a PNG file, as photographs do.
    var bytes = [UInt8](repeating: 255, count: 500 * 400 * 4)
    for index in bytes.indices where index % 4 != 3 { bytes[index] = UInt8(index % 2000 / 10) + UInt8.random(in: 0..<12) }
    let noise = bytes.withUnsafeMutableBytes { buffer in
        CGContext(data: buffer.baseAddress, width: 500, height: 400, bitsPerComponent: 8, bytesPerRow: 2000,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    }
    try png(width: 1500, height: 20_000) { context in
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        for tile in 0..<33 { context.draw(noise, in: CGRect(x: tile % 3 * 450, y: tile / 3 * 1800, width: 500, height: 400)) }
    }.write(to: displayed)
    try FileManager.default.copyItem(at: displayed, to: ScreenshotHistoryStore.baseImageURL(for: displayed))
    try JSONEncoder().encode(AnnotationDocument(
        shapes: [], background: AnnotationBackgroundSettings(), imageSize: CGSize(width: 1200, height: 16_000), originalSize: size
    )).write(to: ScreenshotHistoryStore.editDocumentURL(for: displayed))

    let clock = ContinuousClock(), megabytes = try Data(contentsOf: displayed).count >> 20
    func measure(_ name: String, _ work: () async -> Void) async throws {
        var longest = Duration.zero
        let heartbeat = Task { @MainActor in
            var last = clock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                longest = max(longest, last.duration(to: clock.now))
                last = clock.now
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        let start = clock.now
        await work()
        let total = start.duration(to: clock.now)
        try await Task.sleep(for: .milliseconds(50))
        heartbeat.cancel()
        print("CANVAS \(name), \(megabytes) MB: \(total), the window waited \(longest)")
        expect(longest < .seconds(1), "\(name) held up the window for \(longest)")
    }
    let model = AnnotationEditorModel()
    defer { model.releaseEditorResources() }
    try await measure("opening 1500 x 20000 at 1200 x 16000") {
        model.load(url: displayed)
        await settle(model)
    }
    expect(model.imageSize == CGSize(width: 1200, height: 16_000) && model.errorMessage == nil)
    model.resizeImage(to: size)
    await settle(model)
    model.beginCropping()
    try await measure("the colour at its edges") {
        model.updateCrop(handle: .right, toNormalized: CGPoint(x: 1.1, y: 0.5))
        await waitUntil { model.cropFillColor != nil }
    }
    expect(model.cropFillColor != nil)
    try await measure("expanding 1500 x 20000") {
        model.applyCrop()
        await settle(model)
    }
    expect(model.imageSize == CGSize(width: 1650, height: 20_000) && model.errorMessage == nil)
}

@MainActor
private func checkFilePromise(capture: URL, folder: URL) async throws {
    let model = openEditor(capture)
    defer { model.releaseEditorResources() }
    add([AnnoShape(x: 100, y: 200, kind: .geo(GeoProps(w: 300, h: 100, fill: .solid)))], to: model)
    let promise = AnnotationFilePromise(model.rendition!)
    let provider = promise.makeProvider()
    // What was dragged is what comes out, also when the editor goes on.
    model.undo()
    let name = promise.filePromiseProvider(provider, fileNameForType: UTType.png.identifier)
    expect(name.hasPrefix("Capture."), name)
    let target = folder.appendingPathComponent("dropped-\(name)")
    let error: Error? = await withCheckedContinuation { continuation in
        promise.filePromiseProvider(provider, writePromiseTo: target) { continuation.resume(returning: $0) }
    }
    expect(error == nil, "\(String(describing: error))")
    let dropped = try Shown(target), untouched = try Shown(capture)
    expect(dropped.pixels.width == 1920 && dropped[250, 250] != untouched[250, 250])
}

// MARK: - Keys

@MainActor
private func checkCommandKeys() throws {
    let name = "CanvasChecks-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let service = ShortcutService(defaults: defaults)
    func action(_ keyCode: UInt32, _ flags: NSEvent.ModifierFlags) -> ShortcutService.Action? {
        service.action(keyCode: keyCode, modifiers: ShortcutService.Shortcut.modifiers(from: flags), scope: .image)
    }
    expect(action(2, .command) == .imageDuplicate, "⌘D")
    expect(action(8, .command) == .imageCopyObjects, "⌘C")
    expect(action(8, [.command, .shift]) == .imageCopy, "⇧⌘C still copies the finished picture")
    expect(action(7, .command) == .imageCut, "⌘X")
    expect(action(9, .command) == .imagePaste, "⌘V")
    expect(action(35, .command) == .imagePrint, "⌘P")
    expect(action(1, .command) == .imageSave && action(1, [.command, .shift]) == .imageSaveProject, "⌘S and ⇧⌘S")

    // Whoever gave one of these keys to another command keeps it there.
    let otherName = "CanvasChecks-\(UUID().uuidString)"
    let other = UserDefaults(suiteName: otherName)!
    defer { other.removePersistentDomain(forName: otherName) }
    let command = ShortcutService.Shortcut.modifiers(from: .command)
    other.set(try JSONEncoder().encode(ShortcutService.Shortcut(keyCode: 2, modifiers: command, enabled: true)),
              forKey: "bs_hotkey_\(ShortcutService.Action.imageFlipHorizontal.rawValue)")
    let customized = ShortcutService(defaults: other)
    expect(customized.action(keyCode: 2, modifiers: command, scope: .image) == .imageFlipHorizontal)
    expect(customized.action(keyCode: 35, modifiers: command, scope: .image) == .imagePrint, "The free ones are set")
}

// MARK: - Snapshots

@MainActor
private func snapshotCanvas(capture: URL, picture: AnnoPicture, folder: URL) async throws {
    let photo = AnnoPicture(data: try png(width: 600, height: 400) { context in
        for (index, swatch) in [AnnotationSwatch.turquoise, .yellow, .purple, .orange].enumerated() {
            context.setFillColor(swatch.nsColor.cgColor)
            context.fill(CGRect(x: index * 150, y: 0, width: 150, height: 400))
        }
    })
    let model = openEditor(capture)
    defer { model.releaseEditorResources() }
    var blur = RedactionProps()
    (blur.w, blur.h) = (420, 200)
    add([AnnoShape(x: 500, y: 300, rotation: 0.1, kind: .image(ImageProps(w: 900, h: 600, picture: photo))),
         AnnoShape(x: 700, y: 500, kind: .redaction(blur)),
         AnnoShape(x: 200, y: 200, kind: .arrow(ArrowProps(end: Vec(500, 300), bend: 40)))], to: model)
    model.selectTool(.select)
    model.engine.selectedIds = [model.shapes[0].id]
    let editor = AnnotationEditorWindow(url: .constant(nil), model: model)

    let growing = openEditor(capture)
    defer { growing.releaseEditorResources() }
    growing.beginCropping()
    growing.updateCrop(handle: .topRight, toNormalized: CGPoint(x: 1.2, y: -0.25))
    growing.updateCropExtent()

    let uneven = openEditor(capture)
    defer { uneven.releaseEditorResources() }
    uneven.autoBalance()
    await settle(uneven)
    expect(uneven.balanceMessage != nil)
    let sections = "annotationInspector.expandedAdvancedSections"
    UserDefaults.standard.set(["background"], forKey: sections)
    defer { UserDefaults.standard.removeObject(forKey: sections) }

    for (scheme, name) in [(ColorScheme.light, "light"), (.dark, "dark")] {
        try snapshot(editor, scheme: scheme, width: 1280, to: snapshotURL("canvas-objects-\(name)"))
        try snapshot(editor, scheme: scheme, width: 980, to: snapshotURL("canvas-objects-compact-\(name)"))
        try snapshot(AnnotationEditorWindow(url: .constant(nil), model: growing),
                     scheme: scheme, width: 1280, to: snapshotURL("canvas-crop-beyond-\(name)"))
        // A window that closes takes the files of its editor along, so every picture needs an editor of its own.
        let seeThrough = openEditor(capture)
        seeThrough.combine(photo, on: .right, keepingSize: true)
        await settle(seeThrough)
        // The canvas looks for transparent parts in the background.
        await waitUntil { seeThrough.hasTransparency }
        expect(seeThrough.hasTransparency, "Transparent parts show the checkerboard")
        try snapshot(AnnotationEditorWindow(url: .constant(nil), model: seeThrough),
                     scheme: scheme, width: 1280, to: snapshotURL("canvas-transparent-\(name)"))
        let shown = try Shown(snapshotURL("canvas-transparent-\(name)")), scale = shown.pixels.width / 1280
        expect(Set(shown[400 * scale, 400 * scale].prefix(3)).count > 1, "The picture stands above the checkerboard")
        try snapshot(AnnotationEditorWindow(url: .constant(nil), model: uneven),
                     scheme: scheme, width: 1280, to: snapshotURL("canvas-balance-\(name)"), height: 1000)
        try snapshot(
            AnnotationResizeSheet(original: CGSize(width: 1920, height: 1080), current: CGSize(width: 960, height: 540)) { _ in },
            scheme: scheme, width: 300, to: snapshotURL("canvas-resize-\(name)"), height: 280)
        try snapshot(
            VStack(spacing: 24) {
                ForEach([PictureSide.left, .bottom], id: \.self) { side in
                    dropHint(AnnotationPictureDrop.Target(side: side, keepsSize: side == .bottom))
                }
                dropHint(AnnotationPictureDrop.Target())
                HStack { AnnotationCropFillMenu(model: growing) }.fixedSize()
            }.padding(20),
            scheme: scheme, width: 480, to: snapshotURL("canvas-drop-\(name)"), height: 800)
    }
}

@MainActor
private func dropHint(_ target: AnnotationPictureDrop.Target) -> some View {
    ZStack {
        Color.gray.opacity(0.4)
        AnnotationPictureDropHint(target: target, imageFrame: CGRect(x: 0, y: 0, width: 400, height: 200))
    }
    .frame(width: 400, height: 200)
}
