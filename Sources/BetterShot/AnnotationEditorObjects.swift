import AppKit
import UniformTypeIdentifiers

extension NSPasteboard.PasteboardType {
    /// Objects of an image editor, as an edit document. Every editor window can paste them.
    static let annotationObjects = NSPasteboard.PasteboardType("com.bettershot.annotation-objects")
}

/// Commands on whole objects. Each one is one undo step.
extension AnnotationEditorModel {
    func duplicateSelection() {
        changeObjects { engine.duplicateSelected() }
    }

    func orderSelection(toFront: Bool) {
        changeObjects { engine.orderSelected(toFront: toFront) }
    }

    /// Returns whether the selected objects are on the pasteboard now. The bindings among them and the
    /// files of their pictures go with them. A selection that nobody can see leaves it alone.
    @discardableResult
    func copySelection(to pasteboard: NSPasteboard = .general) -> Bool {
        commitTextEditing()
        let group = engine.document.group(engine.selectedIds)
        guard !isCropping, showsSelection, !group.shapes.isEmpty else { return false }
        errorMessage = nil
        do {
            let data = try JSONEncoder().encode(AnnotationDocument(
                shapes: group.shapes, bindings: group.bindings, background: AnnotationBackgroundSettings()
            ))
            pasteboard.clearContents()
            return pasteboard.setData(data, forType: .annotationObjects)
        } catch {
            errorMessage = "Unable to copy the selection: \(error.localizedDescription)"
            return false
        }
    }

    func cutSelection(to pasteboard: NSPasteboard = .general) {
        if copySelection(to: pasteboard) { deleteSelectedAnnotation() }
    }

    /// Pastes copied objects, or else a picture.
    func paste(from pasteboard: NSPasteboard = .general) {
        do {
            if let data = pasteboard.data(forType: .annotationObjects) {
                let copied = try JSONDecoder().decode(AnnotationDocument.self, from: data).validated()
                changeObjects { engine.paste(.init(shapes: copied.shapes, bindings: copied.bindings)) }
            } else if let picture = try Self.picture(on: pasteboard) {
                addPicture(picture)
            } else {
                errorMessage = "The clipboard has no object or picture to paste."
            }
        } catch {
            errorMessage = "Unable to paste: \(error.localizedDescription)"
        }
    }

    /// Whether `picture(on:)` has something to look at. It reads no file.
    static func hasPicture(on pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.image.identifier]
        ]) || pasteboard.canReadItem(withDataConformingToTypes: [UTType.image.identifier])
    }

    /// The first picture on a pasteboard, as a copied file or as image data.
    static func picture(on pasteboard: NSPasteboard) throws -> AnnoPicture? {
        let scratch = UUID().uuidString
        guard let url = try ClipboardImage.fileURL(from: pasteboard, fileName: { "\(scratch).\($0)" }) else { return nil }
        // Image data comes as a file made for this call. A copied file belongs to someone else.
        defer { if url.lastPathComponent.hasPrefix(scratch) { try? FileManager.default.removeItem(at: url) } }
        return try AnnoPicture(contentsOf: url)
    }

    /// Puts a picture on the canvas as an object, centred on `point`, or else on the part of the canvas
    /// that is in view.
    func addPicture(_ picture: AnnoPicture, at point: Vec? = nil) {
        guard let size = picture.pixelSize else {
            errorMessage = AnnotationImageComposer.Failure.unreadable.localizedDescription
            return
        }
        changeObjects { engine.addPicture(picture, size: size, at: point ?? visibleCenter) }
    }

    private var visibleCenter: Vec {
        let page = engine.page
        let layout = AnnotationBackgroundLayout.make(contentSize: imageSize, settings: backgroundSettings)
        let imageFrame = layout.scaled(to: displayCanvasFrame(in: viewportSize)).imageFrame
        guard imageFrame.width > 0, imageFrame.height > 0 else { return page.center }
        let x = Double((viewportSize.width / 2 - imageFrame.minX) / imageFrame.width) * page.w
        let y = Double((viewportSize.height / 2 - imageFrame.minY) / imageFrame.height) * page.h
        return Vec(min(max(x, 0), page.w), min(max(y, 0), page.h))
    }

    private func changeObjects(_ change: () -> Void) {
        guard !isCropping, previewImage != nil else { return }
        commitTextEditing()
        errorMessage = nil
        change()
        selectedTool = engine.tool
        syncStyleFromSelection()
    }
}
