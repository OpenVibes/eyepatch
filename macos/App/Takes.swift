import AVFoundation
import AVKit
import SwiftUI

struct TakesView: View {
    @EnvironmentObject var studio: Studio
    @State private var editor: Editor?
    var body: some View {
        ZStack {
            if let editor { EditorView(editor: editor) { withAnimation(.close) { editor.close(); self.editor = nil } }.transition(.opacity.combined(with: .scale(scale: 0.985))) }
            else { Library { u in withAnimation(.open) { editor = Editor(u) } }.transition(.opacity) }
        }
        .background(Color.ink).foregroundStyle(Color.bone).ignoresSafeArea().preferredColorScheme(.dark).tint(.eyeC)
        .onAppear { if let p = ProcessInfo.processInfo.environment["EYEPATCH_TAKE"], editor == nil { editor = Editor(URL(fileURLWithPath: p)) } }
        .onDisappear { editor?.close(); editor = nil }
    }
}

// MARK: - All of them

private struct Take: Identifiable, Equatable { let url: URL, date: Date, bytes: Int; var id: String { url.path } }
private struct Library: View {
    @EnvironmentObject var studio: Studio
    let open: (URL) -> Void
    @State private var takes: [Take] = []
    @State private var pictures: [Take] = []
    @State private var renaming: Take?
    @State private var name = ""
    @State private var over = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Takes").font(.g(24, 800)).padding(.leading, 82)
                Text(takes.isEmpty ? "" : "\(takes.count) film\(takes.count == 1 ? "" : "s")").font(.g(14)).foregroundStyle(Color.dim)
                Spacer()
                Pill("Show in Finder", symbol: "folder") { try? FileManager.default.createDirectory(at: Studio.films, withIntermediateDirectories: true); NSWorkspace.shared.open(Studio.films) }
                Pill("Open a film", symbol: "plus", strong: true) { let p = NSOpenPanel(); p.allowedContentTypes = [.movie]; if p.runModal() == .OK, let u = p.url { open(u) } }
            }.padding(.trailing, 24).frame(height: 66)
            if takes.isEmpty {
                VStack(spacing: 12) { Image(systemName: "film.stack").font(.system(size: 46, weight: .light)).foregroundStyle(Color.eyeC); Text("Nothing recorded yet").font(.g(25, 750)); Text("Press Record in the studio, or drop any film here to cut it.").font(.g(14.5)).foregroundStyle(Color.dim) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 236, maximum: 320), spacing: 22)], alignment: .leading, spacing: 26) { ForEach(takes) { card($0) } }.padding(.horizontal, 24).padding(.vertical, 12)
                }
            }
        }
        .overlay { if over { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.eyeC, style: StrokeStyle(lineWidth: 3, dash: [10, 7])).padding(12) } }
        .dropDestination(for: URL.self) { u, _ in if let f = u.first { open(f) }; return !u.isEmpty } isTargeted: { over = $0 }
        .task(id: studio.lastTake) { look() }.onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in look() }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) { TextField("Name", text: $name); Button("Rename") { rename() }; Button("Cancel", role: .cancel) {} }
    }
    private func look() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let all = ((try? FileManager.default.contentsOfDirectory(at: Studio.films, includingPropertiesForKeys: keys)) ?? []) + ((try? FileManager.default.contentsOfDirectory(at: Studio.films.appendingPathComponent("Cuts"), includingPropertiesForKeys: keys)) ?? [])
        let t = all.filter { ["mov", "mp4", "m4v"].contains($0.pathExtension.lowercased()) }.map { u in let v = try? u.resourceValues(forKeys: Set(keys)); return Take(url: u, date: v?.contentModificationDate ?? .distantPast, bytes: v?.fileSize ?? 0) }.sorted { $0.date > $1.date }
        if t != takes { takes = t }
    }
    private func card(_ t: Take) -> some View {
        Button { open(t.url) } label: { TakeCard(url: t.url, date: t.date, bytes: t.bytes) }.buttonStyle(Press()).draggable(t.url)
            .contextMenu {
                Button("Edit") { open(t.url) }
                Button("Rename…") { name = t.url.deletingPathExtension().lastPathComponent; renaming = t }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([t.url]) }
                Divider()
                Button("Move to Trash", role: .destructive) { try? FileManager.default.trashItem(at: t.url, resultingItemURL: nil); look() }
            }
    }
    private func rename() {
        let n = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
        guard let t = renaming, !n.isEmpty else { return }
        do { try FileManager.default.moveItem(at: t.url, to: t.url.deletingLastPathComponent().appendingPathComponent(n + "." + t.url.pathExtension)); look() } catch { studio.say(error.localizedDescription, bad: true) }
    }
}
private struct TakeCard: View {
    let url: URL, date: Date, bytes: Int
    @State private var image: CGImage?
    @State private var long = 0.0
    @State private var over = false
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Color.panel.aspectRatio(16 / 9, contentMode: .fit).overlay { if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } }.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .bottomTrailing) { if long > 0 { Text(clock(long)).font(.g(12.5, 600)).monospacedDigit().padding(.horizontal, 9).frame(height: 24).background(Capsule().fill(Color.ink.opacity(0.85))).padding(9) } }
                .overlay { if over { Label("Cut", systemImage: "scissors").font(.g(14, 650)).foregroundStyle(Color.ink).padding(.horizontal, 15).frame(height: 36).background(Capsule().fill(Color.bone)).transition(.scale(scale: 0.8).combined(with: .opacity)) } }
            VStack(alignment: .leading, spacing: 1) { Text(url.deletingPathExtension().lastPathComponent).font(.g(14.5, 620)).lineLimit(1); Text("\(date.formatted(.dateTime.day().month().hour().minute())), \(Int64(bytes).formatted(.byteCount(style: .file)))").font(.g(12.5)).foregroundStyle(Color.dim) }
        }
        .contentShape(Rectangle()).onHover { over = $0 }.animation(.hover, value: over)
        .task(id: bytes) {
            let a = AVURLAsset(url: url), g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 640, height: 640)
            long = (try? await a.load(.duration).seconds) ?? 0; image = try? await g.image(at: CMTime(seconds: min(1, long / 2), preferredTimescale: 600)).image
        }
    }
}
private func clock(_ s: Double, tenths: Bool = false) -> String { let n = max(0, s); return tenths ? String(format: "%d:%04.1f", Int(n) / 60, n.truncatingRemainder(dividingBy: 60)) : String(format: "%d:%02d", Int(n) / 60, Int(n) % 60) }

// MARK: - One of them

private struct PlayerPicture: NSViewRepresentable {
    let player: AVPlayer
    final class V: NSView { let l = AVPlayerLayer(); override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); l.frame = bounds; CATransaction.commit() } }
    func makeNSView(context: Context) -> V { let v = V(); v.wantsLayer = true; v.l.player = player; v.l.videoGravity = .resizeAspect; v.layer?.addSublayer(v.l); return v }
    func updateNSView(_ v: V, context: Context) {}
}

struct EditorView: View {
    @ObservedObject var editor: Editor
    let back: () -> Void
    @State private var tab = Tab.look
    @State private var shown: CGImage?
    enum Tab: String, CaseIterable { case look = "Look", effects = "Effects", room = "Backdrop", frame = "Frame", words = "Words", sound = "Sound" }
    private func dress<T>(_ k: WritableKeyPath<Dress, T>) -> Binding<T> { Binding(get: { editor.cut.dress[keyPath: k] }, set: { v in editor.change { $0.dress[keyPath: k] = v } }) }
    private func bind<T>(_ k: WritableKeyPath<Cut, T>) -> Binding<T> { Binding(get: { editor.cut[keyPath: k] }, set: { v in editor.change { $0[keyPath: k] = v } }) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Pill("Takes", symbol: "chevron.left", act: back).padding(.leading, 82)
                Text(editor.url.deletingPathExtension().lastPathComponent).font(.g(16, 680)).lineLimit(1)
                Pill(symbol: "arrow.uturn.backward") { editor.undo() }.disabled(!editor.canUndo).opacity(editor.canUndo ? 1 : 0.4).keyboardShortcut("z").help("Undo")
                Pill(symbol: "arrow.uturn.forward") { editor.redo() }.disabled(!editor.canRedo).opacity(editor.canRedo ? 1 : 0.4).keyboardShortcut("z", modifiers: [.command, .shift]).help("Redo")
                Spacer()
                Choice(items: Cut.Shape.allCases.map { ($0, $0.name) }, value: bind(\.shape))
                Menu { ForEach(Reel.Kind.allCases, id: \.self) { k in Button(k.name) { editor.export(k) } } } label: { Text("Export").font(.g(14, 650)).foregroundStyle(Color.ink).padding(.horizontal, 18).frame(height: 34).background(Capsule().fill(Color.eyeC)) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().padding(.trailing, 24)
            }.frame(height: 66)
            HStack(alignment: .top, spacing: 18) {
                GeometryReader { g in
                    let r = editor.cut.shape.size.width / editor.cut.shape.size.height, w = min(g.size.width, g.size.height * r)
                    ZStack { PlayerPicture(player: editor.player); if let shown { Image(decorative: shown, scale: 1).resizable() } }.frame(width: w, height: w / r).background(Color.deep).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).onTapGesture { editor.toggle() }.frame(maxWidth: .infinity, maxHeight: .infinity).animation(.open, value: editor.cut.shape)
                }
                VStack(alignment: .leading, spacing: 14) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                        ForEach(Tab.allCases, id: \.self) { t in
                            Button { withAnimation(.hover) { tab = t } } label: { Text(t.rawValue).font(.g(13, 600)).foregroundStyle(tab == t ? Color.ink : .dim).frame(maxWidth: .infinity).frame(height: 30).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tab == t ? Color.bone : .deep)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityAddTraits(tab == t ? .isSelected : [])
                        }
                    }
                    ScrollView(showsIndicators: false) { VStack(alignment: .leading, spacing: 16) { side }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4).padding(.horizontal, 4) }
                }
                .padding(14).frame(width: 316).background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.panel))
            }.padding(.horizontal, 24)
            VStack(spacing: 10) { transport; Timeline(editor: editor).frame(height: 104) }.padding(.horizontal, 24).padding(.vertical, 14)
        }
        .overlay(alignment: .bottom) { message.padding(.bottom, 158) }
        .overlay { if let p = editor.exporting { exportCard(p) } }
        .animation(.open, value: editor.exporting != nil)
        .onReceive(NotificationCenter.default.publisher(for: Snapshot.wants)) { _ in snapshot() }
        .task { await tests() }
        .task { if let t = ProcessInfo.processInfo.environment["EYEPATCH_TAB"].flatMap(Tab.init) { tab = t } }
    }

    @ViewBuilder private var side: some View {
        let d = editor.cut.dress
        switch tab {
        case .look:
            Grid2(all: Catalog.looks.map { ($0.id, $0.name) }, on: d.look, sampler: editor.still, change: { id in { $0.look = id } }) { id in editor.change { $0.dress.look = id } }
            sliders { Dial("Light", dress(\.light), -1...1, width: 128, show: plus); Dial("Contrast", dress(\.contrast), -1...1, width: 128, show: plus); Dial("Warmth", dress(\.warmth), -1...1, width: 128, show: plus); Dial("Colour", dress(\.colour), -1...1, width: 128, show: plus); Dial("Light on face", dress(\.faceLight), width: 128); Dial("Soft skin", dress(\.softSkin), width: 128); Dial("Clean up grain", dress(\.clean), width: 128); Dial("Dark edges", dress(\.vignette), width: 128) }
        case .effects:
            Grid2(all: Catalog.effects.map { ($0.id, $0.name) }, on: d.effect, sampler: editor.still, change: { id in { $0.effect = id; $0.strength = Catalog.effects.first { $0.id == id }?.strength ?? 1 } }) { id in editor.change { $0.dress.effect = id; $0.dress.strength = Catalog.effects.first { $0.id == id }?.strength ?? 1 } }
            sliders { Dial("Strength", dress(\.strength), width: 128) }
            Choice(items: [(Dress.Where.all, "All"), (.me, "Only me"), (.room, "Only the room")], value: dress(\.on))
            Choice(items: Catalog.air.map { ($0.id, $0.name) }, value: dress(\.air))
        case .room:
            Choice(items: [(Dress.Back.none, "Mine"), (.blur, "Blur"), (.grey, "Grey"), (.picture, "Picture"), (.colour, "Colour")], value: dress(\.back))
            if d.back == .blur || d.back == .picture { sliders { Dial("Blur", dress(\.blur), home: 0.5, width: 128); Dial("Softer edge", dress(\.edge), home: 0.4, width: 128) } }
            if d.back == .colour { Swatches(items: Catalog.fills.map { ($0.1, $0.1) }, value: dress(\.fill)) }
            LazyVGrid(columns: [GridItem(.fixed(128), spacing: 14), GridItem(.fixed(128))], alignment: .leading, spacing: 12) { ForEach(Catalog.backdrops) { b in Tile(name: b.title, url: Catalog.folder.appendingPathComponent("thumbs/\(b.id).webp"), on: d.back == .picture && d.picture == b.id) { editor.change { $0.dress.back = .picture; $0.dress.picture = b.id } } } }
        case .frame:
            Text("In a tall or square shape the frame can follow whoever is speaking to it.").font(.g(13)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
            Switch("Follow the face", dress(\.follow))
            sliders {
                if d.follow { Dial("How close", dress(\.tight), home: 0.4, width: 128) } else {
                    Dial("Zoom", dress(\.zoom), 1...4, home: 1, width: 128) { String(format: "%.1f×", $0) }
                    Dial("Left and right", dress(\.panX), -0.5...0.5, width: 128) { plus($0 * 2) }; Dial("Up and down", dress(\.panY), -0.5...0.5, width: 128) { plus($0 * 2) }
                }
            }
            Switch("Mirror", dress(\.mirror))
            Text("Outline").font(.g(13, 550)).foregroundStyle(Color.dim); Swatches(items: [("none", "")] + Catalog.paints.map { ($0.id, $0.hex) }, value: dress(\.outline))
        case .words:
            Field("Title", bind(\.title)); Field("A line under it", bind(\.line)); sliders { Dial("For", bind(\.titleFor), 1...10, home: 3, width: 128) { String(format: "%.1f s", $0) } }
            Divider().overlay(Color.line)
            Switch("Captions from the speech", bind(\.captions)); Text("Written on this Mac, and drawn into the film.").font(.g(13)).foregroundStyle(Color.dim)
            Divider().overlay(Color.line)
            Field("Name", dress(\.name)); Field("What they do", dress(\.line)); Choice(items: Catalog.tags.map { ($0.id, $0.name) }, value: dress(\.tag))
        case .sound:
            Text("Noise filter").font(.g(13, 550)).foregroundStyle(Color.dim); Choice(items: [(Voice.Filter.off, "Off"), (.rnnoise, "Steady"), (.isolation, "Only the voice")], value: bind(\.voice.filter))
            Text("Tone").font(.g(13, 550)).foregroundStyle(Color.dim); Choice(items: Catalog.tones.map { ($0.id, $0.name) }, value: bind(\.voice.tone))
            sliders { Dial("Even out", bind(\.voice.even), width: 128); Dial("Loudness", bind(\.voice.volume), 0...2, home: 1, width: 128) }
            Divider().overlay(Color.line)
            HStack { Pill(editor.cut.music == nil ? "Music under it" : URL(fileURLWithPath: editor.cut.music!).deletingPathExtension().lastPathComponent, symbol: "music.note") { editor.addMusic() }; if editor.cut.music != nil { Pill(symbol: "xmark") { editor.change { $0.music = nil } } } }
            if editor.cut.music != nil { sliders { Dial("Music", bind(\.musicVolume), home: 0.25, width: 128) } }
        }
    }
    private func plus(_ v: Double) -> String { let n = Int((v * 100).rounded()); return n > 0 ? "+\(n)" : "\(n)" }
    private func sliders<C: View>(@ViewBuilder _ c: () -> C) -> some View { LazyVGrid(columns: [GridItem(.fixed(128), spacing: 14), GridItem(.fixed(128))], alignment: .leading, spacing: 12, content: c) }

    private var transport: some View {
        HStack(spacing: 8) {
            Pill(symbol: editor.playing ? "pause.fill" : "play.fill", strong: true) { editor.toggle() }.keyboardShortcut(.space, modifiers: []).help("Play or stop: space")
            Text("\(clock(editor.time, tenths: true)) of \(clock(editor.cut.length))").font(.g(14, 560)).monospacedDigit().foregroundStyle(Color.dim).frame(width: 128, alignment: .leading).padding(.leading, 6)
            Pill("Split", symbol: "scissors") { editor.split() }.keyboardShortcut("b").help("⌘B")
            Pill("Remove", symbol: "trash") { editor.remove() }.keyboardShortcut(.delete, modifiers: []).help("Takes the picked piece out: ⌫")
            Pill("Cut the silences", symbol: "waveform.badge.minus") { editor.hush() }
            if let i = editor.cut.pieces.firstIndex(where: { $0.id == editor.picked }), editor.cut.pieces.count > 1 { Pill(symbol: "arrow.left") { editor.move(-1) }.disabled(i == 0).help("Earlier"); Pill(symbol: "arrow.right") { editor.move(1) }.disabled(i == editor.cut.pieces.count - 1).help("Later") }
            Spacer()
            Labelled(editor.picked == nil ? "Speed" : "Speed of this piece") { Choice(items: [(0.5, "½×"), (1.0, "1×"), (1.5, "1.5×"), (2.0, "2×"), (4.0, "4×")], value: Binding(get: { (editor.cut.pieces.first { $0.id == editor.picked } ?? editor.cut.pieces.first)?.speed ?? 1 }, set: { editor.speed($0) })) }
            Pill("Add a film", symbol: "plus") { editor.addFilm() }
        }
    }
    @ViewBuilder private var message: some View {
        if let n = editor.notice {
            HStack(spacing: 10) { Text(n.text).font(.g(14, 560)); if let m = editor.made, !n.bad { Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([m]) }.buttonStyle(.plain).font(.g(14, 700)).underline() } }
                .foregroundStyle(n.bad ? Color.bone : .ink).padding(.horizontal, 18).padding(.vertical, 11).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(n.bad ? Color(hex: 0x9C1F1B) : .bone)).transition(.opacity)
        } else if let b = editor.busy { HStack(spacing: 10) { ProgressView().controlSize(.small); Text(b).font(.g(14, 560)) }.padding(.horizontal, 18).padding(.vertical, 11).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.hover)) }
    }
    private func exportCard(_ p: Double) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 16) {
                Text("Making your film").font(.g(22, 760))
                Capsule().fill(Color.track).frame(width: 300, height: 8).overlay(alignment: .leading) { Capsule().fill(Color.eyeC).frame(width: 300 * max(0.02, p)).animation(.linear(duration: 0.15), value: p) }
                HStack { Text("\(Int(p * 100))%").font(.g(14)).monospacedDigit().foregroundStyle(Color.dim); Spacer(); Pill("Stop") { editor.stopExport() } }.frame(width: 300)
            }.padding(26).background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.panel))
        }.transition(.opacity)
    }
    /// EYEPATCH_CUT=<a cut as JSON> and EYEPATCH_EXPORT=<file> work the editor without hands.
    private func tests() async {
        let e = ProcessInfo.processInfo.environment
        try? await Task.sleep(for: .seconds(1.5))
        if let f = e["EYEPATCH_CUT"], let d = try? Data(contentsOf: URL(fileURLWithPath: f)), let c = try? JSONDecoder().decode(Cut.self, from: d) { editor.change { $0 = c } }
        if e["EYEPATCH_HUSH"] != nil { try? await Task.sleep(for: .seconds(1)); editor.hush() }
        if let t = e["EYEPATCH_AT"].flatMap(Double.init) { try? await Task.sleep(for: .seconds(0.5)); editor.seek(t) }
        if let f = e["EYEPATCH_EXPORT"] { try? await Task.sleep(for: .seconds(0.5)); let u = URL(fileURLWithPath: f); editor.export(u.pathExtension == "gif" ? .gif : u.pathExtension == "m4a" ? .sound : .film, to: u) }
    }
    private func snapshot() {   // the player's own picture doesn't show in a drawn window
        guard let i = editor.player.currentItem else { return }
        let g = AVAssetImageGenerator(asset: i.asset); g.videoComposition = i.videoComposition; g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
        Task { shown = try? await g.image(at: CMTime(seconds: editor.time, preferredTimescale: 600)).image }
    }
}
/// Two columns of tiles that show the frame you're on.
private struct Grid2: View {
    let all: [(String, String)], on: String, sampler: Sampler?, change: (String) -> (inout Dress) -> Void, act: (String) -> Void
    @StateObject private var samples = Samples()
    var body: some View {
        LazyVGrid(columns: [GridItem(.fixed(128), spacing: 14), GridItem(.fixed(128))], alignment: .leading, spacing: 12) { ForEach(all, id: \.0) { id, name in Tile(name: name, image: samples.images[id], on: on == id) { act(id) } } }
            .onAppear { if let sampler { samples.show(sampler, all.map { ($0.0, change($0.0)) }) } }.onDisappear { samples.stop() }
    }
}

/// The pieces in a row: pictures on top, loudness under them.
private struct Timeline: View {
    @ObservedObject var editor: Editor
    @State private var trimming: (id: UUID, from: Double, to: Double)?
    var body: some View {
        GeometryReader { g in
            let total = max(0.1, editor.cut.length), gap = 3.0, n = Double(editor.cut.pieces.count), k = max(1, g.size.width - gap * max(0, n - 1)) / total
            ZStack(alignment: .topLeading) {
                HStack(spacing: gap) { ForEach(editor.cut.pieces) { p in piece(p, width: max(4, p.length * k), k: k) } }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged { e in editor.seek(time(e.location.x, k, gap)); if hypot(e.translation.width, e.translation.height) < 3, let (i, _) = editor.cut.at(editor.time) { let id = editor.cut.pieces[i].id; if editor.picked != id { editor.picked = id } } })
                let x = place(editor.time, k, gap)
                VStack(spacing: 0) { Glyph(size: 17).foregroundStyle(Color.ink).padding(3).background(Circle().fill(Color.eyeC)); Rectangle().fill(Color.eyeC).frame(width: 2.5) }.frame(width: 24).offset(x: x - 12, y: -14).allowsHitTesting(false)
            }.coordinateSpace(.named("timeline"))
        }.padding(.top, 14)
    }
    private func place(_ t: Double, _ k: Double, _ gap: Double) -> Double { guard let (i, _) = editor.cut.at(t) else { return 0 }; return t * k + Double(i) * gap }
    private func time(_ x: Double, _ k: Double, _ gap: Double) -> Double {
        var left = x, t = 0.0
        for p in editor.cut.pieces { let w = p.length * k; if left <= w { return t + max(0, left) / k }; left -= w + gap; t += p.length }
        return t
    }
    private func piece(_ p: Piece, width: Double, k: Double) -> some View {
        let on = editor.picked == p.id, long = editor.longs[p.file] ?? p.to, strip = editor.strips[p.file] ?? [], levels = editor.levels[p.file] ?? []
        return VStack(spacing: 0) {
            Canvas { c, s in
                guard !strip.isEmpty, long > 0 else { return }
                let w = s.height * Double(strip[0].width) / Double(strip[0].height)
                for i in 0...Int(s.width / w) {
                    let at = p.from + (Double(i) + 0.5) * w / s.width * (p.to - p.from), j = min(strip.count - 1, max(0, Int(at / long * Double(strip.count))))
                    c.draw(Image(decorative: strip[j], scale: 1), in: CGRect(x: Double(i) * w, y: 0, width: w + 0.5, height: s.height))
                }
            }.frame(height: 56)
            Canvas { c, s in
                guard !levels.isEmpty else { return }
                var bars = Path()
                for x in stride(from: 1.0, to: s.width, by: 3.5) {
                    let per = (p.to - p.from) / Double(s.width) * 100
                    let a = Int(p.from * 100 + Double(x) * per), b = max(a + 1, Int(p.from * 100 + (Double(x) + 3.5) * per))
                    guard a < levels.count else { break }
                    let v = Double(levels[a..<min(b, levels.count)].max() ?? 0), tall = Double(s.height) - 6
                    let h = max(1.5, min(1, pow(v * 3.2, 0.6)) * tall)
                    bars.addRoundedRect(in: CGRect(x: x, y: (s.height - h) / 2, width: 2, height: h), cornerSize: CGSize(width: 1, height: 1))
                }
                c.fill(bars, with: .color(.earC))
            }.frame(height: 34).background(Color.panel)
        }
        .frame(width: width).background(Color.panel).clipShape(RoundedRectangle(cornerRadius: min(10, width / 3), style: .continuous))
        .overlay(alignment: .topTrailing) { if p.speed != 1, width > 44 { Text(p.speed == 0.5 ? "½×" : String(format: "%g×", p.speed)).font(.g(11.5, 700)).foregroundStyle(Color.ink).padding(.horizontal, 6).background(Capsule().fill(Color.eyeC)).padding(5) } }
        .overlay { RoundedRectangle(cornerRadius: min(10, width / 3), style: .continuous).strokeBorder(on ? Color.bone : .clear, lineWidth: 2.5) }
        .overlay(alignment: .leading) { if on, width > 30 { handle(p, k, left: true) } }.overlay(alignment: .trailing) { if on, width > 30 { handle(p, k, left: false) } }
    }
    private func handle(_ p: Piece, _ k: Double, left: Bool) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(Color.bone).frame(width: 9, height: 90).overlay(Capsule().fill(Color.ink).frame(width: 2, height: 20)).contentShape(Rectangle().inset(by: -5)).onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { e in
                if trimming?.id != p.id { trimming = (p.id, p.from, p.to) }
                let d = e.translation.width / k * p.speed
                left ? editor.trim(p.id, from: trimming!.from + d) : editor.trim(p.id, to: trimming!.to + d)
            }.onEnded { _ in trimming = nil })
    }
}
