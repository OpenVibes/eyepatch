import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// One camera or microphone in the bay.
struct Row: Identifiable, Equatable {
    var id: String, name: String, detail: String, place: String
    var online = true, live = false, trouble = false, symbol = "", eye: EyeInfo? = nil
}

/// Things that change many times a second live apart, so they don't redraw the whole window.
final class Meter: ObservableObject, @unchecked Sendable { @Published var level = 0.0; @Published var fps = 0.0; @Published var cost = 0.0; @Published var quietBy = 0.0 }
final class Thumbs: ObservableObject, @unchecked Sendable { @Published var images: [String: CGImage] = [:] }

@MainActor final class Studio: ObservableObject {
    enum Tray: String, CaseIterable { case look, effects, backdrop, frame, you, screen, guest, voice, play, camera }

    @Published private(set) var eyes: [Row] = []
    @Published private(set) var ears: [Row] = []
    @Published private(set) var eyeKey: String?
    @Published private(set) var earKey: String?
    @Published private(set) var eyeHealth = Health.off
    @Published private(set) var earHealth = Health.off
    @Published private(set) var guestHealth = Health.off
    @Published var scenes: [Scene] { didSet { if scenes != oldValue { save() } } }
    @Published private(set) var sceneID: UUID
    @Published private(set) var covered = false
    @Published private(set) var recordingSince: Date?
    @Published var listening = false { didSet { sound() } }
    @Published var compare = false { didSet { stage.compare(compare) } }
    @Published var tray: Tray?
    @Published var panel: Panel?
    @Published var notice: Notice?
    @Published private(set) var size: CGSize?
    @Published private(set) var camera = ExtensionInstaller.State.checking
    @Published private(set) var cameraLinked = false
    @Published private(set) var cameraInUse = false
    @Published private(set) var micInstalled = CallMic.installed
    @Published private(set) var micInUse = false
    @Published var hands: Bool { didSet { UserDefaults.standard.set(hands, forKey: "hands"); stage.watch(hands: hands) } }
    @Published var timerEnds: Date? { didSet { stage.count(down: timerEnds) } }
    @Published private(set) var hubs: [HubLink] = []
    @Published private(set) var flash = 0
    @Published var knobs: [Knob] = []
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled {
        didSet { if openAtLogin != oldValue { do { openAtLogin ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch { say(error.localizedDescription, bad: true) } } }
    }
    enum Panel: Identifiable, Equatable { case hubs, calls, takes, script; var id: String { "\(self)" } }
    struct Notice: Equatable { var text: String, bad = false, id = UUID() }

    let stage: Stage, meter = Meter(), thumbs = Thumbs()
    private let voice = VoiceBox(), stamper = Stamper(), recorder = Recorder(), captioner = Captioner()
    private let callFeed = Speaker(CallMic.feed), headphones = Speaker(nil)
    private let installer = ExtensionInstaller(), sink = CameraSink()
    private var eye: Eye?, ear: Ear?, guest: Eye?, guestKey: String?
    private var visible = true, ticks = 0, inUseKnown = true, readySince: Date?, saveLater: Task<Void, Never>?, captionsOn = false, cameraAsked = false
    private let soundQueue = DispatchQueue(label: "eyepatch.sound", qos: .userInteractive)
    private static let env = ProcessInfo.processInfo.environment

    var scene: Scene { scenes.first { $0.id == sceneID } ?? scenes[0] }
    var dress: Dress {
        get { scene.dress }
        set {
            guard let i = scenes.firstIndex(where: { $0.id == sceneID }), scenes[i].dress != newValue else { return }
            var all = scenes
            if newValue.name != all[i].dress.name || newValue.line != all[i].dress.line { for j in all.indices { all[j].dress.name = newValue.name; all[j].dress.line = newValue.line } }   // your name is the same in every scene
            all[i].dress = newValue
            scenes = all
            stage.use(newValue); follow(newValue)
        }
    }
    @Published var tone = Voice() { didSet { voice.use(tone); if tone != oldValue { save() } } }

    init() throws {
        stage = try Stage()
        let d = UserDefaults.standard
        let list = (try? JSONDecoder().decode([Scene].self, from: Data(contentsOf: Self.sceneFile))).flatMap { $0.isEmpty ? nil : $0 } ?? Scene.starters
        scenes = list
        sceneID = d.string(forKey: "scene").flatMap(UUID.init).flatMap { id in list.contains { $0.id == id } ? id : nil } ?? list[0].id
        hands = d.bool(forKey: "hands")
        if let v = d.data(forKey: "voice"), let t = try? JSONDecoder().decode(Voice.self, from: v) { tone = t }
        voice.use(tone); stage.use(dress); stage.watch(hands: hands)

        let stage = stage, sink = sink, recorder = recorder, meter = meter
        stage.onPicture = { sample, pb, t in sink.send(sample); recorder.push(picture: pb, at: t) }
        stage.onStats = { [weak self] fps, cost, size in DispatchQueue.main.async { meter.fps = fps; meter.cost = cost; if let self, self.size != size { self.size = size } } }
        stage.onHand = { [weak self] h in DispatchQueue.main.async { self?.react(h) } }
        recorder.onFailure = { [weak self] m in DispatchQueue.main.async { self?.recordingSince = nil; self?.say(m, bad: true) } }
        captioner.onText = { stage.say($0) }
        installer.onState = { [weak self] s in self?.camera = s; if s == .ready { self?.link() } }
        if Self.env["EYEPATCH_NO_CAMERA"] == nil, Self.hasExtension { installer.check(installIfNeeded: Bundle.main.bundlePath.hasPrefix("/Applications/")) } else { camera = .notInstalled }

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in recorder.stopAndWait() }   // an unfinished film can't be played
        for n in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] { nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } } }
        for n in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification] { nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.checkWindow() } } }
        for h in HubBook.load() { add(h, save: false) }
        look()
        patch(eye: Self.env["EYEPATCH_EYE"] ?? d.string(forKey: "eye"), quietly: true); patch(ear: Self.env["EYEPATCH_EAR"] ?? d.string(forKey: "ear"), quietly: true)
        follow(dress)
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        HotKeys.on(UInt32(kVK_ANSI_P)) { [weak self] in self?.cover() }
        HotKeys.on(UInt32(kVK_ANSI_N)) { [weak self] in self?.nextScene() }
    }
    static var hasExtension: Bool { FileManager.default.fileExists(atPath: Bundle.main.bundlePath + "/Contents/Library/SystemExtensions/\(Eyepatch.extensionID).systemextension") }

    func say(_ t: String, bad: Bool = false) { notice = Notice(text: t, bad: bad) }

    // MARK: - What there is

    private func look() {
        var e: [Row] = [], a: [Row] = []
        for h in hubs {
            for x in h.eyes where x.hidden != true || HubLink.key(h.id, x.id) == eyeKey {
                let key = HubLink.key(h.id, x.id)
                e.append(Row(id: key, name: x.name, detail: detail(x, h, key), place: h.info.name, online: x.online, live: x.state == "live", trouble: x.state == "trouble", symbol: x.kind == "phone" ? "iphone.gen3" : "web.camera", eye: x))
                if thumbs.images[key] == nil || x.state == "live" { fetch(h, x, key) }
            }
            for x in h.ears where x.hidden != true || HubLink.key(h.id, x.id) == earKey {
                a.append(Row(id: HubLink.key(h.id, x.id), name: x.name, detail: !x.online ? "Not connected" : x.kind == "playback" ? "Sound output" : h.info.name, place: h.info.name, online: x.online, live: x.state == "live"))
            }
        }
        for c in (Self.env["EYEPATCH_DEMO"] == nil ? MacEye.all() : []) { e.append(Row(id: "mac:" + c.uniqueID, name: c.localizedName, detail: "This Mac", place: "This Mac", symbol: c.deviceType == .continuityCamera ? "iphone.gen3" : "web.camera")) }
        e.append(Row(id: "screen", name: "A screen or window", detail: "This Mac", place: "This Mac", symbol: "macwindow"))
        for p in films { e.append(Row(id: "file:" + p, name: URL(fileURLWithPath: p).deletingPathExtension().lastPathComponent, detail: "Film, plays round and round", place: "This Mac", online: FileManager.default.fileExists(atPath: p), symbol: "film")) }
        for m in (Self.env["EYEPATCH_DEMO"] == nil ? MacEar.all() : []) { a.append(Row(id: "mac:" + m.uniqueID, name: m.localizedName, detail: "This Mac", place: "This Mac")) }
        if e != eyes { eyes = e }
        if a != ears { ears = a }
        if let g = dress.guest, guest == nil, eyes.contains(where: { $0.id == g && $0.online }) { follow(dress) }
        if eye == nil, eyeKey != nil { switchOn() }
        if ear == nil, earKey != nil { sound() }
        report()
    }
    private func detail(_ x: EyeInfo, _ h: HubLink, _ key: String) -> String {
        !x.online ? "Not connected" : x.state == "trouble" ? x.message ?? "Trouble" : x.state == "live" ? "\(x.size.map { "\($0.min() ?? 0)p, " } ?? "")\(Int((x.fps ?? 0).rounded())) fps" : h.info.name
    }
    var films: [String] {
        get { UserDefaults.standard.stringArray(forKey: "films") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "films"); look() }
    }
    func addFilm() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.movie, .image]; p.message = "A film or a picture to use as a camera"
        if p.runModal() == .OK, let u = p.url { films = films.filter { $0 != u.path } + [u.path]; patch(eye: "file:" + u.path) }
    }

    private var fetching: Set<String> = [], fetched: [String: Date] = [:]
    private func fetch(_ h: HubLink, _ x: EyeInfo, _ key: String) {
        guard !h.info.legacy, x.online, !fetching.contains(key), Date().timeIntervalSince(fetched[key] ?? .distantPast) > 8 else { return }
        fetching.insert(key); fetched[key] = Date()
        Task {
            if let d = try? await h.call("api/v1/eyes/\(x.id)/thumb.jpg"), let i = NSBitmapImageRep(data: d)?.cgImage { thumbs.images[key] = i }
            fetching.remove(key)
        }
    }

    // MARK: - Hubs

    func add(_ h: HubInfo, save: Bool = true) {
        if let i = hubs.firstIndex(where: { $0.info.address == h.address }) { hubs[i].stop(); hubs.remove(at: i) }
        let l = HubLink(h)
        l.onChange = { [weak self] in self?.look() }
        l.onDo = { [weak self] a, v in self?.obey(a, v) }
        hubs.append(l); l.start()
        if save { HubBook.save(hubs.map(\.info)); look() }
    }
    func remove(_ h: HubLink) {
        h.stop(); hubs.removeAll { $0.id == h.id }; HubBook.save(hubs.map(\.info))
        if let k = eyeKey, k.contains(h.id.uuidString) { patch(eye: nil) }
        if let k = earKey, k.contains(h.id.uuidString) { patch(ear: nil) }
        look()
    }
    /// eyepatch://pair?server=…&code=…
    func open(_ url: URL) {
        guard url.scheme == "eyepatch", let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, let s = q.first(where: { $0.name == "server" })?.value, let c = q.first(where: { $0.name == "code" })?.value else { return }
        join(s, code: c, key: "")
    }
    @Published var joining = false
    func join(_ address: String, code: String, key: String) {
        joining = true
        Task {
            do { let h = try await HubLink.join(address, code: code.filter { !$0.isWhitespace }, key: key, name: Eyepatch.thisMac); add(h); say("Paired with \(h.name)."); panel = nil } catch { say(error.localizedDescription, bad: true) }
            joining = false
        }
    }
    var eyeSource: (HubLink, EyeInfo)? { eyeKey.flatMap { HubLink.find($0, hubs) }.flatMap { l, id in l.eyes.first { $0.id == id }.map { (l, $0) } } }

    // MARK: - Patching

    func patch(eye key: String?, quietly: Bool = false) {
        guard key != eyeKey || eye == nil else { return }
        eyeKey = key; if !quietly || key != nil { UserDefaults.standard.set(key, forKey: "eye") }
        eye?.onShot = nil; eye?.onHealth = nil; eye?.stop(); eye = nil; eyeHealth = .off; size = nil; knobs = []
        stage.forget()
        switchOn(); report()
        if !quietly, scene.eye != nil, let i = scenes.firstIndex(where: { $0.id == sceneID }) { scenes[i].eye = key }
    }
    func patch(ear key: String?, quietly: Bool = false) {
        guard key != earKey || ear == nil else { return }
        earKey = key; if !quietly || key != nil { UserDefaults.standard.set(key, forKey: "ear") }
        ear?.onSound = nil; ear?.onHealth = nil; ear?.stop(); ear = nil; earHealth = .off; meter.level = 0
        sound(); report()
        if !quietly, scene.ear != nil, let i = scenes.firstIndex(where: { $0.id == sceneID }) { scenes[i].ear = key }
    }

    /// The camera is on only while someone sees it: this window, a call, a recording.
    private var wanted: Bool { visible || cameraInUse || !inUseKnown || recordingSince != nil }
    private func switchOn() {
        guard wanted, let key = eyeKey else {
            if eye != nil { eye?.onShot = nil; eye?.onHealth = nil; eye?.stop(); eye = nil; eyeHealth = .off }
            return
        }
        guard eye == nil, let e = Eye.make(key, hubs: hubs) else { return }
        let stage = stage
        e.onShot = { stage.push($0) }
        e.onHealth = { [weak self, weak e] h in DispatchQueue.main.async { guard let self, let e, e === self.eye else { return }; self.eyeHealth = h; if case .trouble = h { stage.forget() } } }
        eye = e; e.start()
    }
    /// The second camera, and the words on screen, follow the scene.
    private func follow(_ d: Dress) {
        let key = wanted ? d.guest : nil
        if key != guestKey || (key != nil && guest == nil) {
            guest?.onShot = nil; guest?.stop(); guest = nil; guestKey = key; guestHealth = .off; stage.forgetGuest()
            if let key, let g = Eye.make(key, hubs: hubs) {
                let stage = stage
                g.onShot = { stage.push(guest: $0) }
                g.onHealth = { [weak self] h in DispatchQueue.main.async { self?.guestHealth = h } }
                guest = g; g.start()
            }
        }
        if d.captions != captionsOn {
            captionsOn = d.captions
            if d.captions { captioner.start { [weak self] why in if let why { self?.say(why, bad: true); self?.dress.captions = false } } } else { captioner.stop() }
            sound()
        }
    }

    private func sound() {
        let need = earKey != nil && (visible || micInUse || recordingSince != nil || listening || captionsOn)
        if !need { if ear != nil { ear?.onSound = nil; ear?.onHealth = nil; ear?.stop(); ear = nil; earHealth = .off; meter.level = 0 } }
        else if ear == nil, let key = earKey, let e = Ear.make(key, hubs: hubs) {
            let voice = voice, stamper = stamper, recorder = recorder, callFeed = callFeed, headphones = headphones, captioner = captioner, meter = meter, q = soundQueue
            var shown = 0.0
            e.onSound = { [weak self] raw in q.async {
                var s = voice.process(raw)
                if self?.shut == true { for i in s.indices { s[i] = 0 } }   // behind the patch nothing is heard either
                callFeed.push(s); headphones.push(s); captioner.push(s)
                if let b = stamper.buffer(s) { recorder.push(sound: b) }
                let power = s.reduce(0 as Float) { $0 + $1 * $1 } / Float(max(1, s.count)), l = min(1, max(0, (10 * log10(Double(power) + 1e-9) + 58) / 50)), now = CACurrentMediaTime()
                if now - shown > 0.045 { shown = now; let quiet = Double(voice.quietBy); DispatchQueue.main.async { meter.level = max(l, meter.level * 0.78); meter.quietBy = quiet } }
            } }
            e.onHealth = { [weak self, weak e] h in DispatchQueue.main.async { if let self, let e, e === self.ear { self.earHealth = h } } }
            ear = e; e.start()
        }
        if listening { do { try headphones.start() } catch { say(error.localizedDescription, bad: true) } } else { headphones.stop() }
        if micInUse, earKey != nil { do { try callFeed.start() } catch { say(error.localizedDescription, bad: true) } } else { callFeed.stop() }
    }
    nonisolated(unsafe) private var shut = false

    // MARK: - Doing things

    func cover() { covered.toggle(); shut = covered; stage.cover(covered); report() }
    func react(_ kind: String) { stage.react(kind) }
    /// A pad goes into the call and the recording, and you hear it too.
    func play(_ pad: String) {
        if let s = Pads.sound(pad) { voice.play(s) }
        if !listening, let u = Pads.url(pad) { padPlayer = try? AVAudioPlayer(contentsOf: u); padPlayer?.volume = 0.5; padPlayer?.play() }
    }
    private var padPlayer: AVAudioPlayer?

    func go(to id: UUID) {
        guard id != sceneID, let s = scenes.first(where: { $0.id == id }) else { return }
        sceneID = id; UserDefaults.standard.set(id.uuidString, forKey: "scene")
        stage.turnTo(s.dress)
        if let v = s.voice { tone = v }
        if let k = s.eye, k != eyeKey { patch(eye: k, quietly: true) }
        if let k = s.ear, k != earKey { patch(ear: k, quietly: true) }
        follow(s.dress); report()
    }
    func nextScene() { if let i = scenes.firstIndex(where: { $0.id == sceneID }) { go(to: scenes[(i + 1) % scenes.count].id) } }
    func addScene() {
        var s = scene
        s.id = UUID(); s.name = "Scene \(scenes.count + 1)"
        scenes.append(s); go(to: s.id)
    }
    func removeScene(_ id: UUID) { guard scenes.count > 1 else { return }; if id == sceneID { nextScene() }; scenes.removeAll { $0.id == id }; report() }
    func rename(_ id: UUID, _ name: String) { if let i = scenes.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespaces).isEmpty { scenes[i].name = name; report() } }
    /// Ties the camera and the microphone to the scene, or lets them go again.
    func pin(_ id: UUID, _ on: Bool) { if let i = scenes.firstIndex(where: { $0.id == id }) { scenes[i].eye = on ? eyeKey : nil; scenes[i].ear = on ? earKey : nil; scenes[i].voice = on ? tone : nil } }

    static let films = env["EYEPATCH_HOME"] != nil ? HubBook.folder.appendingPathComponent("Films") : FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Eyepatch")
    static func stamp() -> String { let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"; return f.string(from: Date()) }

    func record() {
        if recordingSince != nil { return stopRecording() }
        guard eyeKey != nil else { return say("Patch in a camera first.") }
        do {
            try FileManager.default.createDirectory(at: Self.films, withIntermediateDirectories: true)
            try recorder.start(to: Self.films.appendingPathComponent("Take \(Self.stamp()).mov"), sound: earKey != nil)
            recordingSince = Date(); sound(); switchOn(); report()
        } catch { say(error.localizedDescription, bad: true) }
    }
    private func stopRecording() {
        recorder.stop { [weak self] url, why in DispatchQueue.main.async {
            guard let self else { return }
            self.recordingSince = nil; self.sound(); self.report()
            if let url { self.lastTake = url; self.say("Saved. It's in Takes.") } else if let why { self.say(why, bad: true) }
        } }
    }
    @Published var lastTake: URL?

    func snapshot() {
        stage.still { [weak self] data, _ in
            guard let self, let data else { return }
            let dir = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Eyepatch"), url = dir.appendingPathComponent("Picture \(Self.stamp()).jpg")
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); try data.write(to: url)
                NSPasteboard.general.clearContents(); NSPasteboard.general.setData(data, forType: NSPasteboard.PasteboardType("public.jpeg")); NSPasteboard.general.writeObjects([url as NSURL])
                self.flash += 1; self.say("Saved to Pictures and copied.")
            } catch { self.say(error.localizedDescription, bad: true) }
        }
    }
    func ownPicture() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.message = "A picture to stand in front of"
        guard p.runModal() == .OK, let u = p.url else { return }
        let dir = HubBook.folder.appendingPathComponent("Backdrops"), to = dir.appendingPathComponent(UUID().uuidString + "." + u.pathExtension)
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); try FileManager.default.copyItem(at: u, to: to); dress.picture = to.path; dress.back = .picture; objectWillChange.send() } catch { say(error.localizedDescription, bad: true) }
    }
    var ownPictures: [String] {
        let dir = HubBook.folder.appendingPathComponent("Backdrops")
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])) ?? []).filter { !$0.lastPathComponent.hasPrefix(".") }.map(\.path).sorted()
    }

    // MARK: - The camera's own settings

    func loadKnobs() { if let (l, e) = eyeSource { Task { knobs = (try? await l.knobs(e.id)) ?? [] } } }
    private var turning: [Int: Int] = [:], busy = Set<Int>()
    func turn(_ id: Int, _ v: Int) {   // while a slider moves only the newest value is sent
        if let i = knobs.firstIndex(where: { $0.id == id }) { knobs[i].value = v }
        turning[id] = v
        guard !busy.contains(id), let (l, e) = eyeSource else { return }
        busy.insert(id)
        Task {
            while let v = turning.removeValue(forKey: id) { do { let k = try await l.turn(e.id, id, v); if turning.isEmpty { knobs = k } } catch { say(error.localizedDescription, bad: true) } }
            busy.remove(id)
        }
    }
    func ask(_ body: @escaping (HubLink, String) async throws -> Void) { if let (l, e) = eyeSource { Task { do { try await body(l, e.id) } catch { say(error.localizedDescription, bad: true) } } } }

    // MARK: - Calls

    func installCamera() { installer.install() }
    func openCameraSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!) }
    static let driver = Bundle.main.url(forResource: "EyepatchAudio", withExtension: "driver")
    /// Opens Terminal with the driver's copy step in it: it needs the Mac's password, which only you type.
    func installMic(remove: Bool = false) {
        guard remove || Self.driver != nil else { return say("This copy was built without the microphone.", bad: true) }
        let to = CallMic.place
        let act = remove ? "sudo rm -rf '\(to)' && sudo killall coreaudiod && echo 'The Eyepatch Microphone is gone.'"
            : "sudo rm -rf '\(to)' && sudo ditto '\(Self.driver!.path)' '\(to)' && sudo xattr -cr '\(to)' && sudo chown -R root:wheel '\(to)' && sudo killall coreaudiod && echo 'Done. Pick Eyepatch Microphone in your call app. You can close this window.'"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("eyepatch-microphone.command")
        do {
            try "#!/bin/zsh\nclear\necho '\(remove ? "Removing" : "Installing") the Eyepatch Microphone. Type your Mac password; sound pauses for a second.'\n\(act)\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), configuration: NSWorkspace.OpenConfiguration())
        } catch { say(error.localizedDescription, bad: true) }
    }

    private func link() {
        guard !cameraLinked else { return }
        if sink.connect() { cameraLinked = true; return }
        if !cameraAsked, AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined { cameraAsked = true; AVCaptureDevice.requestAccess(for: .video) { _ in } }
    }

    private func tick() {
        ticks += 1
        guard ticks % 4 == 0 else { return }
        let have = CallMic.installed, used = have && CallMic.inUse
        if have != micInstalled { micInstalled = have }
        if used != micInUse { micInUse = used; sound(); report() }
        if sink.takeDevicesChanged() || cameraLinked, cameraLinked, !sink.stillThere() { sink.disconnect(); cameraLinked = false }
        if camera == .ready, !cameraLinked { link() }
        relaunchIfHidden()
        let u = sink.inUse()
        if cameraInUse != (u ?? false) { cameraInUse = u ?? false; report() }
        inUseKnown = u != nil || !cameraLinked
        checkWindow()
        if ticks % 40 == 0, camera == .needsApproval { installer.check(installIfNeeded: false) }
        // A call that's watching gets a card instead of a frozen picture.
        let card: (String, String)? = eyeKey == nil ? ("No camera patched in", "Pick one in Eyepatch") : { if case .trouble = eyeHealth { return ("The camera is away", "Eyepatch keeps trying") }; return eyeHealth == .starting ? ("Waking the camera", "One moment") : nil }()
        if card?.0 != lastCard { lastCard = card?.0; stage.card(card) }
        if ticks % 24 == 0, eyeHealth == .live, let k = eyeKey, !covered { stage.sample({ $0 = Dress() }) { [weak self] i in self?.thumbs.images[k] = i } }
    }
    private var lastCard: String?

    /// After macOS swaps the camera extension, running programs never see the new one; starting again is the only cure.
    private func relaunchIfHidden() {
        guard camera == .ready, !cameraLinked, recordingSince == nil else { readySince = nil; return }
        readySince = readySince ?? Date()
        let d = UserDefaults.standard
        guard Date().timeIntervalSince(readySince!) > 6, Date().timeIntervalSince1970 - d.double(forKey: "relaunchedAt") > 60 else { return }
        d.set(Date().timeIntervalSince1970, forKey: "relaunchedAt")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? p.run(); NSApp.terminate(nil)
    }

    private func checkWindow() {
        let v = NSApp.windows.contains { ["main", "clean"].contains(where: ($0.identifier?.rawValue ?? "").hasPrefix) && $0.isVisible && $0.occlusionState.contains(.visible) } || Self.env["EYEPATCH_SNAPSHOT"] != nil
        if v != visible { visible = v; sound() }
        if (eye == nil) == wanted { switchOn(); follow(dress) }
    }

    // MARK: - The remote

    private func report() {
        let s: [String: Any] = ["eye": eyeKey ?? NSNull(), "ear": earKey ?? NSNull(), "eye_name": eyes.first { $0.id == eyeKey }?.name ?? NSNull(), "ear_name": ears.first { $0.id == earKey }?.name ?? NSNull(),
                                "live": eyeHealth == .live, "in_call": cameraInUse || micInUse, "recording": recordingSince != nil, "hidden": covered, "muted": covered || tone.volume == 0, "scene": scene.name,
                                "scenes": scenes.map(\.name), "backdrop": dress.back.rawValue, "effect": dress.effect, "reactions": Catalog.reactions.map(\.id)]
        hubs.forEach { $0.report(s) }
    }
    private func obey(_ action: String, _ value: Any?) {
        let on = value as? Bool, text = value as? String
        switch action {
        case "scene": if let s = scenes.first(where: { $0.name == text }) { go(to: s.id) }
        case "hide": if on ?? !covered != covered { cover() }
        case "mute": tone.volume = (on ?? (tone.volume > 0)) ? 0 : 1; report()
        case "record": if on ?? (recordingSince == nil) != (recordingSince != nil) { record() }
        case "snapshot": snapshot()
        case "react": if let text { react(text) }
        case "eye": patch(eye: text.map { t in eyes.first { $0.id == t || $0.id.hasSuffix(":" + t) }?.id ?? t })
        case "ear": patch(ear: text.map { t in ears.first { $0.id == t || $0.id.hasSuffix(":" + t) }?.id ?? t })
        default: break
        }
    }

    // MARK: - Keeping it

    private static let sceneFile = HubBook.folder.appendingPathComponent("scenes.json")
    private func save() {
        saveLater?.cancel()
        let s = scenes, t = tone
        saveLater = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            try? JSONEncoder().encode(s).write(to: Self.sceneFile, options: .atomic)
            UserDefaults.standard.set(try? JSONEncoder().encode(t), forKey: "voice")
        }
    }
}

/// ⌃⌥⌘ and a letter, from any app. Carbon's hot keys need no permission.
enum HotKeys {
    private static var acts: [UInt32: () -> Void] = [:], ready = false
    static func on(_ key: UInt32, _ act: @escaping () -> Void) {
        if !ready {
            ready = true
            var t = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, e, _ in
                var id = EventHotKeyID()
                GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                DispatchQueue.main.async { HotKeys.acts[id.id]?() }
                return noErr
            }, 1, &t, nil, nil)
        }
        acts[key] = act
        var ref: EventHotKeyRef?
        RegisterEventHotKey(key, UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x45595054, id: key), GetApplicationEventTarget(), 0, &ref)
    }
}

/// Short sounds for a call or a recording.
enum Pads {
    static let all: [(id: String, name: String, symbol: String)] = [("rimshot", "Rimshot", "music.quarternote.3"), ("applause", "Applause", "hands.clap"), ("ding", "Ding", "bell"), ("horn", "Horn", "megaphone"), ("whoosh", "Whoosh", "wind"), ("sad", "Sad trombone", "music.note")]
    private static var made: [String: [Float]] = [:]
    static func url(_ id: String) -> URL? { Bundle.main.url(forResource: "pad-" + id, withExtension: "m4a") }
    static func sound(_ id: String) -> [Float]? {
        if let s = made[id] { return s }
        guard let u = url(id), let f = try? AVAudioFile(forReading: u), let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: b)) != nil else { return nil }
        let s = Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
        made[id] = s
        return s
    }
}
