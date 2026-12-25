import CoreGraphics

@main
enum CardKeyCheck {
    static func main() {
        func key(_ code: Int64, _ flags: CGEventFlags, _ letter: String? = nil) -> CardKey? {
            CardKey(keyCode: code, flags: flags) { letter }
        }
        let letters: [(String, CardKey)] = [("c", .copy), ("s", .save), ("e", .edit), ("u", .upload), ("p", .pin), ("w", .close)]
        for (letter, expected) in letters {
            precondition(key(0, .maskCommand, letter) == expected)
            precondition(key(0, [.maskCommand, .maskAlphaShift], letter.uppercased()) == expected, "Caps Lock changes nothing")
            for extra: CGEventFlags in [.maskShift, .maskAlternate, .maskControl, .maskSecondaryFn] {
                precondition(key(0, [.maskCommand, extra], letter) == nil, "A second modifier belongs to the app in front")
            }
        }
        for letter in "abdfghijklmnoqrtvxyz1234567890,./" {
            precondition(key(0, .maskCommand, String(letter)) == nil, "⌘\(letter) belongs to the app in front")
        }
        precondition(key(49, []) == .quickLook && key(51, .maskCommand) == .trash)
        for flags: CGEventFlags in [.maskCommand, .maskShift, .maskAlternate, .maskControl, .maskSecondaryFn] {
            precondition(key(49, flags) == nil, "Only a bare Space opens Quick Look")
        }
        precondition(key(51, []) == nil && key(51, [.maskCommand, .maskShift]) == nil && key(117, .maskCommand) == nil,
                     "Only ⌘⌫ moves a capture to the Trash")

        // Plain typing passes without anybody asking which letter it was.
        for code: Int64 in 0..<128 {
            for flags: CGEventFlags in [[], .maskShift, .maskAlternate, .maskControl, .maskAlphaShift] {
                let result = CardKey(keyCode: code, flags: flags) { preconditionFailure("Plain typing must not be read") }
                precondition((result == nil) == !(code == 49 && flags.subtracting(.maskAlphaShift).isEmpty))
            }
        }
        print("CardKeyCheck: the eight card keys, other modifiers, Caps Lock, and untouched typing")
    }
}
