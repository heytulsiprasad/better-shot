import AppKit
import AVFoundation

/// A file that Finder, another app, a link, or the clipboard hands to BetterShot.
enum OpenedFile {
    /// Opens a picture in the image editor and a movie in the studio. The file itself never changes: the
    /// image editor saves an edit of a file from elsewhere as a new capture, and the studio gets a copy.
    static func open(_ url: URL) async {
        switch await contents(of: url) {
        case .image: PreviewPanelPresenter.shared.onAnnotate?(url)
        case .movie: await openMovie(url)
        case nil: break
        }
    }

    static func pin(_ url: URL, on screen: NSScreen?) async {
        guard await contents(of: url) != nil else { return }
        PinnedScreenshotController.shared.pin(url: url, on: screen)
    }

    private static func openMovie(_ url: URL) async {
        let store = ScreenshotHistoryStore.shared
        // The studio writes into the package of a recording. One in another place, such as a backup, is not ours.
        let place = RecordingSession.sessionDirectory(containing: url)?.deletingLastPathComponent()
        let isInLibrary = place?.resolvingSymlinksInPath().path == RecordingSessionStore.recordingsDirectory.resolvingSymlinksInPath().path
            || store.items.contains { $0.url.standardizedFileURL == url.standardizedFileURL }
        let movie = isInLibrary ? url : await store.importVideo(from: url, named: url.lastPathComponent)
        guard isInLibrary || movie != url else {
            refuse(url, "BetterShot couldn’t copy the movie to its library. Check the free disk space and try again.")
            return
        }
        PreviewPanelPresenter.shared.onEditVideo?(movie)
    }

    /// Any file can have the name of a picture or a movie, and one without either would open an empty editor.
    private static func contents(of url: URL) async -> CaptureURLCommand.MediaKind? {
        switch CaptureURLCommand.mediaKind(of: url) {
        case .image:
            if ScreenshotImageLoader.imageSize(at: url) != nil { return .image }
            refuse(url, "The file is empty, damaged, or not an image that BetterShot can read.")
        case .movie:
            if let tracks = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video), !tracks.isEmpty { return .movie }
            refuse(url, "The file is empty, damaged, or has no video that macOS can read.")
        case nil:
            refuse(url, "BetterShot opens images and movies.")
        }
        return nil
    }

    private static func refuse(_ url: URL, _ problem: String) {
        ToastWindow.shared.show(isError: true, title: "Couldn’t open \(url.lastPathComponent)", message: problem,
            systemIcon: "exclamationmark.triangle", duration: 5, on: ActiveDisplayResolver.activeScreen(preferPointer: true))
    }
}
