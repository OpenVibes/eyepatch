import AVFoundation
import SwiftUI

/// The live picture.
struct Screen: NSViewRepresentable {
    let layer: AVSampleBufferDisplayLayer
    final class Holder: NSView {
        var shown: CALayer? { didSet { oldValue?.removeFromSuperlayer(); if let shown { layer?.addSublayer(shown) }; needsLayout = true } }
        override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); shown?.frame = bounds; CATransaction.commit() }
        override var mouseDownCanMoveWindow: Bool { false }
    }
    func makeNSView(context: Context) -> Holder { let v = Holder(); v.wantsLayer = true; v.shown = layer; return v }
    func updateNSView(_ v: Holder, context: Context) { if v.shown !== layer { v.shown = layer } }
}

struct StudioView: View {
    @EnvironmentObject var studio: Studio
    @State private var spots: [String: CGPoint] = [:]
    @State private var carry: Carry?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            TopBar().frame(height: 58)
            GeometryReader { g in
                let side = max(196, min(262, g.size.width * 0.205)), room = g.size.width - 2 * side - 120, w = max(320, min(room, (g.size.height - 24) * 16 / 9))
                ZStack {
                    HStack(spacing: 60) {
                        Rail(kind: .eye, carry: carry).frame(width: side)
                        StageView().frame(width: w, height: w * 9 / 16)
                            .overlay(alignment: .leading) { Socket(kind: .eye).offset(x: -9) }.overlay(alignment: .trailing) { Socket(kind: .ear).offset(x: 9) }
                        Rail(kind: .ear, carry: carry).frame(width: side)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Cables(spots: spots, size: g.size, carry: $carry)
                }
                .overlay(alignment: .top) { Color.clear.frame(height: 1).spot("rail-top") }
                .coordinateSpace(.named("bay")).onPreferenceChange(Spots.self) { spots = $0 }
            }
            .clipped()
            VStack(spacing: 12) {
                if let t = studio.tray { TrayView(tray: t).id(t).transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 26)), removal: .opacity)) }
                Dock()
            }
            .padding(.horizontal, 20).padding(.bottom, 16).padding(.top, 6)
        }
        .background(Color.ink).foregroundStyle(Color.bone).ignoresSafeArea()
        .overlay(alignment: .bottom) { Toast().padding(.bottom, 104) }
        .overlay { if let p = studio.panel { PanelView(panel: p).ignoresSafeArea() } }
        .animation(.open, value: studio.tray).animation(.open, value: studio.panel)
        .environmentObject(studio.meter).environmentObject(studio.thumbs)
        .onAppear { if let w = ProcessInfo.processInfo.environment["EYEPATCH_WINDOW"], w != "main" { openWindow(id: w) } }
        .onOpenURL { studio.open($0) }.preferredColorScheme(.dark).tint(.eyeC)
    }
}

private struct Socket: View {
    @EnvironmentObject var studio: Studio
    let kind: Kind
    var body: some View { Circle().fill(Color.ink).overlay(Circle().strokeBorder((kind == .eye ? studio.eyeKey : studio.earKey) != nil ? (kind == .eye ? Color.eyeC : .earC) : Color(hex: 0x6B5458), lineWidth: 3.5)).frame(width: 18, height: 18).spot("socket-" + kind.rawValue) }
}

/// Scenes along the top, and what calls see.
private struct TopBar: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.openWindow) private var openWindow
    @State private var renaming: UUID?
    @State private var name = ""
    @FocusState private var typing: Bool
    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 9) { Glyph(size: 27).foregroundStyle(Color.bone); Text("Eyepatch").font(.g(18, 800)) }.padding(.leading, 82)
            Spacer(minLength: 10)
            HStack(spacing: 4) {
                ForEach(Array(studio.scenes.enumerated()), id: \.element.id) { i, s in tab(s, i) }
                Pill(symbol: "plus") { studio.addScene() }.help("A new scene, starting from this one")
            }
            Spacer(minLength: 10)
            HStack(spacing: 8) {
                CallBadge()
                Pill("Takes", symbol: "film.stack") { openWindow(id: "takes") }
                Pill(symbol: "antenna.radiowaves.left.and.right", on: studio.panel == .hubs) { studio.panel = .hubs }.help("Hubs and phones")
            }.padding(.trailing, 20)
        }
        .background(WindowDrag())
    }
    @ViewBuilder private func tab(_ s: Scene, _ i: Int) -> some View {
        let on = s.id == studio.scene.id
        if renaming == s.id {
            TextField("", text: $name).textFieldStyle(.plain).font(.g(14, 600)).focused($typing).fixedSize().padding(.horizontal, 15).frame(height: 34).background(Capsule().strokeBorder(Color.eyeC, lineWidth: 1.5))
                .onSubmit { studio.rename(s.id, name); renaming = nil }.onExitCommand { renaming = nil }.onAppear { typing = true }
        } else {
            Button { studio.go(to: s.id) } label: {
                HStack(spacing: 6) { Text(s.name).font(.g(14, 600)).lineLimit(1); if s.eye != nil { Image(systemName: "pin.fill").font(.system(size: 8.5)).opacity(0.6) } }
                    .foregroundStyle(on ? Color.ink : .dim).padding(.horizontal, 15).frame(height: 34).background(Capsule().fill(on ? Color.bone : .clear)).contentShape(Capsule())
            }
            .buttonStyle(Press()).animation(.open, value: on).help(i < 9 ? "\(s.name)  ⌘\(i + 1)" : s.name).accessibilityAddTraits(on ? .isSelected : [])
            .contextMenu {
                Button("Rename…") { name = s.name; renaming = s.id }
                Button(s.eye == nil ? "Keep this camera, microphone and voice with it" : "Let the camera and microphone go") { studio.pin(s.id, s.eye == nil) }
                Divider()
                Button("Delete", role: .destructive) { studio.removeScene(s.id) }.disabled(studio.scenes.count < 2)
            }
        }
    }
}
private struct WindowDrag: NSViewRepresentable {
    final class V: NSView { override var mouseDownCanMoveWindow: Bool { true }; override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: e) } } }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}

private struct CallBadge: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        let used = studio.cameraInUse || studio.micInUse, ready = studio.cameraLinked
        Pill(used ? "On air" : ready ? "Ready for calls" : "Set up calls", symbol: used ? "dot.radiowaves.left.and.right" : ready ? "checkmark" : "video.badge.plus", strong: !ready && !used, tint: used ? .live : ready ? .earC : nil) { studio.panel = .calls }
            .help(used ? "A call app is using \(studio.cameraInUse ? "the Eyepatch camera" : "")\(studio.cameraInUse && studio.micInUse ? " and " : "")\(studio.micInUse ? "the Eyepatch Microphone" : "")" : "")
    }
}

/// The picture, and what you can do on it.
struct StageView: View {
    @EnvironmentObject var studio: Studio
    @State private var over = false
    @State private var from: (Double, Double)?
    @State private var zoomFrom: Double?
    @State private var flash = 0.0
    @State private var still: CGImage?
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.deep
                Screen(layer: studio.stage.layer)
                if let still { Image(decorative: still, scale: 1).resizable() }
                if studio.eyeKey == nil {
                    VStack(spacing: 14) { Glyph(size: 74).foregroundStyle(Color.bone); Text("Patch in a camera").font(.g(27, 750)); Text("Click one on the left, or carry the yellow plug to it.").font(.g(14.5)).foregroundStyle(Color.dim) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(hex: 0x3D0A15))
                }
                Color.white.opacity(flash).allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3).onChanged { e in
                let d = studio.dress
                guard d.zoom > 1, !d.follow else { return }
                if from == nil { from = (d.panX, d.panY) }
                let m = abs(0.5 - 0.5 / d.zoom), k = (d.mirror ? 1.0 : -1.0) / d.zoom
                studio.dress.panX = min(m, max(-m, from!.0 + e.translation.width / g.size.width * k)); studio.dress.panY = min(m, max(-m, from!.1 - e.translation.height / g.size.height / d.zoom))
            }.onEnded { _ in from = nil })
            .gesture(MagnifyGesture().onChanged { e in
                if zoomFrom == nil { zoomFrom = studio.dress.zoom }
                if !studio.dress.follow { studio.dress.zoom = min(4, max(1, zoomFrom! * e.magnification)) }
            }.onEnded { _ in zoomFrom = nil })
        }
        .overlay(alignment: .topLeading) { if let s = studio.recordingSince { Clock(since: s).padding(14) } }
        .overlay(alignment: .bottomTrailing) {
            if over, studio.eyeHealth == .live, !studio.covered {
                Text(studio.compare ? "Before and after" : "Compare").font(.g(13, 560)).foregroundStyle(studio.compare ? Color.ink : .bone).padding(.horizontal, 12).frame(height: 30).background(Capsule().fill(studio.compare ? Color.bone : .ink.opacity(0.82)))
                    .onTapGesture { studio.compare.toggle() }.accessibilityAddTraits(.isButton).padding(14).transition(.opacity)
            }
        }
        .overlay(alignment: .bottomLeading) { if over, studio.eyeHealth == .live { Numbers().padding(14).transition(.opacity) } }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onHover { over = $0 }.animation(.hover, value: over)
        .onChange(of: studio.flash) { flash = 0.9; withAnimation(.easeOut(duration: 0.5)) { flash = 0 } }
        .onReceive(NotificationCenter.default.publisher(for: Snapshot.wants)) { _ in studio.stage.still { still = $1 } }
        .accessibilityElement(children: .contain).accessibilityLabel("Your picture")
    }
}
private struct Numbers: View {
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var meter: Meter
    var body: some View {
        Text("\(studio.eyes.first { $0.id == studio.eyeKey }?.name ?? "")\(studio.size.map { ", \(Int(min($0.width, $0.height)))p" } ?? ""), \(Int(meter.fps.rounded())) fps").font(.g(13, 560)).monospacedDigit().padding(.horizontal, 12).frame(height: 30).background(Capsule().fill(Color.ink.opacity(0.82))).help(String(format: "Each picture takes %.0f ms to dress", meter.cost))
    }
}
private struct Clock: View {
    let since: Date
    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { t in
            let s = max(0, Int(t.date.timeIntervalSince(since)))
            HStack(spacing: 8) { Circle().fill(Color.live).frame(width: 10, height: 10); Text(s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)).font(.g(14, 650)).monospacedDigit() }
                .padding(.horizontal, 13).frame(height: 32).background(Capsule().fill(Color.ink.opacity(0.85)))
        }
    }
}

private struct Dock: View {
    @EnvironmentObject var studio: Studio
    private let trays: [(Studio.Tray, String, String)] = [
        (.look, "Look", "sun.max"), (.effects, "Effects", "wand.and.stars"), (.backdrop, "Backdrop", "photo"), (.frame, "Frame", "crop"), (.you, "You", "eyeglasses"), (.screen, "On screen", "textformat"),
        (.guest, "Second", "pip"), (.voice, "Voice", "waveform"), (.play, "Play", "party.popper"), (.camera, "Camera", "camera.aperture"),
    ]
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) { ForEach(trays, id: \.0) { t, n, s in DockButton(name: n, symbol: s, on: studio.tray == t) { studio.tray = studio.tray == t ? nil : t } } }
                .padding(5).background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.panel))
            HStack(spacing: 2) {
                DockButton(name: studio.covered ? "Uncover" : "Cover", symbol: "glyph", on: studio.covered, hint: "Drops the patch: no picture, no sound  ⌃⌥⌘P") { studio.cover() }
                DockButton(name: "Listen", symbol: studio.listening ? "headphones" : "headphones.slash", on: studio.listening, hint: "Hear yourself as others do. Use headphones.") { studio.listening.toggle() }
                DockButton(name: "Picture", symbol: "camera.shutter.button", hint: "Saves a picture and copies it  ⌘S") { studio.snapshot() }
                DockButton(name: studio.recordingSince == nil ? "Record" : "Stop", symbol: studio.recordingSince == nil ? "record.circle.fill" : "stop.fill", red: true, hint: "⌘R") { studio.record() }
            }
            .padding(5).background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.panel))
        }
    }
}

struct Toast: View {
    @EnvironmentObject var studio: Studio
    var body: some View {
        ZStack {
            if let n = studio.notice {
                Text(n.text).font(.g(14, 560)).foregroundStyle(n.bad ? Color.bone : .ink).multilineTextAlignment(.center).padding(.horizontal, 18).padding(.vertical, 11).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(n.bad ? Color(hex: 0x9C1F1B) : .bone)).frame(maxWidth: 520)
                    .transition(.opacity.combined(with: .offset(y: 14))).onTapGesture { studio.notice = nil }
                    .task(id: n.id) { try? await Task.sleep(for: .seconds(n.bad ? 6 : 2.6)); if studio.notice?.id == n.id { studio.notice = nil } }
            }
        }.animation(.open, value: studio.notice)
    }
}

// MARK: - Panels

private struct PanelView: View {
    @EnvironmentObject var studio: Studio
    let panel: Studio.Panel
    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture { studio.panel = nil }.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 18) {
                HStack { Text(panel == .hubs ? "Hubs and phones" : "Eyepatch in your calls").font(.g(24, 780)); Spacer(); Pill(symbol: "xmark") { studio.panel = nil }.keyboardShortcut(.cancelAction) }
                if panel == .hubs { Hubs() } else { Calls() }
            }
            .padding(24).frame(width: 560).background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color.panel)).transition(.scale(scale: 0.94).combined(with: .opacity))
        }.transition(.opacity)
    }
}

private struct Hubs: View {
    @EnvironmentObject var studio: Studio
    @State private var address = ""
    @State private var code = ""
    var body: some View {
        ForEach(studio.hubs) { h in
            HStack(spacing: 12) {
                Circle().fill(h.online ? Color.earC : .track).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 1) { Text(h.info.name).font(.g(15.5, 620)); Text(h.problem ?? "\(h.eyes.count) camera\(h.eyes.count == 1 ? "" : "s"), \(h.ears.count) microphone\(h.ears.count == 1 ? "" : "s")").font(.g(12.5)).foregroundStyle(Color.dim) }
                Spacer()
                if !h.info.legacy, let u = URL(string: h.info.address + "/app/") { Pill("Open", symbol: "safari") { NSWorkspace.shared.open(u) } }
                Pill("Forget") { studio.remove(h) }
            }
            .padding(14).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.ink))
        }
        VStack(alignment: .leading, spacing: 10) {
            Text(studio.hubs.isEmpty ? "A hub shares the cameras and microphones of any computer on your network, and every phone paired with it." : "Pair another hub").font(.g(14)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Field("my-server:8970", $address)
                Field("Code", $code, width: 116)
                Pill(studio.joining ? "Pairing…" : "Pair", strong: true) { studio.join(address, code: code, key: "") }.disabled(address.isEmpty || studio.joining)
            }.onSubmit { studio.join(address, code: code, key: "") }
            Text("The code is on the hub's own page, under Devices. A phone pairs with the same hub, and turns up here by itself.").font(.g(13)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct Calls: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        row("Camera", "web.camera", ok: studio.cameraLinked, text: camera) {
            switch studio.camera {
            case .needsApproval: Pill("Open Settings", strong: true) { studio.openCameraSettings() }
            case .notInstalled where Studio.hasExtension, .failed: Pill("Install", strong: true) { studio.installCamera() }
            default: EmptyView()
            }
        }
        row("Microphone", "mic", ok: studio.micInstalled, text: studio.micInstalled ? (studio.micInUse ? "A call is listening." : "Pick Eyepatch Microphone in your call app.") : Studio.driver == nil ? "This copy was built without it. Your call app can use the microphone itself." : "Gives calls the microphone you patched in, cleaned up. Terminal opens and asks for your Mac's password.") {
            if studio.micInstalled { Pill("Remove") { studio.installMic(remove: true) } } else if Studio.driver != nil { Pill("Install", strong: true) { studio.installMic() } }
        }
        row("Clean window", "macwindow", ok: nil, text: "Only the picture, for sharing as a window or for a second screen.") { Pill("Open") { openWindow(id: "clean"); studio.panel = nil } }
        HStack { Switch("Open Eyepatch when I log in", $studio.openAtLogin); Spacer(); Text("⌃⌥⌘P covers, ⌃⌥⌘N next scene, from any app").font(.g(12.5)).foregroundStyle(Color.dim) }
    }
    private var camera: String {
        switch studio.camera {
        case .checking, .installing: return "One moment…"
        case .notInstalled: return Studio.hasExtension ? "Adds a camera named Eyepatch to every call app." : "This copy was built without the call camera. Share the clean window below, or build Eyepatch with your own team."
        case .needsApproval: return "macOS wants your yes: Login Items & Extensions, By App, Eyepatch, then switch the camera on."
        case .needsReboot: return "Restart the Mac to finish."
        case .failed(let t): return t
        case .ready: return studio.cameraInUse ? "A call is watching." : studio.cameraLinked ? "Pick Eyepatch as the camera in Meet, Zoom, FaceTime or anything else." : "Connecting…"
        }
    }
    private func row<B: View>(_ name: String, _ symbol: String, ok: Bool?, text: String, @ViewBuilder _ button: () -> B) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium)).foregroundStyle(ok == true ? Color.earC : .bone).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) { Text(name).font(.g(15.5, 620)); Text(text).font(.g(13)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 8); button()
        }.padding(14).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.ink))
    }
}
