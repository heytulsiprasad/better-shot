import CoreGraphics
import Foundation

@main
struct ExportSizeCheck {
    static func main() throws {
        let screen = CGSize(width: 5_120, height: 2_880)
        let expected: [VideoCompressionResolution: CGSize] = [
            .original: screen,
            .p2160: CGSize(width: 3_840, height: 2_160),
            .p1440: CGSize(width: 2_560, height: 1_440),
            .p1080: CGSize(width: 1_920, height: 1_080),
            .p720: CGSize(width: 1_280, height: 720)
        ]
        for (resolution, size) in expected {
            precondition(resolution.outputSize(for: screen) == size, "\(resolution.rawValue) of a 5K recording")
        }

        let laptop = CGSize(width: 1_728, height: 1_116)
        for resolution in [VideoCompressionResolution.p2160, .p1440] {
            precondition(resolution.outputSize(for: laptop) == laptop, "\(resolution.rawValue) must not enlarge")
        }
        precondition(VideoCompressionResolution.p720.outputSize(for: laptop).height == 720)

        // The names are what saved projects and the export default hold.
        precondition(VideoCompressionResolution.allCases.map(\.rawValue)
            == ["Original", "4K", "1440p", "1080p", "720p", "480p"])
        let stored = Data(#"{"quality":"High","speed":"Fast","codec":"HEVC","resolution":"720p","removeAudio":false}"#.utf8)
        let settings = try JSONDecoder().decode(VideoCompressionSettings.self, from: stored)
        precondition(settings.resolution == .p720 && settings.effectiveFrameRate == .fps60, "older settings still open")

        // Earlier versions know neither 4K nor 1440p, and an unknown name costs them the whole project.
        for resolution in VideoCompressionResolution.allCases {
            var settings = VideoCompressionSettings()
            settings.resolution = resolution
            let data = try JSONEncoder().encode(settings)
            let opened = try JSONDecoder().decode(VideoCompressionSettings.self, from: data)
            precondition(opened == settings && opened.resolution == resolution)
            let name = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["resolution"] as? String
            precondition(["Original", "1080p", "720p", "480p"].contains(name ?? ""), "\(resolution.rawValue) breaks older versions")
        }
        var changed = VideoCompressionSettings()
        changed.resolution = .p2160
        changed.resolution = .p720
        var direct = VideoCompressionSettings()
        direct.resolution = .p720
        precondition(changed == direct, "choosing another size leaves nothing behind")
        print("export sizes shrink to the chosen height and never enlarge")
    }
}
