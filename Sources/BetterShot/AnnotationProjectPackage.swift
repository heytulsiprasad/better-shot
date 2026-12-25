import Foundation

/// The files of a portable project: one flat folder with `project.json`, the untouched picture, the
/// pictures among the objects, and the wallpaper.
///
/// A project can come from anyone. Names are taken from the folder and never from the JSON, a link is
/// not followed, and sizes have limits.
nonisolated struct AnnotationProjectPackage: Equatable {
    static let pathExtension = "bettershotproj"
    static let formatVersion = 1

    enum Failure: LocalizedError, Equatable {
        case notAProject, newerVersion, damaged, tooLarge

        var errorDescription: String? {
            switch self {
            case .notAProject: "This isn’t a BetterShot project."
            case .newerVersion: "A newer version of BetterShot saved this project. Update BetterShot to open it."
            case .damaged: "The project is damaged."
            case .tooLarge: "The project is larger than BetterShot can open."
            }
        }
    }

    /// An object with `formatVersion`. The rest of it belongs to `AnnotationProjectFile`.
    var json: Data
    var original: Data
    var originalExtension = "png"
    /// By the hash of their content.
    var pictures: [String: Data] = [:]
    var wallpaper: Data?

    private static let jsonName = "project.json"
    private static let wallpaperName = "wallpaper"
    private static let maximumJSONSize = 64 << 20
    private static let maximumSize = 1 << 30

    private struct Header: Decodable {
        var formatVersion: Int
    }

    init(json: Data, original: Data, originalExtension: String, pictures: [String: Data], wallpaper: Data?) {
        self.json = json
        self.original = original
        self.originalExtension = originalExtension
        self.pictures = pictures
        self.wallpaper = wallpaper
    }

    init(contentsOf url: URL) throws {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path).sorted(),
              names.contains(Self.jsonName) else { throw Failure.notAProject }
        var space = Self.maximumJSONSize
        json = try Self.read(Self.jsonName, in: url, space: &space)
        // The version comes first, because a newer project can differ in everything else.
        guard let header = try? JSONDecoder().decode(Header.self, from: json), header.formatVersion >= 1 else {
            throw Failure.damaged
        }
        guard header.formatVersion <= Self.formatVersion else { throw Failure.newerVersion }
        guard let originalName = names.first(where: { $0.hasPrefix("original.") }) else { throw Failure.damaged }

        space = Self.maximumSize - json.count
        original = try Self.read(originalName, in: url, space: &space)
        originalExtension = URL(fileURLWithPath: originalName).pathExtension
        for name in names where Self.isPictureName(name) {
            pictures[name] = try Self.read(name, in: url, space: &space)
        }
        if names.contains(Self.wallpaperName) { wallpaper = try Self.read(Self.wallpaperName, in: url, space: &space) }
    }

    /// Writes the package beside its place and moves it there when it is complete, so a failure leaves
    /// an earlier project as it was.
    func write(to url: URL) throws {
        let size = [json, original, wallpaper ?? Data()].reduce(0) { $0 + $1.count }
            + pictures.values.reduce(0) { $0 + $1.count }
        guard json.count <= Self.maximumJSONSize, size <= Self.maximumSize else { throw Failure.tooLarge }

        let files = FileManager.default
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? files.removeItem(at: staging) }
        let package = staging.appendingPathComponent(url.lastPathComponent, isDirectory: true)
        try files.createDirectory(at: package, withIntermediateDirectories: false)
        try json.write(to: package.appendingPathComponent(Self.jsonName))
        try original.write(to: package.appendingPathComponent("original")
            .appendingPathExtension(originalExtension.isEmpty ? "png" : originalExtension))
        for (name, data) in pictures { try data.write(to: package.appendingPathComponent(name)) }
        try wallpaper?.write(to: package.appendingPathComponent(Self.wallpaperName))

        if files.fileExists(atPath: url.path) {
            _ = try files.replaceItemAt(url, withItemAt: package)
        } else {
            try files.moveItem(at: package, to: url)
        }
    }

    private static func isPictureName(_ name: String) -> Bool {
        name.utf8.count == 64 && name.allSatisfy { $0.isHexDigit }
    }

    /// Reads one file of the package itself and takes its size off `space`.
    private static func read(_ name: String, in package: URL, space: inout Int) throws -> Data {
        let path = package.appendingPathComponent(name).path
        // These attributes are those of a link itself, and a link is no regular file.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int else { throw Failure.damaged }
        guard size <= space else { throw Failure.tooLarge }
        // The file could have become a link since then.
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw Failure.damaged }
        let data = try FileHandle(fileDescriptor: descriptor, closeOnDealloc: true).read(upToCount: size) ?? Data()
        space -= data.count
        return data
    }
}
