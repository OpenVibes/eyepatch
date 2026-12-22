import Combine
import SwiftUI

@main struct EyepatchApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @StateObject private var studio = Self.studio
    static let studio: Studio = {
        do { return try Studio() } catch {
            let a = NSAlert(); a.messageText = "Eyepatch can't draw on this Mac"; a.informativeText = error.localizedDescription; a.runModal(); exit(1)
        }
    }()
    var body: some SwiftUI.Scene {
        Window("Eyepatch", id: "main") { StudioView().environmentObject(studio).frame(minWidth: 1060, minHeight: 700).background(Named("main")) }
            .windowStyle(.hiddenTitleBar).defaultSize(width: 1320, height: 860).commands { Menus(studio: studio) }
        Window("Takes", id: "takes") { TakesView().environmentObject(studio).frame(minWidth: 940, minHeight: 640).background(Named("takes")) }.windowStyle(.hiddenTitleBar).defaultSize(width: 1180, height: 800)
        Window("Eyepatch, clean", id: "clean") { CleanWindow().environmentObject(studio).background(Named("clean")) }.windowStyle(.hiddenTitleBar).defaultSize(width: 960, height: 540).windowResizability(.contentMinSize)
        MenuBarExtra { Quick().environmentObject(studio) } label: { MenuGlyph().environmentObject(studio) }
    }
}
/// Gives the window a name the studio can look for.
private struct Named: NSViewRepresentable {
    let id: String
    init(_ id: String) { self.id = id }
    final class V: NSView { var id = ""; override func viewDidMoveToWindow() { window?.identifier = .init(id + "-window"); window?.backgroundColor = NSColor(cgColor: .hex(0x140D0E)); window?.isMovableByWindowBackground = id == "clean"; if id == "clean" { window?.contentAspectRatio = NSSize(width: 16, height: 9) } } }
    func makeNSView(context: Context) -> V { let v = V(); v.id = id; return v }
    func updateNSView(_ v: V, context: Context) {}
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { Snapshot.start() }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { false }   // a call may still be watching
}

private struct MenuGlyph: View { @EnvironmentObject var studio: Studio; var body: some View { Image(nsImage: { let i = NSImage(named: "Glyph")!.copy() as! NSImage; i.size = NSSize(width: 19, height: 19); i.isTemplate = true; return i }()).opacity(studio.covered ? 0.45 : 1).accessibilityLabel("Eyepatch") } }

private struct Quick: View {
    @EnvironmentObject var studio: Studio
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Open Eyepatch") { openWindow(id: "main"); NSApp.activate() }
        Divider()
        Button(studio.covered ? "Uncover" : "Cover") { studio.cover() }
        Button(studio.recordingSince == nil ? "Record" : "Stop recording") { studio.record() }
        Picker("Scene", selection: Binding(get: { studio.scene.id }, set: { studio.go(to: $0) })) { ForEach(studio.scenes) { Text($0.name).tag($0.id) } }
        Picker("Camera", selection: Binding(get: { studio.eyeKey }, set: { studio.patch(eye: $0) })) { Text("None").tag(String?.none); ForEach(studio.eyes) { Text($0.name).tag(String?.some($0.id)) } }
        Picker("Microphone", selection: Binding(get: { studio.earKey }, set: { studio.patch(ear: $0) })) { Text("None").tag(String?.none); ForEach(studio.ears) { Text($0.name).tag(String?.some($0.id)) } }
        Divider()
        Button("Quit Eyepatch") { NSApp.terminate(nil) }
    }
}

private struct Menus: Commands {
    @ObservedObject var studio: Studio
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Scene") { studio.addScene() }.keyboardShortcut("n")
            Button("Takes") { openWindow(id: "takes") }.keyboardShortcut("t")
            Button("Clean Window") { openWindow(id: "clean") }.keyboardShortcut("w", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) { Button("Save a Picture") { studio.snapshot() }.keyboardShortcut("s") }
        CommandMenu("Studio") {
            Button(studio.recordingSince == nil ? "Record" : "Stop Recording") { studio.record() }.keyboardShortcut("r")
            Button(studio.covered ? "Uncover" : "Cover") { studio.cover() }.keyboardShortcut("p")
            Button(studio.listening ? "Stop Listening" : "Listen to Yourself") { studio.listening.toggle() }.keyboardShortcut("l")
            Button("Before and After") { studio.compare.toggle() }.keyboardShortcut("b")
            Button("Script Only You See") { Prompter.shared.toggle(studio) }.keyboardShortcut("k")
            Divider()
            ForEach(Array(Catalog.reactions.enumerated()), id: \.element.id) { i, r in Button("\(r.emoji) \(r.name)") { studio.react(r.id) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [.command, .option]) }
        }
        CommandMenu("Scenes") {
            ForEach(Array(studio.scenes.prefix(9).enumerated()), id: \.element.id) { i, s in Button(s.name) { studio.go(to: s.id) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)"))) }
            Divider()
            Button("Next Scene") { studio.nextScene() }.keyboardShortcut("]")
        }
    }
}

/// Only the picture.
private struct CleanWindow: View {
    @EnvironmentObject var studio: Studio
    @State private var still: CGImage?   // only in layout checks: a live layer can't be drawn to a file
    var body: some View {
        Screen(layer: studio.stage.second).overlay { if let still { Image(decorative: still, scale: 1).resizable().scaledToFit() } }.background(.black).ignoresSafeArea().frame(minWidth: 320, minHeight: 180).aspectRatio(16 / 9, contentMode: .fit)
            .onReceive(NotificationCenter.default.publisher(for: Snapshot.wants)) { _ in studio.stage.still { still = $1 }; let r = studio.stage.second.sampleBufferRenderer; NSLog("Clean window: %@, ready %d", r.status == .rendering ? "rendering" : "status \(r.status.rawValue) \(String(describing: r.error))", r.isReadyForMoreMediaData ? 1 : 0) }
            .onAppear { studio.stage.mirrorTo(second: true) }.onDisappear { studio.stage.mirrorTo(second: false) }
    }
}

/// A script that rolls near the camera. It stays out of screen shares and recordings.
@MainActor final class Prompter: NSObject, NSWindowDelegate {
    static let shared = Prompter()
    private var panel: NSPanel?
    func toggle(_ studio: Studio) {
        if let panel { panel.close(); self.panel = nil; return }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 250), styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true; p.titleVisibility = .hidden; p.isFloatingPanel = true; p.level = .floating; p.hidesOnDeactivate = false; p.sharingType = .none; p.isReleasedWhenClosed = false; p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; p.backgroundColor = NSColor(cgColor: .hex(0x140D0E)); p.delegate = self
        p.identifier = NSUserInterfaceItemIdentifier("script-window"); p.contentView = NSHostingView(rootView: Script())
        if let s = NSScreen.main?.visibleFrame { p.setFrameOrigin(NSPoint(x: s.midX - 310, y: s.maxY - 252)) }
        p.orderFrontRegardless(); panel = p
    }
    func windowWillClose(_ n: Notification) { panel = nil }
}
private struct Script: View {
    @AppStorage("script") private var text = ""
    @AppStorage("scriptSize") private var size = 27.0
    @AppStorage("scriptSpeed") private var speed = 0.35
    @State private var rolling = false
    @State private var at = 0.0
    @State private var tall = 0.0
    @State private var last: Date?
    private let beat = Timer.publish(every: 1.0 / 60, on: .main, in: .common).autoconnect()
    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { g in
                if rolling {
                    Text(text).font(.g(size, 560)).lineSpacing(size * 0.3).foregroundStyle(Color.bone).frame(width: g.size.width - 48, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        .background(GeometryReader { t in Color.clear.onAppear { tall = t.size.height }.onChange(of: t.size.height) { _, h in tall = h } }).offset(x: 24, y: g.size.height * 0.36 - at)
                } else {
                    TextEditor(text: $text).font(.g(size * 0.72)).scrollContentBackground(.hidden).foregroundStyle(Color.bone).padding(.horizontal, 18).padding(.top, 30)
                        .overlay(alignment: .topLeading) { if text.isEmpty { Text("Paste or type your script. Only you can see this window, also when you share your screen.").font(.g(size * 0.72)).foregroundStyle(Color.dim).padding(.horizontal, 23).padding(.top, 30).allowsHitTesting(false) } }
                }
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)).clipped()
            HStack(spacing: 18) {
                Pill(rolling ? "Stop" : "Roll", symbol: rolling ? "stop.fill" : "play.fill", strong: true) { rolling.toggle(); at = 0; last = nil }.disabled(text.isEmpty)
                Dial("Speed", $speed, home: 0.35, width: 130); Dial("Size", $size, 16...56, home: 27, width: 130) { "\(Int($0))" }
                Spacer()
            }.padding(.horizontal, 18).padding(.vertical, 10).background(Color.panel)
        }
        .preferredColorScheme(.dark).ignoresSafeArea()
        .onReceive(beat) { now in guard rolling else { return }; at += (last.map { now.timeIntervalSince($0) } ?? 0) * (8 + speed * 110) * size / 27; last = now; if at > tall + 40 { rolling = false } }
    }
}

/// EYEPATCH_SNAPSHOT=/x.png draws the window to a file and quits: a layout check without screen recording permission.
enum Snapshot {
    static let wants = Notification.Name("eyepatch.snapshot")
    @MainActor static func start() {
        let e = ProcessInfo.processInfo.environment
        guard let path = e["EYEPATCH_SNAPSHOT"] else { return }
        let s = EyepatchApp.studio
        if let t = e["EYEPATCH_SCENE"], let x = s.scenes.first(where: { $0.name == t }) { s.go(to: x.id) }
        if let d = e["EYEPATCH_DRESS"], let x = try? JSONDecoder().decode(Dress.self, from: Data(d.utf8)) { s.dress = x }
        s.tray = e["EYEPATCH_TRAY"].flatMap(Studio.Tray.init); s.panel = e["EYEPATCH_PANEL"] == "hubs" ? .hubs : e["EYEPATCH_PANEL"] == "calls" ? .calls : nil
        let wait = Double(e["EYEPATCH_WAIT"] ?? "") ?? 6, id = e["EYEPATCH_WINDOW"] ?? "main"
        if id == "script" { Prompter.shared.toggle(s) }
        if e["EYEPATCH_COVER"] != nil { DispatchQueue.main.asyncAfter(deadline: .now() + wait - 2) { s.cover() } }
        if let r = e["EYEPATCH_RECORD"].flatMap(Double.init) { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { s.record(); DispatchQueue.main.asyncAfter(deadline: .now() + r) { s.record() } } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main-window" }) else { return }
            w.setContentSize(NSSize(width: Double(e["EYEPATCH_WIDTH"] ?? "") ?? 1320, height: Double(e["EYEPATCH_HEIGHT"] ?? "") ?? 860))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            NotificationCenter.default.post(name: wants, object: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                if let v = NSApp.windows.first(where: { $0.identifier?.rawValue == id + "-window" })?.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: r)
                    try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
                NSApp.terminate(nil)
            }
        }
    }
}
