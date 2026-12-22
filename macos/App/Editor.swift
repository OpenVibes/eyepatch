import AVFoundation
import AppKit
import SwiftUI

/// One take on the cutting table.
@MainActor final class Editor: ObservableObject {
    let url: URL
    @Published private(set) var cut: Cut
    @Published var time = 0.0
    @Published private(set) var playing = false
    @Published var picked: UUID?
    @Published private(set) var busy: String?
    @Published private(set) var exporting: Double?
    @Published var notice: (text: String, bad: Bool)?
    @Published private(set) var made: URL?
    @Published private(set) var strips: [String: [CGImage]] = [:]
    @Published private(set) var levels: [String: [Float]] = [:]
    @Published private(set) var longs: [String: Double] = [:]
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    let player = AVPlayer()
    let still: StillStage?
    private let look: FilmLook
    private var past: [Cut] = [], next: [Cut] = [], lines: [String: [Word]] = [:], words: [String: [Word]] = [:]
    private var building: Task<Void, Never>?, saving: Task<Void, Never>?, exportTask: Task<Void, Never>?, watch: Any?, built: Cut?, seeking = false, wantsSeek: Double?, lastEdit = Date.distantPast

    init(_ url: URL) {
        self.url = url
        let file = Self.file(url)
        let c = (try? JSONDecoder().decode(Cut.self, from: Data(contentsOf: file))) ?? Cut(pieces: [])
        cut = c; look = FilmLook(c, [:]); still = try? StillStage()
        watch = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in MainActor.assumeIsolated {
            guard let self, !self.seeking else { return }
            self.time = min(self.cut.length, t.seconds)
            let p = self.player.rate != 0
            if p != self.playing { self.playing = p }
        } }
        Task { await open() }
    }
    func close() { player.pause(); player.replaceCurrentItem(with: nil); if let watch { player.removeTimeObserver(watch) }; watch = nil; building?.cancel(); save(now: true) }
    private static func file(_ u: URL) -> URL {
        let d = HubBook.folder.appendingPathComponent("Cuts"); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent(u.path.steadyHash + ".json")
    }
    private func open() async {
        cut.pieces.removeAll { !FileManager.default.fileExists(atPath: $0.file) }
        if cut.pieces.isEmpty { await add(url, quietly: true) }
        for f in Set(cut.pieces.map(\.file)) { study(f) }
        if cut.captions { hear() }
        build()
        try? await Task.sleep(for: .milliseconds(300)); freshStill()
    }
    func say(_ t: String, bad: Bool = false) { if bad { NSLog("Eyepatch editor: %@", t) }; notice = (t, bad); Task { try? await Task.sleep(for: .seconds(bad ? 6 : 3)); if notice?.text == t { notice = nil } } }

    // MARK: - Changes

    /// Every change goes through here, so every change can be taken back.
    func change(_ body: (inout Cut) -> Void) {
        var c = cut; body(&c)
        guard c != cut else { return }
        if Date().timeIntervalSince(lastEdit) > 0.6 || c.pieces != cut.pieces { past.append(cut); if past.count > 80 { past.removeFirst() } }
        lastEdit = Date(); next = []
        put(c)
    }
    func undo() { guard let c = past.popLast() else { return }; next.append(cut); put(c); lastEdit = .distantPast }
    func redo() { guard let c = next.popLast() else { return }; past.append(cut); put(c); lastEdit = .distantPast }
    private func put(_ c: Cut) {
        let old = cut
        cut = c; canUndo = !past.isEmpty; canRedo = !next.isEmpty
        look.now = (c, lines)
        if c.captions, !old.captions { hear() }
        if c.pieces != old.pieces || c.shape != old.shape || c.voice != old.voice || c.music != old.music || c.musicVolume != old.musicVolume { build() } else { redraw() }
        time = min(time, c.length); save()
    }
    private func save(now: Bool = false) {
        saving?.cancel()
        let c = cut, f = Self.file(url), go = { _ = try? JSONEncoder().encode(c).write(to: f, options: .atomic) }
        if now { go() } else { saving = Task { try? await Task.sleep(for: .milliseconds(500)); if !Task.isCancelled { go() } } }
    }
    /// A paused player only draws again when it's told to.
    private func redraw() { if !playing, let i = player.currentItem, let v = i.videoComposition { i.videoComposition = v.copy() as? AVVideoComposition } }

    private var after: Task<Void, Never>?
    private func build() {
        after?.cancel()
        after = Task {
            try? await Task.sleep(for: .milliseconds(120))   // a slider on the move settles first
            guard !Task.isCancelled else { return }
            building?.cancel()
            let c = cut
            building = Task {
                do {
                    let voices = try await voices(c)
                    let reel = try await Reel.make(c, look, voices: voices)
                    guard !Task.isCancelled else { return }
                    let on = playing, t = min(time, max(0, c.length - 0.05))
                    let item = reel.item()
                    player.replaceCurrentItem(with: item); built = c
                    await player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    if on { player.play() }
                } catch is CancellationError {} catch { NSLog("Eyepatch editor: %@", String(describing: error)); say(error.localizedDescription, bad: true) }
            }
        }
    }
    private func voices(_ c: Cut) async throws -> [String: URL] {
        guard c.voice != Cut.plain else { return [:] }
        busy = "Cleaning up the sound"; defer { busy = nil }
        var out: [String: URL] = [:]
        for f in Set(c.pieces.map(\.file)) where !(levels[f]?.isEmpty ?? false) { out[f] = try await Task.detached { try await Hearing.wash(URL(fileURLWithPath: f), c.voice) }.value }
        return out
    }

    // MARK: - Films in it

    func add(_ u: URL, quietly: Bool = false) async {
        let a = AVURLAsset(url: u)
        guard let d = try? await a.load(.duration).seconds, d > 0.05, (try? await a.loadTracks(withMediaType: .video).first) != nil else { return say("\(u.lastPathComponent) can't be opened as a film.", bad: true) }
        let p = Piece(file: u.path, from: 0, to: d)
        if quietly { cut.pieces.append(p); look.now = (cut, lines) } else { change { $0.pieces.append(p) }; study(u.path) }
    }
    func addFilm() { let p = NSOpenPanel(); p.allowedContentTypes = [.movie]; p.directoryURL = Studio.films; if p.runModal() == .OK, let u = p.url { Task { await add(u) } } }
    func addMusic() { let p = NSOpenPanel(); p.allowedContentTypes = [.audio]; if p.runModal() == .OK, let u = p.url { change { $0.music = u.path } } }

    /// Little pictures and loudness for the timeline.
    private func study(_ f: String) {
        guard strips[f] == nil else { return }
        strips[f] = []
        let u = URL(fileURLWithPath: f)
        Task {
            let a = AVURLAsset(url: u), d = (try? await a.load(.duration).seconds) ?? 0
            longs[f] = d
            let n = min(60, max(6, Int(d / 2))), g = AVAssetImageGenerator(asset: a)
            g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 180, height: 180); g.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600); g.requestedTimeToleranceAfter = g.requestedTimeToleranceBefore
            var all: [CGImage] = []
            for i in 0..<n { if let r = try? await g.image(at: CMTime(seconds: d * (Double(i) + 0.5) / Double(n), preferredTimescale: 600)) { all.append(r.image) } else if let l = all.last { all.append(l) } }
            strips[f] = all
        }
        Task { levels[f] = await Task.detached { await Hearing.levels(u) }.value }
    }
    private func hear() {
        let files = Set(cut.pieces.map(\.file)).filter { words[$0] == nil && !(levels[$0]?.isEmpty ?? false) }
        guard !files.isEmpty else { return }
        busy = "Listening for words"
        Task {
            defer { busy = nil }
            do { for f in files { let w = try await Hearing.words(URL(fileURLWithPath: f)); words[f] = w; lines[f] = Hearing.lines(w) }; look.now = (cut, lines); redraw(); if lines.values.allSatisfy(\.isEmpty) { say("No words found in this film.") } } catch { say(error.localizedDescription, bad: true); change { $0.captions = false } }
        }
    }

    // MARK: - The knife

    func split() { var ok = false; change { ok = $0.split(at: time) }; if !ok { say("Put the line inside a piece to split it.") } }
    func remove() {
        guard cut.pieces.count > 1 else { return say("One piece has to stay.") }
        let id = picked ?? cut.at(time).map { cut.pieces[$0.index].id }
        change { c in c.pieces.removeAll { $0.id == id } }; picked = nil
    }
    func hush() {
        let files = Set(cut.pieces.map(\.file)), quiet = Dictionary(uniqueKeysWithValues: files.map { ($0, Hearing.quiet(levels[$0] ?? [])) })
        var less = 0.0
        change { less = $0.cutSilences(quiet) }
        say(less > 0.1 ? String(format: "Took out %.1f s of silence.", less) : "No long silences here.")
    }
    func speed(_ s: Double) { let id = picked; change { c in for i in c.pieces.indices where id == nil || c.pieces[i].id == id { c.pieces[i].speed = s } } }
    func move(_ by: Int) { guard let i = cut.pieces.firstIndex(where: { $0.id == picked }), cut.pieces.indices.contains(i + by) else { return }; change { $0.pieces.swapAt(i, i + by) } }
    func trim(_ id: UUID, from: Double? = nil, to: Double? = nil) {
        change { c in
            guard let i = c.pieces.firstIndex(where: { $0.id == id }) else { return }
            if let from { c.pieces[i].from = min(c.pieces[i].to - 0.1, max(0, from)) }
            if let to { c.pieces[i].to = max(c.pieces[i].from + 0.1, min(longs[c.pieces[i].file] ?? to, to)) }
        }
    }

    // MARK: - Playing

    func toggle() { if playing { player.pause(); playing = false; freshStill() } else { if time >= cut.length - 0.05 { seek(0) }; player.play(); playing = true } }
    func seek(_ t: Double) {
        let t = min(max(0, t), max(0, cut.length - 0.01))
        time = t; wantsSeek = t
        guard !seeking else { return }
        seeking = true
        Task { while let w = wantsSeek { wantsSeek = nil; await player.seek(to: CMTime(seconds: w, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }; seeking = false; freshStill() }
    }
    private var stillTask: Task<Void, Never>?
    /// The frame under the line, for the little sample pictures.
    private func freshStill() {
        stillTask?.cancel()
        stillTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let (i, s) = cut.at(time) else { return }
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: cut.pieces[i].file))); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 1280, height: 1280)
            if let r = try? await g.image(at: CMTime(seconds: s, preferredTimescale: 600)) { still?.set(r.image, cut.dress) }
        }
    }

    // MARK: - Out

    func export(_ kind: Reel.Kind, to given: URL? = nil) {
        let name = url.deletingPathExtension().lastPathComponent + (kind == .small ? " small" : cut.shape == .wide || kind == .sound ? " cut" : " " + cut.shape.name.replacingOccurrences(of: ":", with: "x"))
        var to = given
        if to == nil {
            let p = NSSavePanel(); p.nameFieldStringValue = name + "." + kind.ending; p.directoryURL = Studio.films.appendingPathComponent("Cuts"); try? FileManager.default.createDirectory(at: p.directoryURL!, withIntermediateDirectories: true)
            guard p.runModal() == .OK, let u = p.url else { return }
            to = u
        }
        player.pause(); exporting = 0; made = nil
        let c = cut, l = lines
        exportTask = Task {
            do {
                let reel = try await Reel.make(c, FilmLook(c, l), voices: voices(c))
                try await reel.export(kind, to: to!) { p in Task { @MainActor in if self.exporting != nil { self.exporting = p } } }
                made = to; say("Saved \(to!.lastPathComponent).")
            } catch is CancellationError { try? FileManager.default.removeItem(at: to!) } catch { say(error.localizedDescription, bad: true) }
            exporting = nil
        }
    }
    func stopExport() { exportTask?.cancel() }
}

/// Shows on one still what a change would look like.
final class StillStage: Sampler, @unchecked Sendable {
    private let queue = DispatchQueue(label: "eyepatch.still"), renderer: Renderer
    private var shot: Shot?
    init() throws { renderer = try Renderer() }
    func set(_ i: CGImage, _ d: Dress) {
        let c = CIImage(cgImage: i)
        guard let p = Renderer.pool(c.extent.size), let pb = Renderer.take(p) else { return }
        CIContext().render(c, to: pb, bounds: c.extent, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        queue.async { self.shot = Shot(buffer: pb); self.renderer.dress = d; self.again() }
    }
    private func again() { if let shot { for _ in 0..<2 { _ = renderer.draw(shot, at: CACurrentMediaTime()) } } }
    func peek(mask: Bool, face: Bool) { queue.async { self.renderer.peek = (mask, face); if mask || face { self.again() } } }
    func sample(_ change: @escaping (inout Dress) -> Void, _ done: @escaping (CGImage) -> Void) { queue.async { if let i = self.renderer.sample(change, at: 1) { DispatchQueue.main.async { done(i) } } } }
}
