import Foundation

/// Everything you can change about the picture. The looks, effects and air have the web app's names and maths.
struct Dress: Codable, Equatable {
    // Colour and light
    var look = "natural"
    var light = 0.0, contrast = 0.0, warmth = 0.0, colour = 0.0, vignette = 0.0   // -1...1, vignette 0...1
    var faceLight = 0.0, autoLight = false, softSkin = 0.0, clean = 0.0, sharpen = 0.0   // 0...1
    // Effects
    var effect = "none", strength = 1.0, air = "none"
    var on = Where.all
    // Behind you
    var back = Back.none
    var blur = 0.5, picture = "reading-room", fill = "#5B1020", edge = 0.4, drift = false
    // Framing
    var zoom = 1.0, panX = 0.0, panY = 0.0, turn = 0, mirror = false, follow = false, tight = 0.4
    // You
    var prop = "none"
    var outline = "none", outlineWidth = 0.4
    var rim = "none", rimSide = 1.0, rimStrength = 0.7
    // The second camera
    var guest: String? = nil
    var layout = Layout.round, guestCorner = 1, guestSize = 0.3, swap = false
    // On screen
    var tag = "none", name = "", line = ""
    var clock = false, captions = false

    enum Where: String, Codable, CaseIterable { case all, me, room }
    enum Back: String, Codable, CaseIterable { case none, blur, grey, picture, colour }
    enum Layout: String, Codable, CaseIterable { case round, corner, side, behind }

    init() {}
    init(from decoder: Decoder) throws {   // settings saved by an older version keep what they have
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ v: inout T) { if let x = try? c.decode(T.self, forKey: k) { v = x } }
        get(.look, &look); get(.light, &light); get(.contrast, &contrast); get(.warmth, &warmth); get(.colour, &colour); get(.vignette, &vignette)
        get(.faceLight, &faceLight); get(.autoLight, &autoLight); get(.softSkin, &softSkin); get(.clean, &clean); get(.sharpen, &sharpen)
        get(.effect, &effect); get(.strength, &strength); get(.air, &air); get(.on, &on)
        get(.back, &back); get(.blur, &blur); get(.picture, &picture); get(.fill, &fill); get(.edge, &edge); get(.drift, &drift)
        get(.zoom, &zoom); get(.panX, &panX); get(.panY, &panY); get(.turn, &turn); get(.mirror, &mirror); get(.follow, &follow); get(.tight, &tight)
        get(.prop, &prop); get(.outline, &outline); get(.outlineWidth, &outlineWidth); get(.rim, &rim); get(.rimSide, &rimSide); get(.rimStrength, &rimStrength)
        guest = try? c.decode(String.self, forKey: .guest)
        get(.layout, &layout); get(.guestCorner, &guestCorner); get(.guestSize, &guestSize); get(.swap, &swap)
        get(.tag, &tag); get(.name, &name); get(.line, &line); get(.clock, &clock); get(.captions, &captions)
    }

    var needsMask: Bool { back != .none || outline != "none" || rim != "none" || (on != .all && (effect != "none" || air != "none")) || (guest != nil && layout == .behind) }
    var needsFace: Bool { follow || faceLight > 0 || softSkin > 0 || prop != "none" || (drift && back == .picture) }
    var moves: Bool { Self.moving.contains(effect) || air != "none" }
    static let moving: Set = ["film", "vhs", "crt", "glitch", "night", "kaleido", "ripple"]
}

/// Everything you can change about the sound.
struct Voice: Codable, Equatable {
    enum Filter: String, Codable, CaseIterable { case off, rnnoise, isolation }
    var filter = Filter.rnnoise
    var tone = "natural"      // natural, warm, clear, deep, phone
    var even = 0.4            // 0...1, evens out loud and quiet
    var gate = 0.0            // 0...1, silence between words
    var volume = 1.0          // 0...2
    var character = "none"    // none, deep, tiny, robot, radio, cave, alien
    var delay = 0.0           // ms, to match a slow camera

    init() {}
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ v: inout T) { if let x = try? c.decode(T.self, forKey: k) { v = x } }
        get(.filter, &filter); get(.tone, &tone); get(.even, &even); get(.gate, &gate); get(.volume, &volume); get(.character, &character); get(.delay, &delay)
    }
}

/// A scene remembers all of it, and which camera and microphone go with it.
struct Scene: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var dress = Dress()
    var voice: Voice? = nil
    var eye: String? = nil, ear: String? = nil

    static var starters: [Scene] {
        func make(_ name: String, _ change: (inout Dress) -> Void) -> Scene { var d = Dress(); change(&d); return Scene(name: name, dress: d) }
        return [
            make("Desk") { $0.faceLight = 0.5; $0.clean = 0.3; $0.sharpen = 0.2 },
            make("Meeting") { $0.back = .blur; $0.blur = 0.55; $0.faceLight = 0.6; $0.softSkin = 0.25; $0.clean = 0.3; $0.look = "warm" },
            make("Studio") { $0.back = .picture; $0.picture = "green-room"; $0.follow = true; $0.faceLight = 0.6; $0.rim = "yolk"; $0.vignette = 0.2 },
            make("Sticker") { $0.back = .colour; $0.fill = "#FFC247"; $0.outline = "bone"; $0.effect = "halftone"; $0.on = .me; $0.strength = 0.35 },
            make("Late show") { $0.back = .picture; $0.picture = "neon"; $0.effect = "vhs"; $0.strength = 0.5; $0.rim = "sea"; $0.drift = true },
        ]
    }
}

enum Catalog {
    struct Item: Identifiable { let id: String; let name: String; var strength = 1.0 }
    struct Look { let id: String, name: String; var light = 0.0, contrast = 0.0, warmth = 0.0, colour = 0.0 }

    static let looks = [
        Look(id: "natural", name: "Natural"), Look(id: "warm", name: "Warm", light: 0.06, warmth: 0.34, colour: 0.08),
        Look(id: "crisp", name: "Crisp", light: 0.05, contrast: 0.28, colour: 0.06), Look(id: "soft", name: "Soft", light: 0.12, contrast: -0.22, warmth: 0.1),
        Look(id: "golden", name: "Golden", light: 0.08, contrast: 0.1, warmth: 0.6, colour: 0.14), Look(id: "dusk", name: "Dusk", contrast: 0.16, warmth: -0.38, colour: -0.08),
        Look(id: "faded", name: "Faded", light: 0.08, contrast: -0.34, warmth: 0.16, colour: -0.34), Look(id: "noir", name: "Noir", contrast: 0.42, colour: -1),
    ]
    static let effects = [
        Item(id: "none", name: "None"), Item(id: "cartoon", name: "Cartoon", strength: 0.7), Item(id: "sketch", name: "Sketch", strength: 0.7),
        Item(id: "halftone", name: "Halftone", strength: 0.5), Item(id: "duotone", name: "Duotone", strength: 0.9), Item(id: "pixel", name: "Pixels", strength: 0.45),
        Item(id: "film", name: "Old film", strength: 0.7), Item(id: "vhs", name: "VHS", strength: 0.6), Item(id: "crt", name: "Tube TV", strength: 0.6),
        Item(id: "glitch", name: "Glitch", strength: 0.5), Item(id: "neon", name: "Neon edges", strength: 0.7), Item(id: "thermal", name: "Thermal"),
        Item(id: "night", name: "Night vision", strength: 0.8), Item(id: "dream", name: "Dream", strength: 0.6), Item(id: "prism", name: "Prism", strength: 0.5),
        Item(id: "bulge", name: "Fisheye", strength: 0.6), Item(id: "mirror", name: "Mirror"), Item(id: "kaleido", name: "Kaleidoscope", strength: 0.5),
        Item(id: "ripple", name: "Under water", strength: 0.5),
    ]
    /// The numbers the shader knows the effects by, as in stage.js.
    static let numbers = Dictionary(uniqueKeysWithValues: ["none", "cartoon", "sketch", "halftone", "pixel", "film", "vhs", "crt", "glitch", "neon", "thermal",
                                                           "night", "dream", "prism", "bulge", "mirror", "kaleido", "ripple", "duotone"].enumerated().map { ($1, $0) })
    static let air = [Item(id: "none", name: "Clear"), Item(id: "snow", name: "Snow"), Item(id: "rain", name: "Rain"), Item(id: "bokeh", name: "Lights"), Item(id: "embers", name: "Embers")]
    static let props = [
        Item(id: "none", name: "Nothing"), Item(id: "patch", name: "Eyepatch"), Item(id: "glasses", name: "Glasses"), Item(id: "shades", name: "Pixel shades"),
        Item(id: "monocle", name: "Monocle"), Item(id: "moustache", name: "Moustache"), Item(id: "nose", name: "Clown nose"), Item(id: "ears", name: "Cat ears"),
        Item(id: "crown", name: "Crown"), Item(id: "party", name: "Party hat"), Item(id: "halo", name: "Halo"), Item(id: "horns", name: "Horns"),
    ]
    static let paints: [(id: String, name: String, hex: String)] = [
        ("bone", "Bone", "#F7EDDD"), ("yolk", "Yolk", "#FFC247"), ("sea", "Sea glass", "#7FE0CB"), ("red", "Red", "#FF4B3E"), ("ink", "Ink", "#140D0E"),
    ]
    static let fills = [("Wine", "#5B1020"), ("Bone", "#F7EDDD"), ("Ink", "#140D0E"), ("Sea glass", "#7FE0CB"), ("Yolk", "#FFC247"), ("Key green", "#00B140")]
    static let tags = [Item(id: "none", name: "Off"), Item(id: "strap", name: "Strap"), Item(id: "box", name: "Label"), Item(id: "plain", name: "Plain"), Item(id: "bubble", name: "Bubble")]
    static let tones = [Item(id: "natural", name: "Natural"), Item(id: "warm", name: "Warm"), Item(id: "clear", name: "Clear"), Item(id: "deep", name: "Deep"), Item(id: "phone", name: "Phone")]
    static let characters = [
        Item(id: "none", name: "Me"), Item(id: "deep", name: "Giant"), Item(id: "tiny", name: "Tiny"), Item(id: "robot", name: "Robot"),
        Item(id: "radio", name: "Radio"), Item(id: "cave", name: "Cave"), Item(id: "alien", name: "Alien"),
    ]
    static let reactions: [(id: String, name: String, emoji: String)] = [
        ("thumbs", "Thumbs up", "👍"), ("heart", "Heart", "❤️"), ("clap", "Clap", "👏"), ("laugh", "Laugh", "😂"), ("fire", "Fire", "🔥"), ("confetti", "Confetti", "🎉"),
    ]

    static func rgb(_ hex: String) -> SIMD4<Float> {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0x5B1020
        return SIMD4(Float(v >> 16 & 255) / 255, Float(v >> 8 & 255) / 255, Float(v & 255) / 255, 1)
    }
    static func paint(_ id: String) -> SIMD4<Float>? { paints.first { $0.id == id }.map { rgb($0.hex) } }

    struct Backdrop: Decodable, Identifiable { let id, title, group, by, license: String }
    static let folder = Bundle.main.resourceURL!.appendingPathComponent("backdrops")
    static let backdrops: [Backdrop] = (try? JSONDecoder().decode([Backdrop].self, from: Data(contentsOf: folder.appendingPathComponent("backdrops.json")))) ?? []
    /// A built-in backdrop's name, or the path of one of your own pictures.
    static func url(_ picture: String) -> URL { picture.hasPrefix("/") ? URL(fileURLWithPath: picture) : folder.appendingPathComponent(picture + ".jpg") }
}
