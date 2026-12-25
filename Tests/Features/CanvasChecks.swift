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
    try checkClipboard(capture: capture, picture: stripes)
    try checkCanvasSizes(capture: capture, picture: stripes)
    try await checkProjects(capture: capture, picture: stripes, folder: folder)
    try checkCommandKeys()

    try checkPixels(capture: capture, picture: stripes, folder: folder)
    try checkBalance(folder: folder)
    try checkReopening(capture: capture, folder: folder)
    try await checkFilePromise(capture: capture, folder: folder)
    try await snapshotCanvas(capture: capture, picture: stripes, folder: folder)
    expect(try Data(contentsOf: capture) == untouched, "Nothing may change the capture itself")
    print("PASS image editor objects, pictures, canvas sizes, projects, old documents, and file promises")
}

// MARK: - Logic

private func expect(_ condition: Bool, _ message: String = "", line: UInt = #line) {
    precondition(condition, message, line: line)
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
private func checkCanvasSizes(capture: URL, picture: AnnoPicture) throws {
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
    expect(!model.isCropping && model.imageSize == CGSize(width: 2112, height: 1350) && model.errorMessage == nil)
    expect(box() == [292, 200, 300, 100], "Objects stay on the picture: \(box())")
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
        expect(model.errorMessage == nil && model.imageSize == size, "\(side): \(model.imageSize)")
        expect(box() == corner + [300, 100], "\(side): \(box())")
        undoOnce()
    }

    // Sizes that follow each other start from the whole picture every time.
    expect(model.resizeOriginalSize == full)
    model.resizeImage(to: CGSize(width: 960, height: 540))
    expect(model.imageSize == CGSize(width: 960, height: 540) && box() == [50, 100, 150, 50], "\(box())")
    expect(model.resizeOriginalSize == full && model.editDocument.imageSize == model.imageSize)
    model.resizeImage(to: CGSize(width: 480, height: 540))
    expect(model.imageSize == CGSize(width: 480, height: 540) && box() == [25, 100, 75, 50], "\(box())")
    model.resizeImage(to: full)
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
    expect(model.shapes == shapes && model.engine.historySnapshot().undo.count == undone, "The present size changes nothing")
}

@MainActor
private func checkProjects(capture: URL, picture: AnnoPicture, folder: URL) async throws {
    let model = openEditor(capture)
    defer { model.releaseEditorResources() }
    let (shapes, bindings) = connectedShapes()
    add(shapes + [AnnoShape(x: 600, y: 500, kind: .image(ImageProps(w: 300, h: 200, picture: picture)))],
        bindings: bindings, to: model)
    model.resizeImage(to: CGSize(width: 960, height: 540))
    model.backgroundSettings.style = .solid(.mint)
    model.backgroundSettings.customWallpaper = AnnotationCustomWallpaper(url: folder.appendingPathComponent("Private.png"))

    let project = folder.appendingPathComponent("Plan.bettershotproj")
    try await AnnotationProjectFile.write(model.editDocument, original: model.resizeSourceURL!, to: project)
    expect(try Data(contentsOf: project.appendingPathComponent("original.png")) == Data(contentsOf: capture),
           "The project holds the picture with all its pixels")
    let json = try Data(contentsOf: project.appendingPathComponent("project.json"))
    let text = String(decoding: json, as: UTF8.self)
    expect(!text.contains("Private.png") && !text.contains(folder.lastPathComponent), "No path of this Mac goes along")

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
    expect(reopened.errorMessage == nil && !reopened.hasUnsavedChanges)
    expect(reopened.shapes == model.shapes && reopened.bindings == model.bindings)
    expect(reopened.shapes.last?.imageProps?.picture.data == picture.data)
    expect(reopened.imageSize == model.imageSize && reopened.resizeOriginalSize == CGSize(width: 1920, height: 1080))
    expect(reopened.backgroundSettings.style == .solid(.mint) && reopened.backgroundSettings.customWallpaper == nil)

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
        let shapes = document["shapes"] as! [[String: Any]]
        document["shapes"] = shapes + shapes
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
private func checkPixels(capture: URL, picture: AnnoPicture, folder: URL) throws {
    let model = openEditor(capture)
    defer { model.releaseEditorResources() }
    let original = try Shown(capture)
    let red = original[10, 10], blue = original[1900, 10]
    let clear = [0, 0, 0, 0], black = [0, 0, 0, 255]

    // The new area takes the colour of the sides that grow when it is even, else it stays transparent.
    func expanded(_ handle: CropHandle, to point: CGPoint, fill: CropFill) throws -> Shown {
        model.beginCropping()
        model.cropFill = fill
        model.updateCrop(handle: handle, toNormalized: point)
        model.applyCrop()
        defer { model.undo() }
        return try export(model, to: folder.appendingPathComponent("expanded.png"))
    }
    let left = try expanded(.left, to: CGPoint(x: -0.1, y: 0.5), fill: .automatic)
    expect(left[5, 500] == red && left[191, 500] == red && left[192, 500] == red && left[2111, 500] == blue)
    let top = try expanded(.top, to: CGPoint(x: 0.5, y: -0.1), fill: .automatic)
    expect(top[5, 5] == clear && top[5, 107] == clear && top[5, 108] == red, "Two colours at the side: nothing fits")
    let empty = try expanded(.right, to: CGPoint(x: 1.1, y: 0.5), fill: .transparent)
    expect(empty[1919, 5] == blue && empty[1920, 5] == clear)
    let painted = try expanded(.right, to: CGPoint(x: 1.1, y: 0.5), fill: .color(.black))
    expect(painted[1919, 5] == blue && isClose(painted[2000, 5], black, within: 8), "\(painted[2000, 5])")

    // Side by side: no pixel of the present picture changes, and what is free stays transparent.
    model.combine(picture, on: .left, keepingSize: true)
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
    add([photoCopy(of: photo), AnnoShape(x: 900, y: 300, kind: .arrow(ArrowProps(end: Vec(300, 200), bend: 60)))], to: model)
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
private func checkBalance(folder: URL) throws {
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
    let balanced = try export(model, to: folder.appendingPathComponent("balanced.png"))
    expect(model.imageSize == CGSize(width: 240, height: 240), "\(model.imageSize)")
    expect(balanced.pixels.margins() == PictureMargins(top: 20, left: 20, bottom: 20, right: 20))
    expect(balanced[5, 5] == [255, 255, 255, 255])
    model.autoBalance()
    expect(model.balanceMessage == "The margins are even already." && model.imageSize == CGSize(width: 240, height: 240))
    model.undo()
    expect(model.imageSize == CGSize(width: 400, height: 300) && !model.canUndo && !model.hasUnsavedChanges)
    // An object on the margin belongs to the content.
    add([AnnoShape(x: 350, y: 100, kind: .geo(GeoProps(w: 40, h: 40, fill: .solid)))], to: model)
    model.autoBalance()
    expect(model.imageSize.width == 390, "\(model.imageSize)")
}

/// A resized image is saved with every pixel and opens at the size it had.
@MainActor
private func checkReopening(capture: URL, folder: URL) throws {
    let displayed = folder.appendingPathComponent("Resized.png")
    try FileManager.default.copyItem(at: capture, to: displayed)
    let model = openEditor(displayed)
    defer { model.releaseEditorResources() }
    add([AnnoShape(x: 100, y: 200, kind: .geo(GeoProps(w: 300, h: 100)))], to: model)
    model.resizeImage(to: CGSize(width: 640, height: 360))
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
    expect(reopened.imageSize == CGSize(width: 640, height: 360) && !reopened.hasUnsavedChanges)
    expect(reopened.resizeOriginalSize == CGSize(width: 1920, height: 1080))
    let after = try export(reopened, to: folder.appendingPathComponent("reopened.png"))
    expect(before.pixels.bytes == after.pixels.bytes, "The same picture comes out again")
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

    let seeThrough = openEditor(capture)
    defer { seeThrough.releaseEditorResources() }
    seeThrough.combine(photo, on: .right, keepingSize: true)
    // The canvas looks for transparent parts in the background.
    for _ in 0..<100 where !seeThrough.hasTransparency { try await Task.sleep(for: .milliseconds(50)) }
    expect(seeThrough.hasTransparency, "Transparent parts show the checkerboard")

    let uneven = openEditor(capture)
    defer { uneven.releaseEditorResources() }
    uneven.autoBalance()
    expect(uneven.balanceMessage != nil)
    let sections = "annotationInspector.expandedAdvancedSections"
    UserDefaults.standard.set(["background"], forKey: sections)
    defer { UserDefaults.standard.removeObject(forKey: sections) }

    for (scheme, name) in [(ColorScheme.light, "light"), (.dark, "dark")] {
        try snapshot(editor, scheme: scheme, width: 1280, to: snapshotURL("canvas-objects-\(name)"))
        try snapshot(editor, scheme: scheme, width: 980, to: snapshotURL("canvas-objects-compact-\(name)"))
        try snapshot(AnnotationEditorWindow(url: .constant(nil), model: growing),
                     scheme: scheme, width: 1280, to: snapshotURL("canvas-crop-beyond-\(name)"))
        try snapshot(AnnotationEditorWindow(url: .constant(nil), model: seeThrough),
                     scheme: scheme, width: 1280, to: snapshotURL("canvas-transparent-\(name)"))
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
