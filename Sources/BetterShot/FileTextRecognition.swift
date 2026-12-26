import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Recognizes text in files that a person picks, drops, or sends from another app: images and PDF documents.
enum FileTextRecognition {
    static let contentTypes: [UTType] = [.image, .pdf]

    private static var running: RecognitionProgress?

    static func chooseFiles(on screen: NSScreen?) async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = contentTypes
        panel.allowsMultipleSelection = true
        panel.message = "Choose images or PDF documents. Their text goes to the clipboard."
        NSApp.activate(ignoringOtherApps: true)
        // `runModal` would stop every upload and conversion until the panel closes.
        guard await panel.begin() == .OK else { return }
        await recognize(panel.urls, on: screen)
    }

    /// Copies the text of all files. `options` that stay nil follow Settings.
    static func recognize(_ urls: [URL], action: ShortcutService.Action = .ocr,
                          options: ImageTextRecognizer.Options? = nil, on screen: NSScreen?) async {
        running?.cancel()
        let progress = RecognitionProgress(on: screen)
        running = progress
        let files = urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "these files"
        var failure: String?
        do {
            let text = try await Self.text(of: urls, options: options ?? AppPreferences.textRecognition) { page, count in
                progress.update(page: page, of: count)
                return !progress.isCancelled
            }
            progress.close()
            if let text, !text.isEmpty {
                CaptureOrchestrator.shared.completeTextCapture(text, action: action, on: screen)
                return
            }
        } catch {
            progress.close()
            failure = error.localizedDescription
        }
        guard !progress.isCancelled else { return }
        ToastWindow.shared.show(isError: true, title: failure == nil ? "No text found" : "Couldn’t recognize text",
            message: failure ?? "BetterShot can’t read any text in \(files).",
            systemIcon: "doc.text.viewfinder", duration: 5, on: screen)
    }

    /// The text of every image and page in order, with an empty line between them. `willRead` gets the number
    /// of the next page and of all pages; when it returns false the work stops and there is no text.
    static func text(of urls: [URL], options: ImageTextRecognizer.Options,
                     willRead: (_ page: Int, _ count: Int) -> Bool) async throws -> String? {
        var pages: [(url: URL, number: Int?)] = []
        for url in urls {
            if UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true {
                pages += try (0..<PDFPagePicture.pageCount(of: url)).map { (url: url, number: $0 + 1) }
            } else {
                pages.append((url, nil))
            }
        }
        var texts: [String] = []
        for (index, page) in pages.enumerated() {
            guard willRead(index + 1, pages.count) else { return nil }
            if let number = page.number {
                let picture = try await PDFPagePicture.write(page: number, of: page.url)
                defer { try? FileManager.default.removeItem(at: picture) }
                texts.append(try await ImageTextRecognizer.recognizeContent(at: picture, options: options))
            } else {
                texts.append(try await ImageTextRecognizer.recognizeContent(at: page.url, options: options))
            }
        }
        guard willRead(pages.count, pages.count) else { return nil }
        return texts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

/// One page of a PDF document as a picture that is sharp enough to read.
nonisolated enum PDFPagePicture {
    struct Unreadable: LocalizedError {
        let errorDescription: String?
    }

    static func pageCount(of url: URL) throws -> Int {
        guard let document = CGPDFDocument(url as CFURL) else {
            throw Unreadable(errorDescription: "“\(url.lastPathComponent)” is not a readable PDF document.")
        }
        guard document.isUnlocked else {
            throw Unreadable(errorDescription: "“\(url.lastPathComponent)” needs a password. Save a copy without one in Preview and try again.")
        }
        return document.numberOfPages
    }

    @concurrent
    static func write(page number: Int, of url: URL) async throws -> URL {
        guard let page = CGPDFDocument(url as CFURL)?.page(at: number) else {
            throw Unreadable(errorDescription: "Page \(number) of “\(url.lastPathComponent)” is damaged.")
        }
        let box = page.getBoxRect(.cropBox)
        let size = page.rotationAngle % 180 == 0 ? CGSize(width: box.width, height: box.height) : CGSize(width: box.height, height: box.width)
        // 200 dots per inch, less for a poster.
        let scale = min(200 / 72, 4096 / max(size.width, size.height))
        let bounds = CGRect(x: 0, y: 0, width: (size.width * scale).rounded(.up), height: (size.height * scale).rounded(.up))
        guard let context = CGContext(data: nil, width: max(1, Int(bounds.width)), height: max(1, Int(bounds.height)), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw CocoaError(.fileReadTooLarge)
        }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.scaleBy(x: scale, y: scale)
        // The transform turns the page upright, but it never enlarges one, so the scale is separate.
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)

        let picture = ScreenshotFileNaming.scratchURL("Page", extension: "png")
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(picture as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return picture
    }
}

/// The app's progress card with its Cancel button, at the place of the toasts. It appears when the work takes a moment.
private final class RecognitionProgress {
    private(set) var isCancelled = false
    private let screen: NSScreen?
    private var status = TransferStatus.working(stage: TransferStage(label: "Recognizing text", icon: "doc.text.viewfinder"), progress: nil)
    private var hostingView: NSHostingView<TransferStatusCard>?
    private var panel: NSPanel?
    private var presentation: Task<Void, Never>?

    init(on screen: NSScreen?) {
        self.screen = screen ?? NSScreen.main
        presentation = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.present()
        }
    }

    func update(page: Int, of count: Int) {
        guard count > 1 else { return }
        status = .working(stage: TransferStage(label: "Recognizing page \(page) of \(count)", icon: "doc.text.viewfinder"),
                          progress: Double(page - 1) / Double(count))
        hostingView?.rootView = card
    }

    func cancel() {
        isCancelled = true
        close()
    }

    func close() {
        presentation?.cancel()
        panel?.orderOut(nil)
        panel = nil
        hostingView = nil
    }

    private var card: TransferStatusCard {
        TransferStatusCard(status: status, onCancel: { [weak self] in self?.cancel() })
    }

    private func present() {
        guard let screen else { return }
        let hostingView = NSHostingView(rootView: card)
        let panel = ToastWindow.makePanel(hostingView: hostingView)
        panel.setFrameOrigin(ToastWindow.origin(for: panel.frame.size, in: screen.visibleFrame))
        panel.orderFrontRegardless()
        (self.hostingView, self.panel) = (hostingView, panel)
    }
}
