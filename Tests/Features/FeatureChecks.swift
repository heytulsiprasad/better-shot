import AppKit

/// CI uploads what is written here as the artifact `editor-snapshots`.
func snapshotURL(_ name: String) throws -> URL {
    let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(".build/editor-snapshots")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appendingPathComponent("\(name).png")
}

/// `image` is 1920 x 1080, red on the left and blue on the right. `source` is the same as a PNG file, and
/// `directory` is removed after the run.
@MainActor
func checkFeatures(image: CGImage, source: URL, directory: URL) async throws {
    try await checkSelector(image: image, source: source, directory: directory)
    try await checkCaptureOutput(image: image, source: source, directory: directory)
    try await checkCardsAndPins(image: image, source: source, directory: directory)
    try await checkAnnotationTools(image: image, source: source, directory: directory)
    try await checkCanvas(image: image, source: source, directory: directory)
    try await checkRecordingFeatures(image: image, source: source, directory: directory)
    try await checkAutomation(image: image, source: source, directory: directory)
}
