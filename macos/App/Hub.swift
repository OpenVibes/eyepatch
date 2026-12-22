import Foundation

struct HubInfo: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var address: String
    var key = ""
    var legacy = false      // the older camera page this grew out of: one camera, one microphone, no accounts
}

struct EyeInfo: Decodable, Identifiable, Equatable {
    struct Focus: Decodable, Equatable { var auto: Bool, value: Int, min: Int, max: Int, finding: Bool }
    struct Lens: Decodable, Equatable, Identifiable { var id: String, label: String; var facing: String?; var min_zoom: Double?, max_zoom: Double? }
    struct Phone: Decodable, Equatable { var model: String?; var lenses: [Lens]?; var lens: String?; var zoom: Double?; var torch: Bool?, has_torch: Bool?; var battery: Int?; var charging: Bool? }
    var id: String, name: String, kind: String
    var state = "off", message: String? = nil, online = true, size: [Int]? = nil, fps: Double? = nil, quality: String? = nil, qualities: [String]? = nil
    var focus: Focus? = nil, controls: Bool? = nil, h264: Bool? = nil, phone: Phone? = nil, hidden: Bool? = nil
}
struct EarInfo: Decodable, Identifiable, Equatable {
    var id: String, name: String, kind: String
    var state = "off", message: String? = nil, online = true, level: Double? = nil, eye: String? = nil, hidden: Bool? = nil
}
struct Knob: Decodable, Identifiable, Equatable {
    struct Item: Decodable, Equatable, Hashable { var value: Int, name: String }
    var id: Int, name: String, kind: String, min: Int, max: Int, step: Int, `default`: Int, value: Int, inactive: Bool, menu: [Item]
}

/// One hub: what it offers, kept fresh over a socket, and this Mac's own remote on it.
final class HubLink: NSObject, Identifiable, URLSessionWebSocketDelegate {
    private(set) var info: HubInfo
    var id: UUID { info.id }
    private(set) var eyes: [EyeInfo] = [], ears: [EarInfo] = [], online = false, problem: String?
    var onChange: (() -> Void)?
    var onDo: ((String, Any?) -> Void)?
    private lazy var session = URLSession(configuration: { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 8; return c }(), delegate: self, delegateQueue: .main)
    private var events: URLSessionWebSocketTask?, studio: URLSessionWebSocketTask?, alive = false, lastState = ""
    private var state: [String: Any] = [:]

    init(_ info: HubInfo) { self.info = info; super.init() }

    static func key(_ hub: UUID, _ id: String) -> String { "hub:\(hub.uuidString):\(id)" }
    static func find(_ key: String, _ hubs: [HubLink]) -> (HubLink, String)? {
        let p = key.split(separator: ":", maxSplits: 2).map(String.init)
        guard p.count == 3, p[0] == "hub", let h = hubs.first(where: { $0.info.id.uuidString == p[1] }) else { return nil }
        return (h, p[2])
    }
    /// "my-server:8970/" → "http://my-server:8970"
    static func clean(_ text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("/app") || s.hasSuffix("/app/") { s = String(s[..<s.range(of: "/app", options: .backwards)!.lowerBound]) }
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let u = URL(string: s), ["http", "https"].contains(u.scheme), u.host?.isEmpty == false else { return nil }
        return u.port == nil && u.scheme == "http" ? s + ":8970" : s
    }

    func request(_ path: String, _ method: String = "GET", _ body: [String: Any]? = nil) -> URLRequest {
        var r = URLRequest(url: URL(string: info.address + "/" + path)!)
        r.httpMethod = method
        if !info.key.isEmpty { r.setValue("Bearer " + info.key, forHTTPHeaderField: "Authorization") }
        if let body { r.httpBody = try? JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return r
    }
    struct Refusal: LocalizedError { let errorDescription: String? }
    @discardableResult func call(_ path: String, _ method: String = "GET", _ body: [String: Any]? = nil) async throws -> Data {
        let (d, r) = try await session.data(for: request(path, method, body))
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw Refusal(errorDescription: ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["error"] as? String ?? "The hub answered \(code).") }
        return d
    }

    /// Asks an address what it is, then pairs with a code, or takes a key you already have.
    static func join(_ address: String, code: String, key: String, name: String) async throws -> HubInfo {
        guard let base = clean(address) else { throw Refusal(errorDescription: "That address doesn't look right.") }
        let l = HubLink(HubInfo(name: "", address: base, key: key))
        struct Claim: Decodable { struct Hub: Decodable { var name: String }; var key: String; var hub: Hub }
        if let d = try? await l.call("api/v1/health"), let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], j["app"] as? String == "eyepatch" {
            if !code.isEmpty {
                let c = try JSONDecoder().decode(Claim.self, from: await l.call("api/v1/pair/claim", "POST", ["code": code, "name": name, "kind": "mac"]))
                return HubInfo(name: c.hub.name, address: base, key: c.key)
            }
            struct S: Decodable { struct Hub: Decodable { var name: String }; var hub: Hub }
            guard !key.isEmpty else { throw Refusal(errorDescription: "Type the code from the hub's Devices page.") }
            return HubInfo(name: try JSONDecoder().decode(S.self, from: await l.call("api/v1/sources")).hub.name, address: base, key: key)
        }
        guard let d = try? await l.call("api/status"), let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let n = j["name"] as? String else { throw Refusal(errorDescription: "Nothing answers at \(base).") }
        return HubInfo(name: n, address: base, legacy: true)
    }

    func start() { guard !alive else { return }; alive = true; info.legacy ? poll() : listen() }
    func stop() { alive = false; events?.cancel(); studio?.cancel(); events = nil; studio = nil; session.invalidateAndCancel() }
    func rename(_ name: String) { info.name = name; onChange?() }

    private func say(online o: Bool, _ p: String? = nil) { if o != online || p != problem { online = o; problem = p; onChange?() } }

    private func listen() {
        guard alive else { return }
        var r = request("api/v1/events"); r.url = URL(string: r.url!.absoluteString.replacingOccurrences(of: "http", with: "ws", range: r.url!.absoluteString.startIndex..<r.url!.absoluteString.index(r.url!.absoluteString.startIndex, offsetBy: 4)))
        let t = session.webSocketTask(with: r)
        t.maximumMessageSize = 4_000_000
        events = t; t.resume(); hear(t)
        var s = request("api/v1/studio"); s.url = URL(string: r.url!.absoluteString.replacingOccurrences(of: "/events", with: "/studio"))
        let w = session.webSocketTask(with: s)
        studio = w; w.resume(); lastState = ""
        send(w, ["type": "hello", "name": Eyepatch.thisMac, "uid": Self.uid]); report(state); obey(w)
    }
    private static let uid: String = { let d = UserDefaults.standard; if let u = d.string(forKey: "studio") { return u }; let u = UUID().uuidString; d.set(u, forKey: "studio"); return u }()

    private func hear(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] r in DispatchQueue.main.async {
            guard let self, self.alive, t === self.events else { return }
            switch r {
            case .success(let m):
                if case .string(let s) = m { self.take(Data(s.utf8)) }
                self.hear(t)
            case .failure:
                let code = (t.response as? HTTPURLResponse)?.statusCode
                self.eyes = self.eyes.map { var e = $0; e.online = false; return e }; self.ears = self.ears.map { var e = $0; e.online = false; return e }
                self.online = true; self.say(online: false, code == 401 || code == 403 ? "This Mac isn't paired any more." : "Not reachable right now.")
                self.studio?.cancel(); self.events = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if self.events == nil { self.listen() } }
            }
        } }
    }
    private struct Sources: Decodable { struct Hub: Decodable { var name: String }; var hub: Hub; var eyes: [EyeInfo]; var ears: [EarInfo] }
    private func take(_ d: Data) {
        guard let s = try? JSONDecoder().decode(Sources.self, from: d) else { return }
        eyes = s.eyes; ears = s.ears; info.name = s.hub.name; online = true; problem = nil
        onChange?()
    }

    private func poll() {
        guard alive else { return }
        struct Old: Decodable { struct A: Decodable { var state: String }; var name: String, state: String; var size: [Int]?; var fps: Double?, quality: String?, qualities: [String]?; var focus: EyeInfo.Focus?; var audio: A? }
        Task { @MainActor in
            if let d = try? await call("api/status"), let s = try? JSONDecoder().decode(Old.self, from: d) {
                eyes = [EyeInfo(id: "camera", name: s.name, kind: "usb", state: s.state, size: s.size, fps: s.fps, quality: s.quality, qualities: s.qualities, focus: s.focus, controls: true)]
                ears = s.audio.map { [EarInfo(id: "microphone", name: s.name + " microphone", kind: "mic", state: $0.state)] } ?? []
                online = true; problem = nil; onChange?()
            } else {
                eyes = eyes.map { var e = $0; e.online = false; return e }; ears = ears.map { var e = $0; e.online = false; return e }
                online = true; say(online: false, "Not reachable right now.")
            }
            try? await Task.sleep(for: .seconds(online ? 4 : 10))
            poll()
        }
    }

    // The camera's own settings, on both kinds of hub.
    private struct Old: Decodable { var controls: [Knob] }
    func knobs(_ eye: String) async throws -> [Knob] { info.legacy ? try JSONDecoder().decode(Old.self, from: await call("api/controls")).controls : try JSONDecoder().decode([Knob].self, from: await call("api/v1/eyes/\(eye)/controls")) }
    func turn(_ eye: String, _ id: Int, _ value: Int) async throws -> [Knob] {
        info.legacy ? try JSONDecoder().decode(Old.self, from: await call("api/control/\(id)/\(value)", "POST")).controls : try JSONDecoder().decode([Knob].self, from: await call("api/v1/eyes/\(eye)/controls", "POST", ["id": id, "value": value])) }
    func resetKnobs(_ eye: String) async throws -> [Knob] {
        info.legacy ? try JSONDecoder().decode(Old.self, from: await call("api/controls/reset", "POST")).controls : try JSONDecoder().decode([Knob].self, from: await call("api/v1/eyes/\(eye)/controls", "DELETE")) }
    func quality(_ eye: String, _ q: String) async throws { _ = try await info.legacy ? call("api/quality/\(q)", "POST") : call("api/v1/eyes/\(eye)/quality", "POST", ["quality": q]) }
    func focus(_ eye: String, _ mode: String, _ value: Int? = nil) async throws {
        if info.legacy { try await call("api/focus/" + (mode == "set" ? String(value ?? 0) : mode), "POST") } else { try await call("api/v1/eyes/\(eye)/focus", "POST", ["mode": mode].merging(value.map { ["value": $0] } ?? [:]) { $1 }) }
    }

    func phone(_ eye: String, _ change: [String: Any]) async throws { try await call("api/v1/eyes/\(eye)/phone", "POST", change) }

    // This Mac's remote: the web app and phones see its state and press its buttons.
    private func send(_ t: URLSessionWebSocketTask, _ m: [String: Any]) { if let d = try? JSONSerialization.data(withJSONObject: m, options: [.sortedKeys]) { t.send(.string(String(decoding: d, as: UTF8.self))) { _ in } } }
    func report(_ s: [String: Any]) {
        state = s
        guard let studio, let d = try? JSONSerialization.data(withJSONObject: s, options: [.sortedKeys]) else { return }
        let text = String(decoding: d, as: UTF8.self)
        guard text != lastState else { return }
        lastState = text; send(studio, ["type": "state", "state": s])
    }
    private func obey(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] r in DispatchQueue.main.async {
            guard let self, t === self.studio, case .success(let m) = r else { return }
            if case .string(let s) = m, let j = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any], j["type"] as? String == "do", let a = j["action"] as? String { self.onDo?(a, j["value"]) }
            self.obey(t)
        } }
    }
}

/// The hubs this Mac knows, in a file only you can read.
enum HubBook {
    static let folder: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(ProcessInfo.processInfo.environment["EYEPATCH_HOME"] ?? "Eyepatch")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return u
    }()
    private static let file = folder.appendingPathComponent("hubs.json")
    static func load() -> [HubInfo] { (try? JSONDecoder().decode([HubInfo].self, from: Data(contentsOf: file))) ?? [] }
    static func save(_ list: [HubInfo]) {
        guard let d = try? JSONEncoder().encode(list) else { return }
        FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        try? d.write(to: file)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

extension Eyepatch {
    /// What this Mac calls itself to a hub. EYEPATCH_NAME is for pictures that shouldn't show the real one.
    static var thisMac: String { ProcessInfo.processInfo.environment["EYEPATCH_NAME"] ?? Host.current().localizedName ?? "Mac" }
}
