import SwiftUI

/// Little pictures of what each choice would look like, taken from the camera you're on.
@MainActor final class Samples: ObservableObject {
    @Published private(set) var images: [String: CGImage] = [:]
    private var task: Task<Void, Never>?, stage: Sampler?
    func show(_ stage: Sampler, mask: Bool = false, face: Bool = false, _ all: [(String, (inout Dress) -> Void)]) {
        task?.cancel()
        self.stage = stage; stage.peek(mask: mask, face: face)
        task = Task {
            while !Task.isCancelled {
                for (id, change) in all {
                    guard !Task.isCancelled else { return }
                    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                        var done = false
                        stage.sample(change) { i in self.images[id] = i; if !done { done = true; c.resume() } }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { if !done { done = true; c.resume() } }
                    }
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
    func stop() { task?.cancel(); stage?.peek(mask: false, face: false) }
}

struct TrayView: View {
    @EnvironmentObject var studio: Studio
    let tray: Studio.Tray
    var body: some View {
        Group {
            switch tray {
            case .look: LookTray()
            case .effects: EffectsTray()
            case .backdrop: BackdropTray()
            case .frame: FrameTray()
            case .you: YouTray()
            case .screen: ScreenTray()
            case .guest: GuestTray()
            case .voice: VoiceTray()
            case .play: PlayTray()
            case .camera: CameraTray()
            }
        }
        .padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.panel)).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Controls in rows that wrap.
struct Flow: Layout {
    var gap = 24.0, row = 14.0
    private func place(_ w: Double, _ views: Subviews) -> ([CGPoint], CGSize) {
        var at: [CGPoint] = [], x = 0.0, y = 0.0, h = 0.0, line: [Int] = [], sizes = views.map { $0.sizeThatFits(.unspecified) }, wide = 0.0
        func close() { for i in line { at[i].y = y + (h - sizes[i].height) / 2 }; line = [] }
        for i in views.indices {
            if x > 0, x + sizes[i].width > w { close(); y += h + row; x = 0; h = 0 }
            at.append(CGPoint(x: x, y: 0)); line.append(i); x += sizes[i].width + gap; h = max(h, sizes[i].height); wide = max(wide, x - gap)
        }
        close(); _ = sizes.popLast()
        return (at, CGSize(width: wide, height: y + h))
    }
    func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize { let r = place(p.width ?? .infinity, s).1; return CGSize(width: p.width.map { max($0.isFinite ? $0 : r.width, r.width) } ?? r.width, height: r.height) }
    func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
        for (v, q) in zip(s, place(b.width, s).0) { v.place(at: CGPoint(x: b.minX + q.x, y: b.minY + q.y), proposal: .unspecified) }
    }
}
private struct Controls<C: View>: View { @ViewBuilder var content: C; var body: some View { Flow { content }.padding(.horizontal, 18) } }
private func signed(_ v: Double) -> String { let n = Int((v * 100).rounded()); return n > 0 ? "+\(n)" : "\(n)" }

private struct LookTray: View {
    @EnvironmentObject var studio: Studio
    @StateObject private var samples = Samples()
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Strip { ForEach(Catalog.looks, id: \.id) { l in Tile(name: l.name, image: samples.images[l.id], on: studio.dress.look == l.id) { studio.dress.look = l.id } } }
            Controls {
                Dial("Light", $studio.dress.light, -1...1, show: signed); Dial("Contrast", $studio.dress.contrast, -1...1, show: signed); Dial("Warmth", $studio.dress.warmth, -1...1, show: signed); Dial("Colour", $studio.dress.colour, -1...1, show: signed); Dial("Dark edges", $studio.dress.vignette)
                Dial("Light on my face", $studio.dress.faceLight); Dial("Soft skin", $studio.dress.softSkin); Dial("Clean up grain", $studio.dress.clean); Dial("Sharpen", $studio.dress.sharpen)
                Switch("Balance by itself", $studio.dress.autoLight)
            }
        }
        .onAppear { samples.show(studio.stage, Catalog.looks.map { l in (l.id, { $0.look = l.id }) }) }.onDisappear { samples.stop() }
    }
}

private struct EffectsTray: View {
    @EnvironmentObject var studio: Studio
    @StateObject private var samples = Samples()
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Strip { ForEach(Catalog.effects) { e in Tile(name: e.name, image: samples.images[e.id], on: studio.dress.effect == e.id) { studio.dress.effect = e.id; studio.dress.strength = e.strength } } }
            Controls {
                Dial("Strength", $studio.dress.strength, home: Catalog.effects.first { $0.id == studio.dress.effect }?.strength ?? 1)
                Labelled("On") { Choice(items: [(Dress.Where.all, "Everything"), (.me, "Only me"), (.room, "Only the room")], value: $studio.dress.on) }
                Labelled("In the air") { Choice(items: Catalog.air.map { ($0.id, $0.name) }, value: $studio.dress.air) }
            }
        }
        .onAppear { samples.show(studio.stage, Catalog.effects.map { e in (e.id, { $0.effect = e.id; $0.strength = e.strength }) }) }.onDisappear { samples.stop() }
    }
}

private struct BackdropTray: View {
    @EnvironmentObject var studio: Studio
    @StateObject private var samples = Samples()
    private func go(_ b: Dress.Back) { studio.dress.back = b }
    var body: some View {
        let d = studio.dress
        VStack(alignment: .leading, spacing: 14) {
            Strip {
                Tile(name: "My room", image: samples.images["none"], on: d.back == .none) { go(.none) }
                Tile(name: "Blurred", image: samples.images["blur"], on: d.back == .blur) { go(.blur) }
                Tile(name: "In grey", image: samples.images["grey"], on: d.back == .grey) { go(.grey) }
                Tile(name: "A colour", fill: Color(css: d.fill), symbol: "paintpalette", on: d.back == .colour) { go(.colour) }
                Tile(name: "Your picture", fill: .hover, symbol: "plus") { studio.ownPicture() }
                ForEach(studio.ownPictures, id: \.self) { p in Tile(name: "Yours", url: URL(fileURLWithPath: p), on: d.back == .picture && d.picture == p) { studio.dress.picture = p; go(.picture) }.contextMenu { Button("Remove") { try? FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil); if d.picture == p { go(.none) }; studio.objectWillChange.send() } } }
                ForEach(Catalog.backdrops) { b in Tile(name: b.title, url: Catalog.folder.appendingPathComponent("thumbs/\(b.id).webp"), on: d.back == .picture && d.picture == b.id) { studio.dress.picture = b.id; go(.picture) }.help("\(b.title), by \(b.by), \(b.license)") }
            }
            Controls {
                switch d.back {
                case .blur: Dial("Blur", $studio.dress.blur, home: 0.5)
                case .picture: Dial("Blur", $studio.dress.blur, home: 0.5); Switch("Moves with my head", $studio.dress.drift)
                case .colour: Labelled("Colour") { Swatches(items: Catalog.fills.map { ($0.1, $0.1) }, value: $studio.dress.fill); ColorPicker("", selection: Binding(get: { Color(css: d.fill) }, set: { studio.dress.fill = $0.css }), supportsOpacity: false).labelsHidden() }
                default: Text(d.back == .none ? "Pick a room, a painting, or a colour. It stays behind you." : "Your room loses its colour, you keep yours.").font(.g(13)).foregroundStyle(Color.dim).frame(height: 42)
                }
                if d.back != .none { Dial("Softer edge", $studio.dress.edge, home: 0.4) }
            }
        }
        .onAppear { samples.show(studio.stage, mask: true, [("none", { $0.back = .none }), ("blur", { $0.back = .blur; $0.blur = 0.6 }), ("grey", { $0.back = .grey })]) }.onDisappear { samples.stop() }
    }
}
extension Color { var css: String { guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#5B1020" }; return String(format: "#%02X%02X%02X", Int(c.redComponent * 255 + 0.5), Int(c.greenComponent * 255 + 0.5), Int(c.blueComponent * 255 + 0.5)) } }

private struct FrameTray: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        let d = studio.dress, room = abs(0.5 - 0.5 / d.zoom)
        Controls {
            Switch("Follow my face", $studio.dress.follow)
            if d.follow { Dial("How close", $studio.dress.tight, home: 0.4) } else {
                Dial("Zoom", $studio.dress.zoom, 1...4, home: 1) { String(format: "%.1f×", $0) }
                Dial("Left and right", Binding(get: { room > 0 ? min(1, max(-1, d.panX / room)) : 0 }, set: { studio.dress.panX = $0 * room }), -1...1, show: signed).opacity(d.zoom > 1 ? 1 : 0.4).disabled(d.zoom <= 1)
                Dial("Up and down", Binding(get: { room > 0 ? min(1, max(-1, -d.panY / room)) : 0 }, set: { studio.dress.panY = -$0 * room }), -1...1, show: signed).opacity(d.zoom > 1 ? 1 : 0.4).disabled(d.zoom <= 1)
            }
            Pill("Mirror", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", on: d.mirror) { studio.dress.mirror.toggle() }
            Pill("Turn", symbol: "rotate.right") { studio.dress.turn = (d.turn + 1) % 4 }
            Pill("Put it back", symbol: "arrow.counterclockwise") { studio.dress.zoom = 1; studio.dress.panX = 0; studio.dress.panY = 0; studio.dress.turn = 0; studio.dress.mirror = false; studio.dress.follow = false }
            Text("Or pinch and drag the picture itself.").font(.g(13)).foregroundStyle(Color.dim)
        }.padding(.vertical, 6)
    }
}

private struct YouTray: View {
    @EnvironmentObject var studio: Studio
    @StateObject private var samples = Samples()
    private let paints = [("none", "")] + Catalog.paints.map { ($0.id, $0.hex) }
    var body: some View {
        let d = studio.dress
        VStack(alignment: .leading, spacing: 14) {
            Strip { ForEach(Catalog.props) { p in Tile(name: p.name, image: samples.images[p.id], on: d.prop == p.id) { studio.dress.prop = p.id } } }
            Controls {
                Labelled("Outline") { Swatches(items: paints, value: $studio.dress.outline) }
                if d.outline != "none" { Dial("Thickness", $studio.dress.outlineWidth, home: 0.4, width: 120) }
                Labelled("Light from behind") { Swatches(items: paints.filter { $0.0 != "ink" }, value: $studio.dress.rim) }
                if d.rim != "none" { Dial("Side", $studio.dress.rimSide, -1...1, home: 1, width: 120) { $0 < -0.2 ? "Left" : $0 > 0.2 ? "Right" : "Above" }; Dial("Strength", $studio.dress.rimStrength, home: 0.7, width: 120) }
            }
        }
        .onAppear { samples.show(studio.stage, face: true, Catalog.props.map { p in (p.id, { $0.prop = p.id }) }) }.onDisappear { samples.stop() }
    }
}

private struct ScreenTray: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Controls {
            Labelled("Name") { Field("Your name", $studio.dress.name, width: 170); Field("What you do", $studio.dress.line, width: 190); Choice(items: Catalog.tags.map { ($0.id, $0.name) }, value: $studio.dress.tag) }
            Switch("Captions", $studio.dress.captions); Switch("Clock", $studio.dress.clock)
            Labelled("Countdown") {
                HStack(spacing: 6) {
                    ForEach([1, 5, 10, 25], id: \.self) { m in Pill("\(m) min") { studio.timerEnds = Date().addingTimeInterval(Double(m) * 60) } }
                    if studio.timerEnds != nil { Pill("Stop", symbol: "xmark") { studio.timerEnds = nil } }
                }
            }
            Pill("Script only you see", symbol: "text.alignleft") { Prompter.shared.toggle(studio) }
        }.padding(.vertical, 6)
    }
}

private struct GuestTray: View {
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var thumbs: Thumbs
    var body: some View {
        let d = studio.dress
        VStack(alignment: .leading, spacing: 14) {
            Strip {
                Tile(name: "No second camera", fill: .hover, symbol: "circle.slash", on: d.guest == nil) { studio.dress.guest = nil }
                ForEach(studio.eyes.filter { $0.id != studio.eyeKey && $0.online }) { r in Tile(name: r.name, image: thumbs.images[r.id], fill: .hover, symbol: thumbs.images[r.id] == nil ? r.symbol : "", on: d.guest == r.id) { studio.dress.guest = r.id } }
            }
            if d.guest != nil {
                Controls {
                    Choice(items: [(Dress.Layout.round, "Round"), (.corner, "Corner"), (.side, "Side by side"), (.behind, "Behind me")], value: $studio.dress.layout)
                    if d.layout == .round || d.layout == .corner {
                        Labelled("Where") { Choice(items: [(0, "↖"), (1, "↗"), (2, "↙"), (3, "↘")], value: $studio.dress.guestCorner) }
                        Dial("Size", $studio.dress.guestSize, 0.15...0.5, home: 0.3, width: 130)
                    }
                    if d.layout != .behind { Pill("Swap them", symbol: "arrow.triangle.swap", on: d.swap) { studio.dress.swap.toggle() } }
                    if case .trouble(let t) = studio.guestHealth { Text(t).font(.g(13)).foregroundStyle(Color.live) }
                }
            } else { Text("Put a second camera, a screen or a film in the picture: your desk, your slides, a guest on a phone.").font(.g(13)).foregroundStyle(Color.dim).padding(.horizontal, 18) }
        }
    }
}

private struct VoiceTray: View {
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var meter: Meter
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Controls {
                Labelled("Noise filter") { Choice(items: [(Voice.Filter.off, "Off"), (.rnnoise, "Steady"), (.isolation, "Only my voice")], value: $studio.tone.filter) }
                Text(studio.tone.filter == .rnnoise ? (studio.earHealth == .live ? "Takes \(Int(meter.quietBy.rounded())) dB of noise away" : "RNNoise: fans, keys and hum go, 10 ms late") : studio.tone.filter == .isolation ? "Apple's voice model: barking dogs go too, a little slower" : "Your microphone as it is").font(.g(13)).monospacedDigit().foregroundStyle(Color.dim)
                Labelled("Tone") { Choice(items: Catalog.tones.map { ($0.id, $0.name) }, value: $studio.tone.tone) }
                Labelled("Sound like") { Choice(items: Catalog.characters.map { ($0.id, $0.name) }, value: $studio.tone.character) }
                Dial("Even out", $studio.tone.even, home: 0.4); Dial("Hush between words", $studio.tone.gate); Dial("Loudness", $studio.tone.volume, 0...2, home: 1)
                Dial("Wait for the picture", $studio.tone.delay, 0...500) { "\(Int($0)) ms" }
            }
        }.padding(.vertical, 6)
    }
}

private struct PlayTray: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Controls {
            HStack(spacing: 8) {
                ForEach(Catalog.reactions, id: \.id) { r in
                    Button { studio.react(r.id) } label: { Text(r.emoji).font(.system(size: 30)).frame(width: 56, height: 56).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.hover)) }.buttonStyle(Press()).help(r.name).accessibilityLabel(r.name)
                }
            }
            HStack(spacing: 8) { ForEach(Pads.all, id: \.id) { p in Pill(p.name, symbol: p.symbol) { studio.play(p.id) } } }
            Switch("Hand signs", $studio.hands)
            Text("Peace throws confetti, a thumb up a thumb, horns fire.").font(.g(13)).foregroundStyle(Color.dim)
        }.padding(.vertical, 6)
    }
}

private struct CameraTray: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        Group {
            if let (link, e) = studio.eyeSource {
                VStack(alignment: .leading, spacing: 14) {
                    Controls {
                        if let q = e.qualities, q.count > 1 { Labelled("Picture") { Choice(items: q.map { ($0, $0) }, value: Binding(get: { e.quality ?? q[0] }, set: { v in studio.ask { try await $0.quality($1, v) } })) } }
                        if let p = e.phone { phone(p) }
                        if let f = e.focus {
                            Labelled("Focus") {
                                HStack(spacing: 6) {
                                    Pill("By itself", on: f.auto) { studio.ask { try await $0.focus($1, "auto") } }
                                    Pill(f.finding ? "Looking for it…" : "Find the sharpest", symbol: "viewfinder") { studio.ask { try await $0.focus($1, "find") } }.disabled(f.finding)
                                }
                            }
                        }
                        if !studio.knobs.isEmpty { Pill("Put them back", symbol: "arrow.counterclockwise") { studio.ask { l, id in let k = try await l.resetKnobs(id); await MainActor.run { studio.knobs = k } } } }
                        Text(link.info.name).font(.g(13)).foregroundStyle(Color.dim)
                    }
                    if !studio.knobs.isEmpty { ScrollView { Controls { ForEach(studio.knobs) { knob($0) } } }.frame(height: studio.knobs.count > 8 ? 132 : 46) }
                }
                .task(id: e.id) { if e.controls == true { studio.loadKnobs() } }
            } else if studio.eyeKey == "screen" {
                Controls { Pill("Pick another screen or window", symbol: "macwindow") { ScreenEye.shared.choose() }; Text("Eyepatch only sees what you pick.").font(.g(13)).foregroundStyle(Color.dim) }
            } else if studio.eyeKey?.hasPrefix("file:") == true {
                Controls { Pill("Pick another film or picture", symbol: "film") { studio.addFilm() }; Pill("Take it out of the bay", symbol: "minus") { if let k = studio.eyeKey { studio.patch(eye: nil); studio.films = studio.films.filter { "file:" + $0 != k } } } }
            } else { Text(studio.eyeKey == nil ? "Patch in a camera to see its own settings." : "macOS looks after this camera. Its picture settings are under Look and Frame.").font(.g(13.5)).foregroundStyle(Color.dim).padding(.horizontal, 18) }
        }.padding(.vertical, 6)
    }
    @ViewBuilder private func phone(_ p: EyeInfo.Phone) -> some View {
        if let l = p.lenses, l.count > 1 { Labelled("Lens") { Choice(items: l.map { ($0.id, $0.label) }, value: Binding(get: { p.lens ?? l[0].id }, set: { v in studio.ask { try await $0.phone($1, ["lens": v]) } })) } }
        if let lens = p.lenses?.first(where: { $0.id == p.lens }), let top = lens.max_zoom, top > 1 { PhoneZoom(range: (lens.min_zoom ?? 1)...min(top, 10), value: p.zoom ?? 1) }
        if p.has_torch == true { Pill("Torch", symbol: "flashlight.on.fill", on: p.torch == true) { studio.ask { try await $0.phone($1, ["torch": p.torch != true]) } } }
        if let b = p.battery { Text("\(p.model ?? "Phone"), \(b)%\(p.charging == true ? ", charging" : "")").font(.g(13)).foregroundStyle(b < 15 && p.charging != true ? Color.live : .dim) }
    }
    @ViewBuilder private func knob(_ k: Knob) -> some View {
        let v = Binding(get: { studio.knobs.first { $0.id == k.id }?.value ?? k.value }, set: { studio.turn(k.id, $0) })
        Group {
            if k.kind == "bool" { Switch(k.name, Binding(get: { v.wrappedValue != 0 }, set: { v.wrappedValue = $0 ? 1 : 0 })) }
            else if k.kind == "menu" { Labelled(k.name) { Picker("", selection: v) { ForEach(k.menu, id: \.self) { Text($0.name).tag($0.value) } }.labelsHidden().fixedSize() } }
            else if k.max > k.min { Dial(k.name, Binding(get: { Double(v.wrappedValue) }, set: { let n = Int(($0 / Double(max(1, k.step))).rounded()) * max(1, k.step); if n != v.wrappedValue { v.wrappedValue = min(k.max, max(k.min, n)) } }), Double(k.min)...Double(k.max), home: Double(k.default)) { "\(Int($0))" } }
        }.disabled(k.inactive).opacity(k.inactive ? 0.4 : 1)
    }
}
private struct PhoneZoom: View {
    @EnvironmentObject var studio: Studio
    let range: ClosedRange<Double>
    @State var value: Double
    @State private var sent = Date.distantPast
    var body: some View {
        Dial("Phone zoom", $value, range, home: 1) { String(format: "%.1f×", $0) }.onChange(of: value) { _, v in
            Task { if Date().timeIntervalSince(sent) < 0.12 { try? await Task.sleep(for: .milliseconds(130)) }; guard v == value else { return }; sent = Date(); studio.ask { try await $0.phone($1, ["zoom": (v * 100).rounded() / 100]) } }
        }
    }
}
