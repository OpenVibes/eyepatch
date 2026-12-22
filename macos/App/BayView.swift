import SwiftUI

/// Where every jack and socket is, in the bay's own space.
struct Spots: PreferenceKey {
    static var defaultValue: [String: CGPoint] = [:]
    static func reduce(value: inout [String: CGPoint], nextValue: () -> [String: CGPoint]) { value.merge(nextValue()) { $1 } }
}
extension View {
    func spot(_ id: String) -> some View { background(GeometryReader { g in let f = g.frame(in: .named("bay")); Color.clear.preference(key: Spots.self, value: [id: CGPoint(x: f.midX, y: f.midY)]) }) }
}

/// A cable that swings after its plug.
final class Rope {
    var x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, sag = 0.0, vs = 0.0, there = false, last = 0.0
    let dir: Double, still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    init(_ dir: Double) { self.dir = dir }
    /// Moves on to `now`; false when it has come to rest.
    func step(_ now: Double, _ target: CGPoint, _ socket: CGPoint, held: Bool) -> Bool {
        var dt = now - last; last = now
        if dt > 0.1 || dt < 0 { dt = 1 / 60 }
        let far = hypot(socket.x - x, socket.y - y), want = 22 + far * 0.17
        if !there { x = socket.x; y = target.y + 60; there = true }
        if still { x = target.x; y = target.y; sag = want; return false }
        for _ in 0..<3 {
            let h = dt / 3, k = held ? 900.0 : 210, d = held ? 60.0 : 21
            vx += ((target.x - x) * k - vx * d) * h; vy += ((target.y - y) * k - vy * d) * h
            x += vx * h; y += vy * h
            vs += ((want - sag) * 90 - vs * 9 + abs(vx) * 0.7) * h; sag += vs * h
        }
        return held || abs(vx) + abs(vy) + abs(vs) > 0.6 || abs(target.x - x) + abs(target.y - y) + abs(want - sag) > 0.4
    }
    func draw(_ g: inout GraphicsContext, _ s: CGPoint, _ colour: Color, held: Bool) {
        let wide = max(30, abs(s.x - x) * 0.62)
        var p = Path()
        p.move(to: CGPoint(x: x, y: y))
        p.addCurve(to: s, control1: CGPoint(x: x + dir * wide, y: y + sag * 0.75), control2: CGPoint(x: s.x - dir * wide, y: s.y + sag))
        let round = { (w: CGFloat) in StrokeStyle(lineWidth: w, lineCap: .round) }
        g.stroke(p.offsetBy(dx: 0, dy: 5), with: .color(.black.opacity(0.34)), style: round(9))
        g.stroke(p, with: .color(colour), style: round(6))
        g.stroke(p.offsetBy(dx: 0, dy: -1.4), with: .color(.white.opacity(0.32)), style: round(1.4))
        g.fill(Path(ellipseIn: CGRect(x: s.x - 5, y: s.y - 5, width: 10, height: 10)), with: .color(colour))
        var t = g
        t.translateBy(x: x, y: y)
        let a = atan2(sag * 0.75, wide)
        t.rotate(by: .radians(dir > 0 ? a : .pi - a))
        if held { t.scaleBy(x: 1.12, y: 1.12) }
        t.fill(Path(roundedRect: CGRect(x: -15, y: -3.5, width: 10, height: 7), cornerRadius: 2), with: .color(Color(hex: 0xC9B7A2)))
        t.fill(Path(roundedRect: CGRect(x: -7, y: -7.5, width: 22, height: 15), cornerRadius: 5), with: .color(.bone))
        t.fill(Path(roundedRect: CGRect(x: 9, y: -7.5, width: 6, height: 15), cornerRadius: 3), with: .color(.black.opacity(0.14)))
    }
}

struct Cables: View {
    @EnvironmentObject var studio: Studio
    let spots: [String: CGPoint], size: CGSize
    @State private var eye = Rope(1)
    @State private var ear = Rope(-1)
    @State private var moving = true
    @Binding var carry: Carry?

    private func target(_ kind: Kind, _ key: String?) -> CGPoint {
        if let c = carry, c.kind == kind, c.moved { return c.at }
        if let key, let p = spots[kind.rawValue + key], let rail = spots["rail-top"], p.y > rail.y { return p }
        let s = spots["socket-" + kind.rawValue] ?? .zero
        return CGPoint(x: s.x + (kind == .eye ? -90 : 90), y: size.height + 190)
    }
    var body: some View {
        let e = target(.eye, studio.eyeKey), r = target(.ear, studio.earKey), se = spots["socket-eye"] ?? .zero, sr = spots["socket-ear"] ?? .zero
        ZStack {
            TimelineView(.animation(paused: !moving)) { t in
                Canvas { g, _ in
                    guard se != .zero else { return }
                    let now = t.date.timeIntervalSinceReferenceDate, he = carry?.kind == .eye && carry?.moved == true, hr = carry?.kind == .ear && carry?.moved == true
                    let a = eye.step(now, e, se, held: he), b = ear.step(now, r, sr, held: hr)
                    if eye.y < size.height + 120 { eye.draw(&g, se, .eyeC, held: he) }
                    if ear.y < size.height + 120 { ear.draw(&g, sr, .earC, held: hr) }
                    if !a, !b { DispatchQueue.main.async { if moving { moving = false } } }
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
            if studio.eyeKey != nil { Grip(kind: .eye, at: e, spots: spots, carry: $carry) }
            if studio.earKey != nil { Grip(kind: .ear, at: r, spots: spots, carry: $carry) }
        }
        .onChange(of: [e, r, se, sr]) { moving = true }
        .onChange(of: carry) { moving = true }
    }
}

enum Kind: String { case eye, ear }
struct Carry: Equatable { var kind: Kind, at: CGPoint, moved = false, near: String? }

/// The plug you can take hold of.
private struct Grip: View {
    @EnvironmentObject var studio: Studio
    let kind: Kind, at: CGPoint, spots: [String: CGPoint]
    @Binding var carry: Carry?
    @State private var home: CGPoint?
    var body: some View {
        Circle().fill(Color.white.opacity(0.001)).frame(width: 44, height: 44).position(home ?? at)
            .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("bay")).onChanged { g in
                if home == nil { home = at }
                let far = hypot(g.translation.width, g.translation.height)
                carry = Carry(kind: kind, at: g.location, moved: carry?.moved == true || far > 4, near: near(g.location))
            }.onEnded { g in
                let c = carry; carry = nil; home = nil
                let from = kind == .eye ? studio.eyeKey : studio.earKey, to = c?.moved == true ? near(g.location) : nil   // a click pulls the plug, dropping it on nothing too
                if to != from { kind == .eye ? studio.patch(eye: to) : studio.patch(ear: to) }
            })
            .accessibilityHidden(true)
    }
    private func near(_ p: CGPoint) -> String? {
        let all = spots.filter { $0.key.hasPrefix(kind.rawValue) }.map { (String($0.key.dropFirst(3)), hypot($0.value.x + (kind == .eye ? -30 : 30) - p.x, $0.value.y - p.y)) }
        return all.filter { $0.1 < 78 }.min { $0.1 < $1.1 }?.0
    }
}

/// A camera's or a microphone's place in the bay.
struct Jack: View {
    @EnvironmentObject var studio: Studio
    @EnvironmentObject var thumbs: Thumbs
    let kind: Kind, row: Row, near: Bool
    @State private var over = false
    private var on: Bool { (kind == .eye ? studio.eyeKey : studio.earKey) == row.id }
    private var colour: Color { kind == .eye ? .eyeC : .earC }
    private var note: String {
        if !on { return row.detail }
        switch kind == .eye ? studio.eyeHealth : studio.earHealth {
        case .off: return row.detail
        case .starting: return "Waking up"
        case .live: return kind == .ear ? "Listening" : studio.size.map { "\(Int(min($0.width, $0.height)))p" } ?? row.detail
        case .trouble(let t): return t
        }
    }
    var body: some View {
        Button { let k = on ? nil : row.id; kind == .eye ? studio.patch(eye: k) : studio.patch(ear: k) } label: {
            HStack(spacing: 13) {
                if kind == .eye { words(.trailing); hole } else { hole; words(.leading) }
            }.contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { over = $0 }.animation(.hover, value: over).animation(.open, value: on).opacity(row.online ? 1 : 0.45)
        .help("\(row.name), \(row.place)").accessibilityLabel(row.name).accessibilityValue(note).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func words(_ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 1) {
            Text(row.name).font(.g(14.5, 620)).foregroundStyle(Color.bone).lineLimit(2).multilineTextAlignment(side == .trailing ? .trailing : .leading)
            Text(note).font(.g(12, 480)).foregroundStyle(Color.dim).lineLimit(on ? 3 : 1).multilineTextAlignment(side == .trailing ? .trailing : .leading)
        }.frame(maxWidth: .infinity, alignment: side == .trailing ? .trailing : .leading)
    }
    private var hole: some View {
        let d = kind == .eye ? 74.0 : 58.0
        return ZStack {
            Circle().fill(Color.deep)
            if kind == .eye {
                Group {
                    if let i = thumbs.images[row.id] { Image(decorative: i, scale: 1).resizable().scaledToFill() } else { Image(systemName: row.symbol).font(.system(size: 21, weight: .medium)).foregroundStyle(Color.track) }
                }.frame(width: d - 12, height: d - 12).clipShape(Circle())
                // A sleeping camera has its lid half down.
                if !on { Circle().fill(Color(hex: 0x2B1D20)).frame(width: d - 12, height: d - 12).offset(y: -(d - 12) * (over ? 0.86 : 0.6)).frame(width: d - 12, height: d - 12).clipShape(Circle()).allowsHitTesting(false) }
            } else if on { LevelBars() } else { HStack(spacing: 3.5) { ForEach(0..<5, id: \.self) { _ in Capsule().fill(Color(hex: 0x6B5458)).frame(width: 3.6, height: 5) } } }
            Circle().strokeBorder(on || near ? colour : Color(hex: 0x3A2C2F), lineWidth: 4)
            Circle().fill(Color.ink).overlay(Circle().strokeBorder(on || near ? colour : Color(hex: 0x6B5458), lineWidth: 3)).frame(width: 12, height: 12).spot(kind.rawValue + row.id).offset(x: (kind == .eye ? 1 : -1) * d / 2)
        }
        .frame(width: d, height: d).scaleEffect(near ? 1.07 : over && !on ? 1.03 : 1)
    }
}
/// Five bars that follow your voice.
struct LevelBars: View {
    @EnvironmentObject var meter: Meter
    var body: some View {
        HStack(spacing: 3.5) { ForEach(0..<5, id: \.self) { i in Capsule().fill(Color.earC).frame(width: 3.6, height: 5 + 21 * meter.level * [0.55, 0.85, 1, 0.8, 0.5][i]) } }.animation(.easeOut(duration: 0.09), value: meter.level).accessibilityHidden(true)
    }
}

/// The rail of jacks on one side.
struct Rail: View {
    @EnvironmentObject var studio: Studio
    let kind: Kind, carry: Carry?
    var body: some View {
        let rows = kind == .eye ? studio.eyes : studio.ears
        VStack(alignment: kind == .eye ? .trailing : .leading, spacing: 0) {
            GeometryReader { g in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: kind == .eye ? .trailing : .leading, spacing: 18) {
                        VStack(alignment: kind == .eye ? .trailing : .leading, spacing: 0) {
                            Text(kind == .eye ? "Eye" : "Ear").font(.g(25, 800)).foregroundStyle(kind == .eye ? Color.eyeC : .earC)
                            Text(kind == .eye ? "your camera" : "your microphone").font(.g(12.5)).foregroundStyle(Color.dim)
                        }
                        ForEach(rows) { r in Jack(kind: kind, row: r, near: carry?.kind == kind && carry?.moved == true && carry?.near == r.id) }
                        Menu {
                            Button("Pair a hub or a phone…") { studio.panel = .hubs }
                            if kind == .eye { Button("Add a film or picture…") { studio.addFilm() } }
                        } label: { Label("Add", systemImage: "plus").font(.g(13, 560)).foregroundStyle(Color.dim) }
                        .menuStyle(.borderlessButton).tint(.dim).menuIndicator(.hidden).fixedSize().padding(.horizontal, 6)
                    }
                    .padding(.vertical, 12).padding(kind == .eye ? .trailing : .leading, 14).frame(maxWidth: .infinity, minHeight: g.size.height, alignment: kind == .eye ? .trailing : .leading)
                }
            }
        }
    }
}
