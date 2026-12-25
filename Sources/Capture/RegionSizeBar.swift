import AppKit
import SwiftUI

/// Exact size, ratio, and confirm button beside an area that is up for adjustment.
final class RegionSizeBar: NSView, NSTextFieldDelegate, NSMenuDelegate {
    /// A typed width or height in pixels.
    var onSize: (CGFloat, RegionAxis) -> Void = { _, _ in }
    /// nil leaves the area free.
    var onRatio: (RegionRatio?) -> Void = { _ in }
    var onKeepRatio: () -> Void = {}
    var onConfirm: () -> Void = {}

    let widthField = RegionSizeBar.field(label: "Width in Pixels")
    let heightField = RegionSizeBar.field(label: "Height in Pixels")
    let ratioButton = NSPopUpButton(frame: .zero, pullsDown: false)
    private let confirmButton = NSButton(image: NSImage(), target: nil, action: nil)
    private let hintLabel = NSTextField(labelWithString: "")
    private var size = (width: 0, height: 0)
    private var ratio: RegionRatio?
    private var levelWithoutMenu: NSWindow.Level?
    private static let keepRatioTag = 1

    init() {
        super.init(frame: .zero)
        let times = NSTextField(labelWithString: "×")
        times.textColor = .secondaryLabelColor
        times.setAccessibilityElement(false)

        ratioButton.controlSize = .small
        ratioButton.font = .systemFont(ofSize: 11)
        ratioButton.target = self
        ratioButton.action = #selector(chooseRatio)
        ratioButton.menu?.delegate = self
        ratioButton.toolTip = "Ratio of the area"
        ratioButton.setAccessibilityLabel("Ratio")
        ratioButton.widthAnchor.constraint(equalToConstant: 84).isActive = true

        confirmButton.target = self
        confirmButton.action = #selector(confirm)
        confirmButton.controlSize = .small
        confirmButton.bezelColor = .controlAccentColor
        confirmButton.toolTip = "Use this area (Return)"
        confirmButton.setAccessibilityLabel("Use This Area")

        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor

        let controls = NSStackView(views: [widthField, times, heightField, ratioButton, confirmButton])
        controls.spacing = 6
        let content = NSStackView(views: [controls, hintLabel])
        content.orientation = .vertical
        content.spacing = 6
        content.translatesAutoresizingMaskIntoConstraints = false

        let surface = NSHostingView(rootView: Color.clear.glassSurface(cornerRadius: 12, depth: .raised))
        surface.sizingOptions = []
        surface.autoresizingMask = [.width, .height]
        addSubview(surface)
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])

        widthField.delegate = self
        heightField.delegate = self
        widthField.nextKeyView = heightField
        heightField.nextKeyView = ratioButton
        ratioButton.nextKeyView = confirmButton
        confirmButton.nextKeyView = widthField
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        for change in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(colorCheckmark), name: change, object: window)
        }
        colorCheckmark()
    }

    /// In a window without the keyboard, the button is grey instead of blue, and white would be lost on it.
    /// A tint does not reach the image of a button with a bezel color.
    @objc private func colorCheckmark() {
        confirmButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(paletteColors: [window?.isKeyWindow == true ? .white : .labelColor]))
    }

    private static func field(label: String) -> NSTextField {
        let field = NSTextField(string: "")
        field.controlSize = .small
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.alignment = .center
        field.toolTip = label
        field.setAccessibilityLabel(label)
        field.widthAnchor.constraint(equalToConstant: 52).isActive = true
        return field
    }

    func show(width: Int, height: Int, ratio: RegionRatio?, hint: String) {
        size = (width, height)
        showSize()
        hintLabel.stringValue = hint
        if ratio != self.ratio || ratioButton.numberOfItems == 0 {
            self.ratio = ratio
            fillRatioMenu()
        }
        ratioButton.select(ratioButton.itemArray.first { $0.tag != Self.keepRatioTag && $0.representedObject as? RegionRatio == ratio })
    }

    private func showSize() {
        widthField.stringValue = String(size.width)
        heightField.stringValue = String(size.height)
    }

    private func fillRatioMenu() {
        ratioButton.removeAllItems()
        ratioButton.addItem(withTitle: "Free")
        let kept = ratio.map { RegionRatio.presets.contains($0) ? [] : [$0] } ?? []
        for ratio in RegionRatio.presets + kept {
            ratioButton.addItem(withTitle: ratio.title)
            ratioButton.lastItem?.representedObject = ratio
        }
        ratioButton.menu?.addItem(.separator())
        ratioButton.addItem(withTitle: "Keep current ratio")
        ratioButton.lastItem?.tag = Self.keepRatioTag
    }

    func cursor(at point: NSPoint) -> NSCursor {
        [widthField, heightField].contains { $0.convert($0.bounds, to: self).contains(point) } ? .iBeam : .arrow
    }

    @objc private func chooseRatio() {
        // A typed size that is still pending shows the old ratio again, so the choice is read first.
        guard let item = ratioButton.selectedItem else { return }
        leaveFields()
        if item.tag == Self.keepRatioTag { onKeepRatio() } else { onRatio(item.representedObject as? RegionRatio) }
    }

    @objc private func confirm() {
        leaveFields()
        onConfirm()
    }

    /// Gives the keyboard back to the selector, which also takes over a typed size.
    private func leaveFields() {
        window?.makeFirstResponder(superview)
    }

    /// A click beside the controls must not start a new area behind the bar.
    override func mouseDown(with event: NSEvent) {
        leaveFields()
    }

    // MARK: - Fields

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            break
        case #selector(NSResponder.cancelOperation(_:)):
            control.abortEditing()
            showSize()
        default:
            return false
        }
        leaveFields()
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        let axis: RegionAxis = field === widthField ? .x : .y
        guard let pixels = InspectorValueFormat.pixels.parse(field.stringValue)?.rounded(),
              pixels != CGFloat(axis == .x ? size.width : size.height) else {
            showSize()
            return
        }
        onSize(pixels, axis)
    }

    // MARK: - Ratio menu

    /// Menus open below windows at the selector's level, so it steps down while its menu is open.
    func menuWillOpen(_ menu: NSMenu) {
        guard let window, levelWithoutMenu == nil else { return }
        levelWithoutMenu = window.level
        window.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
    }

    func menuDidClose(_ menu: NSMenu) {
        if let levelWithoutMenu { window?.level = levelWithoutMenu }
        levelWithoutMenu = nil
    }
}
