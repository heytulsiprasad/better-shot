import Foundation

@main
enum CaptureInfoCheck {
    static func main() {
        // Systems differ in the space before a unit and in the case of "kB".
        func file(_ info: CaptureInfo) -> String {
            info.file(locale: Locale(identifier: "en_US")).replacingOccurrences(of: "\u{A0}", with: " ").uppercased()
        }
        let image = CaptureInfo(width: 2880, height: 1800, fileExtension: "png", byteCount: 1_200_000)
        precondition(image.dimensions == "2880 × 1800")
        precondition(file(image) == "PNG · 1.2 MB", file(image))
        let photo = CaptureInfo(width: 1, height: 1, fileExtension: "JPG", byteCount: 512_000)
        precondition(file(photo) == "JPEG · 512 KB", file(photo))
        let video = CaptureInfo(width: 1920, height: 1080, fileExtension: "mp4", byteCount: 34_500_000, duration: 83.4)
        precondition(file(video) == "MP4 · 1:23 · 34.5 MB", file(video))
        for (seconds, expected) in [(0.0, "0:00"), (0.6, "0:01"), (59.4, "0:59"), (59.6, "1:00"), (600, "10:00"),
                                    (3599, "59:59"), (3600, "1:00:00"), (36_061, "10:01:01"), (-3, "0:00"), (.infinity, "0:00")] {
            precondition(CaptureInfo.clock(seconds) == expected, "\(seconds) s reads \(CaptureInfo.clock(seconds))")
        }
        print("CaptureInfoCheck: size, format, file size, and duration")
    }
}
