import AppKit

/// One screenshot to take. A shortcut or a menu item sets only the action, and a caller that knows
/// more, such as a URL command, fixes the rest. Whatever stays nil follows Settings.
struct CaptureRequest {
    var action: ShortcutService.Action
    var screen: NSScreen?
    /// Captured without asking. Global AppKit points: the origin is the lower left corner of the main display.
    var area: CGRect?
    /// Countdown in seconds.
    var delay: Int?
    /// Applies to fullscreen captures and to a fixed `area`.
    var includesCursor: Bool?
    var afterCapture: Set<AfterCaptureAction>?
    /// Asks before the capture goes to the cloud, whoever wants the upload.
    var confirmsUpload = false
    /// Applies to text recognition.
    var textRecognition: ImageTextRecognizer.Options?
    /// Applies to scrolling captures.
    var autoScrolls: Bool?
}
