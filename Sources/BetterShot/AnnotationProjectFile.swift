import AppKit
import ImageIO
import UniformTypeIdentifiers

extension CodingUserInfoKey {
    /// The files of a document's pictures, when they are not in its JSON.
    nonisolated static let annotationPictures = CodingUserInfoKey(rawValue: "annotationPictures")!
}

extension AnnotationEditorModel {
    /// The edit as it is saved.
    var editDocument: AnnotationDocument {
        AnnotationDocument(
            shapes: shapes,
            bindings: bindings,
            background: backgroundSettings,
            imageSize: resizeSourceURL == nil ? nil : imageSize,
            originalSize: resizeOriginalSize
        )
    }
}

/// A portable project: an edit with its untouched picture in one package, to keep or to hand on.
enum AnnotationProjectFile {
    static let contentType = UTType(exportedAs: "com.bettershot.project", conformingTo: .package)

    private struct Contents: Codable {
        var formatVersion = AnnotationProjectPackage.formatVersion
        var document: AnnotationDocument
    }

    /// Opens a project in an editor window. The project itself stays as it is.
    static func open(_ url: URL) {
        Task {
            do {
                PreviewPanelPresenter.shared.openEditor(for: try await unpack(url))
            } catch {
                ToastWindow.shared.show(isError: true, title: "Couldn’t open project",
                    message: error.localizedDescription, systemIcon: "exclamationmark.triangle")
            }
        }
    }

    /// Writes a project. `original` is the picture without anything that was drawn over it.
    static func write(_ document: AnnotationDocument, original: URL, to url: URL) async throws {
        // A project that could not be opened again must not be saved.
        var document = try document.validated()
        let pictures = document.pictures ?? [:]
        document.pictures = nil
        // A path means nothing on another Mac, and tells about this one.
        document.baseImageFileName = ""
        document.background.customWallpaperPath = nil
        var wallpaper: URL?
        if case .customWallpaper(let path) = document.background.style {
            // The canvas shows nothing for one that is gone, and neither does the project then.
            if FileManager.default.fileExists(atPath: path) { wallpaper = URL(fileURLWithPath: path) }
            document.background.style = .customWallpaper(path: "")
        }
        let json = try JSONEncoder().encode(Contents(document: document))
        try await Task.detached(priority: .userInitiated) { [wallpaper] in
            let picture = try AnnoPicture(data: Data(contentsOf: original))
            try picture.check()
            try AnnotationProjectPackage(
                json: json,
                original: picture.data,
                originalExtension: original.pathExtension,
                pictures: pictures,
                wallpaper: wallpaper.map { try AnnoPicture(contentsOf: $0).data }
            ).write(to: url)
        }.value
    }

    private static let workingFolders = FileManager.default.temporaryDirectory
        .appendingPathComponent("BetterShot-Project", isDirectory: true)

    /// The folder that `unpack` made for this picture, or nil for every other picture.
    static func workingFolder(of picture: URL) -> URL? {
        let folder = picture.deletingLastPathComponent()
        let parent = folder.deletingLastPathComponent().standardizedFileURL.path
        return parent == workingFolders.standardizedFileURL.path ? folder : nil
    }

    /// Lays a project out as the edit of a capture that is not in the history yet, and returns the
    /// picture to open. Saving it there leaves the project alone.
    static func unpack(_ url: URL) async throws -> URL {
        let package = try await Task.detached(priority: .userInitiated) {
            let package = try AnnotationProjectPackage(contentsOf: url)
            try AnnoPicture(data: package.original).check()
            return package
        }.value
        let decoder = JSONDecoder()
        decoder.userInfo[.annotationPictures] = package.pictures
        guard var document = try? decoder.decode(Contents.self, from: package.json).document else {
            throw AnnotationProjectPackage.Failure.damaged
        }
        document = try document.validated()
        // Paths in a file from elsewhere are not followed.
        document.background.customWallpaperPath = nil
        if case .customWallpaper = document.background.style {
            if let wallpaper = package.wallpaper {
                document.background.style = .customWallpaper(path: try keepWallpaper(wallpaper).path)
            } else {
                document.background.style = .none
            }
        }

        let folder = workingFolders.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            let picture = folder
                .appendingPathComponent(url.deletingPathExtension().lastPathComponent).appendingPathExtension("png")
            let base = ScreenshotHistoryStore.baseImageURL(for: picture)
            try package.original.write(to: base)
            let size = document.imageSize
            let source = try await Task.detached(priority: .userInitiated) {
                try size.map { try AnnotationImageComposer.resized(base, to: $0) } ?? base
            }.value
            defer { if source != base { try? FileManager.default.removeItem(at: source) } }
            try await AnnotationRenderer.renderInBackground(
                sourceURL: source,
                shapes: document.shapes,
                bindings: document.bindings,
                backgroundSettings: document.backgroundSettings,
                destinationURL: picture,
                contentType: .png
            )
            document.baseImageFileName = base.lastPathComponent
            try JSONEncoder().encode(document).write(to: ScreenshotHistoryStore.editDocumentURL(for: picture))
            return picture
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Puts a project's wallpaper where edits in the history can find it later.
    private static func keepWallpaper(_ data: Data) throws -> URL {
        let picture = AnnoPicture(data: data)
        try picture.check()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = (CGImageSourceGetType(source) as String?).flatMap({ UTType($0) }),
              let pathExtension = type.preferredFilenameExtension else {
            throw AnnotationImageComposer.Failure.unreadable
        }
        let folder = ScreenshotHistoryStore.applicationSupportDirectory
            .appendingPathComponent("Wallpapers", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(picture.hash).appendingPathExtension(pathExtension)
        if !FileManager.default.fileExists(atPath: url.path) { try data.write(to: url, options: .atomic) }
        return url
    }
}

// MARK: - Documents from elsewhere

extension AnnotationDocument {
    /// The document as it can be drawn, or an error when it has values that no editor writes. Everything
    /// that did not come from this Mac's own history goes through here.
    func validated() throws -> AnnotationDocument {
        guard version <= Self.currentVersion else { throw AnnotationProjectPackage.Failure.newerVersion }
        var document = self
        document.pictures = nil
        // What was understood is checked, not the file, so nothing in it can hide from the check.
        let values = try JSONSerialization.jsonObject(with: JSONEncoder().encode(document))
        let ids = Set(shapes.map(\.id)), arrows = Set(shapes.filter(\.isArrow).map(\.id))
        guard Self.isReasonable(values), ids.count == shapes.count,
              shapes.count <= 10_000, bindings.count <= 20_000 else {
            throw AnnotationProjectPackage.Failure.damaged
        }
        if case .gradient(let gradient) = background.style, let preset = gradient.preset,
           let locations = preset.locations, locations.count != preset.stops.count {
            throw AnnotationProjectPackage.Failure.damaged
        }
        if let size = imageSize {
            guard size.width >= 1, size.height >= 1,
                  size.width * size.height <= AnnotationPictureLayout.maximumPixels else {
                throw AnnotationProjectPackage.Failure.damaged
            }
            document.imageSize = CGSize(width: size.width.rounded(), height: size.height.rounded())
        }
        for shape in shapes { try shape.imageProps?.picture.check() }
        // An arrow that is bound to an arrow could go round in circles.
        let targets = ids.subtracting(arrows)
        document.bindings = bindings.filter { arrows.contains($0.arrowId) && targets.contains($0.toId) }
        document.background.limitWork()
        document.pictures = shapes.pictureFiles
        return document
    }

    nonisolated private static func isReasonable(_ value: Any) -> Bool {
        switch value {
        case let values as [String: Any]: values.values.allSatisfy(isReasonable)
        case let values as [Any]: values.allSatisfy(isReasonable)
        case let number as NSNumber: abs(number.doubleValue) <= 1_000_000
        case let text as String: text.utf8.count <= 100_000
        default: true
        }
    }
}

private extension StoredBackground {
    /// Keeps the settings that decide how much there is to draw near what the inspector offers.
    mutating func limitWork() {
        padding = clamp(padding, 0, 1)
        shadow = clamp(shadow, 0, 1)
        if let border { self.border?.thickness = clamp(border.thickness, 0, 0.5) }
        if let progressiveBlur { self.progressiveBlur?.strength = clamp(progressiveBlur.strength, 0, 100) }
        if let watermark {
            self.watermark?.density = clamp(watermark.density, 1, 20)
            self.watermark?.fontSize = clamp(watermark.fontSize, 1, 1000)
        }
    }
}
