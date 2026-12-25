import AppKit
import UniformTypeIdentifiers

/// The commands that BetterShot adds to the Services menu of other apps. `NSServices` in Info.plist names each
/// method and the types it takes: copied or selected image files, or an image itself.
final class ServicesProvider: NSObject {
    static let shared = ServicesProvider()

    @objc func recognizeText(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        run(pasteboard, fileTypes: FileTextRecognition.contentTypes, keepsPicture: false, error) { urls, screen in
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
            for url in urls { await OpenedFile.pin(url, on: screen) }
        }
    }

    /// Reads the pasteboard before the service returns, because the other app may clear it right after. A picture
    /// that is not a file becomes one, which a pin or an editor goes on using.
    private func run(_ pasteboard: NSPasteboard, fileTypes: [UTType], keepsPicture: Bool = true,
                     _ error: AutoreleasingUnsafeMutablePointer<NSString>, _ work: @escaping ([URL], NSScreen?) async -> Void) {
        var urls = files(in: pasteboard, types: fileTypes)
        let picture = urls.isEmpty
            ? try? ClipboardImage.fileURL(from: pasteboard) { ScreenshotFileNaming.currentFileName(extension: $0) } : nil
        if let picture { urls = [picture] }
        guard !urls.isEmpty else {
            error.pointee = "BetterShot found no image to work with."
            return
        }
        let screen = ActiveDisplayResolver.activeScreen(preferPointer: true)
        Task {
            await work(urls, screen)
            if !keepsPicture, let picture { try? FileManager.default.removeItem(at: picture) }
        }
    }

    /// Every file of a fitting type.
    func files(in pasteboard: NSPasteboard, types: [UTType]) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: types.map(\.identifier),
        ]
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }
}
