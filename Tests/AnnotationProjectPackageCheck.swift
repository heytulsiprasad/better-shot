import Foundation

@main
enum AnnotationProjectPackageCheck {
    static func main() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("AnnotationProjectPackageCheck-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }

        let hash = String(repeating: "a1", count: 32)
        let project = AnnotationProjectPackage(
            json: Data(#"{"formatVersion":1,"document":{}}"#.utf8), original: Data("original".utf8),
            originalExtension: "png", pictures: [hash: Data("picture".utf8)], wallpaper: Data("wallpaper".utf8)
        )
        let url = folder.appendingPathComponent("Shot.bettershotproj")
        try project.write(to: url)
        try expect(AnnotationProjectPackage(contentsOf: url) == project, "a project must come back as it was")

        var smaller = project
        smaller.pictures = [:]
        smaller.wallpaper = nil
        smaller.originalExtension = ""
        try smaller.write(to: url)
        try expect(files.contentsOfDirectory(atPath: url.path).sorted() == ["original.png", "project.json"],
            "saving over a project must leave none of its old parts")

        var tooLarge = project
        tooLarge.json = Data(count: 65 << 20)
        do {
            try tooLarge.write(to: url)
            preconditionFailure("a project that can't be opened again must not be saved")
        } catch AnnotationProjectPackage.Failure.tooLarge {}
        try expect(files.contentsOfDirectory(atPath: url.path).count == 2, "a refused save must leave the project")
        try expect(files.contentsOfDirectory(atPath: folder.path) == ["Shot.bettershotproj"], "nothing may stay beside it")

        let secret = folder.appendingPathComponent("secret")
        try Data("secret".utf8).write(to: secret)

        /// What reading a project says after someone changed it.
        func failure(_ change: (URL) throws -> Void) throws -> AnnotationProjectPackage.Failure? {
            let url = folder.appendingPathComponent("\(UUID().uuidString).bettershotproj")
            try project.write(to: url)
            try change(url)
            do {
                let read = try AnnotationProjectPackage(contentsOf: url)
                precondition(read == project, "a change that is not refused must not matter")
                return nil
            } catch let failure as AnnotationProjectPackage.Failure {
                return failure
            }
        }
        func link(_ name: String) throws -> AnnotationProjectPackage.Failure? {
            try failure {
                let file = $0.appendingPathComponent(name)
                try files.removeItem(at: file)
                try files.createSymbolicLink(at: file, withDestinationURL: secret)
            }
        }
        func grow(_ name: String, to size: UInt64) throws -> AnnotationProjectPackage.Failure? {
            try failure {
                let file = try FileHandle(forWritingTo: $0.appendingPathComponent(name))
                try file.truncate(atOffset: size)
                try file.close()
            }
        }
        func json(_ text: String) throws -> AnnotationProjectPackage.Failure? {
            try failure { try Data(text.utf8).write(to: $0.appendingPathComponent("project.json")) }
        }

        for name in ["project.json", "original.png", hash, "wallpaper"] {
            try expect(link(name) == .damaged, "\(name) must not lead out of the package")
        }
        try expect(failure {
            try files.createSymbolicLink(at: $0.appendingPathComponent("notes.txt"), withDestinationURL: secret)
        } == nil, "files that belong to nothing must be left alone")

        try expect(json(#"{"formatVersion":2,"document":"another shape"}"#) == .newerVersion)
        try expect(json(#"{"formatVersion":0}"#) == .damaged)
        try expect(json(#"{"document":{}}"#) == .damaged)
        try expect(json("not JSON") == .damaged)

        try expect(grow("project.json", to: 65 << 20) == .tooLarge)
        try expect(grow("original.png", to: 1 << 30) == .tooLarge)
        try expect(grow(hash, to: 1 << 30) == .tooLarge)

        try expect(failure { try files.removeItem(at: $0.appendingPathComponent("original.png")) } == .damaged)
        try expect(failure { try files.removeItem(at: $0.appendingPathComponent("project.json")) } == .notAProject)
        try expect(failure { try files.removeItem(at: $0) } == .notAProject)
        try expect(failure {
            try files.removeItem(at: $0)
            try Data("a file".utf8).write(to: $0)
        } == .notAProject)
        try expect(failure {
            let file = $0.appendingPathComponent("original.png")
            try files.removeItem(at: file)
            try files.createDirectory(at: file, withIntermediateDirectories: false)
        } == .damaged)

        print("AnnotationProjectPackageCheck passed: round trip, replacement, links, versions, sizes, damage")
    }

    /// `precondition` takes no expression that can throw.
    private static func expect(_ condition: Bool, _ message: String = "", line: UInt = #line) {
        precondition(condition, message, line: line)
    }
}
