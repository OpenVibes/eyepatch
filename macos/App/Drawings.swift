import AppKit

extension NSFont {
    static func gabarito(_ size: CGFloat, _ weight: CGFloat = 500) -> NSFont {
        let d = NSFontDescriptor(fontAttributes: [.family: "Gabarito", .variation: [NSNumber(value: 0x77676874): weight]])
        return NSFont(descriptor: d, size: size) ?? .systemFont(ofSize: size, weight: weight > 600 ? .bold : .medium)
    }
}
extension CGColor {
    static func hex(_ v: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a) }
}

/// Things to wear. Size and place are in eye distances from the point between the eyes, x to the right and y down.
enum Props {
    struct Prop { let size, dx, dy: Double }
    static let all: [String: Prop] = [
        "patch": Prop(size: 3.4, dx: 0, dy: 0), "glasses": Prop(size: 3.2, dx: 0, dy: 0.04), "shades": Prop(size: 3, dx: 0, dy: 0.06), "monocle": Prop(size: 3.4, dx: 0, dy: 0.04),
        "moustache": Prop(size: 2.1, dx: 0, dy: 0.9), "nose": Prop(size: 1, dx: 0, dy: 0.62), "ears": Prop(size: 4, dx: 0, dy: -1.55), "crown": Prop(size: 3, dx: 0, dy: -1.95),
        "party": Prop(size: 3.2, dx: 0, dy: -2.35), "halo": Prop(size: 3.2, dx: 0, dy: -2.15), "horns": Prop(size: 3.6, dx: 0, dy: -1.6),
    ]
    static func draw(_ id: String) -> (CGContext) -> Void {
        { g in
            guard let url = Bundle.main.url(forResource: "prop-" + id, withExtension: "svg"), let image = NSImage(contentsOf: url) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
            image.draw(in: CGRect(x: 0, y: 0, width: g.width, height: g.height))
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

/// Words and small pictures laid over the video. Drawn at twice the size they're shown at on a 1080p picture.
enum Cards {
    static let time: DateFormatter = { let f = DateFormatter(); f.timeStyle = .short; f.dateStyle = .none; return f }()
    private static let bone = NSColor(cgColor: .hex(0xF7EDDD))!, ink = NSColor(cgColor: .hex(0x140D0E))!

    static func draw(_ w: CGFloat, _ h: CGFloat, _ body: (CGContext) -> Void) -> CGImage? {
        guard w >= 1, h >= 1, let g = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
        body(g)
        NSGraphicsContext.restoreGraphicsState()
        return g.makeImage()
    }
    private static func text(_ s: String, _ size: CGFloat, _ weight: CGFloat, _ colour: NSColor, shadow: Bool = false) -> NSAttributedString {
        var a: [NSAttributedString.Key: Any] = [.font: NSFont.gabarito(size, weight), .foregroundColor: colour]
        if shadow { let k = NSShadow(); k.shadowBlurRadius = 18; k.shadowOffset = NSSize(width: 0, height: -3); k.shadowColor = NSColor(white: 0, alpha: 0.75); a[.shadow] = k }
        return NSAttributedString(string: s, attributes: a)
    }
    private static func round(_ g: CGContext, _ r: CGRect, _ radius: CGFloat, _ c: CGColor) {
        g.setFillColor(c); g.addPath(CGPath(roundedRect: r, cornerWidth: min(radius, r.height / 2), cornerHeight: min(radius, r.height / 2), transform: nil)); g.fillPath()
    }

    static func tag(_ style: String, _ name: String, _ line: String) -> CGImage? {
        let strap = style == "strap", light = style == "box"
        let a = text(name, strap ? 74 : 84, 800, light ? ink : bone, shadow: style == "plain"), b = text(line, strap ? 50 : 48, 500, light ? NSColor(cgColor: .hex(0x5B1020))! : NSColor(cgColor: .hex(0xE8D5C6))!, shadow: style == "plain")
        let s = a.size(), t = line.isEmpty ? .zero : b.size()
        if strap {   // the patch's own strap, running in from the edge
            let gap: CGFloat = line.isEmpty ? 0 : 34, w = 112 + s.width + gap + t.width + 90, h: CGFloat = 156
            return draw(w, h) { g in
                g.setFillColor(.hex(0x140D0E)); g.addPath(CGPath(roundedRect: CGRect(x: -80, y: 14, width: w + 66, height: h - 28), cornerWidth: 44, cornerHeight: 44, transform: nil)); g.fillPath()
                g.setStrokeColor(.hex(0xF7EDDD, 0.55)); g.setLineWidth(4.5); g.setLineDash(phase: 0, lengths: [22, 15])
                for y in [34, h - 34] { g.move(to: CGPoint(x: 0, y: y)); g.addLine(to: CGPoint(x: w - 52, y: y)); g.strokePath() }
                a.draw(at: CGPoint(x: 112, y: (h - s.height) / 2)); b.draw(at: CGPoint(x: 112 + s.width + gap, y: (h - t.height) / 2 - 3))
            }
        }
        let px: CGFloat = style == "plain" ? 24 : 48, py: CGFloat = style == "plain" ? 20 : 26, w = max(s.width, t.width) + px * 2, h = s.height + (line.isEmpty ? 0 : t.height - 4) + py * 2
        return draw(w, h) { g in
            if light { round(g, CGRect(x: 0, y: 0, width: w, height: h), 34, .hex(0xF7EDDD)) } else if style == "bubble" { round(g, CGRect(x: 0, y: 0, width: w, height: h), 200, .hex(0x5B1020, 0.94)) }
            a.draw(at: CGPoint(x: px, y: h - py - s.height)); if !line.isEmpty { b.draw(at: CGPoint(x: px + 2, y: py)) }
        }
    }

    static func clock(_ s: String, hot: Bool) -> CGImage? {
        let a = text(s, 84, 700, hot ? ink : bone), z = a.size(), w = z.width + 72, h = z.height + 28
        return draw(w, h) { g in round(g, CGRect(x: 0, y: 0, width: w, height: h), 36, hot ? .hex(0xFF4B3E) : .hex(0x0C0708, 0.76)); a.draw(at: CGPoint(x: 36, y: 14)) }
    }

    static func title(_ big: String, _ small: String, wide: CGFloat) -> CGImage? {
        let p = NSMutableParagraphStyle(); p.alignment = .center; p.lineHeightMultiple = 0.92
        let a = NSMutableAttributedString(attributedString: text(big, 250, 850, bone, shadow: true)), b = NSMutableAttributedString(attributedString: text(small, 92, 560, NSColor(cgColor: .hex(0xFFC247))!, shadow: true))
        for t in [a, b] { t.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: t.length)) }
        let box = NSSize(width: wide, height: 2000), s = a.boundingRect(with: box, options: [.usesLineFragmentOrigin]).integral, t = small.isEmpty ? .zero : b.boundingRect(with: box, options: [.usesLineFragmentOrigin]).integral
        let w = max(s.width, t.width) + 80, h = s.height + t.height + 90
        return draw(w, h) { _ in
            a.draw(with: CGRect(x: 40, y: h - 40 - s.height, width: w - 80, height: s.height), options: [.usesLineFragmentOrigin])
            if !small.isEmpty { b.draw(with: CGRect(x: 40, y: 36, width: w - 80, height: t.height), options: [.usesLineFragmentOrigin]) }
        }
    }

    static func caption(_ s: String, wide: CGFloat = 2600) -> CGImage? {
        let a = NSMutableAttributedString(attributedString: text(s, 88, 600, bone)), p = NSMutableParagraphStyle()
        p.alignment = .center; p.lineBreakMode = .byWordWrapping
        a.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: a.length))
        let box = a.boundingRect(with: NSSize(width: wide, height: 1000), options: [.usesLineFragmentOrigin]).integral
        let w = box.width + 88, h = box.height + 40
        return draw(w, h) { g in round(g, CGRect(x: 0, y: 0, width: w, height: h), 36, .hex(0x0C0708, 0.78)); a.draw(with: CGRect(x: 44, y: 20, width: box.width, height: box.height), options: [.usesLineFragmentOrigin]) }
    }

    static func idle(_ title: String, _ line: String, _ size: CGSize) -> CGImage? {
        draw(size.width, size.height) { g in
            g.setFillColor(.hex(0x3D0A15)); g.fill(CGRect(origin: .zero, size: size))
            let u = size.height / 1080
            NSApp?.applicationIconImage?.draw(in: CGRect(x: size.width / 2 - 170 * u, y: size.height / 2 - 40 * u, width: 340 * u, height: 340 * u))
            let a = text(title, 68 * u, 800, bone), b = text(line, 38 * u, 500, NSColor(cgColor: .hex(0xE3C9BE))!)
            a.draw(at: CGPoint(x: (size.width - a.size().width) / 2, y: size.height / 2 - 150 * u)); b.draw(at: CGPoint(x: (size.width - b.size().width) / 2, y: size.height / 2 - 214 * u))
        }
    }

    static func sticker(_ kind: String) -> (CGContext) -> Void {
        { g in
            if kind.hasPrefix("bit"), let i = Int(kind.dropFirst(3)) {
                g.setFillColor([.hex(0xFFC247), .hex(0x7FE0CB), .hex(0xF7EDDD), .hex(0xFF4B3E), .hex(0x5B1020)][i % 5])
                g.addPath(CGPath(roundedRect: CGRect(x: 100, y: 60, width: 110, height: 200), cornerWidth: 14, cornerHeight: 14, transform: nil)); g.fillPath()
                return
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
            let a = NSAttributedString(string: Catalog.reactions.first { $0.id == kind }?.emoji ?? "👋", attributes: [.font: NSFont(name: "Apple Color Emoji", size: 240)!]), s = a.size()
            a.draw(at: CGPoint(x: (320 - s.width) / 2, y: (320 - s.height) / 2))
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

/// Emoji that float up over the picture, and confetti that falls.
struct Reactions {
    private struct Bit { let kind: String, born, life, x, y, vx, vy, size, spin, sway: Double }
    private var bits: [Bit] = []
    var isEmpty: Bool { bits.isEmpty }

    mutating func throwIn(_ kind: String, at time: Double) {
        typealias R = Double
        if bits.count > 400 { bits.removeFirst(100) }
        if kind == "confetti" {
            for i in 0..<90 { let side = i % 2 == 0
                bits.append(Bit(kind: "bit\(i % 5)", born: time + R.random(in: 0...0.12), life: 3.4, x: side ? -0.02 : 1.02, y: R.random(in: 0.5...0.75), vx: (side ? 1 : -1) * R.random(in: 0.12...0.75), vy: R.random(in: -1.25 ... -0.5), size: R.random(in: 0.02...0.042), spin: R.random(in: -9...9), sway: R.random(in: 0...6))) }
            return
        }
        for i in 0..<14 { bits.append(Bit(kind: kind, born: time + Double(i) * 0.07 + R.random(in: 0...0.05), life: 2.6, x: R.random(in: 0.06...0.34) + (i % 3 == 0 ? 0.56 : 0), y: 1.08, vx: 0, vy: R.random(in: -0.62 ... -0.36), size: R.random(in: 0.08...0.17), spin: R.random(in: -0.4...0.4), sway: R.random(in: 0...6))) }
    }

    mutating func step(_ time: Double, _ draw: (String, Double, Double, Double, Double, Double) -> Void) {
        bits.removeAll { time - $0.born > $0.life || time < $0.born - 5 }
        for b in bits where time >= b.born {
            let t = time - b.born, left = min(1, (b.life - t) / 0.5)
            if b.kind.hasPrefix("bit") {
                let drag = (1 - exp(-1.6 * t)) / 1.6
                draw(b.kind, b.x + b.vx * drag * 1.6 + 0.012 * sin(t * 5 + b.sway), b.y + b.vy * drag * 1.3 + 0.3 * t * t, b.size, b.spin * t, left)
            } else {
                let pop = min(1, t / 0.22), grow = pop * (1 + 0.35 * sin(pop * .pi))
                draw(b.kind, b.x + 0.018 * sin(t * 2.6 + b.sway), b.y + b.vy * t, b.size * grow, b.spin * sin(t * 2 + b.sway), left)
            }
        }
    }
}
