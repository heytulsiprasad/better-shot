//
//  AnnotationEditorWindow.swift
//  BetterShot
//
//  Created by Codex on 27/04/26.
//

import AppKit
import SwiftUI
import TipKit
import UniformTypeIdentifiers

private enum AnnotationUploadPhase: Equatable {
    case idle
    case uploading(UUID)
    case finished(URL)
    case failed(String)

    var isUploading: Bool {
        if case .uploading = self { return true }
        return false
    }
}

struct AnnotationEditorWindow: View {
    @Binding var url: URL?

    @State private var model: AnnotationEditorModel
    @State private var wallpaperStore = AnnotationWallpaperStore.shared
    @State private var backgroundPresetStore = AnnotationBackgroundPresetStore.shared
    @State private var isInspectorPresented = true
    @State private var isSaving = false
    @State private var isWritingFile = false
    @State private var lastExportURL: URL?
    @State private var saveFlash = false
    @State private var isCopying = false
    @State private var copyFlash = false
    /// Printing, pinning, or the system's share menu waits for the finished picture.
    @State private var isRendering = false
    @State private var isResizing = false
    @State private var shareAnchor = NSView()
    @State private var uploadPhase: AnnotationUploadPhase = .idle
    @State private var lastUploadOptions: CloudUploadOptions?
    @State private var closeGuard = EditorCloseGuard()
    @FocusState private var focusedField: AnnotationEditorFocusedField?
    @Environment(\.dismiss) private var dismissWindow

    init(url: Binding<URL?>, model: AnnotationEditorModel? = nil) {
        _url = url
        _model = State(initialValue: model ?? AnnotationEditorModel())
    }

    var body: some View {
        VStack(spacing: 0) {
            imageTools
            Divider()
            HStack(spacing: 0) {
                if isInspectorPresented {
                    AnnotationEditorInspector(
                        model: model, wallpaperStore: wallpaperStore,
                        backgroundPresetStore: backgroundPresetStore,
                        focusedField: $focusedField, onEditorAction: clearInspectorFocus,
                        onPickWallpaper: pickCustomWallpaper,
                        onBalance: { if !isBusy { model.autoBalance() } }
                    )
                    .frame(width: 300)
                    .disabled(model.isCropping || model.previewImage == nil)
                    Divider()
                }
                mainContent
            }
            Divider()
            imageFooter
        }
            .frame(minWidth: 980, minHeight: 640)
            .scrollIndicators(.hidden)
            .tint(EditorChrome.accent)
            .accentColor(EditorChrome.accent)
            .editorFullScreenSupport()
            .navigationTitle(url?.deletingPathExtension().lastPathComponent ?? "Image Editor")
            .toolbarBackground(.visible, for: .windowToolbar)
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button {
                        model.undo()
                    } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(!model.canUndo)
                    .help(ShortcutService.shared.help("Undo", for: .imageUndo))

                    Button {
                        model.redo()
                    } label: {
                        Label("Redo", systemImage: "arrow.uturn.forward")
                    }
                    .disabled(!model.canRedo)
                    .help(ShortcutService.shared.help("Redo", for: .imageRedo))
                }
            }
            .toolbarHidingSharedBackground {
                ToolbarItemGroup(placement: .primaryAction) {
                    if model.isCropping {
                        cropActions
                    } else {
                        editingActions
                    }
                }
            }
            .task(id: url) {
                clearInspectorFocus()
                lastExportURL = nil
                model.load(url: url, dismiss: dismissWindow)
            }
            .onAppear {
                Task { await wallpaperStore.reload() }
                AnnotationEditorActivationPolicy.enter(hidePreview: true)
            }
            .onDisappear {
                closeGuard.detach()
                model.releaseEditorResources()
                AnnotationEditorActivationPolicy.leave(restorePreview: true)
            }
            .onWindowChange { window in
                configureCloseGuard()
                closeGuard.attach(to: window)
                closeGuard.refreshDocumentEdited()
            }
            .onChange(of: model.revision) { _, _ in
                closeGuard.refreshDocumentEdited()
            }
            .onChange(of: model.backgroundSettings) { _, _ in
                closeGuard.refreshDocumentEdited()
            }
            .onChange(of: model.baseImageURL) { _, _ in
                // Cropping replaces the base image rather than touching the
                // engine, so it never bumps `revision`.
                closeGuard.refreshDocumentEdited()
            }
            .background(EditorShortcutHandler(scope: .image, intercept: { event in
                guard model.isCropping else { return false }
                if event.keyCode == 36 || event.keyCode == 76 { model.applyCrop() }
                else if event.keyCode == 53 || ShortcutService.shared.action(
                    keyCode: UInt32(event.keyCode), modifiers: ShortcutService.Shortcut.modifiers(from: event.modifierFlags),
                    scope: .image) == .imageCrop { model.cancelCrop() }
                return true
            }, perform: performShortcut))
    }

    private func performShortcut(_ action: ShortcutService.Action) -> Bool {
        if let transform = AnnotationImageTransform.allCases.first(where: { $0.shortcut == action }) {
            transformImage(transform)
            return true
        }
        if let tool = action.annotationTool {
            clearInspectorFocus()
            model.selectTool(tool)
            return true
        }
        switch action {
        case .imageBackground: isInspectorPresented.toggle()
        case .imageCrop: model.toggleCropping()
        case .imageSave: saveEdits()
        case .imageExport:
            guard model.previewImage != nil, !isExporting, !isSaving, !isCopying, !uploadPhase.isUploading else { return true }
            exportImage()
        case .imageCopy:
            guard model.previewImage != nil, !isCopying, !isExporting else { return true }
            copyToClipboard()
        case .imageCopyObjects:
            guard model.showsSelection else { return performShortcut(.imageCopy) }
            model.copySelection()
        case .imageCut: model.cutSelection()
        case .imagePaste: model.paste()
        case .imageDuplicate: model.duplicateSelection()
        case .imageBringToFront: model.orderSelection(toFront: true)
        case .imageSendToBack: model.orderSelection(toFront: false)
        case .imageAddPicture: addPicture()
        case .imageResize: isResizing = model.previewImage != nil && !isBusy && !model.isSmartRedacting
        case .imageBalance:
            guard !isBusy else { return true }
            model.autoBalance()
            Task {
                await model.imageChange?.value
                // The inspector says it too, but it can be closed.
                guard let message = model.balanceMessage else { return }
                ToastWindow.shared.show(title: "Auto Balance", message: message,
                    systemIcon: "rectangle.center.inset.filled", on: shareAnchor.window?.screen)
            }
        case .imageSaveProject: saveProject()
        case .imagePrint: render(asPNG: true) { ScreenshotFileActions.printImage(at: $0) }
        case .imagePin: render(asPNG: true) { PinnedScreenshotController.shared.pin(url: $0, on: shareAnchor.window?.screen) }
        case .imageUndo: model.undo()
        case .imageRedo: model.redo()
        case .imageSelectAll: model.selectAllAnnotations()
        case .imageDelete: model.deleteSelectedAnnotation()
        case .imageZoomIn: model.zoomIn()
        case .imageZoomOut: model.zoomOut()
        case .imageFit: model.fitCanvas()
        case .imageActualSize: model.setZoomPercent(100)
        case .imageIncreaseSize, .imageDecreaseSize:
            let delta: CGFloat = action == .imageIncreaseSize ? 1 : -1
            if model.isTextStyleAvailable { model.setTextFontSize(min(300, max(4, model.selectedTextFontSize + delta * 2))) }
            else if model.isStrokeStyleAvailable { model.setStrokeWidth(min(24, max(1, model.strokeWidth + delta))) }
        default: return false
        }
        return true
    }

    private var imageTools: some View {
        HStack(spacing: 4) {
            Menu {
                Picker("Aspect Ratio", selection: $model.backgroundSettings.aspectRatio) {
                    ForEach(AnnotationBackgroundAspectRatio.allCases) { ratio in
                        Text(ratio.title).tag(ratio)
                    }
                }
            } label: {
                Label(model.backgroundSettings.aspectRatio.title, systemImage: "aspectratio")
            }
            .fixedSize()
            .frame(width: 110)

            Button(action: enterCrop) {
                Label("Crop", systemImage: "crop").labelStyle(.iconOnly)
            }
            .buttonStyle(EditorButtonStyle(selected: model.isCropping))
            .help("Crop, or drag the frame beyond the image to make the canvas larger — click again to cancel")

            Menu {
                ForEach(AnnotationImageTransform.allCases, id: \.self) { transform in
                    Button(transform.title, systemImage: transform.systemImage) { transformImage(transform) }
                }
            } label: {
                Label("Rotate Left", systemImage: "rotate.left").labelStyle(.iconOnly)
            } primaryAction: {
                transformImage(.rotateLeft)
            }
            .fixedSize()
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .buttonStyle(.borderless)
            .help(ShortcutService.shared.help("Rotate left 90°. Open the menu for Rotate Right and Flip.", for: .imageRotateLeft))
            .disabled(isSaving || isExporting || isCopying || uploadPhase.isUploading || model.isSmartRedacting)
            Divider().frame(height: 24)

            ForEach(AnnotationTool.allCases) { tool in
                toolButton(tool)
            }

            EditorPopover(title: "Smart Redaction", systemImage: "eye.slash") {
                AnnotationSmartRedactionControls(model: model, onEditorAction: clearInspectorFocus)
            }

            moreMenu

            Divider().frame(height: 24)
            if model.hasInspectorStyleControls && !model.isCropping {
                annotationStyleBar
            }
            Spacer(minLength: 0)
            Button {
                clearInspectorFocus()
                isInspectorPresented.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.left").labelStyle(.iconOnly)
            }
            .help(isInspectorPresented ? "Hide Inspector" : "Show Inspector")
            .accessibilityLabel("Toggle image inspector")
        }
        .buttonStyle(EditorButtonStyle())
        .padding(.horizontal, 16)
        .frame(height: 48)
        .studioGlass(cornerRadius: 0)
        .disabled(model.previewImage == nil || model.isCropping)
    }

    @ViewBuilder
    private func toolButton(_ tool: AnnotationTool) -> some View {
        let isSelected = model.selectedTool == tool
        let shortcut = ShortcutService.Action.allCases.first { $0.annotationTool == tool }
        let button = Button {
            clearInspectorFocus()
            model.selectTool(tool)
            if tool == .arrow { ImageEditingTip().invalidate(reason: .actionPerformed) }
        } label: {
            Label(tool.title, systemImage: tool.systemImage).labelStyle(.iconOnly)
        }
        .buttonStyle(EditorButtonStyle(selected: isSelected, horizontalPadding: 6))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(ShortcutService.shared.help(tool.helpText, for: shortcut))
        if tool == .arrow && !OnboardingState.shouldPresent() {
            button.popoverTip(ImageEditingTip(), arrowEdge: .bottom)
        } else {
            button
        }
    }

    /// What has no button of its own.
    private var moreMenu: some View {
        Menu {
            commandButton("Add Image…", .imageAddPicture)
            commandButton("Paste", .imagePaste)
            Divider()
            Group {
                commandButton("Duplicate", .imageDuplicate)
                commandButton("Copy", .imageCopyObjects)
                commandButton("Cut", .imageCut)
                commandButton("Bring to Front", .imageBringToFront)
                commandButton("Send to Back", .imageSendToBack)
            }
            .disabled(!model.showsSelection)
            Divider()
            commandButton("Resize Image…", .imageResize)
            Divider()
            Button("Open Image or Project…") {
                Task { await ShortcutService.shared.performGlobal(.openImage) }
            }
            commandButton("Save Project As…", .imageSaveProject)
            commandButton("Print…", .imagePrint)
        } label: {
            Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
        }
        .fixedSize()
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .buttonStyle(.borderless)
        .tint(Color.primary)
        .help("Objects, image size, projects, and printing")
        .disabled(isBusy || model.isSmartRedacting)
    }

    private func commandButton(_ title: String, _ action: ShortcutService.Action) -> some View {
        Button(ShortcutService.shared.help(title, for: action)) {
            clearInspectorFocus()
            _ = performShortcut(action)
        }
    }

    /// Whether a file is being written, or a new picture for the image is being made. No other command that
    /// reads the finished image may start meanwhile.
    private var isExporting: Bool { isWritingFile || model.isChangingImage }

    /// Whether a command still works with the image as it was. Nothing may replace the image meanwhile.
    private var isBusy: Bool {
        isSaving || isExporting || isCopying || isRendering || uploadPhase.isUploading
    }

    private func transformImage(_ transform: AnnotationImageTransform) {
        guard !isSaving, !isExporting, !isCopying, !uploadPhase.isUploading else { return }
        clearInspectorFocus()
        model.transformImage(transform)
    }

    private var annotationStyleBar: some View {
        HStack(spacing: 8) {
            if model.isColorStyleAvailable {
                EditorPopover(title: "Color", systemImage: "paintpalette") {
                    AnnotationSwatchStrip(selectedSwatch: model.selectedSwatch) { swatch in
                        clearInspectorFocus()
                        model.setSwatch(swatch)
                    }
                }
                ColorPicker("Annotation color", selection: Binding(
                    get: { model.selectedSwatch.color },
                    set: { color in
                        clearInspectorFocus()
                        model.setSwatch(.custom(from: color))
                    }
                ))
                .labelsHidden()
                .fixedSize()
            }
            if model.isStrokeStyleAvailable {
                AnnotationStrokePicker(strokeWidth: model.strokeWidth) { width in
                    clearInspectorFocus()
                    model.setStrokeWidth(width)
                }
                    .frame(width: 140)
            }
            if model.isTextStyleAvailable {
                EditorPopover(title: "Text Style", systemImage: "textformat") {
                    AnnotationTextStyleControls(model: model)
                }
            }
            if model.isRedactionStyleAvailable {
                InspectorSlider("Strength", value: Binding(
                    get: { model.redactionDensity },
                    set: {
                        clearInspectorFocus()
                        model.setRedactionDensity($0)
                    }
                ), range: 0.15...1, format: .percent())
                .frame(width: 180)
            }
            Button { model.deleteSelectedAnnotation() } label: {
                Label("Delete Selection", systemImage: "trash").labelStyle(.iconOnly)
            }
            .buttonStyle(EditorButtonStyle())
            .disabled(model.selectionCount == 0)
            .help("Delete selected annotation (⌫)")
        }
    }

    // MARK: Toolbar actions

    /// The standard trailing actions shown when not cropping.
    @ViewBuilder
    private var editingActions: some View {
        Button(action: saveEdits) {
            if isSaving {
                ProgressView().controlSize(.small)
            } else if saveFlash {
                Label("Saved", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(.green)
            } else {
                Label("Save", systemImage: "square.and.arrow.down")
                    .labelStyle(.titleAndIcon)
            }
        }
        .disabled(model.previewImage == nil || isSaving || isExporting || isCopying)
        .help(ShortcutService.shared.help("Save screenshot to your save folder", for: .imageSave))

        Button(action: exportImage) {
            if isWritingFile {
                ProgressView().controlSize(.small)
            } else {
                Label("Export", systemImage: "arrow.down.circle")
                    .labelStyle(.titleAndIcon)
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.previewImage == nil || model.imageSize == .zero || isExporting || isSaving || isCopying || uploadPhase.isUploading)
        .accessibilityLabel(isWritingFile ? "Exporting image" : "Export image")
        .help("Save the finished image to your Mac")


    }

    private var imageFooter: some View {
        HStack(spacing: 12) {
            AnnotationZoomControl(model: model)
            if model.isPreviewDownscaled { LowResolutionPreviewNotice() }
            Spacer()
            if isRendering || model.isChangingImage {
                ProgressView().controlSize(.small).accessibilityLabel("Preparing the image")
            }
            if model.isCropping {
                CropResolutionBadge(size: model.cropPixelSize)
            } else {
                Group {
                    AnnotationDragHandle { model.rendition }
                    Button { _ = performShortcut(.imagePin) } label: {
                        Label("Pin", systemImage: "pin.fill").labelStyle(.iconOnly)
                    }
                    .help(ShortcutService.shared.help("Pin the finished image to the screen", for: .imagePin))
                    Button(action: shareImage) {
                        Label("Share with Apps", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
                    }
                    .background(AnnotationShareAnchor(view: shareAnchor))
                    .help("Share the finished image with an app or a person")
                }
                .disabled(model.previewImage == nil || isBusy)

                if CloudUploader.shared.canShare {
                    CloudUploadButton(
                        suggestedTitle: model.sourceURL?.deletingPathExtension().lastPathComponent ?? "",
                        onUpload: uploadAnnotation, shortcutAction: .imageShare
                    ) {
                        Label("Share", systemImage: "icloud.and.arrow.up")
                            .labelStyle(.titleAndIcon)
                            .padding(.horizontal, 6)
                    }
                    .help("Upload and copy a share link")
                    .disabled(model.previewImage == nil || model.imageSize == .zero || uploadPhase.isUploading || isExporting)
                }

                Button(action: copyToClipboard) {
                    if isCopying {
                        ProgressView().controlSize(.small)
                    } else if copyFlash {
                        Label("Copied", systemImage: "checkmark.circle.fill")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(.green)
                    } else {
                        Label("Copy", systemImage: "doc.on.doc")
                            .labelStyle(.titleAndIcon)
                    }
                }
                .disabled(model.previewImage == nil || model.imageSize == .zero || isCopying || isExporting)
                .help(ShortcutService.shared.help("Copy the finished image to the clipboard", for: .imageCopy))

            }
        }
        .buttonStyle(EditorButtonStyle())
        .padding(.horizontal, 16)
        .frame(height: 52)
        .studioGlass(cornerRadius: 0)
    }

    /// The crop controls that replace the trailing actions while cropping.
    @ViewBuilder
    private var cropActions: some View {
        Menu {
            Picker("Aspect Ratio", selection: aspectBinding) {
                ForEach(CropAspectRatio.allCases) { aspect in
                    Text(aspect.title).tag(aspect)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Label(model.cropAspect.title, systemImage: "aspectratio")
                .labelStyle(.titleAndIcon)
        }
        .help("Aspect ratio")

        AnnotationCropFillMenu(model: model)

        Button {
            clearInspectorFocus()
            withAnimation(.snappy(duration: 0.18)) { model.resetCrop() }
        } label: {
            Text("Reset").padding(.horizontal, 6)
        }
        .help("Reset the selection to the whole image")

        Button(action: exitCrop) {
            Text("Cancel").padding(.horizontal, 6)
        }
        .keyboardShortcut(.cancelAction)

        Button(action: applyCropAction) {
            Text(model.cropGrowingSides.isEmpty ? "Crop" : "Expand").padding(.horizontal, 8)
        }
        .keyboardShortcut(.defaultAction)
        .buttonStyle(.bordered)
        .disabled(model.isChangingImage)
    }

    private var aspectBinding: Binding<CropAspectRatio> {
        Binding(
            get: { model.cropAspect },
            set: { newValue in
                clearInspectorFocus()
                withAnimation(.snappy(duration: 0.18)) { model.setCropAspect(newValue) }
            }
        )
    }

    private func enterCrop() {
        clearInspectorFocus()
        model.toggleCropping()
    }

    private func exitCrop() {
        clearInspectorFocus()
        withAnimation(.snappy(duration: 0.22)) { model.cancelCrop() }
    }

    private func applyCropAction() {
        clearInspectorFocus()
        withAnimation(.snappy(duration: 0.22)) { model.applyCrop() }
    }

    private var mainContent: some View {
        ZStack {
            AnnotationEditorWorkspaceBackground()

            if let previewImage = model.previewImage, model.imageSize != .zero {
                AnnotationCanvas(
                    model: model,
                    image: previewImage,
                    onEditorInteraction: clearInspectorFocus,
                    acceptsDrops: !isBusy
                )
                    .padding(.horizontal, 34)
                    .padding(.vertical, 28)
            } else if let errorMessage = model.errorMessage {
                // A load failure (missing/unreadable source file, e.g. a stale
                // URL replayed by macOS window restoration) should never sit
                // behind an unexplained spinner with no way out.
                AnnotationLoadFailureView(message: errorMessage, onClose: closeAfterLoadFailure)
            } else {
                ProgressView()
                    .controlSize(.large)
            }
        }
        .frame(minWidth: 600, minHeight: 440)
        .clipped()
        .overlay(alignment: .bottomLeading) {
            // Only inline saves/uploads (which fail with an image already on
            // screen) land here; a load failure shows the full-canvas state
            // above instead of stacking a second copy of the same message.
            if let errorMessage = model.errorMessage, model.previewImage != nil {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.bar)
            }
        }
        .background(TransferToast(status: transferStatus, onCancel: cancelUpload,
                                  onRetry: retryUpload, onDismiss: { uploadPhase = .idle }))
        .sheet(isPresented: $isResizing) {
            AnnotationResizeSheet(original: model.resizeOriginalSize, current: model.imageSize) {
                model.resizeImage(to: $0)
            }
        }
    }

    private var transferStatus: TransferStatus? {
        switch uploadPhase {
        case .idle:
            return nil
        case .uploading(let itemID):
            let progress = CloudUploader.shared.uploadProgress[itemID]
            return .working(stage: .uploading, progress: (progress ?? 0) > 0 ? progress : nil)
        case .finished(let url):
            return .linkReady(url: url)
        case .failed(let message):
            return .failed(
                headline: "Upload failed",
                message: message,
                canRetry: lastUploadOptions != nil
            )
        }
    }

    private func retryUpload() {
        guard case .failed = uploadPhase, let lastUploadOptions else { return }
        uploadPhase = .idle
        uploadAnnotation(options: lastUploadOptions)
    }

    private func closeAfterLoadFailure() {
        model.releaseEditorResources()
        dismissWindow()
    }

    /// The clipboard route out of the editor: renders the current edits and hands
    /// them straight to the pasteboard, so a screenshot meant for a chat message
    /// costs no save panel and leaves no file to hunt down afterwards.
    private func copyToClipboard() {
        clearInspectorFocus()
        guard let sourceURL = model.sourceURL, !isCopying, !isExporting else { return }
        let baseURL = model.baseImageURL ?? sourceURL

        isCopying = true
        Task {
            defer { isCopying = false }
            do {
                let renderedURL = try await AnnotationRenderer.renderToTemporaryFileInBackground(
                    sourceURL: baseURL,
                    shapes: model.shapes,
                    bindings: model.bindings,
                    backgroundSettings: model.backgroundSettings
                )
                // The clipboard helper keeps a private snapshot for terminals
                // and apps that paste files, independent of future edits or Save.
                try ScreenshotFileActions.copyPNGToClipboard(from: renderedURL, of: sourceURL)
                flashCopyConfirmation()
            } catch {
                model.errorMessage = "Failed to copy annotation: \(error.localizedDescription)"
            }
        }
    }

    private func flashCopyConfirmation() {
        withAnimation(.snappy(duration: 0.2)) { copyFlash = true }
        Task {
            try? await Task.sleep(for: .milliseconds(1400))
            withAnimation(.snappy(duration: 0.2)) { copyFlash = false }
        }
    }

    private func exportImage() {
        clearInspectorFocus()
        guard let sourceURL = model.sourceURL, !isExporting, !isSaving, !isCopying,
              !uploadPhase.isUploading else { return }
        let baseURL = model.baseImageURL ?? sourceURL
        let shapes = model.shapes
        let bindings = model.bindings
        let backgroundSettings = model.backgroundSettings
        let contentType = ScreenshotFileActions.exportContentType
        isWritingFile = true
        model.errorMessage = nil

        let panel = NSSavePanel()
        panel.allowedContentTypes = [contentType]
        panel.directoryURL = BetterShotPreferences.exportDirectory
        panel.nameFieldStringValue = ScreenshotFileActions.exportFileName(for: sourceURL)
        panel.canCreateDirectories = true
        panel.title = "Export Screenshot"

        panel.begin { response in
            guard response == .OK, let destinationURL = panel.url else {
                isWritingFile = false
                return
            }
            Task {
                defer { isWritingFile = false }
                do {
                    try await AnnotationRenderer.renderInBackground(
                        sourceURL: baseURL,
                        shapes: shapes,
                        bindings: bindings,
                        backgroundSettings: backgroundSettings,
                        destinationURL: destinationURL,
                        contentType: contentType
                    )
                    lastExportURL = destinationURL
                } catch {
                    model.errorMessage = "Failed to export image: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Saves the edit with its original picture, so another BetterShot can go on with it.
    private func saveProject() {
        clearInspectorFocus()
        guard let sourceURL = model.sourceURL, model.previewImage != nil, !isBusy else { return }
        let document = model.editDocument
        let original = model.resizeSourceURL ?? model.baseImageURL ?? sourceURL
        isWritingFile = true
        model.errorMessage = nil

        let panel = NSSavePanel()
        panel.allowedContentTypes = [AnnotationProjectFile.contentType]
        panel.nameFieldStringValue = ScreenshotFileActions.captureName(for: sourceURL)
        panel.canCreateDirectories = true
        panel.title = "Save Project"
        panel.message = "The project holds the original picture without your redactions. Whoever opens it can see what they hide."

        panel.begin { response in
            guard response == .OK, let destinationURL = panel.url else {
                isWritingFile = false
                return
            }
            Task {
                defer { isWritingFile = false }
                do {
                    try await AnnotationProjectFile.write(document, original: original, to: destinationURL)
                } catch {
                    model.errorMessage = "Failed to save the project: \(error.localizedDescription)"
                }
            }
        }
    }

    private func addPicture() {
        clearInspectorFocus()
        guard model.previewImage != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.title = "Add Image"
        panel.message = "Choose an image to put on the canvas."

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                model.addPicture(try AnnoPicture(contentsOf: url))
            } catch {
                model.errorMessage = "Unable to add the image: \(error.localizedDescription)"
            }
        }
    }

    private func shareImage() {
        render { url in
            guard shareAnchor.window != nil else { return }
            NSSharingServicePicker(items: [url])
                .show(relativeTo: shareAnchor.bounds, of: shareAnchor, preferredEdge: .maxY)
        }
    }

    /// Renders the finished image and passes the file on.
    private func render(asPNG: Bool = false, to use: @escaping @MainActor (URL) -> Void) {
        clearInspectorFocus()
        guard !isBusy, let rendition = model.rendition else { return }
        isRendering = true
        model.errorMessage = nil
        Task {
            defer { isRendering = false }
            do {
                let url = try await rendition.file(asPNG: asPNG)
                // The print panel runs its own event loop. Inside this task it would hold up the main queue.
                RunLoop.main.perform { MainActor.assumeIsolated { use(url) } }
            } catch {
                model.errorMessage = "Failed to prepare the image: \(error.localizedDescription)"
            }
        }
    }

    private func pickCustomWallpaper() {
        clearInspectorFocus()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = "Choose Background Wallpaper"

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            let wallpaper = AnnotationCustomWallpaper(url: url)
            wallpaperStore.addRecentWallpaper(url)
            model.backgroundSettings.customWallpaper = wallpaper
            model.backgroundSettings.style = .customWallpaper(wallpaper)
        }
    }

    private func uploadAnnotation(options: CloudUploadOptions) {
        clearInspectorFocus()
        guard model.sourceURL != nil, !uploadPhase.isUploading, !isExporting else { return }

        let itemID = UUID()
        lastUploadOptions = options
        uploadPhase = .uploading(itemID)
        Task {
            do {
                // Persist the current annotations first so the uploaded file
                // matches what's saved in history, then upload that file. An
                // untouched screenshot has nothing to commit, so it uploads
                // as-is. The editor stays open.
                guard let sourceURL = model.sourceURL else {
                    uploadPhase = .idle
                    return
                }
                let resultURL = try await commitEdits() ?? sourceURL

                _ = ScreenshotPreviewStack.shared.applyAnnotation(
                    originalURL: sourceURL,
                    historyURL: resultURL
                )

                let result = try await CloudUploader.shared.upload(
                    itemID: itemID,
                    fileURL: resultURL,
                    named: ScreenshotFileActions.captureName(for: sourceURL),
                    title: options.trimmedTitleOrNil
                )
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(result.url, forType: .string)
                await ScreenshotHistoryStore.shared.setCloudURL(for: resultURL, cloudURL: result.url)
                if let shareURL = URL(string: result.url) {
                    uploadPhase = .finished(shareURL)
                } else {
                    uploadPhase = .idle
                }
            } catch is CancellationError {
                uploadPhase = .idle
            } catch let error as URLError where error.code == .cancelled {
                uploadPhase = .idle
            } catch {
                uploadPhase = .failed(error.localizedDescription)
            }
        }
    }

    private func cancelUpload() {
        if case .uploading(let itemID) = uploadPhase {
            CloudUploader.shared.cancelUpload(for: itemID)
            uploadPhase = .idle
        }
    }

    /// Renders the composite, writes the `.bettershot` sidecar, and repoints
    /// the editor at the preserved base image so continued edits don't re-bake
    /// annotations onto an already-composited picture. Returns nil when there
    /// is nothing to persist.
    ///
    /// This is the only thing that puts annotations on disk, so every route
    /// out of the editor - Done, Save, Upload, the close prompt - goes
    /// through it.
    @discardableResult
    private func commitEdits(updatingExport: Bool = false) async throws -> URL? {
        // The close prompt can ask for this while a new picture for the image is still being made.
        await model.imageChange?.value
        guard let sourceURL = model.sourceURL else { return nil }
        let exportURL = lastExportURL ?? HistoryStore.shared.annotationExportURL(for: sourceURL)

        let baseURL = model.baseImageURL ?? sourceURL
        let resizeSource = model.resizeSourceURL
        let snapshot = model.currentSnapshot()
        let document = model.editDocument
        let shapes = model.shapes
        let bindings = model.bindings
        let backgroundSettings = model.backgroundSettings
        let hasContent = !shapes.isEmpty || backgroundSettings.hasRenderableContent || model.hasImageEdits
        let hadDocument = ScreenshotHistoryStore.shared.hasEditDocument(for: sourceURL)

        // Nothing drawn and nothing previously saved: there is no work to lose.
        guard hasContent || hadDocument || updatingExport else {
            model.markSaved(snapshot)
            return nil
        }

        let resultURL: URL
        if hasContent {
            let annotatedURL = try await AnnotationRenderer.renderToTemporaryFileInBackground(
                sourceURL: baseURL,
                shapes: shapes,
                bindings: bindings,
                backgroundSettings: backgroundSettings
            )
            resultURL = ScreenshotHistoryStore.shared.commitAnnotations(
                displayURL: sourceURL,
                baseURL: resizeSource ?? baseURL,
                renderedURL: annotatedURL,
                document: document
            )
            // The history hands the rendering back when it could not take the edit. Nothing is saved then.
            guard resultURL != annotatedURL else { throw CocoaError(.fileWriteUnknown) }
            // A resized image goes on with its own file, and so does one that was changed during the save.
            if resizeSource == nil, model.baseImageURL ?? sourceURL == baseURL {
                model.baseImageURL = ScreenshotHistoryStore.baseImageURL(for: resultURL)
            }
            model.sourceURL = resultURL
        } else if hadDocument {
            // All annotations were cleared on a previously-edited image:
            // restore the untouched original.
            resultURL = ScreenshotHistoryStore.shared.removeAnnotations(displayURL: sourceURL)
            model.baseImageURL = resultURL
            model.sourceURL = resultURL
        } else {
            resultURL = sourceURL
        }

        if updatingExport {
            lastExportURL = try ScreenshotFileActions.saveCapture(
                from: resultURL, for: sourceURL, replacing: exportURL)
        }
        model.markSaved(snapshot)
        closeGuard.refreshDocumentEdited()
        return resultURL
    }

    /// Cmd-S saves even an untouched screenshot that has not been exported yet.
    private func saveEdits() {
        clearInspectorFocus()
        guard model.sourceURL != nil, model.previewImage != nil, !isSaving, !isExporting, !isCopying else { return }

        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                guard let sourceURL = model.sourceURL,
                      let resultURL = try await commitEdits(updatingExport: true) else { return }
                _ = ScreenshotPreviewStack.shared.applyAnnotation(
                    originalURL: sourceURL,
                    historyURL: resultURL
                )
                flashSaveConfirmation()
            } catch {
                model.errorMessage = "Failed to save annotation: \(error.localizedDescription)"
            }
        }
    }

    private func flashSaveConfirmation() {
        withAnimation(.snappy(duration: 0.2)) { saveFlash = true }
        Task {
            try? await Task.sleep(for: .milliseconds(1400))
            withAnimation(.snappy(duration: 0.2)) { saveFlash = false }
        }
    }

    private func configureCloseGuard() {
        closeGuard.hasUnsavedChanges = { model.hasUnsavedChanges }
        // A screenshot is already in History whether or not it is annotated,
        // so there is no "delete the whole thing" case here.
        closeGuard.offersDelete = { false }
        closeGuard.projectName = { model.sourceURL?.lastPathComponent ?? "this screenshot" }
        closeGuard.onDecision = { decision, done in
            switch decision {
            case .save:
                Task {
                    do {
                        if let sourceURL = model.sourceURL,
                           let resultURL = try await commitEdits(updatingExport: true) {
                            _ = ScreenshotPreviewStack.shared.applyAnnotation(
                                originalURL: sourceURL,
                                historyURL: resultURL
                            )
                        }
                        model.releaseEditorResources()
                        done()
                    } catch {
                        model.errorMessage = "Failed to save annotation: \(error.localizedDescription)"
                    }
                }
            case .discard:
                model.releaseEditorResources()
                done()
            case .delete, .cancel:
                break
            }
        }
    }

    private func clearInspectorFocus() {
        focusedField = nil
    }
}

private struct AnnotationLoadFailureView: View {
    let message: String
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(.secondary)

            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)

            Button("Close", action: onClose)
                .keyboardShortcut(.cancelAction)
        }
        .padding(32)
    }
}
