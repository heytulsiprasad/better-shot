import AppKit

/// A file that Finder, another app, a link, or the clipboard hands to BetterShot.
enum OpenedFile {
    /// Opens a picture or a project in the image editor and a movie in the studio. The file itself never changes:
    /// the image editor saves an edit of a file from elsewhere as a new capture, and the studio gets a copy.
    static func open(_ url: URL) async {
        if url.pathExtension.lowercased() == AnnotationProjectPackage.pathExtension { return await AnnotationProjectFile.open(url) }
        guard let kind = CaptureURLCommand.mediaKind(of: url) else {
            ToastWindow.shared.show(isError: true, title: "Couldn’t open \(url.lastPathComponent)",
                message: "BetterShot opens images, movies, and projects.", systemIcon: "exclamationmark.triangle",
                duration: 4, on: ActiveDisplayResolver.activeScreen(preferPointer: true))
            return
        }
        guard kind == .movie else {
            PreviewPanelPresenter.shared.onAnnotate?(url)
            return
        }
        let store = ScreenshotHistoryStore.shared
        let isInLibrary = RecordingSession.sessionDirectory(containing: url) != nil
            || store.items.contains { $0.url.standardizedFileURL == url.standardizedFileURL }
        PreviewPanelPresenter.shared.onEditVideo?(
            isInLibrary ? url : await store.importVideo(from: url, named: url.lastPathComponent))
    }
}
