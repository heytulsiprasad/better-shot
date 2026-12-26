import AVFoundation
import AppKit
import CoreImage
import ImageIO
import ScreenCaptureKit
import SwiftUI
@testable import BetterShot

/// Recording options, GIF, and pointer and key effects. `ExportIntegration.makeMovie(at:image:)` makes a test movie.
@MainActor
func checkRecordingFeatures(image: CGImage, source: URL, directory: URL) async throws {
    let defaults = UserDefaults.standard
    let domain = ProcessInfo.processInfo.processName
    let settings = defaults.persistentDomain(forName: domain) ?? [:]
    let records = Set(HistoryStore.shared.records.map(\.id))
    let recorder = ScreenRecordingManager.shared
    let presenter = PreviewPanelPresenter.shared
    let (onFinishRecording, onEditVideo) = (recorder.onFinishRecording, presenter.onEditVideo)
    defer {
        closeToasts()
        for record in HistoryStore.shared.records where !records.contains(record.id) { HistoryStore.shared.deleteRecord(record) }
        (recorder.onFinishRecording, presenter.onEditVideo) = (onFinishRecording, onEditVideo)
        defaults.setPersistentDomain(settings, forName: domain)
    }
    let fixture = try await RecordingFixture(image: image, folder: directory.appendingPathComponent("recording"))
    AppPreferences.saveDirectory = fixture.saves.path
    defaults.set(false, forKey: BetterShotPreferences.revealExportInFinderKey)
    AppPreferences.restoreRecordingFeatures()

    let checks: [(String, @MainActor (RecordingFixture) async throws -> Void)] = [
        ("projects of 0.5.9 keep their look, sound, and every stored value", checkEarlierProject),
        ("click marks and shortcut captions look the same in the studio and the film", checkMarks),
        ("volumes, mute, and mono on real samples in the audio export, the film, and the studio", checkSoundLevels),
        ("a still screen, a pause, and the end of a recording", checkStillScreen),
        ("pictures that come faster than the encoder", checkBusyEncoder),
        ("a camera film with pauses, and one on a full disk", checkCameraFilm),
        ("a recording of a still screen on a full disk", checkFullDisk),
        ("clicks and keys around a pause", checkPauseTimes),
        ("microphone meter and mute warning", checkMicrophoneMeter),
        ("GIF pictures, length, edits, updates, and exports", checkGIF),
        ("GIF after a recording, cancel, failure, and the next start", checkGIFConversions),
        ("opened movies: copy, upright conversion, refusals, history, and the original file", checkOpenedMovies),
        ("undo of volume, mute, and looks", checkUndo),
        ("the desktop cover keeps its windows and never comes late", checkDesktopCover),
        ("Return, Escape, and stop before a recording starts", checkStart),
        ("time in the menu bar while recording, paused, turned off, and idle", checkMenuBarTime),
        ("recording feature layouts in light and dark", snapshotRecordingFeatures),
    ]
    for (name, check) in checks {
        let (known, start) = (failures.count, Date())
        do { try await check(fixture) } catch { expect(false, "\(name): \(error)") }
        if failures.count == known { print("PASS \(name) (\(String(format: "%.1f", Date().timeIntervalSince(start))) s)") }
    }
    precondition(failures.isEmpty, "\(failures.count) recording checks failed:\n\(failures.joined(separator: "\n"))")
}

@MainActor private var failures: [String] = []

/// Goes on after a failure, so that one run shows all of them.
@MainActor
private func expect(_ isRight: Bool, _ message: @autoclosure () -> String) {
    guard !isRight else { return }
    failures.append(message())
    print("FAIL \(failures.last!)")
}

/// Why a check cannot go on.
private struct CheckError: Error, CustomStringConvertible {
    let description: String
}

/// Waits until the app has done something.
@MainActor
private func waitFor(_ what: String, within seconds: Double = 15, _ isDone: () -> Bool) async throws {
    for _ in 0..<Int(seconds * 50) where !isDone() { try await Task.sleep(for: .milliseconds(20)) }
    guard isDone() else { throw CheckError(description: "\(what): not after \(seconds) s") }
}

/// Names the step that throws.
@MainActor
private func during<Value>(_ step: String, _ action: @MainActor () async throws -> Value) async throws -> Value {
    do { return try await action() } catch { throw CheckError(description: "\(step): \(error)") }
}

// MARK: - Fixtures

/// A movie of two seconds, 640 x 360, red on the left and blue on the right. A white square moves along its middle.
@MainActor
private struct RecordingFixture {
    let image: CGImage
    let folder: URL
    let movie: URL
    var saves: URL { folder.appendingPathComponent("saved", isDirectory: true) }

    init(image: CGImage, folder: URL) async throws {
        (self.image, self.folder) = (image, folder)
        movie = folder.appendingPathComponent("footage.mov")
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("saved", isDirectory: true), withIntermediateDirectories: true)
        let context = makeContext(640, 360)
        context.draw(image, in: CGRect(x: 0, y: 0, width: 640, height: 360))
        try await ExportIntegration.makeMovie(at: movie, image: context.makeImage()!)
    }

    /// A recording as the recorder leaves it, with the pointer and the keys in a file of their own.
    func session(_ name: String, movie: URL? = nil, input: PointerCaptureFile? = nil) throws -> RecordingSession {
        let session = RecordingSession(
            directoryURL: folder.appendingPathComponent("\(name).\(RecordingSession.directoryExtension)", isDirectory: true))
        try FileManager.default.createDirectory(at: session.directoryURL, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: movie ?? self.movie, to: session.screenURL)
        var manifest = CaptureManifest()
        manifest.duration = 2
        manifest.pixelWidth = 640
        manifest.pixelHeight = 360
        manifest.includesSystemAudio = true
        manifest.includesMicrophone = true
        manifest.pointerSynthesized = true
        manifest.pressEffectsBaked = false
        try session.writeCaptureManifest(manifest)
        if let input { try session.writePointerCapture(input) }
        return session
    }

    /// A pointer that rests on the right side, one click, and one shortcut.
    static let input = PointerCaptureFile(
        travel: [PointerTravelSample(time: 0, x: 0.6, y: 0.7), PointerTravelSample(time: 2, x: 0.6, y: 0.7)],
        presses: [PointerPressEvent(time: 0.5, x: 0.6, y: 0.7, button: 0, phase: .down),
                  PointerPressEvent(time: 0.6, x: 0.6, y: 0.7, button: 0, phase: .up)],
        keystrokes: [RecordingKeystrokeEvent(time: 0.1, modifiers: ["⇧", "⌘"], key: "K")])

    static let plainStyle = RecordingStudioStyle(background: .none, padding: 0, cornerRadius: 0, shadow: 0)
}

private let standardColors = CGColorSpace(name: CGColorSpace.sRGB)!

private func makeContext(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
              space: standardColors, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

/// A gray picture in memory that Core Image can read and draw into.
private func makeBuffer(_ width: Int, _ height: Int, gray: CGFloat) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [
        kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        kCVPixelBufferMetalCompatibilityKey as String: true
    ] as CFDictionary, &buffer)
    CVBufferSetAttachment(buffer!, kCVImageBufferCGColorSpaceKey, standardColors, .shouldPropagate)
    let area = CGRect(x: 0, y: 0, width: width, height: height)
    let color = CIImage(color: CIColor(red: gray, green: gray, blue: gray, colorSpace: standardColors)!).cropped(to: area)
    CIContext().render(color, to: buffer!, bounds: area, colorSpace: standardColors)
    return buffer!
}

private func makePicture(of buffer: CVPixelBuffer) -> CGImage {
    let picture = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: standardColors])
    return CIContext().createCGImage(picture, from: picture.extent, format: .RGBA8, colorSpace: standardColors)!
}

/// The red, green, and blue of a picture, counted from its top left.
private struct Pixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(_ picture: CGImage, width: Int? = nil, height: Int? = nil) {
        let (width, height) = (width ?? picture.width, height ?? picture.height)
        let context = makeContext(width, height)
        context.interpolationQuality = .high
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        bytes = withExtendedLifetime(context) {
            Array(UnsafeRawBufferPointer(start: context.data!, count: width * height * 4))
        }
        (self.width, self.height) = (width, height)
    }

    subscript(x: Int, y: Int) -> [Int] {
        let start = (y * width + x) * 4
        return bytes[start..<start + 3].map(Int.init)
    }

    func isRed(_ x: Int, _ y: Int) -> Bool { self[x, y][0] > 150 && self[x, y][2] < 110 }
    func isBlue(_ x: Int, _ y: Int) -> Bool { self[x, y][2] > 150 && self[x, y][0] < 110 }

    /// One color in a part of the picture: 0 is red, 1 green, and 2 blue.
    func values(of color: Int, x: Range<Int>, y: Range<Int>) -> [Int] {
        y.flatMap { y in x.map { self[$0, y][color] } }
    }

    func mean(of color: Int, x: Range<Int>, y: Range<Int>) -> Int {
        values(of: color, x: x, y: y).reduce(0, +) / (x.count * y.count)
    }

    func largestDifference(from other: Pixels) -> Int {
        zip(bytes, other.bytes).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
    }
}

/// What a viewer gets from a GIF file.
private struct GIFContents {
    let frames: [Pixels]
    /// When each picture goes, in seconds from the start.
    let ends: [Double]
    let loops: Bool
    var duration: Double { ends.last ?? 0 }

    init(_ url: URL) {
        let file = CGImageSourceCreateWithURL(url as CFURL, nil)!
        func details(_ properties: CFDictionary?) -> [CFString: Any] {
            (properties as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any] ?? [:]
        }
        var frames: [Pixels] = [], ends: [Double] = []
        for index in 0..<CGImageSourceGetCount(file) {
            let delay = details(CGImageSourceCopyPropertiesAtIndex(file, index, nil))[kCGImagePropertyGIFUnclampedDelayTime]
            frames.append(Pixels(CGImageSourceCreateImageAtIndex(file, index, nil)!))
            ends.append((ends.last ?? 0) + (delay as! Double))
        }
        (self.frames, self.ends) = (frames, ends)
        loops = details(CGImageSourceCopyProperties(file, nil))[kCGImagePropertyGIFLoopCount] as? Int == 0
    }

    func frame(at time: Double) -> Pixels { frames[ends.firstIndex { $0 > time } ?? frames.count - 1] }
}

@MainActor
private func toast(_ identifier: String = "BetterShot.TransferToast") -> NSWindow? {
    NSApp.windows.first { $0.identifier?.rawValue == identifier && $0.isVisible }
}

@MainActor
private func closeToasts() {
    ToastWindow.shared.dismiss(animated: false)
    while let toast = toast() { toast.orderOut(nil) }
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

// MARK: - Projects of earlier versions

/// `edit.json` as BetterShot 0.5.9 writes it.
private let earlierProject = #"""
{
  "formatVersion": 8, "zoomEnabled": true, "showsClickEffects": true, "showsKeystrokes": true, "showsSubtitles": true,
  "keystrokePlacement": "bottomCenter", "audioExportFormat": "m4a", "exportAspect": "original", "exportAspectMode": "fill",
  "subtitleFontScale": 1, "subtitleVerticalPosition": 0.92, "subtitleWordHighlight": false, "crop": [0.25, 0, 0.5, 1],
  "clips": [
    {"id": "11111111-1111-4111-8111-111111111111", "sourceStart": 0, "sourceEnd": 0.5, "speed": 1},
    {"id": "22222222-2222-4222-8222-222222222222", "sourceStart": 1, "sourceEnd": 2, "speed": 2}
  ],
  "exportSettings": {
    "codec": "H.264", "container": "MP4", "frameRate": "60 fps", "quality": "High", "removeAudio": false,
    "resolution": "1080p", "speed": "Fast"
  },
  "masks": [{
    "id": "33333333-3333-4333-8333-333333333333", "effect": "blur", "amount": 16, "start": 0.5, "end": 1.5,
    "x": 0.4, "y": 0.4, "width": 0.2, "height": 0.2
  }],
  "style": {
    "background": {"solid": {"_0": {
      "id": "custom", "title": "Custom", "red": 0.125, "green": 0.25, "blue": 0.5, "alpha": 1
    }}},
    "padding": 0.0625, "cornerRadius": 0.02, "shadow": 0.5, "cursorScale": 1.7,
    "cameraCenterX": 0.85, "cameraCenterY": 0.8, "cameraIsVisible": false, "cameraRoundness": 0.25, "cameraSize": 0.25,
    "cursor": {
      "appearance": "recorded", "hideWhenIdle": false, "isVisible": true, "pressEffect": true, "rippleEffect": true,
      "smoothMotion": true
    }
  },
  "zoomCues": [{
    "id": "44444444-4444-4444-8444-444444444444", "start": 0.25, "end": 1.5, "zoom": 2, "anchorMode": "pinnedAnchor",
    "pinnedPoint": [0.5, 0.5], "boundsBias": 0.5, "isEnabled": true, "isImplicit": false, "skipsEasing": false
  }]
}
"""#

/// An earlier project keeps its look and its sound, although Settings hold other looks for new recordings.
@MainActor
private func checkEarlierProject(_ fixture: RecordingFixture) async throws {
    func json(_ data: Data) throws -> NSDictionary { try JSONSerialization.jsonObject(with: data) as! NSDictionary }
    let earlier = Data(earlierProject.utf8)
    let document = try CaptureManifest.decoder.decode(RecordingEditDocument.self, from: earlier)
    expect(document.keystrokeLook == nil && document.audioLevels == nil && document.style.value.cursor.pressLook == nil,
           "An earlier project has no looks and no levels of its own")
    let original = try json(earlier), stored = try json(CaptureManifest.encoder.encode(document))
    expect(stored == original, "Storing an earlier project must not add or drop anything, got \(stored)")

    var muted = document
    muted.audioLevels = RecordingAudioLevels(isMicrophoneMuted: true)
    let mutedData = try CaptureManifest.encoder.encode(muted)
    let mutedSettings = try json(mutedData)["exportSettings"] as? NSDictionary
    let reread = try CaptureManifest.decoder.decode(RecordingEditDocument.self, from: mutedData)
    expect(mutedSettings?["removeAudio"] as? Bool == true && reread == muted,
           "An earlier version must not bring a muted voice back, and this one must keep the other track")

    let press = PointerPressLook(size: .large, style: .ripple), caption = KeystrokeCaptionLook(size: .large, style: .light)
    UserDefaults.standard.set(AppPreferences.encoded(press), forKey: AppPreferences.recordingPressLookKey)
    UserDefaults.standard.set(AppPreferences.encoded(caption), forKey: AppPreferences.recordingKeystrokeLookKey)
    defer { AppPreferences.restoreRecordingFeatures() }
    let session = try fixture.session("Earlier")
    try earlier.write(to: session.directoryURL.appendingPathComponent(RecordingSession.editDocumentFileName))
    let model = RecordingStudioModel(url: session.directoryURL)
    await model.load()
    defer { model.teardown() }
    expect(model.loadError == nil && !model.hasUnsavedChanges && model.style.cursor.pressLook == nil
           && model.keystrokeLook == KeystrokeCaptionLook() && model.audioLevels == RecordingAudioLevels(),
           "An earlier project opens unchanged, whatever Settings hold: \(model.loadError ?? "opened")")
    let new = RecordingStudioModel(url: try fixture.session("New").directoryURL)
    await new.load()
    defer { new.teardown() }
    expect(new.style.cursor.pressLook == press && new.keystrokeLook == caption,
           "A new recording starts with the looks from Settings")
}

// MARK: - Marks

/// The studio shows clicks and shortcuts the way the exported film does.
@MainActor
private func checkMarks(_ fixture: RecordingFixture) throws {
    let canvas = CGSize(width: 1_280, height: 720), time = 0.58
    let pointers = PointerTimeline.build(capture: RecordingFixture.input, duration: 2, recordingSizeInPoints: canvas)
    let keys = KeystrokeCaptionTimeline(events: RecordingFixture.input.keystrokes)
    guard let pointer = pointers.frame(at: time), pointer.press != nil, let caption = keys.frame(at: time) else {
        preconditionFailure("The click and the shortcut must be visible at \(time) s")
    }
    let screen = makeBuffer(1_280, 720, gray: 0.8)
    let plain = Pixels(makePicture(of: screen), width: 320, height: 180)
    var rows: [(preview: CGImage, film: CGImage)] = []
    for (press, look) in [
        (PointerPressLook(), KeystrokeCaptionLook()),
        (PointerPressLook(red: 1, green: 0.2, blue: 0.1, size: .large, style: .filled),
         KeystrokeCaptionLook(size: .small, style: .light)),
        (PointerPressLook(red: 0, green: 0.6, blue: 0.2, size: .large, style: .ripple, isAnimated: false),
         KeystrokeCaptionLook(size: .large, style: .outline)),
    ] {
        var style = RecordingFixture.plainStyle
        style.cursor.pressLook = press
        let compositor = StudioFrameCompositor(
            canvasSize: canvas, style: style, viewportTimeline: .identity, pointerTimeline: pointers, showsPressEffects: true,
            keystrokeTimeline: keys, keystrokePlacement: .bottomCenter, subtitleTimeline: nil, includeBubble: false,
            keystrokeLook: look)
        let film = makeBuffer(1_280, 720, gray: 0)
        try compositor.render(screenFrame: screen, cameraFrame: nil, editorTime: time, sourceTime: time, into: film)
        let preview = ImageRenderer(content: ZStack {
            Color(.sRGB, white: 0.8)
            StudioCursorOverlay(
                pointer: pointer, artwork: pointers.artwork(id: pointer.artworkID), state: .identity, cardSize: canvas,
                cursorScale: style.cursorScale, showsClickEffect: true, pressLook: press)
            StudioKeystrokeCaptionView(caption: caption, look: look, placement: .bottomCenter)
        }.frame(width: canvas.width, height: canvas.height))
        rows.append((preview.cgImage!, makePicture(of: film)))

        let (previewPixels, filmPixels) = (Pixels(rows.last!.preview, width: 320, height: 180),
                                           Pixels(rows.last!.film, width: 320, height: 180))
        let difference = previewPixels.largestDifference(from: filmPixels)
        expect(filmPixels.largestDifference(from: plain) > 60, "\(press.style), \(look.style): the film shows no marks")
        expect(difference <= 32, "\(press.style), \(look.style): the studio and the film differ by \(difference)")
        print("\(press.style) click and \(look.style) shortcut: difference \(difference) of 255")
    }
    try snapshot(VStack(spacing: 8) {
        ForEach(rows.indices, id: \.self) { row in
            HStack(spacing: 8) {
                Image(decorative: rows[row].preview, scale: 2)
                Image(decorative: rows[row].film, scale: 2)
            }
        }
    }, scheme: .light, width: 1_304, to: snapshotURL("recording-marks-studio-and-film"), height: 1_112)
}

// MARK: - Sound

/// Real samples through the volumes, the mute buttons, and Mono, in the audio export, the film, and the studio.
@MainActor
private func checkSoundLevels(_ fixture: RecordingFixture) async throws {
    let session = try await fixture.session("Sound", movie: fixture.movieWithSound())
    let tracks = try await AVURLAsset(url: session.screenURL).loadTracks(withMediaType: .audio)
    let sources = await RecordingAudioSource.load(from: tracks, manifest: session.loadCaptureManifest())
    expect(sources == [RecordingAudioSource(role: .systemAudio, channels: 2), RecordingAudioSource(role: .microphone, channels: 2)],
           "The first track is the system sound, the second the voice, got \(sources)")
    let clips = RecordingClipTimeline(segments: [
        RecordingClipSegment(sourceStart: 0, sourceEnd: 0.6), RecordingClipSegment(sourceStart: 1, sourceEnd: 1.6),
    ])
    for (name, levels, expected) in [
        ("as recorded", RecordingAudioLevels(), [1, 1, 1, 0]),
        ("both muted", RecordingAudioLevels(isSystemMuted: true, isMicrophoneMuted: true), [0, 0, 0, 0]),
        ("system 200%, voice 50%", RecordingAudioLevels(systemVolume: 2, microphoneVolume: 0.5), [2, 2, 0.5, 0]),
        ("voice on both sides", RecordingAudioLevels(isMicrophoneMono: true), [1, 1, 0.5, 0.5]),
        ("voice alone, on both sides and louder",
         RecordingAudioLevels(microphoneVolume: 1.5, isSystemMuted: true, isMicrophoneMono: true), [0, 0, 0.75, 0.75]),
    ] as [(String, RecordingAudioLevels, [Double])] {
        let file = try await RecordingAudioExporter().export(.init(
            screenURL: session.screenURL, clipTimeline: clips, replacementURL: nil, format: .wav,
            sources: sources, levels: levels)) { _ in }
        defer { try? FileManager.default.removeItem(at: file) }
        let sound = try await Loudness(of: file)
        expect(zip(sound.levels, expected).allSatisfy { abs($0 - $1) < 0.05 } && abs(sound.duration - 1.2) < 0.03,
               "\(name): \(sound.levels) for \(sound.duration) s instead of \(expected) for 1.2 s")
    }

    let levels = RecordingAudioLevels(systemVolume: 0.5, isMicrophoneMono: true)
    try session.writeEditDocument(RecordingEditDocument(
        style: RecordingFixture.plainStyle, zoomEnabled: false, zoomCues: [], clipTimeline: clips, audioLevels: levels))
    let film = try await RecordingSessionRenderer.ensureDeliverable(for: session)
    let sound = try await Loudness(of: film)
    let picture = try await AVURLAsset(url: film).loadTracks(withMediaType: .video)[0].load(.timeRange).end.seconds
    expect(sound.levels.allSatisfy { abs($0 - 0.5) < 0.1 } && sound.duration < picture + 0.05,
           "The film: \(sound.levels) for \(sound.duration) s beside \(picture) s of pictures")

    let model = RecordingStudioModel(url: try fixture.session("Sound preview", movie: session.screenURL).directoryURL)
    await model.load()
    defer { model.teardown() }
    expect(model.audioSources == sources && model.screenPlayer.currentItem?.audioMix == nil,
           "The studio plays the tracks as they were recorded")
    model.audioLevels = RecordingAudioLevels(isMicrophoneMuted: true, isMicrophoneMono: true)
    let parameters = model.screenPlayer.currentItem?.audioMix?.inputParameters ?? []
    expect(parameters.count == 2 && parameters.allSatisfy { $0.audioTapProcessor == nil },
           "A muted track must not depend on a tap")
    var (start, end, range) = (Float(1), Float(1), CMTimeRange.zero)
    let isSet = parameters.last?.getVolumeRamp(for: .zero, startVolume: &start, endVolume: &end, timeRange: &range) == true
    expect(isSet && start == 0 && end == 0, "The studio plays a muted track without a sound, got \(start) to \(end)")
}

private extension RecordingFixture {
    /// The footage with a tone of 440 Hz on both sides as system sound and one of 1,000 Hz on the left as the voice.
    func movieWithSound() async throws -> URL {
        try await copy(to: "footage with sound.mov", sounds: [
            Self.tone(440, sides: [1, 1], at: folder.appendingPathComponent("system.caf")),
            Self.tone(1_000, sides: [1, 0], at: folder.appendingPathComponent("voice.caf")),
        ])
    }

    /// The footage as a phone that was held upright stores it: lying, with a note for the player to turn it.
    func turnedMovie() async throws -> URL {
        try await copy(to: "turned.mov", turn: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 360, ty: 0))
    }

    private func copy(to name: String, sounds: [URL] = [], turn: CGAffineTransform = .identity) async throws -> URL {
        let result = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: result, fileType: .mov)
        let sound: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        var copies: [(reader: AVAssetReader, output: AVAssetReaderTrackOutput, input: AVAssetWriterInput)] = []
        for (type, url) in [(AVMediaType.video, movie)] + sounds.map({ (AVMediaType.audio, $0) }) {
            let asset = AVURLAsset(url: url), isVideo = type == .video
            let track = try await asset.loadTracks(withMediaType: type)[0]
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: isVideo ? nil : sound)
            let format = isVideo ? try await track.load(.formatDescriptions).first : nil
            let input = AVAssetWriterInput(mediaType: type, outputSettings: isVideo ? nil : sound, sourceFormatHint: format)
            if isVideo { input.transform = turn }
            reader.add(output)
            precondition(reader.startReading())
            writer.add(input)
            copies.append((reader, output, input))
        }
        precondition(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        while !copies.isEmpty {
            for index in copies.indices.reversed() where copies[index].input.isReadyForMoreMediaData {
                if let sample = copies[index].output.copyNextSampleBuffer() {
                    precondition(copies[index].input.append(sample), "\(String(describing: writer.error))")
                } else {
                    copies.remove(at: index).input.markAsFinished()
                }
            }
            try await Task.sleep(for: .milliseconds(1))
        }
        writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
        await writer.finishWriting()
        precondition(writer.status == .completed, "\(String(describing: writer.error))")
        return result
    }

    static func tone(_ frequency: Double, sides: [Float], at url: URL) throws -> URL {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96_000)!
        sound.frameLength = 96_000
        for (side, strength) in sides.enumerated() {
            for frame in 0..<96_000 {
                let angle = 2 * Double.pi * frequency * Double(frame) / 48_000
                sound.floatChannelData![side][frame] = strength * Loudness.recorded * Float(sin(angle))
            }
        }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: sound)
        return url
    }
}

/// How loud the two tones are in a file, where 1 is as loud as they were recorded.
private struct Loudness {
    static let recorded: Float = 0.2
    /// The system sound on the left and on the right, then the voice on the left and on the right.
    let levels: [Double]
    let duration: Double

    init(of url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let track = try await asset.loadTracks(withMediaType: .audio)[0]
        duration = try await track.load(.timeRange).duration.seconds
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        reader.startReading()
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let data = try buffer.dataBuffer?.dataBytes() else { continue }
            data.withUnsafeBytes { samples.append(contentsOf: $0.bindMemory(to: Float.self)) }
        }
        // One second of whole cycles, a little after the start.
        let frames = 2_400..<50_400
        precondition(samples.count >= frames.upperBound * 2, "\(url.lastPathComponent): only \(samples.count / 2) frames of sound")
        levels = [440.0, 1_000].flatMap { frequency in
            [0, 1].map { (side: Int) -> Double in
                var (sine, cosine) = (0.0, 0.0)
                for frame in frames {
                    let angle = 2 * Double.pi * frequency * Double(frame) / 48_000
                    let sample = Double(samples[frame * 2 + side])
                    sine += sample * sin(angle)
                    cosine += sample * cos(angle)
                }
                return hypot(sine, cosine) * 2 / Double(frames.count) / Double(Self.recorded)
            }
        }
    }
}

/// A hundredth of a second of sound.
private func sample(_ kind: AVAudioCommonFormat, _ level: Float, at time: CMTime = .zero) -> CMSampleBuffer {
    let format = AVAudioFormat(commonFormat: kind, sampleRate: 48_000, channels: 1, interleaved: true)!
    let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)!
    sound.frameLength = 480
    for frame in 0..<480 {
        let value = frame / 24 % 2 == 0 ? level : -level  // 1,000 cycles in a second
        sound.floatChannelData?[0][frame] = value
        sound.int16ChannelData?[0][frame] = Int16(value * 32_767)
        sound.int32ChannelData?[0][frame] = Int32(value * 2_000_000_000)
    }
    var timing = CMSampleTimingInfo(
        duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: time, decodeTimeStamp: .invalid)
    var buffer: CMSampleBuffer?
    CMSampleBufferCreate(
        allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
        formatDescription: format.formatDescription, sampleCount: 480, sampleTimingEntryCount: 1,
        sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &buffer)
    CMSampleBufferSetDataBufferFromAudioBufferList(
        buffer!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: sound.audioBufferList)
    CMSampleBufferSetDataReady(buffer!)
    return buffer!
}

/// A picture as ScreenCaptureKit and a camera deliver it.
private func frame(_ picture: CVPixelBuffer, at time: CMTime) throws -> CMSampleBuffer {
    try CMSampleBuffer(imageBuffer: picture, formatDescription: CMVideoFormatDescription(imageBuffer: picture),
        sampleTiming: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid))
}

/// How bright a film is at these seconds.
private func grays(of movie: URL, at seconds: [Double]) async throws -> [Int] {
    let pictures = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
    (pictures.requestedTimeToleranceBefore, pictures.requestedTimeToleranceAfter) = (.zero, .zero)
    var grays: [Int] = []
    for second in seconds {
        grays.append(Pixels(try await pictures.image(at: CMTime(seconds: second, preferredTimescale: 600)).image)[320, 180][0])
    }
    return grays
}

/// How loud each tenth of a second is.
private func loudness(of url: URL) async throws -> [Float] {
    let asset = AVURLAsset(url: url), reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .audio)[0], outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
    ])
    reader.add(output)
    reader.startReading()
    var samples: [Float] = []
    while let buffer = output.copyNextSampleBuffer() {
        let start = Int((buffer.presentationTimeStamp.seconds * 48_000).rounded())
        if start > samples.count { samples += [Float](repeating: 0, count: start - samples.count) }
        try buffer.dataBuffer?.dataBytes().withUnsafeBytes { samples.append(contentsOf: $0.bindMemory(to: Float.self)) }
    }
    return stride(from: 0, to: samples.count - 4_799, by: 4_800).map { start in
        (samples[start..<start + 4_800].reduce(0) { $0 + $1 * $1 } / 4_800).squareRoot()
    }
}

/// ScreenCaptureKit sends one picture of a still screen and then none. The film must still last from start to stop,
/// without the pause, and with what changed during the pause. The sound stops and goes on with it.
@MainActor
private func checkStillScreen(_ fixture: RecordingFixture) async throws {
    let movie = fixture.folder.appendingPathComponent("still.mov"), writer = ScreenRecordingWriter()
    try writer.setupWriter(outputURL: movie, videoWidth: 640, videoHeight: 360, includesSystemAudio: false, includesMicrophone: true)
    func time(_ seconds: Double) -> CMTime { CMTime(seconds: 5_000 + seconds, preferredTimescale: 48_000) }
    func show(gray: CGFloat, at seconds: Double) throws {
        writer.writeVideoSample(try frame(makeBuffer(640, 360, gray: gray), at: time(seconds)))
    }
    func speak(from start: Double, to end: Double, _ level: Float = 0.4) async throws {
        for packet in Int((start * 100).rounded())..<Int((end * 100).rounded()) {
            writer.writeAudioSample(sample(.pcmFormatFloat32, level, at: time(Double(packet) / 100)), kind: .microphone)
            try await Task.sleep(for: .milliseconds(3))  // The encoder refuses sound that comes much faster than speech.
        }
    }
    try show(gray: 0, at: 0)
    try await speak(from: 0, to: 1.8)
    writer.pause(at: time(2))
    try await speak(from: 1.8, to: 2, 0.2)  // The end of the last word arrives after the pause began.
    try show(gray: 0.5, at: 4)
    try await speak(from: 4, to: 5, 0.9)
    writer.resume(at: time(10))
    try await speak(from: 10, to: 12)
    try show(gray: 1, at: 12)
    try await speak(from: 12, to: 13)
    let result = await writer.finishWriting(at: time(14))
    let length = try await AVURLAsset(url: movie).load(.duration).seconds
    expect(result.error == nil && result.fileIsUsable && abs(result.duration - 6) < 0.01 && abs(length - 6) < 0.05,
           "2 s, a pause of 8 s, and 4 s make a film of 6 s, got \(result) and \(length) s")
    let grays = try await grays(of: movie, at: [1, 3, 5])
    expect(grays[0] < 40 && (90...170).contains(grays[1]) && grays[2] > 215,
           "The film shows each picture until the next one, also the one from the pause, got \(grays)")
    let loud = try await loudness(of: movie)
    func isLevel(_ level: Float, _ tenths: Range<Int>) -> Bool { tenths.allSatisfy { $0 < loud.count && abs(loud[$0] - level) < 0.08 } }
    expect(isLevel(0.4, 1..<17) && isLevel(0.2, 18..<19) && isLevel(0.4, 21..<49) && loud.dropFirst(51).allSatisfy { $0 < 0.05 },
           "All words from before the pause, none from it, and the next ones in their place, got \(loud)")
}

/// Under load, the encoder refuses pictures. When nothing moves after that, the last one must still come into the film.
/// And a film that ends in a pause goes on to that pause, because the sound does.
@MainActor
private func checkBusyEncoder(_ fixture: RecordingFixture) async throws {
    let (black, white) = (makeBuffer(1920, 1080, gray: 0), makeBuffer(1920, 1080, gray: 1))
    for endsInPause in [false, true] {
        let movie = fixture.folder.appendingPathComponent("busy.mov"), writer = ScreenRecordingWriter(), start = ScreenRecordingWriter.now
        try writer.setupWriter(outputURL: movie, videoWidth: 1920, videoHeight: 1080, includesSystemAudio: false, includesMicrophone: false)
        func time(_ seconds: Double) -> CMTime { start + CMTime(seconds: seconds, preferredTimescale: 600) }
        for picture in 0..<240 { writer.writeVideoSample(try frame(black, at: time(Double(picture) / 60))) }
        writer.writeVideoSample(try frame(white, at: time(4)))
        if endsInPause { writer.pause(at: time(5)) }
        var idle: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: nil,
            sampleCount: 0, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &idle)
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(100))
            writer.writeVideoSample(idle!)
        }
        let result = await writer.finishWriting(at: time(8)), length = try await AVURLAsset(url: movie).load(.duration).seconds
        expect(result.error == nil && abs(result.duration - (endsInPause ? 5 : 8)) < 0.01 && abs(length - result.duration) < 0.05,
               "The film goes on to its end, or to the pause, got \(result) and \(length) s")
        if !endsInPause {
            let end = try await grays(of: movie, at: [7])
            expect(end[0] > 215, "The film shows the last picture, got \(end)")
        }
    }
}

/// The camera film loses the same time as the screen film. A pause begins and ends between two frames, or on a frame, and
/// one that comes before the first frame is not part of its delay. On a full disk, the first seconds stay.
@MainActor
private func checkCameraFilm(_ fixture: RecordingFixture) async throws {
    func time(_ seconds: Double) -> CMTime { CMTime(seconds: 5_000 + seconds, preferredTimescale: 600) }
    let movie = fixture.folder.appendingPathComponent("camera.mov"), writer = CameraMovieWriter()
    try writer.setup(outputURL: movie, width: 640, height: 360)
    for part in 0..<4 {
        let start = Double(part) * 3, picture = makeBuffer(640, 360, gray: CGFloat(part) / 3)
        writer.pause(at: time(start - 2))
        writer.resume(at: time(start))
        for tenth in 0...(part == 1 ? 10 : 7) {
            writer.writeVideoSample(try frame(picture, at: time(start + Double(tenth) / 10)))
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    guard let result = await writer.finish() else { return expect(false, "Pauses must not end the camera film") }
    let length = try await AVURLAsset(url: movie).load(.duration).seconds, grays = try await grays(of: movie, at: [0.5, 1.5, 2.5, 3.5])
    expect(abs(length - 3.75) < 0.1 && grays[0] < 40 && (60...125).contains(grays[1]) && (130...200).contains(grays[2]) && grays[3] > 215,
           "Three pauses of 2 s leave parts of 1 s, got \(length) s with \(grays)")
    expect(result.firstFrameUptime == 4_998, "The pause before the first frame is no delay, got \(result.firstFrameUptime)")

    let makeRoom = limitFiles(to: 4_000_000)
    defer { makeRoom() }
    let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!, context = CIContext()
    try writer.setup(outputURL: movie, width: 640, height: 360)
    for picture in 0..<240 {
        let buffer = makeBuffer(640, 360, gray: 0)
        context.render(noise.transformed(by: CGAffineTransform(translationX: CGFloat(-7 * picture), y: 0)), to: buffer)
        writer.writeVideoSample(try frame(buffer, at: time(Double(picture) / 30)))
        try await Task.sleep(for: .milliseconds(10))
    }
    let rest = await writer.finish(), seconds = try await AVURLAsset(url: movie).load(.duration).seconds
    expect(rest != nil && seconds > 1 && seconds < 7, "What was written before the disk was full stays, got \(String(describing: rest)) and \(seconds) s")
}

/// No file of this process can grow beyond this, as on a full disk, until somebody makes room.
private func limitFiles(to bytes: rlim_t) -> () -> Void {
    var limit = rlimit()
    getrlimit(RLIMIT_FSIZE, &limit)
    var full = limit
    full.rlim_cur = bytes
    signal(SIGXFSZ, SIG_IGN)
    setrlimit(RLIMIT_FSIZE, &full)
    return { setrlimit(RLIMIT_FSIZE, &limit) }
}

/// A screen that stays the same gives one picture and then none. When the disk becomes full later, the sound up to there stays.
@MainActor
private func checkFullDisk(_ fixture: RecordingFixture) async throws {
    let movie = fixture.folder.appendingPathComponent("full.mov"), writer = ScreenRecordingWriter()
    try writer.setupWriter(outputURL: movie, videoWidth: 640, videoHeight: 360, includesSystemAudio: true, includesMicrophone: true)
    func time(_ seconds: Double) -> CMTime { CMTime(seconds: 5_000 + seconds, preferredTimescale: 48_000) }
    let makeRoom = limitFiles(to: 250_000)
    defer { makeRoom() }
    writer.writeVideoSample(try frame(makeBuffer(640, 360, gray: 0.5), at: time(0)))
    for packet in 0..<1_500 {
        for kind in [ScreenRecordingAudioKind.system, .microphone] {
            writer.writeAudioSample(sample(.pcmFormatFloat32, 0.4, at: time(Double(packet) / 100)), kind: kind)
        }
        try await Task.sleep(for: .milliseconds(3))
    }
    let result = await writer.finishWriting(at: time(15)), length = try await AVURLAsset(url: movie).load(.duration).seconds
    expect(result.error != nil && result.fileIsUsable && length > 2 && length < 14 && result.duration == length,
           "What was written before the disk was full stays, got \(result) and \(length) s")
}

/// The film leaves pauses out, so clicks and keys after them move forward. It knows no time before its first picture.
@MainActor
private func checkPauseTimes(_ fixture: RecordingFixture) {
    let pauses = [RecordingPause(start: 101, end: 105), RecordingPause(start: 110, end: 120)]
    let times = [102, 103, 106, 109, 112, 121, 124, 130].map { pauses.filmTime(at: $0, sessionStartUptime: 103, duration: 8.6) }
    expect(times == [nil, 0, 1, 4, 5, 6, 8.6, nil], "The first picture came at 103, in a pause until 105, got \(times)")
}

/// The meter follows what the microphone delivers, and says when that is nothing.
@MainActor
private func checkMicrophoneMeter(_ fixture: RecordingFixture) async throws {
    let loud = sample(.pcmFormatFloat32, 0.5), silent = sample(.pcmFormatFloat32, 0)
    let peaks = [loud, sample(.pcmFormatInt16, 0.25), silent, sample(.pcmFormatInt32, 0.5)].map(MicrophoneLevelReader.peak)
    expect(abs(peaks[0]! - 0.5) < 0.001 && abs(peaks[1]! - 0.25) < 0.001 && peaks[2] == 0 && peaks[3] == nil,
           "The loudest sample of each format, and nil for one that is not known, got \(peaks)")

    UserDefaults.standard.set("check", forKey: BetterShotPreferences.recordingMicrophoneDeviceIDKey)
    defer { UserDefaults.standard.removeObject(forKey: BetterShotPreferences.recordingMicrophoneDeviceIDKey) }
    let meter = MicrophoneMeter.shared, reader = MicrophoneLevelReader()
    let recorder = ScreenRecordingManager.shared
    (recorder.state, recorder.elapsedTime) = (.recording, 65)
    defer {
        meter.stop()
        (recorder.state, recorder.elapsedTime) = (.idle, 0)
    }
    func hear(_ sample: CMSampleBuffer, _ what: String, until isDone: () -> Bool) async throws {
        for _ in 0..<120 where !isDone() {
            reader.read(sample)
            try await Task.sleep(for: .milliseconds(80))
        }
        expect(isDone(), "\(what): level \(meter.activity?.level ?? -1), muted \(meter.isMuted)")
    }
    meter.follow(reader, of: "")
    try await hear(loud, "A voice fills the meter") { (meter.activity?.level ?? 0) > 0.5 && !meter.isMuted }
    try snapshotMeter("voice")
    try await hear(silent, "Zeros for some seconds mean a muted microphone") { meter.isMuted }
    try snapshotMeter("muted")
    try await hear(loud, "A voice takes the warning away") { !meter.isMuted }
    meter.stop()
    expect(meter.activity == nil && !meter.isMuted, "The meter goes with the microphone")
}

@MainActor
private func snapshotMeter(_ state: String) throws {
    for (scheme, name) in [(ColorScheme.light, "light"), (.dark, "dark")] {
        try snapshot(RecordingOptionsView(), scheme: scheme, width: 680,
                     to: snapshotURL("recording-options-\(state)-\(name)"), height: 270)
        try snapshot(RecordingSessionControls().studioGlass(cornerRadius: BarMetrics.cornerRadius, opacity: 0.78),
                     scheme: scheme, width: 560, to: snapshotURL("recording-bar-\(state)-\(name)"), height: 64)
    }
}

// MARK: - GIF

/// A GIF has every edit, the right length, and a file of its own beside the video.
@MainActor
private func checkGIF(_ fixture: RecordingFixture) async throws {
    let session = try fixture.session("Animation", input: RecordingFixture.input)
    let clips = RecordingClipTimeline(segments: [
        RecordingClipSegment(sourceStart: 0, sourceEnd: 0.5), RecordingClipSegment(sourceStart: 1, sourceEnd: 2),
    ])
    try session.writeEditDocument(RecordingEditDocument(
        style: RecordingFixture.plainStyle, zoomEnabled: false, zoomCues: [], clipTimeline: clips,
        crop: CGRect(x: 0.25, y: 0, width: 0.5, height: 1)))
    let footage = try Data(contentsOf: session.screenURL)
    let small = RecordingGIFSettings(frameRate: 10, width: 160)
    let gif = try await RecordingSessionRenderer.makeGIF(for: session, settings: small) { _ in }
    let contents = GIFContents(gif)
    expect(contents.frames.allSatisfy { $0.width == 160 && $0.height == 180 } && (6...15).contains(contents.frames.count)
           && abs(contents.duration - 1.5) < 0.001 && contents.loops,
           "\(contents.frames.count) pictures, \(contents.duration) s, loops \(contents.loops)")
    let (early, late) = (contents.frame(at: 0.35), contents.frame(at: 1.45))
    expect(early.isRed(40, 20) && early.isBlue(120, 20) && late.isRed(40, 20) && late.isBlue(120, 20),
           "The crop cuts a quarter off each side, got \(early[40, 20]) and \(early[120, 20])")
    let caption = (x: 62..<78, y: 155..<168)
    let captioned = early.mean(of: 0, x: caption.x, y: caption.y), uncaptioned = late.mean(of: 0, x: caption.x, y: caption.y)
    expect(captioned < 160 && uncaptioned > 180, "The shortcut shows for its time, got \(captioned) and \(uncaptioned)")
    let pointer = late.values(of: 2, x: 108..<124, y: 122..<146).min()!
    expect(pointer < 100, "The pointer is drawn into the GIF, got \(pointer)")
    let untouched = try Data(contentsOf: session.screenURL)
    expect(untouched == footage, "The footage stays as it was recorded")
    expect(CaptureKind.resolved(for: gif) == .recording && HistoryStore.decodeThumbnail(.init(url: gif, kind: .recording)) != nil
           && session.deliverableURL == gif && !RecordingDeliverable.needsRender(for: gif),
           "A recording that was made as a GIF is that GIF")
    let saved = try await RecordingDeliverable.saveToDefaultLocation(for: gif)
    expect(saved.pathExtension == "gif" && session.loadProjectMetadata()?.gifExportPath == saved.path
           && session.loadProjectMetadata()?.exportPath == nil, "A saved GIF does not stand in for a saved video")

    let model = RecordingStudioModel(url: session.directoryURL)
    await model.load()
    defer { model.teardown() }
    expect(session.deliverableURL == gif, "Opening the studio keeps the GIF")
    model.keystrokeLook = KeystrokeCaptionLook(size: .large, style: .light)
    model.flushDraft()
    expect(session.freshGIFURL == nil && !exists(gif) && session.deliverableURL == session.screenURL,
           "An edit makes the GIF old")
    let again = try await RecordingDeliverable.resolve(for: gif)
    expect(again == gif && session.deliverableURL == gif && GIFContents(gif).frames[0].width == 160,
           "The card makes the GIF again with the options it had")
    model.saveProject()
    await model.waitForExport()
    guard case .finished(let updated) = model.exportState else { preconditionFailure("Save: \(model.exportState)") }
    let light = GIFContents(saved).frame(at: 0.35).mean(of: 1, x: caption.x, y: caption.y)
    let dark = early.mean(of: 1, x: caption.x, y: caption.y)
    expect(updated.path == saved.path && light > dark + 50, "Save updates the GIF in the save folder, got \(light) after \(dark)")
    model.export(gif: RecordingGIFSettings(frameRate: 10, width: 0, loops: false))
    await model.waitForExport()
    guard case .finished(let exported) = model.exportState else { preconditionFailure("Export: \(model.exportState)") }
    let large = GIFContents(exported)
    expect(exported.pathExtension == "gif" && exported.path != saved.path && large.frames[0].width == 320 && !large.loops
           && session.loadProjectMetadata()?.gifExportPath == saved.path, "Export writes a new GIF")

    let unopened = try fixture.session("Unopened")
    _ = try await RecordingSessionRenderer.makeGIF(for: unopened, settings: small) { _ in }
    let first = RecordingStudioModel(url: unopened.directoryURL)
    await first.load()
    defer { first.teardown() }
    first.saveProject()
    expect(unopened.freshGIFURL != nil, "Saving a project without a change keeps its GIF")
    first.zoomEnabled.toggle()
    first.flushDraft()
    expect(unopened.freshGIFURL == nil, "The first change makes the GIF old")

    // One exporter draws both, so a picture must take about the same time.
    let timed = try fixture.session("Timed", input: RecordingFixture.input)
    func milliseconds(for pictures: Double, _ export: () async throws -> URL) async throws -> Int {
        let start = Date()
        _ = try await export()
        return Int(Date().timeIntervalSince(start) * 1_000 / pictures)
    }
    let gifTime = try await milliseconds(for: 50) {
        try await RecordingSessionRenderer.makeGIF(for: timed, settings: RecordingGIFSettings(frameRate: 25, width: 0)) { _ in }
    }
    let filmTime = try await milliseconds(for: 120) { try await RecordingSessionRenderer.ensureDeliverable(for: timed) }
    print("One picture of 640 x 360 takes \(gifTime) ms in a GIF and \(filmTime) ms in a film")

    let still = fixture.folder.appendingPathComponent("still.gif")
    let writer = try RecordingGIFWriter(url: still, width: 16, height: 16, loops: false)
    try writer.append(makeBuffer(16, 16, gray: 0.5), until: 655.35)
    try writer.finish(at: 655.37)
    let length = GIFContents(still).duration
    expect(abs(length - 655.37) < 0.001, "A still screen lasts longer than one picture can, got \(length) s")
}

/// Making the GIF after a recording: done, canceled, failed, and left over from the last run.
@MainActor
private func checkGIFConversions(_ fixture: RecordingFixture) async throws {
    func converted(_ session: RecordingSession) async -> URL? {
        await withCheckedContinuation { continuation in
            RecordingGIFConversion.start(session, on: nil) { continuation.resume(returning: $0) }
        }
    }
    AppPreferences.recordingGIF = RecordingGIFSettings(frameRate: 10, width: 160)
    let done = try fixture.session("Converted")
    done.updateProjectMetadata { $0.awaitsGIF = true }
    let gif = await converted(done)
    expect(gif == done.gifURL && done.deliverableURL == gif && done.loadProjectMetadata()?.awaitsGIF == nil && toast() == nil,
           "The GIF is handed over and its card goes, got \(String(describing: gif))")

    AppPreferences.recordingGIF = RecordingGIFSettings(frameRate: 25, width: 0)
    let canceled = try fixture.session("Canceled")
    let conversion = Task { await converted(canceled) }
    try await waitFor("The card shows the progress") { toast() != nil }
    (toast()?.contentView as? NSHostingView<TransferStatusCard>)?.rootView.onCancel()
    let nothing = await conversion.value
    expect(nothing == nil && !exists(canceled.gifURL) && exists(canceled.screenURL) && toast() == nil,
           "Cancel hands over no file and keeps the recording")

    let broken = try fixture.session("Broken")
    try Data("no movie".utf8).write(to: broken.screenURL)
    let none = await converted(broken)
    expect(none == nil && !exists(broken.gifURL) && exists(broken.screenURL) && toast() != nil,
           "A failure hands over no file, keeps the recording, and stays on the screen")
    closeToasts()

    var finished: [RecordingSession] = []
    ScreenRecordingManager.shared.onFinishRecording = { session, _, output in
        if output == .gif { finished.append(session) }
    }
    done.updateProjectMetadata { $0.awaitsGIF = true }
    for _ in 1...2 { RecordingRecoveryCoordinator.finishGIFs(of: [done, canceled]) }
    expect(finished == [done] && done.loadProjectMetadata()?.awaitsGIF == nil,
           "A GIF that was not finished at quit is made once at the next start, got \(finished.count)")
}

// MARK: - Opened movies

/// A movie from elsewhere becomes a project. Its file and the captures in the history stay as they are.
@MainActor
private func checkOpenedMovies(_ fixture: RecordingFixture) async throws {
    let folder = fixture.folder
    let mp4 = folder.appendingPathComponent("Holiday.v2.mp4")
    try await during("Making the MP4") { try await VideoFileActions.save(from: fixture.movie, to: mp4) }
    let original = try Data(contentsOf: mp4)
    let plain = try await during("Opening the MP4") { try await RecordingImport.importMovie(at: mp4) }
    defer { RecordingSessionStore.deleteSession(plain) }
    let (manifest, metadata) = (plain.loadCaptureManifest(), plain.loadProjectMetadata())
    expect(manifest?.pixelWidth == 640 && manifest?.pixelHeight == 360 && abs((manifest?.duration ?? 0) - 2) < 0.1
           && metadata?.displayName == "Holiday.v2" && metadata?.fileName == "Holiday.v2.mp4",
           "An opened movie keeps its size, length, and name")

    let turned = try await during("Making the turned movie") { try await fixture.turnedMovie() }
    let upright = try await during("Opening the turned movie") { try await RecordingImport.importMovie(at: turned) }
    defer { RecordingSessionStore.deleteSession(upright) }
    let frame = Pixels(try await AVAssetImageGenerator(asset: AVURLAsset(url: upright.screenURL)).image(at: .zero).image)
    expect(upright.loadCaptureManifest()?.pixelHeight == 640 && frame.width == 360 && frame.height == 640
           && frame.isRed(40, 100) && frame.isBlue(40, 540),
           "A movie from a phone stands upright, got \(frame.width) x \(frame.height), \(frame[40, 100]), \(frame[40, 540])")

    let sessions = Set(RecordingSessionStore.allSessions().map(\.directoryURL))
    let text = folder.appendingPathComponent("text.mov"), empty = folder.appendingPathComponent("empty.mp4")
    let short = folder.appendingPathComponent("short.mov")
    try Data("no movie".utf8).write(to: text)
    try Data().write(to: empty)
    try await ExportIntegration.makeMovie(at: short, image: makeContext(64, 64).makeImage()!, duration: 0.1)
    for (url, expected) in [
        (text, RecordingImportError.unreadable), (empty, .unreadable), (short, .tooShort),
        (folder.appendingPathComponent("voice.caf"), .noVideo),
    ] {
        do {
            _ = try await RecordingImport.importMovie(at: url)
            expect(false, "\(url.lastPathComponent) must be refused")
        } catch {
            expect(error as? RecordingImportError == expected, "\(url.lastPathComponent): \(error)")
        }
    }
    expect(Set(RecordingSessionStore.allSessions().map(\.directoryURL)) == sessions, "A refused movie leaves no package")

    let oldest = try fixture.session("Oldest")
    HistoryStore.shared.referenceCapture(at: oldest.screenURL, kind: .recording)
    AppPreferences.historyRetentionLimit = HistoryStore.shared.records.count
    let captures = HistoryStore.shared.records.map(\.id)
    var opened: URL?
    PreviewPanelPresenter.shared.onEditVideo = {
        opened = $0
        // A studio that comes up keeps the app busy.
        DispatchQueue.main.async { Thread.sleep(forTimeInterval: 0.7) }
    }
    RecordingImport.open(mp4)
    try await waitFor("The studio opens the movie") { opened != nil }
    guard let session = RecordingDeliverable.session(for: opened!) else { preconditionFailure("The studio needs a package") }
    defer { RecordingProjectStore.shared.delete(session) }
    expect(HistoryStore.shared.records.map(\.id) == captures, "An opened movie pushes no capture out of a full history")
    // By name, because the list has the real path of the temporary folder.
    let projects = RecordingProjectStore.shared.projects.map(\.session.directoryURL.lastPathComponent)
    expect(projects.contains(session.directoryURL.lastPathComponent), "An opened movie is listed with the projects, got \(projects)")
    try await Task.sleep(for: .seconds(1))
    expect(toast() == nil, "The card must not come when the movie is already open")

    opened = nil
    RecordingImport.open(text)
    try await waitFor("A refused movie says why") { toast("BetterShot.Toast") != nil }
    expect(opened == nil, "A refused movie opens nothing")
    closeToasts()
    let kept = try Data(contentsOf: mp4)
    expect(kept == original, "The chosen file is only read")
}

// MARK: - Studio, screen, and start

@MainActor
private func checkUndo(_ fixture: RecordingFixture) async throws {
    let model = RecordingStudioModel(url: try fixture.session("Undo").directoryURL)
    await model.load()
    defer { model.teardown() }
    // Everything that changes before the app is done with an event is one undo step.
    func step(_ action: () -> Void) async throws {
        action()
        try await waitFor("The undo step ends") {
            NSApp.postEvent(NSEvent.otherEvent(
                with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
            return model.editUndoManager.groupingLevel == 0
        }
    }
    model.sliderEditingChanged(true)
    for volume in [1.1, 1.4, 1.8] {
        try await step { model.change(\.audioLevels.systemVolume, to: volume, actionName: "Change Sound") }
    }
    model.sliderEditingChanged(false)
    try await step { model.change(\.audioLevels.isMicrophoneMuted, to: true, actionName: "Change Sound") }
    try await step { model.change(\.keystrokeLook.style, to: .light, actionName: "Change Shortcut Look") }
    try await step { model.change(\.style.cursor.pressLook, to: PointerPressLook(style: .filled), actionName: "Change Click Look") }
    try await step { model.undo() }
    expect(model.style.cursor.pressLook == nil && model.keystrokeLook.style == .light, "Undo brings the click look back")
    try await step { model.undo() }
    expect(model.keystrokeLook == KeystrokeCaptionLook() && model.audioLevels.isMicrophoneMuted, "Undo brings the shortcut look back")
    try await step { model.undo() }
    expect(!model.audioLevels.isMicrophoneMuted && model.audioLevels.systemVolume == 1.8, "Undo ends the mute alone")
    try await step { model.undo() }
    expect(model.audioLevels == RecordingAudioLevels(), "One drag of a slider is one step, got \(model.audioLevels)")
    try await step { model.redo() }
    expect(model.audioLevels.systemVolume == 1.8, "Redo repeats the whole drag")
}

/// A running recording knows the windows of the cover by their number, so they must not change under it.
@MainActor
private func checkDesktopCover(_ fixture: RecordingFixture) async throws {
    let cover = DesktopCover.shared
    var changes = 0
    cover.onChange = { changes += 1 }
    defer { cover.onChange = nil }
    await cover.show(for: .recording)
    let windows = cover.windowIDs
    expect(windows.count == NSScreen.screens.count && changes == 1, "One cover for each display, got \(windows)")
    NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
    try await Task.sleep(for: .milliseconds(50))
    await cover.show(for: .user)
    expect(cover.windowIDs == windows && changes == 1, "A display that stays keeps its cover")
    cover.hide(for: .user)
    expect(cover.windowIDs == windows, "The cover stays until the last one is done")
    cover.hide(for: .recording)
    expect(cover.windowIDs.isEmpty, "The cover goes with the last one")

    let late = Task { await cover.show(for: .recording) }
    try await Task.sleep(for: .milliseconds(5))
    cover.hide(for: .recording)
    await late.value
    expect(cover.windowIDs.isEmpty && !cover.isShown(for: .recording), "A cover that is ready too late is not shown")
}

/// Return opens the recording options, and a recording that counts down can be called off.
@MainActor
private func checkStart(_ fixture: RecordingFixture) async throws {
    let bar = RecordingBarPresenter.shared
    bar.showPicker(activate: false)
    // Once only: with the options open, Return starts a real recording.
    bar.returnPressed()
    expect(bar.isVisible && bar.showsRecordingOptions, "Return opens the recording options")
    bar.dismiss()
    expect(!bar.isVisible, "Escape closes the bar")

    guard let display = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true).displays.first else {
        print("SKIP calling off a countdown: this Mac does not let the program see its screen")
        return
    }
    UserDefaults.standard.set(3, forKey: BetterShotPreferences.recordingStartDelaySecondsKey)
    defer { UserDefaults.standard.removeObject(forKey: BetterShotPreferences.recordingStartDelaySecondsKey) }
    let source = ScreenRecordingSource(kind: .fullscreen(display))
    RecordingCaptureEntry.start(source, output: .video, countdownOn: display.displayID)
    try await Task.sleep(for: .milliseconds(300))
    NSApp.postEvent(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
        context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!, atStart: false)
    try await Task.sleep(for: .milliseconds(300))
    let wasPending = RecordingCaptureEntry.cancelStart()
    expect(!wasPending, "Escape must call off the countdown")
    RecordingCaptureEntry.start(source, output: .video, countdownOn: display.displayID)
    try await Task.sleep(for: .milliseconds(300))
    let isCanceled = RecordingCaptureEntry.cancelStart(), isCanceledTwice = RecordingCaptureEntry.cancelStart()
    try await Task.sleep(for: .seconds(3.5))
    expect(isCanceled && !isCanceledTwice && ScreenRecordingManager.shared.state == .idle,
           "A countdown that was called off must not record")
}

@MainActor
private func checkMenuBarTime(_ fixture: RecordingFixture) async throws {
    let (menuBar, recorder) = (MenuBarPopoverController.shared, ScreenRecordingManager.shared)
    menuBar.setVisible(true)
    defer {
        (recorder.state, recorder.elapsedTime) = (.idle, 0)
        menuBar.setVisible(false)
    }
    func shown(_ state: ScreenRecordingState, _ elapsed: TimeInterval) async throws -> (String, Bool) {
        (recorder.state, recorder.elapsedTime) = (state, elapsed)
        try await Task.sleep(for: .milliseconds(200))
        let button = menuBar.statusItem!.button!
        return (button.title, button.appearsDisabled)
    }
    let running = try await shown(.recording, 65), paused = try await shown(.paused, 66)
    UserDefaults.standard.set(false, forKey: AppPreferences.showRecordingTimeInMenuBarKey)
    let off = try await shown(.recording, 67)
    UserDefaults.standard.removeObject(forKey: AppPreferences.showRecordingTimeInMenuBarKey)
    let idle = try await shown(.idle, 0)
    expect(running == ("01:05", false) && paused == ("01:06", true) && off == ("", false) && idle == ("", false),
           "The time in the menu bar: \(running), \(paused), \(off), \(idle)")
}

// MARK: - Snapshots

@MainActor
private func snapshotRecordingFeatures(_ fixture: RecordingFixture) async throws {
    AppPreferences.restoreRecordingFeatures()
    let recorder = ScreenRecordingManager.shared
    defer { (recorder.state, recorder.elapsedTime) = (.idle, 0) }
    let footage = fixture.folder.appendingPathComponent("footage with sound.mov")
    let model = RecordingStudioModel(
        url: try fixture.session("Studio", movie: footage, input: RecordingFixture.input).directoryURL)
    await model.load()
    defer { model.teardown() }
    model.audioLevels = RecordingAudioLevels(systemVolume: 1.5, isMicrophoneMuted: true, isMicrophoneMono: true)
    model.style.cursor.pressLook = PointerPressLook(red: 1, green: 0.4, blue: 0, size: .large, style: .ripple)
    model.keystrokeLook = KeystrokeCaptionLook(size: .large, style: .light)
    let full = VideoCompressionSettings()
    for (scheme, name) in [(ColorScheme.light, "light"), (.dark, "dark")] {
        func save(_ view: some View, _ title: String, _ width: CGFloat, _ height: CGFloat) throws {
            try snapshot(view, scheme: scheme, width: width, to: snapshotURL("recording-\(title)-\(name)"), height: height)
        }
        try save(RecordingExportOptionsPopover(
            initialSettings: full, canvasSize: CGSize(width: 3_840, height: 2_160), duration: 20, onConfirm: { _ in }),
                 "export-video", 312, 640)
        try save(RecordingExportOptionsPopover(
            initialSettings: full, format: .gif, canvasSize: CGSize(width: 3_840, height: 2_160), duration: 20, onConfirm: { _ in }),
                 "export-gif", 312, 420)
        try save(RecordingExportOptionsPopover(
            initialSettings: full, format: .gif, canvasSize: CGSize(width: 3_840, height: 2_160), duration: 95, onConfirm: { _ in }),
                 "export-gif-long", 312, 480)
        for width: CGFloat in [260, 340] {
            for (tab, height) in [(StudioInspectorTab.background, CGFloat(1_100)), (.cursor, 900), (.effects, 1_000)] {
                try save(StudioInspector(model: model, initialTab: tab), "studio-\(tab.rawValue)-\(Int(width))", width, height)
            }
        }
        AppPreferences.recordingOutput = .gif
        try save(RecordingOptionsView(), "options-gif", 680, 250)
        AppPreferences.recordingOutput = .video
        for (state, title) in [(ScreenRecordingState.recording, "running"), (.paused, "paused")] {
            (recorder.state, recorder.elapsedTime) = (state, 65)
            try save(MenuBarContentView(dismissPopover: {}), "menu-\(title)", 296, 640)
        }
        recorder.state = .idle
        try save(MenuBarContentView(dismissPopover: {}), "menu-idle", 296, 640)
        try save(SettingsPage { RecordingFeatureSettings() }, "feature-settings", 620, 1_250)
        try save(TransferStatusCard(status: .working(stage: TransferStage(label: "Making the GIF", icon: "film.stack"), progress: 0.42)),
                 "gif-progress", 360, 112)
        try save(TransferStatusCard(status: .failed(
            headline: "Couldn’t make the GIF", message: "The video was kept. Try again.", canRetry: true)), "gif-failed", 360, 112)
        for isDark in [false, true] {
            try save(ZStack {
                Image(decorative: fixture.image, scale: 3)
                Image(nsImage: areaHighlight(isDark: isDark, scheme: scheme))
            }, isDark ? "area-darkened" : "area-marked", 640, 360)
        }
    }
    AppPreferences.restoreRecordingFeatures()
}

/// What lies over the screen while an area is recorded.
@MainActor
private func areaHighlight(isDark: Bool, scheme: ColorScheme) -> NSImage {
    let view = RecordingAreaHighlightView(
        frame: NSRect(x: 0, y: 0, width: 640, height: 360), highlightRect: CGRect(x: 160, y: 90, width: 320, height: 180), isDark: isDark)
    view.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
    let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: picture)
    let image = NSImage(size: view.bounds.size)
    image.addRepresentation(picture)
    return image
}
