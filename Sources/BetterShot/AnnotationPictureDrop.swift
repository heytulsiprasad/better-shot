import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Drops of a picture on the canvas. Near a side of the image it goes beside the image, in the middle it
/// becomes an object.
struct AnnotationPictureDrop: DropDelegate {
    struct Target: Equatable {
        /// Nil for an object.
        var side: PictureSide?
        var keepsSize = false
    }

    static let types: [UTType] = [.fileURL, .image]
    /// The drag that was dropped last, by the count of its pasteboard. One more move can be reported after
    /// the drop, which would bring back the hint for good.
    private static var droppedDrag: Int?

    let model: AnnotationEditorModel
    let imageFrame: CGRect
    let projection: AnnotationCameraProjection
    let isEnabled: Bool
    @Binding var target: Target?

    func validateDrop(info: DropInfo) -> Bool {
        isEnabled && !model.isCropping && !model.isSmartRedacting
            && AnnotationEditorModel.hasPicture(on: NSPasteboard(name: .drag))
    }

    /// A quick drag can come in and rest there. It is not reported as a movement.
    func dropEntered(info: DropInfo) {
        _ = dropUpdated(info: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        target = NSPasteboard(name: .drag).changeCount == Self.droppedDrag ? nil : place(for: info)
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) {
        target = nil
    }

    func performDrop(info: DropInfo) -> Bool {
        let place = self.place(for: info)
        let pasteboard = NSPasteboard(name: .drag)
        Self.droppedDrag = pasteboard.changeCount
        target = nil
        model.updateViewport(imageFrame: imageFrame)
        let point = model.engine.screenToPage(Vec(projection.unproject(info.location)))
        do {
            guard let picture = try AnnotationEditorModel.picture(on: pasteboard) else { return false }
            // The drag ends first, because a large picture takes a while to draw.
            Task {
                if let side = place.side {
                    model.combine(picture, on: side, keepingSize: place.keepsSize)
                } else {
                    model.addPicture(picture, at: point)
                }
            }
            return true
        } catch {
            model.errorMessage = "Unable to add the picture: \(error.localizedDescription)"
            return false
        }
    }

    private func place(for info: DropInfo) -> Target {
        Target(
            side: AnnotationPictureLayout.side(for: projection.unproject(info.location), in: imageFrame),
            keepsSize: NSEvent.modifierFlags.contains(.option)
        )
    }
}

/// Shows where a dragged picture will go.
struct AnnotationPictureDropHint: View {
    let target: AnnotationPictureDrop.Target
    let imageFrame: CGRect

    var body: some View {
        ZStack {
            if let side = target.side {
                EditorChrome.accent.opacity(0.35)
                    .frame(
                        width: side == .left || side == .right ? imageFrame.width * 0.2 : nil,
                        height: side == .top || side == .bottom ? imageFrame.height * 0.2 : nil
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment(of: side))
            }
            Rectangle().strokeBorder(EditorChrome.accent, lineWidth: 2)
            VStack(spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                if target.side != nil {
                    Text(target.keepsSize ? "At its own size" : "Hold ⌥ to keep its size")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .fixedSize()
            .background(EditorChrome.panel, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(EditorChrome.border) }
        }
        .frame(width: imageFrame.width, height: imageFrame.height)
        .position(x: imageFrame.midX, y: imageFrame.midY)
        .allowsHitTesting(false)
    }

    private var title: String {
        switch target.side {
        case .left: "Place Left"
        case .right: "Place Right"
        case .top: "Place Above"
        case .bottom: "Place Below"
        case nil: "Add as Object"
        }
    }

    private func alignment(of side: PictureSide) -> Alignment {
        switch side {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }
}
