import AppKit

extension MediaGalleryItem {
    func open(cloud: Bool) -> String? {
        if cloud, let cloudURL {
            if let linkEnd, linkEnd < .now { return "This link has ended. Share the capture again for a new one." }
            return NSWorkspace.shared.open(cloudURL) ? nil : "Couldn’t open the link. Try again or copy it."
        }
        guard hasLocalFile else { return "This file was moved or deleted. Refresh the gallery." }
        PreviewOverlay.shared.show(url: previewURL, automaticallyDismiss: false)
        return nil
    }

    static let trashQuestion = "Move this capture to Trash?"
    static func trashWarning(_ title: String) -> String {
        "“\(title)” and its local source and edit files will move to Trash. Close its editor first. Existing cloud shares stay online."
    }

    /// Move every owned file before changing history. A failure keeps metadata available for retry.
    func deleteLocal(history: HistoryStore = .shared, edits: ScreenshotHistoryStore = .shared,
                     trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        let previewURL = previewURL
        // Another capture can share the saved file, or have the very name that this one's edit files would get.
        let kept = Set(history.records.filter { !captureIDs.contains($0.id) }
            .flatMap { [history.urlForRecord($0).path, $0.beautifiedPath].compactMap { $0 } }
            .map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        let urls = Self.deletionTargets(deletionURLs).filter { !kept.contains($0.path) }
        guard !urls.contains(where: StudioProjectRegistry.shared.isOpen) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "This recording is open in the editor. Close it there first, then try again."])
        }
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            try trash(url)
        }
        try edits.forgetLocalItems(ids: Set([historyID].compactMap { $0 }))
        try history.forgetLocalRecords(ids: Set(captureIDs))
        for url in urls { PreviewOverlay.shared.remove(url) }
        PreviewOverlay.shared.remove(localURL)
        PreviewOverlay.shared.remove(previewURL)
        RecordingProjectStore.shared.reload()
    }

    static func deletionTargets(_ urls: [URL]) -> [URL] {
        let unique = Dictionary(urls.map { ($0.standardizedFileURL.path, $0.standardizedFileURL) },
            uniquingKeysWith: { first, _ in first }).values.sorted { $0.path.count < $1.path.count }
        return unique.reduce(into: [URL]()) { targets, url in
            if !targets.contains(where: { url.path.hasPrefix($0.path + "/") }) { targets.append(url) }
        }
    }

    func deleteCloud() async throws {
        guard let cloudURL else { return }
        let credentials = R2CredentialStore.shared.snapshot()
        if let slug = Self.deletionSlug(for: cloudURL, publicBaseURL: credentials.publicBaseURL) {
            try await R2Uploader.deleteShare(slug: slug, credentials: credentials)
        } else if let file = R2Uploader.sharedFile(behind: cloudURL, credentials: credentials) {
            try await R2Uploader.deleteShare(slug: file.slug, file: file.name, credentials: file.credentials)
        } else {
            throw R2UploadError(message: "This link belongs to different cloud storage. Select its original R2 settings in Settings > Sharing, then retry.")
        }
        try ScreenshotHistoryStore.shared.forgetCloudLink(cloudURL.absoluteString)
        try HistoryStore.shared.forgetCloudLink(cloudURL.absoluteString)
    }

    /// When the link stops working, for a link that ends.
    var linkEnd: Date? { cloudURL.flatMap(R2SigV4.end) }

    static func deletionSlug(for url: URL, publicBaseURL: String) -> String? {
        guard let slug = R2Uploader.slug(fromShareLink: url.absoluteString), !slug.isEmpty,
              slug.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_").contains($0) }),
              ShareBundle.pageURL(id: slug, publicBaseURL: publicBaseURL) == url else { return nil }
        return slug
    }
}
