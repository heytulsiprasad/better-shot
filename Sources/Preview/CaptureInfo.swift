import Foundation

/// What a card says about its file, such as "2880 × 1800" and "PNG · 1.2 MB". A video also says how long it is.
nonisolated struct CaptureInfo: Equatable, Sendable {
    var width: Int
    var height: Int
    var fileExtension: String
    var byteCount: Int64
    var duration: TimeInterval?

    var dimensions: String { "\(width) × \(height)" }

    func file(locale: Locale = .current) -> String {
        let format = fileExtension.lowercased() == "jpg" ? "JPEG" : fileExtension.uppercased()
        let size = byteCount.formatted(.byteCount(style: .file).locale(locale))
        return [format, duration.map(Self.clock), size].compactMap { $0 }.joined(separator: " · ")
    }

    /// Minutes and seconds, with hours only when there are any.
    static func clock(_ duration: TimeInterval) -> String {
        let seconds = Int(max(0, duration.isFinite ? duration : 0).rounded())
        let clock = String(format: "%d:%02d", seconds / 60 % 60, seconds % 60)
        guard seconds >= 3600 else { return clock }
        return "\(seconds / 3600):" + String(format: "%02d:%02d", seconds / 60 % 60, seconds % 60)
    }
}
