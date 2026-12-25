import AppKit

extension ScreenshotFileActions {
    @MainActor
    static func printImage(at url: URL) {
        guard let image = NSImage(contentsOf: url) else {
            ToastWindow.shared.show(isError: true, title: "Couldn’t print", message: "The image could not be opened.",
                systemIcon: "printer")
            return
        }
        let keyboard = KeyboardLoan()
        printOperation(for: image, title: captureName(for: url)).run()
        keyboard.giveBack()
    }

    /// As wide as the page at most. A tall image, such as a scrolling capture, continues on the next pages.
    @MainActor
    static func printOperation(for image: NSImage, title: String) -> NSPrintOperation {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.orientation = image.size.width > image.size.height ? .landscape : .portrait
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isVerticallyCentered = false
        let view = NSImageView(frame: NSRect(origin: .zero, size: image.size))
        view.image = image
        view.imageScaling = .scaleAxesIndependently
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = title
        return operation
    }
}
