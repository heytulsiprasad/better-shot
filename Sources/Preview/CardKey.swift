import CoreGraphics

/// The keys that a preview card answers. Every other key stays with the app in front.
nonisolated enum CardKey: CaseIterable {
    case copy, save, edit, upload, pin, close, quickLook, trash

    private static let space: Int64 = 49
    private static let backspace: Int64 = 51

    /// `letter` gives the character that ⌘ and the key stand for in the current layout. It is asked only
    /// when exactly ⌘ is down, so nobody looks at plain typing.
    init?(keyCode: Int64, flags: CGEventFlags, letter: () -> String?) {
        switch flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl, .maskSecondaryFn]) {
        case [] where keyCode == Self.space:
            self = .quickLook
        case .maskCommand where keyCode == Self.backspace:
            self = .trash
        case .maskCommand:
            switch letter()?.lowercased() {
            case "c": self = .copy
            case "s": self = .save
            case "e": self = .edit
            case "u": self = .upload
            case "p": self = .pin
            case "w": self = .close
            default: return nil
            }
        default:
            return nil
        }
    }
}
