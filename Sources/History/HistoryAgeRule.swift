import Foundation

/// Decides which captures leave the library because of their age, and with which files. It changes nothing itself.
nonisolated struct HistoryAgeRule {
    struct Capture {
        /// When it was taken or last changed. `distantPast` stands for a date nobody knows.
        let lastChange: Date
        /// All its files and packages, wherever they are.
        let files: [URL]
        /// On screen now, or with edits that are not saved.
        var isInUse = false
        /// Its entry stays, because nothing else still shows the link.
        var hasCloudLink = false
    }

    /// 0 keeps captures forever.
    let days: Int
    /// Only what is inside this folder may go.
    let library: URL
    /// The user's own folder for saved files. It may lie in the library, and then nothing in it goes.
    var saveFolder: URL?

    /// Where BetterShot keeps its own files. Any other folder in the library is somebody else's.
    private static let ownFolders: Set<Substring> = ["", "/history", "/bases", "/recordings"]

    func limit(now: Date) -> Date {
        days > 0 ? now.addingTimeInterval(-Double(days) * 86_400) : .distantPast
    }

    /// For each capture the files that go to the Trash, or nil when the capture stays as it is.
    func removals(from captures: [Capture], now: Date) -> [[URL]?] {
        let limit = limit(now: now)
        let expired = captures.map { !$0.isInUse && $0.lastChange > .distantPast && $0.lastChange < limit }
        guard expired.contains(true) else { return captures.map { _ in nil } }

        let root = library.resolvingSymlinksInPath().path
        var realFolders: [Substring: String] = [:]
        /// The place of a file inside the library, or nil when it is somewhere else. Links in the folders above it
        /// count for what they point to. A file that is a link counts for itself, since only the link would go.
        /// In lower case, because the file system reads `Shot.PNG` and `shot.png` as one file.
        func place(of file: URL) -> String? {
            let path = file.path
            guard let slash = path.lastIndex(of: "/"), slash != path.startIndex else { return nil }
            // A library has thousands of files in a handful of folders.
            let real = realFolders[path[..<slash]]
                ?? URL(fileURLWithPath: String(path[..<slash]), isDirectory: true).standardizedFileURL.resolvingSymlinksInPath().path
            realFolders[path[..<slash]] = real
            let name = path[slash...]
            guard real == root || real.hasPrefix(root + "/"), !["/.", "/.."].contains(name) else { return nil }
            return (real.dropFirst(root.count) + name).lowercased()
        }

        // Saved files lie directly in the save folder. One that holds the whole library has none of them in here.
        let saves = saveFolder.flatMap { place(of: $0.appendingPathComponent("saved", isDirectory: false)) }?.dropLast("saved".count)

        // Captures can share a file, such as the original behind two exports with the same name. What goes must not
        // be, contain, or lie inside anything that belongs to a capture that stays.
        var needed: Set<String> = []
        var aroundNeeded: Set<String> = []
        for (capture, isExpired) in zip(captures, expired) where !isExpired {
            for place in capture.files.compactMap(place) {
                needed.insert(place)
                aroundNeeded.formUnion(Self.withFolders(place))
            }
        }

        // A file goes only once, and with the last capture that has it. Whoever stops on the way leaves the others whole.
        var taken: Set<String> = []
        return zip(captures, expired).reversed().map { capture, isExpired in
            guard isExpired else { return nil }
            let files = capture.files.filter { file in
                guard let place = place(of: file), let slash = place.lastIndex(of: "/"), Self.ownFolders.contains(place[..<slash]),
                      saves.map(place.hasPrefix) != true, !aroundNeeded.contains(place),
                      !Self.withFolders(place).contains(where: needed.contains),
                      FileManager.default.fileExists(atPath: file.path) else { return false }
                return taken.insert(place).inserted
            }
            return files.isEmpty && capture.hasCloudLink ? nil : files
        }.reversed()
    }

    /// `/a/b/c` with the folders around it: `/a/b/c`, `/a/b`, `/a`.
    private static func withFolders(_ place: String) -> [String] {
        Array(sequence(first: place) { path in
            guard let slash = path.lastIndex(of: "/"), slash != path.startIndex else { return nil }
            return String(path[..<slash])
        })
    }
}
