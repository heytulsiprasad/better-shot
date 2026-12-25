// Films for the recording scenario. Nothing in them is real.
//   media make <movie.mov>                 draws a film: 3840 x 2160, 3 s, a sound on both sides, a voice only on the left
//   media sheet <file> <from> <to> <columns> <rows> <picture.png> [x y w h]
//                                          pictures of a film or a GIF between two times in one table, or only a part of each
//   media info <file>                      size, length, number of pictures, and how loud sound and voice are on each side
import AVFoundation
import AppKit
import ImageIO

let args = CommandLine.arguments, file = URL(fileURLWithPath: args[2])
let colors = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int) -> CGColor {
    CGColor(colorSpace: colors, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, 1])!
}

/// A boat that crosses a harbor in three seconds.
func draw(_ time: Double, in context: CGContext, _ size: CGSize) {
    context.scaleBy(x: size.width / 1_920, y: size.height / 1_080)
    let sky = CGGradient(colorsSpace: colors, colors: [color(0xF6C9A0), color(0x7FA8D8)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(sky, start: CGPoint(x: 0, y: 420), end: CGPoint(x: 0, y: 1_080), options: .drawsBeforeStartLocation)
    context.setFillColor(color(0xFFF1D0)); context.fillEllipse(in: CGRect(x: 1_380, y: 620, width: 170, height: 170))
    context.setFillColor(color(0x2F5D7C)); context.fill(CGRect(x: 0, y: 0, width: 1_920, height: 420))
    context.setFillColor(color(0x3B6E8F))
    for row in 0..<7 {
        for wave in 0..<9 {
            context.fill(CGRect(x: Double(wave * 230 + row * 90 % 230) - time * 40, y: Double(40 + row * 52), width: 120, height: 7))
        }
    }
    context.translateBy(x: 180 + time * 380, y: 390 + 8 * sin(time * 3))
    context.setFillColor(color(0x7A3B2E))
    context.addLines(between: [CGPoint(x: 0, y: 60), CGPoint(x: 420, y: 60), CGPoint(x: 350, y: -30), CGPoint(x: 60, y: -30)]); context.fillPath()
    context.setFillColor(color(0xFBF7EF))
    context.addLines(between: [CGPoint(x: 200, y: 80), CGPoint(x: 200, y: 430), CGPoint(x: 400, y: 80)]); context.fillPath()
    context.addLines(between: [CGPoint(x: 185, y: 80), CGPoint(x: 185, y: 360), CGPoint(x: 60, y: 80)]); context.fillPath()
}

func tone(_ frequency: Double, _ sides: [Float], in folder: URL) throws -> URL {
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!, count = 3 * 48_000
    let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
    sound.frameLength = AVAudioFrameCount(count)
    for (side, strength) in sides.enumerated() {
        for frame in 0..<count { sound.floatChannelData![side][frame] = 0.2 * strength * Float(sin(2 * .pi * frequency * Double(frame) / 48_000)) }
    }
    let url = folder.appendingPathComponent("\(Int(frequency)).caf")
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: sound)
    return url
}

func make() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let size = CGSize(width: 3_840, height: 2_160), writer = try AVAssetWriter(outputURL: file, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
    var index = 0
    // Each source hands over one piece, or says that it has no more.
    var sources: [(input: AVAssetWriterInput, add: () -> Bool)] = [(input, {
        guard index < 30 else { return false }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        draw(Double(index) / 10, in: CGContext(
            data: CVPixelBufferGetBaseAddress(buffer!), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!), space: colors,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!, size)
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        defer { index += 1 }
        return adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 10))
    })]
    var readers: [AVAssetReader] = []
    let sound: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
    for url in [try tone(440, [1, 1], in: folder), try tone(1_000, [1, 0], in: folder)] {
        let asset = AVURLAsset(url: url), reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .audio)[0], outputSettings: sound)
        let track = AVAssetWriterInput(mediaType: .audio, outputSettings: sound)
        reader.add(output); reader.startReading(); readers.append(reader)
        sources.append((track, { output.copyNextSampleBuffer().map(track.append) ?? false }))
    }
    for source in sources { source.input.expectsMediaDataInRealTime = false; writer.add(source.input) }
    writer.startWriting(); writer.startSession(atSourceTime: .zero)
    while !sources.isEmpty {
        for index in sources.indices.reversed() where sources[index].input.isReadyForMoreMediaData {
            if !sources[index].add() { sources.remove(at: index).input.markAsFinished() }
        }
        try await Task.sleep(for: .milliseconds(1))
    }
    writer.endSession(atSourceTime: CMTime(value: 3, timescale: 1))
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
}

/// The pictures of a GIF, and when each of them goes.
func pictures() -> (images: [CGImage], ends: [Double]) {
    let source = CGImageSourceCreateWithURL(file as CFURL, nil)!
    var images: [CGImage] = [], ends: [Double] = []
    for index in 0..<CGImageSourceGetCount(source) {
        let details = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let delay = (details?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0
        images.append(CGImageSourceCreateImageAtIndex(source, index, nil)!); ends.append((ends.last ?? 0) + delay)
    }
    return (images, ends)
}

func picture(at time: Double) async throws -> CGImage {
    if file.pathExtension == "gif" {
        let (images, ends) = pictures()
        return images[ends.firstIndex { $0 > time } ?? images.count - 1]
    }
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
    generator.requestedTimeToleranceBefore = .zero
    return try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
}

func sheet() async throws {
    let from = Double(args[3])!, to = Double(args[4])!, columns = Int(args[5])!, rows = Int(args[6])!, count = columns * rows
    let part = args.count > 11 ? args[8...11].map { Double($0)! } : nil
    var images: [CGImage] = []
    for index in 0..<count {
        let image = try await picture(at: count == 1 ? from : from + (to - from) * Double(index) / Double(count - 1))
        images.append(part.flatMap { image.cropping(to: CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3])) } ?? image)
    }
    let scale = min(1, 1_920 / Double(images[0].width * columns))
    let width = Int(Double(images[0].width) * scale), height = Int(Double(images[0].height) * scale)
    let context = CGContext(data: nil, width: width * columns, height: height * rows, bitsPerComponent: 8, bytesPerRow: 0, space: colors,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    for (index, image) in images.enumerated() {
        context.draw(image, in: CGRect(x: index % columns * width, y: (rows - 1 - index / columns) * height, width: width, height: height).insetBy(dx: 1, dy: 1))
    }
    try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[7]))
}

/// How loud the sound and the voice are on the left and on the right, where 1 is as loud as they were made.
func loudness(of track: AVAssetTrack, in asset: AVAsset) throws -> String {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
    reader.add(output); reader.startReading()
    var samples: [Float] = []
    while let buffer = output.copyNextSampleBuffer() {
        try buffer.dataBuffer?.dataBytes().withUnsafeBytes { samples.append(contentsOf: $0.bindMemory(to: Float.self)) }
    }
    guard samples.count >= 192_000 else { return "\(samples.count / 2) frames of sound" }
    return [("sound", 440.0), ("voice", 1_000)].map { name, frequency in
        name + " " + [0, 1].map { side in
            var (sine, cosine) = (0.0, 0.0)
            for frame in 24_000..<72_000 {
                let angle = 2 * Double.pi * frequency * Double(frame) / 48_000, sample = Double(samples[frame * 2 + side])
                sine += sample * sin(angle); cosine += sample * cos(angle)
            }
            return String(format: "%.2f", hypot(sine, cosine) * 2 / 48_000 / 0.2)
        }.joined(separator: " / ")
    }.joined(separator: ", ")
}

func info() async throws {
    let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    if file.pathExtension == "gif" {
        let (images, ends) = pictures()
        print("GIF \(images[0].width) x \(images[0].height), \(String(format: "%.2f", ends.last!)) s, \(images.count) pictures, \(bytes / 1_000) KB")
        return
    }
    let asset = AVURLAsset(url: file), video = try await asset.loadTracks(withMediaType: .video)[0]
    let size = try await video.load(.naturalSize), rate = try await video.load(.nominalFrameRate), length = try await asset.load(.duration).seconds
    print("\(file.pathExtension) \(Int(size.width)) x \(Int(size.height)), \(String(format: "%.2f", length)) s, \(rate) pictures per second, \(bytes / 1_000) KB")
    for (index, track) in try await asset.loadTracks(withMediaType: .audio).enumerated() { print("  track \(index + 1): \(try loudness(of: track, in: asset))") }
}

switch args[1] {
case "make": try await make()
case "sheet": try await sheet()
default: try await info()
}
