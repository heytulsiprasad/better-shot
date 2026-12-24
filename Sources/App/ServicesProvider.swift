import AppKit
import UniformTypeIdentifiers

/// The commands that BetterShot adds to the Services menu of other apps. `NSServices` in Info.plist names each
/// method and the types it takes: copied or selected image files, or an image itself.
final class ServicesProvider: NSObject {
    static let shared = ServicesProvider()

    @objc func recognizeText(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        run(pasteboard, fileTypes: FileTextRecognition.contentTypes, error) { urls, screen in
            await FileTextRecognition.recognize(urls, on: screen)
        }
    }

    @objc func annotate(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        run(pasteboard, fileTypes: [.image], error) { urls, _ in
            for url in urls { await OpenedFile.open(url) }
        }
    }

    @objc func pin(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        run(pasteboard, fileTypes: [.image], error) { urls, screen in
            urls.forEach { PinnedScreenshotController.shared.pin(url: $0, on: screen) }
        }
    }

    /// Reads the pasteboard before the service returns, because the other app may clear it right after.
    private func run(_ pasteboard: NSPasteboard, fileTypes: [UTType], _ error: AutoreleasingUnsafeMutablePointer<NSString>,
                     _ work: @escaping ([URL], NSScreen?) async -> Void) {
        let urls = files(in: pasteboard, types: fileTypes)
        guard !urls.isEmpty else {
            error.pointee = "BetterShot found no image to work with."
            return
        }
        let screen = ActiveDisplayResolver.activeScreen(preferPointer: true)
        Task { await work(urls, screen) }
    }

    /// Every file of a fitting type, or else the image itself as a new file.
    func files(in pasteboard: NSPasteboard, types: [UTType]) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: types.map(\.identifier),
        ]
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        if !files.isEmpty { return files }
        let image = try? ClipboardImage.fileURL(from: pasteboard) { ScreenshotFileNaming.currentFileName(extension: $0) }
        return image.map { [$0] } ?? []
    }
}
