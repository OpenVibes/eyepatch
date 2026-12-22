import AVFoundation
import CoreImage
import ImageIO
import Speech
import UniformTypeIdentifiers

/// A stretch of a film.
struct Piece: Codable, Identifiable, Equatable {
    var id = UUID()
    var file: String, from: Double, to: Double, speed = 1.0
    var length: Double { (to - from) / speed }
}
struct Word: Codable, Equatable { var text: String, from: Double, to: Double }

/// Everything done to a take. The film itself is never touched.
struct Cut: Codable, Equatable {
    enum Shape: String, Codable, CaseIterable {
        case wide, square, tall, story
        var size: CGSize { switch self { case .wide: CGSize(width: 1920, height: 1080); case .square: CGSize(width: 1080, height: 1080); case .tall: CGSize(width: 1080, height: 1350); case .story: CGSize(width: 1080, height: 1920) } }
        var name: String { switch self { case .wide: "16:9"; case .square: "1:1"; case .tall: "4:5"; case .story: "9:16" } }
    }
    var pieces: [Piece]
    var shape = Shape.wide
    var dress = Dress()
    var voice: Voice = Cut.plain
    var title = "", line = "", titleFor = 3.0
    var captions = false
    var music: String?, musicVolume = 0.25
    static let plain: Voice = { var v = Voice(); v.filter = .off; v.even = 0; return v }()

    var length: Double { pieces.reduce(0) { $0 + $1.length } }
    /// The piece playing at a time, and the time in its own film.
    func at(_ t: Double) -> (index: Int, source: Double)? {
        var start = 0.0
        for (i, p) in pieces.enumerated() { if t < start + p.length || i == pieces.count - 1 { return (i, min(p.to, p.from + max(0, t - start) * p.speed)) }; start += p.length }
        return nil
    }
    func start(of i: Int) -> Double { pieces.prefix(i).reduce(0) { $0 + $1.length } }

    /// Cuts the piece under a time in two.
    mutating func split(at t: Double) -> Bool {
        guard let (i, s) = at(t), s - pieces[i].from > 0.05, pieces[i].to - s > 0.05 else { return false }
        var b = pieces[i]; b.id = UUID(); b.from = s
        pieces[i].to = s; pieces.insert(b, at: i + 1)
        return true
    }
    /// Takes out the stretches where nobody speaks, a breath left at each side.
    mutating func cutSilences(_ quiet: [String: [ClosedRange<Double>]]) -> Double {
        let before = length
        pieces = pieces.flatMap { p -> [Piece] in
            var out: [Piece] = [], at = p.from
            func keep(_ to: Double) { if to - at > 0.12 { var q = p; q.id = out.isEmpty ? p.id : UUID(); q.from = at; q.to = to; out.append(q) } }
            for r in quiet[p.file] ?? [] where r.upperBound > p.from && r.lowerBound < p.to {
                let a = max(p.from, r.lowerBound), b = min(p.to, r.upperBound)
                if b - a < 0.3 { continue }
                keep(a); at = b
            }
            keep(p.to)
            return out.isEmpty ? [p] : out
        }
        return before - length
    }
}

/// What a film sounds like: its loudness 100 times a second, and where it's quiet.
enum Hearing {
    static func samples(_ url: URL, rate: Double, _ each: ([Float]) throws -> Void) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return }
        let r = try AVAssetReader(asset: asset)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        r.add(o)
        guard r.startReading() else { throw r.error ?? CocoaError(.fileReadCorruptFile) }
        while let b = o.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(b) else { continue }
            let n = CMBlockBufferGetDataLength(block) / 4
            guard n > 0 else { continue }
            var x = [Float](repeating: 0, count: n)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * 4, destination: &x)
            try each(x)
        }
        if r.status == .failed { throw r.error ?? CocoaError(.fileReadCorruptFile) }
    }
    static func levels(_ url: URL) async -> [Float] {
        var out: [Float] = [], sum: Float = 0, n = 0
        try? await samples(url, rate: 16_000) { x in for v in x { sum += v * v; n += 1; if n == 160 { out.append((sum / 160).squareRoot()); sum = 0; n = 0 } } }
        return out
    }
    /// Quiet for longer than 0.6 s, measured against this film's own noise and speech.
    static func quiet(_ levels: [Float]) -> [ClosedRange<Double>] {
        guard levels.count > 50 else { return [] }
        let sorted = levels.sorted(), floor = max(0.0002, sorted[sorted.count / 10]), loud = sorted[sorted.count * 95 / 100]
        guard loud > floor * 3 else { return [] }   // no speech against silence here
        let limit = max(floor * 1.8, min(loud * 0.09, floor * 6))
        var out: [ClosedRange<Double>] = [], from: Int?
        func close(_ i: Int) { if let f = from, i - f > 60 { out.append(Double(f) / 100 + 0.14 ... Double(i) / 100 - 0.12) }; from = nil }
        var last = 0.0 as Float
        for (i, l) in levels.enumerated() { last = max(l, last * 0.8); if last < limit { if from == nil { from = i } } else { close(i) } }
        close(levels.count)
        return out
    }

    /// The film's sound through the voice chain, kept in the caches folder.
    static func wash(_ url: URL, _ voice: Voice) async throws -> URL {
        let mark = "\(url.path)|\((try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) ?? "")|\(String(decoding: (try? JSONEncoder.steady.encode(voice)) ?? Data(), as: UTF8.self))"
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("com.openvibes.eyepatch/voices")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(mark.steadyHash + ".m4a")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        let part = dir.appendingPathComponent(UUID().uuidString + ".m4a"), f = AVAudioFormat(standardFormatWithSampleRate: soundRate, channels: 1)!
        let box = VoiceBox(); box.use(voice)
        do {
            let file = try AVAudioFile(forWriting: part, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: soundRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 160_000])
            func write(_ x: [Float]) throws {
                guard !x.isEmpty, let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(x.count)) else { return }
                b.frameLength = AVAudioFrameCount(x.count)
                x.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
                try file.write(from: b)
            }
            try await samples(url, rate: soundRate) { x in try Task.checkCancellation(); for i in stride(from: 0, to: x.count, by: 960) { try write(box.process(Array(x[i ..< min(x.count, i + 960)]))) } }
        } catch { try? FileManager.default.removeItem(at: part); throw error }
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.moveItem(at: part, to: out)
        return out
    }

    struct Trouble: LocalizedError { let errorDescription: String? }
    /// Speech to words with their times, on this Mac.
    static func words(_ url: URL) async throws -> [Word] {
        let ok = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard ok == .authorized else { throw Trouble(errorDescription: "Allow speech recognition for Eyepatch in System Settings, Privacy & Security.") }
        guard let r = SFSpeechRecognizer(), r.supportsOnDeviceRecognition else { throw Trouble(errorDescription: "This Mac can't turn speech into words by itself yet. Switch on Dictation in System Settings, Keyboard.") }
        let q = SFSpeechURLRecognitionRequest(url: url)
        q.requiresOnDeviceRecognition = true; q.shouldReportPartialResults = true; q.addsPunctuation = true
        var all: [Word] = [], done = false
        return try await withCheckedThrowingContinuation { c in
            r.recognitionTask(with: q) { result, error in
                guard !done else { return }
                if let s = result?.bestTranscription.segments, let first = s.first, s.last!.timestamp > 0 {   // later results may start over after a pause
                    all.removeAll { $0.from >= first.timestamp - 0.01 }
                    all += s.map { Word(text: $0.substring, from: $0.timestamp, to: $0.timestamp + max(0.08, $0.duration)) }
                }
                if let error, (error as NSError).code != 1110 { done = true; all.isEmpty ? c.resume(throwing: error) : c.resume(returning: all) }   // 1110: nobody speaks
                else if error != nil || result?.isFinal == true { done = true; c.resume(returning: all) }
            }
        }
    }
    /// Words in lines short enough to read.
    static func lines(_ words: [Word]) -> [Word] {
        var out: [Word] = []
        for w in words {
            if let l = out.last, w.from - l.to < 0.6, l.text.count + w.text.count < 38, !".?!".contains(l.text.last ?? " ") { out[out.count - 1] = Word(text: l.text + " " + w.text, from: l.from, to: w.to) } else { out.append(w) }
        }
        for i in out.indices { out[i].to = min(out[i].to + 0.5, i + 1 < out.count ? out[i + 1].from : .infinity) }
        return out
    }
}
extension JSONEncoder { static let steady: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return e }() }
extension String { var steadyHash: String { String(utf8.reduce(0xcbf29ce484222325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100000001b3 }, radix: 16) } }

/// What the picture should look like right now; the compositor reads it for every frame.
final class FilmLook: @unchecked Sendable {
    private let lock = NSLock()
    private var cut: Cut, lines: [String: [Word]]
    init(_ cut: Cut, _ lines: [String: [Word]]) { self.cut = cut; self.lines = lines }
    var now: (Cut, [String: [Word]]) { get { lock.withLock { (cut, lines) } } set { lock.withLock { (cut, lines) = newValue } } }
}
private final class Stretch: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange, enablePostProcessing = false, containsTweening = true, passthroughTrackID = kCMPersistentTrackID_Invalid
    let requiredSourceTrackIDs: [NSValue]?, track: CMPersistentTrackID, look: FilmLook, turns: Int, piece: Piece, start: Double
    init(_ r: CMTimeRange, _ track: CMPersistentTrackID, _ look: FilmLook, _ turns: Int, _ piece: Piece) { timeRange = r; self.track = track; requiredSourceTrackIDs = [NSNumber(value: track)]; self.look = look; self.turns = turns; self.piece = piece; start = r.start.seconds }
}
/// The studio's own renderer, for films.
final class FilmCompositor: NSObject, AVVideoCompositing {
    private let queue = DispatchQueue(label: "eyepatch.film-frames", qos: .userInitiated)
    private var renderer: Renderer?, piece: UUID?
    private static let form: [String: any Sendable] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true]
    let sourcePixelBufferAttributes: [String: any Sendable]? = form, requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = form
    func renderContextChanged(_ c: AVVideoCompositionRenderContext) {}
    func startRequest(_ q: AVAsynchronousVideoCompositionRequest) {
        queue.async { autoreleasepool {
            guard let s = q.videoCompositionInstruction as? Stretch, let b = q.sourceFrame(byTrackID: s.track) else { return q.finish(with: CocoaError(.coderInvalidValue)) }
            let size = q.renderContext.size
            if self.renderer?.size != size { self.renderer = try? Renderer(size: size) }
            guard let r = self.renderer else { return q.finish(with: CocoaError(.featureUnsupported)) }
            let (cut, lines) = s.look.now, t = q.compositionTime.seconds, inFilm = s.piece.from + (t - s.start) * s.piece.speed
            r.dress = cut.dress; r.dress.captions = false; r.dress.clock = false
            r.captions = cut.captions ? lines[s.piece.file]?.last { $0.from <= inFilm && inFilm < $0.to }?.text ?? "" : ""
            r.title = cut.title.isEmpty && cut.line.isEmpty || t >= cut.titleFor ? nil : (cut.title, cut.line, min(1, t / 0.35, (cut.titleFor - t) / 0.35))
            if let out = r.draw(Shot(buffer: b, turns: s.turns), at: t) { q.finish(withComposedVideoFrame: out) } else { q.finish(with: CocoaError(.coderInvalidValue)) }
        } }
    }
}

/// A cut turned into something that plays and exports.
struct Reel {
    let composition: AVMutableComposition, video: AVMutableVideoComposition, mix: AVMutableAudioMix

    static func make(_ cut: Cut, _ look: FilmLook, voices: [String: URL] = [:]) async throws -> Reel {
        let c = AVMutableComposition(), scale: CMTimeScale = 48_000
        guard let v = c.addMutableTrack(withMediaType: .video, preferredTrackID: 1), let a = c.addMutableTrack(withMediaType: .audio, preferredTrackID: 2) else { throw CocoaError(.featureUnsupported) }
        var at = CMTime.zero, stretches: [Stretch] = [], heard = false
        var films: [String: (AVURLAsset, AVAssetTrack, AVAssetTrack?, Int, AVURLAsset?)] = [:]
        for p in cut.pieces {
            if films[p.file] == nil {
                let asset = AVURLAsset(url: URL(fileURLWithPath: p.file), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Hearing.Trouble(errorDescription: "\(URL(fileURLWithPath: p.file).lastPathComponent) has no picture.") }
                let t = try await track.load(.preferredTransform), turns = (Int((atan2(t.b, t.a) / (.pi / 2)).rounded()) + 4) % 4
                let washed = voices[p.file].map { AVURLAsset(url: $0) }
                var sound = try await asset.loadTracks(withMediaType: .audio).first
                if let w = washed { sound = try await w.loadTracks(withMediaType: .audio).first ?? sound }
                films[p.file] = (asset, track, sound, turns, washed)
            }
            let f = films[p.file]!
            let range = CMTimeRange(start: CMTime(seconds: p.from, preferredTimescale: scale), end: CMTime(seconds: p.to, preferredTimescale: scale))
            try v.insertTimeRange(range, of: f.1, at: at)
            if let s = f.2 {
                let has = try await s.load(.timeRange), r = range.intersection(has)
                if r.duration > CMTime.zero { try a.insertTimeRange(r, of: s, at: at + (r.start - range.start)); heard = true }
            }
            let long = CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / p.speed)
            if p.speed != 1 {
                v.scaleTimeRange(CMTimeRange(start: at, duration: range.duration), toDuration: long)
                let there = CMTimeRange(start: at, end: a.timeRange.end)
                if heard, there.duration > CMTime.zero { a.scaleTimeRange(there, toDuration: CMTimeMultiplyByFloat64(there.duration, multiplier: 1 / p.speed)) }
            }
            stretches.append(Stretch(CMTimeRange(start: at, duration: long), 1, look, f.3, p))
            at = at + long
        }
        if !heard { c.removeTrack(a) }
        let mix = AVMutableAudioMix()
        let tune = cut.music.flatMap { FileManager.default.fileExists(atPath: $0) ? AVURLAsset(url: URL(fileURLWithPath: $0)) : nil }   // a track doesn't keep its film alive
        if let tune, let t = try await tune.loadTracks(withMediaType: .audio).first, let under = c.addMutableTrack(withMediaType: .audio, preferredTrackID: 3) {
            let has = try await t.load(.timeRange)
            var x = CMTime.zero
            while (x < at), (has.duration > CMTime.zero) { let d = min(has.duration, at - x); try under.insertTimeRange(CMTimeRange(start: has.start, duration: d), of: t, at: x); x = x + d }
            let p = AVMutableAudioMixInputParameters(track: under), g = Float(cut.musicVolume), fade = CMTime(seconds: min(1.5, at.seconds / 4), preferredTimescale: scale)
            p.setVolume(g, at: .zero); p.setVolumeRamp(fromStartVolume: g, toEndVolume: 0, timeRange: CMTimeRange(start: at - fade, duration: fade))
            mix.inputParameters = [p]
            withExtendedLifetime(tune) {}
        }
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = FilmCompositor.self
        vc.renderSize = cut.shape.size; vc.frameDuration = CMTime(value: 1, timescale: 30); vc.instructions = stretches
        vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2; vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2; vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return Reel(composition: c, video: vc, mix: mix)
    }

    func item() -> AVPlayerItem { let i = AVPlayerItem(asset: composition); i.videoComposition = video; i.audioMix = mix; i.audioTimePitchAlgorithm = .timeDomain; return i }

    enum Kind: String, CaseIterable { case film, small, gif, sound
        var name: String { switch self { case .film: "Film, full size"; case .small: "Small film, for chats"; case .gif: "GIF, no sound"; case .sound: "Only the sound" } }
        var ending: String { switch self { case .film, .small: "mp4"; case .gif: "gif"; case .sound: "m4a" } }
    }
    func export(_ kind: Kind, to url: URL, _ progress: @escaping (Double) -> Void) async throws {
        try? FileManager.default.removeItem(at: url)
        if kind == .gif { return try await gif(to: url, progress) }
        guard let e = AVAssetExportSession(asset: composition, presetName: kind == .sound ? AVAssetExportPresetAppleM4A : kind == .small ? AVAssetExportPresetMediumQuality : AVAssetExportPresetHighestQuality) else { throw CocoaError(.featureUnsupported) }
        if kind != .sound { e.videoComposition = video; if kind == .small { e.fileLengthLimit = Int64(max(2_000_000, composition.duration.seconds * 190_000)) } }
        e.audioMix = mix; e.audioTimePitchAlgorithm = .timeDomain; e.shouldOptimizeForNetworkUse = true; e.outputURL = url; e.outputFileType = kind == .sound ? .m4a : .mp4
        let watch = Task { while !Task.isCancelled { progress(Double(e.progress)); try? await Task.sleep(for: .milliseconds(150)) } }
        defer { watch.cancel() }
        await withTaskCancellationHandler { await e.export() } onCancel: { e.cancelExport() }
        if e.status == .cancelled { throw CancellationError() }
        guard e.status == .completed else { throw e.error ?? CocoaError(.fileWriteUnknown) }
    }
    private func gif(to url: URL, _ progress: @escaping (Double) -> Void) async throws {
        let r = try AVAssetReader(asset: composition), o = AVAssetReaderVideoCompositionOutput(videoTracks: try await composition.loadTracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        o.videoComposition = video; r.add(o)
        let total = composition.duration.seconds, every = 1 / 12.0, ci = CIContext()
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, Int(total / every) + 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        guard r.startReading() else { throw r.error ?? CocoaError(.fileReadCorruptFile) }
        var next = 0.0
        while let b = o.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let t = CMSampleBufferGetPresentationTimeStamp(b).seconds
            guard t >= next - 0.001, let pb = CMSampleBufferGetImageBuffer(b) else { continue }
            next += every; progress(t / total)
            let i = CIImage(cvPixelBuffer: pb), k = 540 / max(i.extent.width, i.extent.height), s = i.transformed(by: CGAffineTransform(scaleX: k, y: k))
            if let g = ci.createCGImage(s, from: s.extent.integral) { CGImageDestinationAddImage(d, g, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: every]] as CFDictionary) }
        }
        guard r.status == .completed, CGImageDestinationFinalize(d) else { throw r.error ?? CocoaError(.fileWriteUnknown) }
    }
}
