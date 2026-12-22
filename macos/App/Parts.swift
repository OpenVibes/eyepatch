import SwiftUI

extension Color {
    init(hex v: UInt32) { self.init(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }
    init(css: String) { self.init(hex: UInt32(css.dropFirst(), radix: 16) ?? 0) }
    static let ink = Color(hex: 0x140D0E), deep = Color(hex: 0x0C0708), panel = Color(hex: 0x1F1618), hover = Color(hex: 0x2C2023), line = Color(hex: 0x35282B), track = Color(hex: 0x4A393C)
    static let wine = Color(hex: 0x5B1020), bone = Color(hex: 0xF7EDDD), dim = Color(hex: 0xB9A79E), eyeC = Color(hex: 0xFFC247), earC = Color(hex: 0x7FE0CB), live = Color(hex: 0xFF4B3E)
}
extension Font { static func g(_ size: CGFloat, _ weight: CGFloat = 500) -> Font { Font(NSFont.gabarito(size, weight) as CTFont) } }
extension Animation {
    static let open = Animation.spring(response: 0.42, dampingFraction: 0.82), close = Animation.easeOut(duration: 0.24), hover = Animation.easeOut(duration: 0.16)
}

/// The patch, strap and lens of the icon, in one colour.
struct Glyph: View { var size = 22.0; var body: some View { Image("Glyph").renderingMode(.template).resizable().scaledToFit().frame(width: size, height: size) } }

struct Press: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.95 : 1).animation(.hover, value: c.isPressed) } }

/// A button in the dock: a drawing with its name under it.
struct DockButton: View {
    let name: String, symbol: String
    var on = false, red = false, hint = ""
    let act: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: act) {
            VStack(spacing: 5) {
                if symbol == "glyph" { Glyph(size: 21).frame(height: 21) } else { Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(red ? Color.live : on ? .ink : .bone).frame(height: 21) }
                Text(name).font(.g(12, 550)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(on ? Color.ink : .bone).frame(width: 66, height: 54)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(on ? Color.bone : over ? .hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { over = $0 }.animation(.hover, value: over).animation(.hover, value: on)
        .help(hint.isEmpty ? name : hint).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A round or pill button on a panel.
struct Pill: View {
    var text = "", symbol = "", on = false, strong = false
    var tint: Color? = nil
    let act: () -> Void
    @State private var over = false
    init(_ text: String = "", symbol: String = "", on: Bool = false, strong: Bool = false, tint: Color? = nil, act: @escaping () -> Void) { self.text = text; self.symbol = symbol; self.on = on; self.strong = strong; self.tint = tint; self.act = act }
    var body: some View {
        Button(action: act) {
            HStack(spacing: 7) {
                if !symbol.isEmpty { Image(systemName: symbol).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(tint ?? (on || strong ? .ink : .bone)) }
                if !text.isEmpty { Text(text).font(.g(13.5, 560)).lineLimit(1).fixedSize() }
            }
            .foregroundStyle(on || strong ? Color.ink : .bone).padding(.horizontal, text.isEmpty ? 0 : 14).frame(minWidth: 34, minHeight: 34)
            .background(Capsule().fill(on ? Color.bone : strong ? .eyeC : over ? Color(hex: 0x3B2C30) : .hover)).contentShape(Capsule())
        }
        .buttonStyle(Press()).onHover { over = $0 }.animation(.hover, value: over)
    }
}

/// One of a few: the picked one is bone.
struct Choice<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var value: T
    @Namespace private var space
    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.0) { id, name in
                Button { withAnimation(.open) { value = id } } label: {
                    Text(name).font(.g(13, 560)).lineLimit(1).fixedSize().foregroundStyle(value == id ? Color.ink : .dim).padding(.horizontal, 11).frame(height: 28)
                        .background { if value == id { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.bone).matchedGeometryEffect(id: "on", in: space) } }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(value == id ? .isSelected : [])
            }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.deep))
    }
}

struct Labelled<C: View>: View {
    let name: String
    @ViewBuilder var content: C
    init(_ name: String, @ViewBuilder _ content: () -> C) { self.name = name; self.content = content() }
    var body: some View { HStack(spacing: 10) { Text(name).font(.g(13, 550)).foregroundStyle(Color.dim).fixedSize(); content } }
}

/// A slider with its name and number. Double-click puts it back.
struct Dial: View {
    let name: String
    @Binding var value: Double
    var range = 0.0...1.0, home = 0.0, width = 158.0
    var show: (Double) -> String = { "\(Int(($0 * 100).rounded()))" }
    @State private var over = false
    init(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double> = 0...1, home: Double = 0, width: Double = 158, show: @escaping (Double) -> String = { "\(Int(($0 * 100).rounded()))" }) { self.name = name; _value = value; self.range = range; self.home = home; self.width = width; self.show = show }
    private var span: Double { range.upperBound - range.lowerBound }
    private func at(_ v: Double) -> Double { (v - range.lowerBound) / span }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(name).font(.g(13, 550)).foregroundStyle(Color.bone); Spacer(); Text(show(value)).font(.g(12.5, 500)).monospacedDigit().foregroundStyle(Color.dim) }
            GeometryReader { g in
                let w = g.size.width - 16, x = 8 + w * at(value), h = 8 + w * at(min(range.upperBound, max(range.lowerBound, home)))
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.track).frame(height: 5)
                    Capsule().fill(Color.bone).frame(width: max(3, abs(x - h)), height: 5).offset(x: min(x, h))
                    Circle().fill(Color.bone).overlay(Circle().strokeBorder(Color.panel, lineWidth: 3)).overlay(Circle().inset(by: -1.5).strokeBorder(Color.bone, lineWidth: 1.6)).frame(width: 15, height: 15).scaleEffect(over ? 1.12 : 1).offset(x: x - 7.5)
                }
                .frame(height: 18).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { e in
                    var v = range.lowerBound + span * min(1, max(0, (e.location.x - 8) / w))
                    if abs(v - home) < span * 0.018 { v = home }
                    if v != value { value = v }
                })
                .simultaneousGesture(TapGesture(count: 2).onEnded { withAnimation(.close) { value = home } })
            }.frame(height: 18)
        }
        .frame(width: width).onHover { over = $0 }.animation(.hover, value: over)
        .accessibilityElement().accessibilityLabel(name).accessibilityValue(show(value)).accessibilityAdjustableAction { d in value = min(range.upperBound, max(range.lowerBound, value + (d == .increment ? 1 : -1) * span / 20)) }
    }
}

struct Switch: View {
    let name: String
    @Binding var on: Bool
    init(_ name: String, _ on: Binding<Bool>) { self.name = name; _on = on }
    var body: some View {
        Button { on.toggle() } label: {
            HStack(spacing: 9) {
                Capsule().fill(on ? Color.bone : .track).frame(width: 34, height: 20).overlay(alignment: on ? .trailing : .leading) { Circle().fill(on ? Color.ink : .bone).padding(3) }
                Text(name).font(.g(13, 550)).foregroundStyle(Color.bone).fixedSize()
            }.frame(height: 34).contentShape(Rectangle())
        }.buttonStyle(.plain).animation(.open, value: on).accessibilityAddTraits(on ? .isSelected : []).accessibilityValue(on ? "On" : "Off")
    }
}

/// A row of little pictures.
struct Tile: View {
    let name: String
    var image: CGImage? = nil, url: URL? = nil, fill: Color = .deep, symbol = "", on = false
    let act: () -> Void
    @State private var over = false
    @State private var loaded: NSImage?
    var body: some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(fill)
                    if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } else if let loaded { Image(nsImage: loaded).resizable().scaledToFill() }
                    if !symbol.isEmpty { Image(systemName: symbol).font(.system(size: 19, weight: .medium)).foregroundStyle(Color.bone) }
                }
                .frame(width: 128, height: 72).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 13.5, style: .continuous).inset(by: -3.5).strokeBorder(on ? Color.bone : over ? .track : .clear, lineWidth: 2.4))
                .scaleEffect(over && !on ? 1.03 : 1)
                Text(name).font(.g(12.5, on ? 650 : 520)).foregroundStyle(on ? Color.bone : .dim).lineLimit(1).frame(width: 128, alignment: .leading)
            }.contentShape(Rectangle())
        }
        .buttonStyle(Press()).onHover { over = $0 }.animation(.hover, value: over).animation(.hover, value: on).accessibilityAddTraits(on ? .isSelected : []).help(name)
        .task(id: url) { if let url { loaded = await Tile.load(url) } }
    }
    private static let kept = NSCache<NSURL, NSImage>()
    static func load(_ url: URL) async -> NSImage? {
        if let i = kept.object(forKey: url as NSURL) { return i }
        let i: NSImage? = await Task.detached {
            guard let s = CGImageSourceCreateWithURL(url as CFURL, nil), let c = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
            return NSImage(cgImage: c, size: .zero)
        }.value
        if let i { kept.setObject(i, forKey: url as NSURL) }
        return i
    }
}
struct Strip<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(alignment: .top, spacing: 12) { content }.padding(.horizontal, 18).padding(.vertical, 5) }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.014), .init(color: .black, location: 0.97), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
    }
}
/// Paint dots, "off" first.
struct Swatches: View {
    let items: [(String, String)]   // id, colour ("" = off)
    @Binding var value: String
    var body: some View {
        HStack(spacing: 7) {
            ForEach(items, id: \.0) { id, hex in
                Button { value = id } label: {
                    ZStack {
                        if hex.isEmpty { Circle().strokeBorder(Color.track, lineWidth: 2); Rectangle().fill(Color.track).frame(width: 2, height: 20).rotationEffect(.degrees(45)) } else { Circle().fill(Color(css: hex)).overlay(Circle().strokeBorder(Color.track, lineWidth: 1)) }
                    }
                    .frame(width: 22, height: 22).overlay(Circle().inset(by: -4).strokeBorder(value == id ? Color.bone : .clear, lineWidth: 2)).padding(4).contentShape(Circle())
                }.buttonStyle(Press()).accessibilityLabel(hex.isEmpty ? "Off" : id).accessibilityAddTraits(value == id ? .isSelected : [])
            }
        }
    }
}
struct Field: View {
    let hint: String
    @Binding var text: String
    var width: CGFloat? = nil, code = false
    init(_ hint: String, _ text: Binding<String>, width: CGFloat? = nil, code: Bool = false) { self.hint = hint; _text = text; self.width = width; self.code = code }
    var body: some View {
        TextField("", text: $text, prompt: Text(hint).foregroundStyle(Color.dim.opacity(0.75))).textFieldStyle(.plain).font(.g(code ? 22 : 14, code ? 650 : 500)).foregroundStyle(Color.bone).tint(.eyeC)
            .padding(.horizontal, 13).frame(width: width, height: code ? 46 : 36).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.deep)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.line))
    }
}
