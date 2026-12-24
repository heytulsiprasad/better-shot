//
//  CloudUploadOptions.swift
//  BetterShot
//
//  The choices offered right before a manual cloud upload: title, end date,
//  and password.
//

import AppKit
import SwiftUI

/// How long a share link works, in seconds. R2 signs links for seven days at most.
enum ShareLifetime: Int, CaseIterable, Identifiable, Sendable {
    case unlimited = 0
    case hour = 3_600
    case day = 86_400
    case threeDays = 259_200
    case week = 604_800

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .unlimited: "Never"
        case .hour: "1 hour"
        case .day: "1 day"
        case .threeDays: "3 days"
        case .week: "7 days"
        }
    }
}

struct CloudUploadOptions: Sendable {
    var title = ""
    var lifetime = ShareLifetime.unlimited
    /// nil = no password. It stays in memory while the editor is open, for a retry, and is never stored or logged.
    var password: String?

    /// `nil` title means "let the share page fall back to the filename".
    var trimmedTitleOrNil: String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var delivery: ShareDelivery {
        if lifetime != .unlimited { return .signed(seconds: lifetime.rawValue) }
        return password == nil ? .viewer : .page
    }

    var isComplete: Bool { password.map(ProtectedPage.acceptable) ?? true }

    /// Marked the way password managers do it, so that clipboard histories leave the password out.
    static func copyPassword(_ password: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(password, forType: .string)
        NSPasteboard.general.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    }
}

/// Small popover form shown from an upload/share button: a title field
/// prefilled with a suggested default, when the link ends, and a password.
struct CloudUploadOptionsPopover: View {
    let onConfirm: (CloudUploadOptions) -> Void

    @State private var options: CloudUploadOptions
    @State private var didCopyPassword = false
    @Environment(\.dismiss) private var dismiss

    init(options: CloudUploadOptions = CloudUploadOptions(), onConfirm: @escaping (CloudUploadOptions) -> Void) {
        self.onConfirm = onConfirm
        _options = State(initialValue: options)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "icloud.and.arrow.up")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color(nsColor: .darkGray)))

                VStack(alignment: .leading, spacing: 1) {
                    Text("Share to Cloud")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Uploads a compressed copy and copies the link.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                TextField("Title", text: $options.title, prompt: Text("Untitled"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .lineLimit(1)
                    .disabled(!showsTitle)
                if !showsTitle { hint("A link that ends opens the file itself, without a title.") }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Link stops working after")
                        .foregroundStyle(endDateBlocker == nil ? .primary : .secondary)
                    Spacer()
                    Picker("Link stops working after", selection: $options.lifetime) {
                        ForEach(ShareLifetime.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(endDateBlocker != nil)
                }
                if let endDateBlocker { hint(endDateBlocker) }
            }
            .font(.system(size: 12))

            VStack(alignment: .leading, spacing: 5) {
                Toggle("Protect with a password", isOn: Binding(
                    get: { options.password != nil },
                    set: { options.password = $0 ? ProtectedPage.generatePassword() : nil }
                ))
                .toggleStyle(.checkbox)

                if options.password != nil {
                    HStack(spacing: 6) {
                        TextField("Password", text: Binding(
                            get: { options.password ?? "" },
                            set: { options.password = $0; didCopyPassword = false }
                        ))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .autocorrectionDisabled()

                        iconButton(didCopyPassword ? "checkmark" : "doc.on.doc", didCopyPassword ? "Password copied" : "Copy password") {
                            CloudUploadOptions.copyPassword(options.password ?? "")
                            didCopyPassword = true
                        }
                        .disabled(!options.isComplete)

                        iconButton("arrow.clockwise", "New password") {
                            options.password = ProtectedPage.generatePassword()
                            didCopyPassword = false
                        }
                    }
                    hint("At least \(ProtectedPage.minimumPasswordLength) characters. Send it apart from the link. BetterShot does not keep it.")
                }
            }
            .font(.system(size: 12))

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button {
                    dismiss()
                    onConfirm(options)
                } label: {
                    Label("Share", systemImage: "icloud.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.defaultAction)
                .disabled(!options.isComplete)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private var endDateBlocker: String? { R2CredentialStore.shared.snapshot().endDateBlocker }

    /// A signed link opens the file, where nothing can show a title. The page that asks for a password can.
    private var showsTitle: Bool { options.lifetime == .unlimited || options.password != nil }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func iconButton(_ systemImage: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: systemImage, action: action)
            .labelStyle(.iconOnly)
            .help(title)
    }
}

/// Wraps any trigger content in a button that opens `CloudUploadOptionsPopover`
/// before firing `onUpload`. Drop-in replacement for a plain
/// `Button(action: onUpload) { ... }` at a manual upload/share call site.
struct CloudUploadButton<Label: View>: View {
    let suggestedTitle: String
    let onUpload: (CloudUploadOptions) -> Void
    var shortcutAction: ShortcutService.Action? = nil
    @ViewBuilder let label: () -> Label

    @State private var showingOptions = false

    var body: some View {
        Button {
            showingOptions = true
        } label: {
            label()
        }
        .background {
            if let shortcutAction {
                EditorShortcutHandler(scope: shortcutAction.scope) { action in
                    guard action == shortcutAction else { return false }
                    showingOptions = true
                    return true
                }
            }
        }
        .popover(isPresented: $showingOptions, arrowEdge: .bottom) {
            CloudUploadOptionsPopover(options: CloudUploadOptions(title: suggestedTitle), onConfirm: onUpload)
        }
    }
}
