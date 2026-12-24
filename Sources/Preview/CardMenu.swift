import AppKit
import SwiftUI

/// The right-click menu of a card. Its body, with the apps and the look for edits, runs only when the menu opens.
struct CardMenu: View {
    let overlay: PreviewOverlay
    let url: URL

    private var isVideo: Bool { PreviewOverlay.isVideo(url) }
    /// ⌥ turns "Close the card after" around once, as on the buttons of the card.
    private var isInverted: Bool { NSEvent.modifierFlags.contains(.option) }

    var body: some View {
        Group {
            Button("Copy") { overlay.copy(url, inverted: isInverted) }
            Button("Save") { overlay.save(url, inverted: isInverted) }
            Button("Save As…") { overlay.saveAs(url, inverted: isInverted) }
            openWith
        }
        Divider()
        Group {
            Button(isVideo ? "Edit" : "Annotate") { overlay.openAnnotateEditor(for: url) }
            if !isVideo { Button("Recognize Text") { overlay.recognizeText(in: url) } }
            Button("Pin") { overlay.perform(.pin, for: url) }
            Button("Upload to Cloud") { overlay.share(url, inverted: isInverted) }
            Button("Share…") { overlay.shareWithServices(url) }
            if !isVideo {
                Button("Print…") {
                    overlay.whileBusy(url, "Printing…", failure: "Couldn’t print") { ScreenshotFileActions.printImage(at: url) }
                }
            }
        }
        Divider()
        if !isVideo {
            Menu("Rotate and Flip") {
                ForEach(AnnotationImageTransform.allCases, id: \.self) { transform in
                    Button(transform.title) { overlay.turn(url, transform) }
                }
            }
            .disabled(overlay.hasEdits(url))
            Button("Copy at 1x") { overlay.copyAt1x(url, inverted: isInverted) }
            Divider()
        }
        Group {
            Button("Show in Finder") { overlay.revealInFinder(url) }
            Button("Close") { overlay.close(url) }
            Button("Move to Trash…", role: .destructive) { overlay.askToTrash(url) }
        }
    }

    private var openWith: some View {
        let apps = PreviewOverlay.apps(toOpen: url)
        return Menu("Open With") {
            ForEach(apps, id: \.self) { app in
                Button { overlay.open(url, with: app) } label: {
                    Label { Text(Self.name(of: app)) } icon: { Image(nsImage: Self.icon(of: app)) }
                        .labelStyle(.titleAndIcon)
                }
            }
        }
        .disabled(apps.isEmpty)
    }

    private static func name(of app: URL) -> String {
        FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    private static func icon(of app: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }
}
