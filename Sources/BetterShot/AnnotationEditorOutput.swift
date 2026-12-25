import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The finished picture as it is at one moment. Later edits don't reach it.
struct AnnotationRendition {
    let captureURL: URL
    let baseURL: URL
    let shapes: [AnnoShape]
    let bindings: [ArrowBinding]
    let background: AnnotationBackgroundSettings

    /// Renders to a new temporary file with the capture's name, in the format of exports or as PNG.
    func file(asPNG: Bool = false) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("BetterShot-Editor/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(
            asPNG ? ScreenshotFileActions.captureFileName(for: captureURL, extension: "png")
                : ScreenshotFileActions.exportFileName(for: captureURL)
        )
        try await AnnotationRenderer.renderInBackground(
            sourceURL: baseURL,
            shapes: shapes,
            bindings: bindings,
            backgroundSettings: background,
            destinationURL: url,
            contentType: asPNG ? .png : ScreenshotFileActions.exportContentType
        )
        return url
    }
}

extension AnnotationEditorModel {
    var rendition: AnnotationRendition? {
        guard let sourceURL, previewImage != nil else { return nil }
        return AnnotationRendition(
            captureURL: sourceURL,
            baseURL: baseImageURL ?? sourceURL,
            shapes: shapes,
            bindings: bindings,
            background: backgroundSettings
        )
    }
}

/// Hands the finished picture to whoever takes a drag. It is rendered when the file is asked for.
final class AnnotationFilePromise: NSObject, NSFilePromiseProviderDelegate {
    private let rendition: AnnotationRendition

    init(_ rendition: AnnotationRendition) {
        self.rendition = rendition
    }

    /// A provider holds its delegate weakly, and nothing else keeps the promise until the file is taken.
    func makeProvider() -> NSFilePromiseProvider {
        let provider = NSFilePromiseProvider(
            fileType: ScreenshotFileActions.exportContentType.identifier, delegate: self
        )
        provider.userInfo = self
        return provider
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        ScreenshotFileActions.exportFileName(for: rendition.captureURL)
    }

    nonisolated func filePromiseProvider(
        _ provider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        Task { @MainActor in
            do {
                try FileManager.default.moveItem(at: await rendition.file(), to: url)
                completionHandler(nil)
            } catch {
                ToastWindow.shared.show(isError: true, title: "Couldn’t export image",
                    message: error.localizedDescription, systemIcon: "exclamationmark.triangle")
                completionHandler(error)
            }
        }
    }
}

/// Drags the finished picture out of the editor as a file.
struct AnnotationDragHandle: View {
    let rendition: () -> AnnotationRendition?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Label("Drag", systemImage: "line.3.horizontal")
            .labelStyle(.titleAndIcon)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .foregroundStyle(isEnabled ? Color.primary : Color.secondary)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15))
            }
            .overlay { AnnotationDragSource(rendition: rendition) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Drag the finished image out as a file")
    }
}

/// AppKit starts this drag, because SwiftUI's would need the file from the beginning.
private struct AnnotationDragSource: NSViewRepresentable {
    let rendition: () -> AnnotationRendition?

    func makeNSView(context: Context) -> AnnotationDragSourceView {
        let view = AnnotationDragSourceView()
        view.toolTip = "Drag the finished image into a folder or another app"
        return view
    }

    func updateNSView(_ view: AnnotationDragSourceView, context: Context) {
        view.makeRendition = rendition
    }
}

private final class AnnotationDragSourceView: NSView, NSDraggingSource {
    var makeRendition: () -> AnnotationRendition? = { nil }
    /// One drag for each press of the button.
    private var isPressed = false

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isPressed, let rendition = makeRendition() else { return }
        isPressed = false
        // The icon of the format instead of a small picture, because the picture isn't rendered yet.
        let item = NSDraggingItem(pasteboardWriter: AnnotationFilePromise(rendition).makeProvider())
        let point = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(
            CGRect(x: point.x - 32, y: point.y - 32, width: 64, height: 64),
            contents: NSWorkspace.shared.icon(for: ScreenshotFileActions.exportContentType)
        )
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }
}

/// The view that the system's share menu opens from.
struct AnnotationShareAnchor: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }

    func updateNSView(_ view: NSView, context: Context) {}
}
