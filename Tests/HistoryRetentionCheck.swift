import Foundation

// The limit by count mirrors HistoryStore's rules (Sources/History/HistoryStore.swift). The limit by age is the real rule.

struct Record {
    let filename: String
    let sourcePath: String?
    var isManaged: Bool { sourcePath == nil }
}

@main
enum HistoryRetentionCheck {
    static let root = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryRetentionCheck-\(UUID().uuidString)")
    static let storageDir = root.appendingPathComponent("BetterShot")
    static let saveDir = root.appendingPathComponent("Desktop")

    static func main() throws {
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        checkCountLimit()
        checkAge()
        try checkOnlyLibraryFilesGo()
        checkSharedFiles()
        checkCloudLinks()
        print("HistoryRetentionCheck: all assertions passed")
    }

    static func url(for record: Record) -> URL {
        if let sourcePath = record.sourcePath { return URL(fileURLWithPath: sourcePath) }
        return storageDir.appendingPathComponent(record.filename)
    }

    static func trim(records: inout [Record], limit: Int) {
        guard limit > 0, records.count > limit else { return }
        for record in records[limit...] where record.isManaged {
            try? FileManager.default.removeItem(at: url(for: record))
        }
        records.removeSubrange(limit...)
    }

    @discardableResult
    static func makeFile(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        precondition(FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8)))
        return url
    }

    static func makeRecords(count: Int) -> [Record] {
        (0..<count).map { index in
            // Newest first, alternating between managed copies and referenced save-folder files.
            if index.isMultiple(of: 2) {
                return Record(filename: makeFile(storageDir.appendingPathComponent("managed_\(index).png")).lastPathComponent, sourcePath: nil)
            }
            let external = makeFile(saveDir.appendingPathComponent("referenced_\(index).mp4"))
            return Record(filename: external.lastPathComponent, sourcePath: external.path)
        }
    }

    static func checkCountLimit() {
        var records = makeRecords(count: 10)
        let survivors = Array(records.prefix(4))
        let dropped = Array(records.suffix(6))
        trim(records: &records, limit: 4)

        precondition(records.count == 4, "trim should keep exactly the limit")
        precondition(records.map(\.filename) == survivors.map(\.filename), "trim should keep the newest records")
        for record in survivors {
            precondition(FileManager.default.fileExists(atPath: url(for: record).path), "kept record \(record.filename) must keep its file")
        }
        for record in dropped {
            precondition(FileManager.default.fileExists(atPath: url(for: record).path) == !record.isManaged,
                         record.isManaged ? "dropped managed file \(record.filename) should be deleted"
                             : "referenced file \(record.filename) in the user's save folder must survive trimming")
        }

        records = makeRecords(count: 5)
        trim(records: &records, limit: 0)
        precondition(records.count == 5, "limit 0 means unlimited")
        trim(records: &records, limit: 5)
        precondition(records.count == 5, "a count equal to the limit is not trimmed")
    }

    // MARK: - Age

    static let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    static func capture(daysAgo: Double, _ files: URL..., isInUse: Bool = false, hasCloudLink: Bool = false) -> HistoryAgeRule.Capture {
        .init(lastChange: now.addingTimeInterval(-daysAgo * 86_400), files: files, isInUse: isInUse, hasCloudLink: hasCloudLink)
    }

    static func removals(_ captures: HistoryAgeRule.Capture..., days: Int = 7, library: URL = storageDir, saveFolder: URL? = saveDir) -> [[URL]?] {
        HistoryAgeRule(days: days, library: library, saveFolder: saveFolder).removals(from: captures, now: now)
    }

    static func checkAge() {
        let file = makeFile(storageDir.appendingPathComponent("age.png"))
        precondition(removals(capture(daysAgo: 4_000, file), days: 0) == [nil], "0 days keeps captures forever")
        precondition(removals(capture(daysAgo: 6.99, file)) == [nil], "a capture inside the limit stays")
        precondition(removals(capture(daysAgo: 7, file)) == [nil], "a capture exactly at the limit stays")
        precondition(removals(capture(daysAgo: 7.01, file)) == [[file]], "an older capture goes with its file")
        precondition(removals(capture(daysAgo: -3, file)) == [nil], "a date in the future is not old")
        precondition(removals(.init(lastChange: .distantPast, files: [file])) == [nil], "an unknown date is not old")
        precondition(removals(capture(daysAgo: 90, file, isInUse: true)) == [nil], "a capture in use stays at any age")
        precondition(removals(capture(daysAgo: 1, file), capture(daysAgo: 8), capture(daysAgo: 2)) == [nil, [], nil],
                     "each answer belongs to the capture at the same place")
        precondition(removals() == [])
    }

    static func checkOnlyLibraryFilesGo() throws {
        let original = makeFile(storageDir.appendingPathComponent("shot.png"))
        let saved = makeFile(saveDir.appendingPathComponent("shot.png"))
        precondition(removals(capture(daysAgo: 30, original, saved)) == [[original]], "a file in the save folder never goes")
        precondition(removals(capture(daysAgo: 30, saved)) == [[]], "an entry for a file elsewhere goes without the file")
        precondition(removals(capture(daysAgo: 30, storageDir.appendingPathComponent("gone.png"))) == [[]], "a missing file is not named")

        let sibling = makeFile(root.appendingPathComponent("BetterShot Backup/shot.png"))
        let climbing = storageDir.appendingPathComponent("../Desktop/shot.png")
        precondition(FileManager.default.fileExists(atPath: climbing.path))
        precondition(removals(capture(daysAgo: 30, sibling, climbing, storageDir, root, URL(fileURLWithPath: "/"))) == [[]],
                     "folders beside, above, or equal to the library never go")

        // A folder in the library that points outside, and a library that is itself behind a link.
        let door = storageDir.appendingPathComponent("door")
        try FileManager.default.createSymbolicLink(at: door, withDestinationURL: saveDir)
        precondition(removals(capture(daysAgo: 30, door.appendingPathComponent("shot.png"))) == [[]], "a link inside the library does not open the save folder")
        precondition(removals(capture(daysAgo: 30, door)) == [[door]], "the link itself belongs to the library")
        let alias = root.appendingPathComponent("Alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: storageDir)
        precondition(removals(capture(daysAgo: 30, original, saved), library: alias) == [[original]], "a moved library still works")
        let aliased = alias.appendingPathComponent("shot.png")
        precondition(removals(capture(daysAgo: 30, aliased, saved)) == [[aliased]], "a path through the link is inside the library")

        // Nothing stops the user from saving into the library, or into a folder around it.
        let inside = storageDir.appendingPathComponent("My Shots")
        let savedInside = makeFile(inside.appendingPathComponent("2026/shot.png"))
        let edited = makeFile(storageDir.appendingPathComponent("History/shot.png"))
        for folder in [saveDir, inside] {
            precondition(removals(capture(daysAgo: 30, original, savedInside, edited), saveFolder: folder) == [[original, edited]],
                         "a folder that BetterShot did not make in its library is somebody else's, now or from an earlier choice")
        }
        let history = edited.deletingLastPathComponent()
        let shortcut = root.appendingPathComponent("Shots")
        try FileManager.default.createSymbolicLink(at: shortcut, withDestinationURL: history)
        for folder in [history, storageDir.appendingPathComponent("HISTORY"), shortcut] {
            precondition(removals(capture(daysAgo: 30, original, edited), saveFolder: folder) == [[original]], "no file in the save folder goes")
        }
        precondition(removals(capture(daysAgo: 30, original, edited), saveFolder: storageDir) == [[]], "nothing goes when the library is the save folder")
        precondition(removals(capture(daysAgo: 30, original, edited), saveFolder: root) == [[original, edited]], "a save folder around the library holds none of these files")
        precondition(removals(capture(daysAgo: 30, original, edited), saveFolder: nil) == [[original, edited]])
    }

    static func checkSharedFiles() {
        let base = makeFile(storageDir.appendingPathComponent("bases/shot.base.png"))
        let old = makeFile(storageDir.appendingPathComponent("old.png"))
        let new = makeFile(storageDir.appendingPathComponent("new.png"))
        precondition(removals(capture(daysAgo: 30, old, base), capture(daysAgo: 1, new, base)) == [[old], nil],
                     "an original that a newer capture also uses stays")
        precondition(removals(capture(daysAgo: 30, old, base), capture(daysAgo: 60, new, base, isInUse: true)) == [[old], nil],
                     "an original of a capture in use stays")
        precondition(removals(capture(daysAgo: 30, old, base), capture(daysAgo: 60, new, base)) == [[old], [new, base]],
                     "an original goes when nobody needs it, once and with the last capture that has it")
        let spelledDifferently = storageDir.appendingPathComponent("Bases/Shot.Base.PNG")
        precondition(removals(capture(daysAgo: 30, old, base), capture(daysAgo: 1, spelledDifferently)) == [[old], nil],
                     "the file system reads both names as one file")

        let package = storageDir.appendingPathComponent("Recordings/demo.bettershotrec")
        let movie = makeFile(package.appendingPathComponent("demo.mp4"))
        makeFile(package.appendingPathComponent("screen.mov"))
        precondition(removals(capture(daysAgo: 30, package)) == [[package]], "a recording goes as a whole")
        precondition(removals(capture(daysAgo: 30, package), capture(daysAgo: 1, movie)) == [[], nil], "a recording with a file that is still needed stays")
        precondition(removals(capture(daysAgo: 30, movie), capture(daysAgo: 1, package)) == [[], nil], "nothing is taken out of a recording that stays")
        let neighbour = makeFile(storageDir.appendingPathComponent("Recordings/demo.bettershotrec-2/screen.mov")).deletingLastPathComponent()
        precondition(removals(capture(daysAgo: 30, package), capture(daysAgo: 1, neighbour)) == [[package], nil], "similar names are not the same recording")
    }

    static func checkCloudLinks() {
        let file = makeFile(storageDir.appendingPathComponent("shared.png"))
        let saved = makeFile(saveDir.appendingPathComponent("shared.png"))
        precondition(removals(capture(daysAgo: 30, file, hasCloudLink: true)) == [[file]], "a shared capture loses only its local copy")
        precondition(removals(capture(daysAgo: 30, hasCloudLink: true), capture(daysAgo: 30, saved, hasCloudLink: true)) == [nil, nil],
                     "without a local copy in the library nothing is left to do, so it is not counted again")
    }
}
