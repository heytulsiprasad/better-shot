import Foundation

// Mirror of ScreenshotHistoryStore.commitAnnotations (Sources/BetterShot/ScreenshotHistoryStore.swift).

let root = FileManager.default.temporaryDirectory.appendingPathComponent("AnnotationCommitCheck-\(UUID().uuidString)")
let historyDir = root.appendingPathComponent("History", isDirectory: true)
let rawDir = root.appendingPathComponent("raw", isDirectory: true)
try! FileManager.default.createDirectory(at: historyDir, withIntermediateDirectories: true)
try! FileManager.default.createDirectory(at: rawDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }

func isHistoryURL(_ url: URL) -> Bool {
    url.standardizedFileURL.path.hasPrefix(historyDir.standardizedFileURL.path)
}

func baseImageURL(for displayURL: URL) -> URL {
    let ext = displayURL.pathExtension
    let stem = displayURL.deletingPathExtension().lastPathComponent
    let directory = displayURL.deletingLastPathComponent()
    let fileName = ext.isEmpty ? "\(stem).base" : "\(stem).base.\(ext)"
    return directory.appendingPathComponent(fileName)
}

func editDocumentURL(for displayURL: URL) -> URL {
    displayURL.appendingPathExtension("bettershot")
}

var importedCount = 0

@MainActor
func importScreenshot(from sourceURL: URL) -> URL {
    let destinationURL = historyDir.appendingPathComponent("Imported_\(importedCount).png")
    try! FileManager.default.copyItem(at: sourceURL, to: destinationURL)
    importedCount += 1
    return destinationURL
}

func replace(_ files: [(destination: URL, source: URL)]) throws {
    let copies = files.map { file in
        file.destination.deletingLastPathComponent()
            .appendingPathComponent(".BetterShot-\(UUID().uuidString).\(file.destination.pathExtension)")
    }
    defer { for copy in copies { try? FileManager.default.removeItem(at: copy) } }
    for (file, copy) in zip(files, copies) { try FileManager.default.copyItem(at: file.source, to: copy) }
    for (file, copy) in zip(files, copies) {
        if FileManager.default.fileExists(atPath: file.destination.path) {
            _ = try FileManager.default.replaceItemAt(file.destination, withItemAt: copy)
        } else {
            try FileManager.default.moveItem(at: copy, to: file.destination)
        }
    }
}

@MainActor
func commitAnnotations(displayURL: URL, baseURL: URL, renderedURL: URL) -> URL {
    let displayURL = isHistoryURL(displayURL) ? displayURL : importScreenshot(from: renderedURL)
    guard isHistoryURL(displayURL) else { return displayURL }

    let baseDestination = baseImageURL(for: displayURL)
    let sidecar = root.appendingPathComponent("sidecar.bettershot")
    write("doc", to: sidecar)
    var files: [(destination: URL, source: URL)] = [(displayURL, renderedURL), (editDocumentURL(for: displayURL), sidecar)]
    if baseURL.standardizedFileURL != baseDestination.standardizedFileURL {
        files.insert((baseDestination, baseURL), at: 0)
    }
    try! replace(files)
    return displayURL
}

func write(_ content: String, to url: URL) {
    FileManager.default.createFile(atPath: url.path, contents: Data(content.utf8))
}

func read(_ url: URL) -> String {
    String(data: FileManager.default.contents(atPath: url.path) ?? Data(), encoding: .utf8) ?? ""
}

let rawURL = rawDir.appendingPathComponent("capture.png")
write("raw", to: rawURL)
let rendered1 = root.appendingPathComponent("rendered1.png")
write("rendered1", to: rendered1)

let firstResult = commitAnnotations(displayURL: rawURL, baseURL: rawURL, renderedURL: rendered1)
assert(isHistoryURL(firstResult), "first commit must land in History")
assert(read(firstResult) == "rendered1", "display image must be the rendered composite")
assert(FileManager.default.fileExists(atPath: baseImageURL(for: firstResult).path),
       "issue #118: the base image the editor re-renders from must exist after a non-history commit")
assert(read(baseImageURL(for: firstResult)) == "raw", "base image must preserve the untouched pixels")
assert(FileManager.default.fileExists(atPath: editDocumentURL(for: firstResult).path), "sidecar document must be written")

let editorSourceURL = firstResult
let editorBaseURL = baseImageURL(for: firstResult)
let rendered2 = root.appendingPathComponent("rendered2.png")
write("rendered2", to: rendered2)

let secondResult = commitAnnotations(displayURL: editorSourceURL, baseURL: editorBaseURL, renderedURL: rendered2)
assert(secondResult == firstResult, "a repointed editor must commit in place")
assert(importedCount == 1, "a second save must not import a duplicate History copy")
assert(read(secondResult) == "rendered2", "second commit must refresh the display image")
assert(read(baseImageURL(for: secondResult)) == "raw", "second commit must keep the original base")

// A crop replaces the base. When its file can't be copied, the present base has to survive.
let cropped = root.appendingPathComponent("cropped.png")
write("cropped", to: cropped)
_ = commitAnnotations(displayURL: editorSourceURL, baseURL: cropped, renderedURL: rendered2)
assert(read(baseImageURL(for: editorSourceURL)) == "cropped", "a changed base must be persisted")
assert((try? replace([(baseImageURL(for: editorSourceURL), rendered1), (editorSourceURL, root.appendingPathComponent("gone.png"))])) == nil)
assert(read(baseImageURL(for: editorSourceURL)) == "cropped", "a failed copy must leave every present file alone")

// An edit that can't be read is opened as the picture that it shows. What is drawn on that belongs to it, and
// not to the base of the lost edit, which has none of its redactions.
let rendered3 = root.appendingPathComponent("rendered3.png")
write("rendered3", to: rendered3)
_ = commitAnnotations(displayURL: editorSourceURL, baseURL: editorSourceURL, renderedURL: rendered3)
assert(read(baseImageURL(for: editorSourceURL)) == "rendered2", "the base must be what the annotations were drawn on")
assert(read(editorSourceURL) == "rendered3", "the display image must be the new composite")
let leftovers = try! FileManager.default.contentsOfDirectory(atPath: historyDir.path).filter { $0.hasPrefix(".") }
assert(leftovers.isEmpty, "no staged copy may stay behind")

print("AnnotationCommitCheck: all assertions passed")
