import AppKit
import CoreImage
import Metal
import MetalPerformanceShaders
import QuartzCore
import Vision

/// One picture going in.
struct Shot {
    var buffer: CVPixelBuffer
    var turns = 0          // quarter turns clockwise that put it the right way up
    var whole = false      // shown whole instead of filling the frame (screens)
}

/// Draws one finished picture from a camera's picture. Not thread safe: use it from one queue.
final class Renderer {
    let size: CGSize
    var dress = Dress()
    var captions = ""
    var timerEnds: Date?
    var reactions = Reactions()
    var covered = false
    var animateCover = true
    var idleCard: (String, String)?
    var face: Face? { seer.face }
    private(set) var last: CVPixelBuffer?
    private(set) var framed: CVPixelBuffer?
    var onHand: ((String) -> Void)?
    var watchHands = false
    var peek = (mask: false, face: false)          // a tray is showing samples that need these
    var title: (big: String, small: String, alpha: Double)?   // over the picture, in films

    private let device: MTLDevice, queue: MTLCommandQueue, cache: CVMetalTextureCache, ci: CIContext
    private let pFrame, pRoom, pCopy, pDress, pEffect, pQuad: MTLRenderPipelineState
    private let pool: CVPixelBufferPool
    private let mid, fx, roomSmall, blurred, tiny, tinyMid: MTLTexture
    private let blank: MTLTexture
    private var backs: [String: MTLTexture] = [:], backKeys: [String] = []
    private var art: [String: MTLTexture] = [:]
    private let seer = Seer()
    private let touchUp = TouchUp()
    private var mask: MTLTexture?, maskHold: CVMetalTexture?
    private var coverAt = 0.0, coverSpeed = 0.0, lastTime = 0.0
    private var was: CVPixelBuffer?, changedAt = -10.0
    private var zoom = 1.0, pan = CGPoint.zero
    private var guestHold: CVMetalTexture?, guest: MTLTexture?, guestShot: Shot?
    private var camSize = CGSize(width: 16, height: 9), share = CGPoint(x: 1, y: 1)   // how much of the camera the frame shows at zoom 1

    struct Failure: LocalizedError { let errorDescription: String? }
    private static let smallSize = MTLSize(width: 480, height: 270, depth: 1)

    init(size: CGSize = CGSize(width: Int(Eyepatch.width), height: Int(Eyepatch.height))) throws {
        self.size = size
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Failure(errorDescription: "This Mac has no Metal graphics.") }
        self.device = device; self.queue = queue
        var c: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &c)
        cache = c!
        ci = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
        let library = try Self.library(device)
        func state(_ vertex: String, _ fragment: String, blend: Bool = false, _ format: MTLPixelFormat = .bgra8Unorm) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex); d.fragmentFunction = library.makeFunction(name: fragment)
            let a = d.colorAttachments[0]!
            a.pixelFormat = format
            if blend { a.isBlendingEnabled = true; a.sourceRGBBlendFactor = .one; a.sourceAlphaBlendFactor = .one; a.destinationRGBBlendFactor = .oneMinusSourceAlpha; a.destinationAlphaBlendFactor = .oneMinusSourceAlpha }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        pFrame = try state("full", "frame"); pRoom = try state("full", "room", .rgba16Float); pCopy = try state("full", "copy")
        pDress = try state("full", "dress"); pEffect = try state("full", "effect"); pQuad = try state("lay", "sprite", blend: true)
        func texture(_ w: Int, _ h: Int, _ f: MTLPixelFormat = .bgra8Unorm, shared: Bool = false) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead, .shaderWrite]; d.storageMode = shared ? .shared : .private
            return device.makeTexture(descriptor: d)!
        }
        let w = Int(size.width), h = Int(size.height), s = Self.smallSize
        mid = texture(w, h); fx = texture(w, h)
        roomSmall = texture(s.width, s.height, .rgba16Float); blurred = texture(s.width, s.height, .rgba16Float)
        tiny = texture(192, 108, shared: true); tinyMid = texture(576, 324)
        blank = Self.paint(device, 2, 2) { $0.setFillColor(CGColor(gray: 0, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 2, height: 2)) }
        pool = Self.pool(size)!
    }

    private static var made: MTLLibrary?
    private static let making = NSLock()
    private static func library(_ device: MTLDevice) throws -> MTLLibrary {
        making.lock(); defer { making.unlock() }
        if let made { return made }
        let source = try ["effect", "studio"].map { name -> String in
            guard let url = Bundle.main.url(forResource: name + ".metal", withExtension: "txt") else { throw Failure(errorDescription: "The shaders are missing from the app.") }
            return try String(contentsOf: url, encoding: .utf8)
        }
        let l = try device.makeLibrary(source: "#include <metal_stdlib>\nusing namespace metal;\n" + source.joined(separator: "\n"), options: nil)
        made = l
        return l
    }

    /// Opens the next scene over the picture that was there.
    func change(at time: Double) { was = last; changedAt = time }

    // MARK: - One picture

    /// `camera` is nil when nothing new came in: the last picture is drawn again with whatever moves on top of it.
    func draw(_ camera: Shot?, guest newGuest: Shot? = nil, at time: Double) -> CVPixelBuffer? {
        let dt = min(0.1, max(0, time - lastTime)); lastTime = time
        moveCover(dt)
        guard let out = Self.take(pool), let outT = texture(out) else { return nil }
        guard let cmd = queue.makeCommandBuffer() else { return nil }
        if covered && coverAt > 0.98 {   // behind the patch nothing of the room is even looked at
            framed = nil
            pass(cmd, outT.0) { e in cover(e) }
        } else if let card = idleCard, camera == nil, framed == nil {
            pass(cmd, outT.0) { e in idle(e, card) }
        } else {
            if let camera { take(camera, time) }
            if let newGuest { self.guestShot = newGuest; if let t = texture(newGuest.buffer) { guest = t.0; guestHold = t.1 } }
            guard let framed, let pic = texture(framed) else { return nil }
            compose(cmd, pic.0, outT.0, time)
        }
        cmd.commit(); cmd.waitUntilCompleted()
        if time - changedAt > 0.7 { was = nil }
        last = out
        return out
    }

    /// Forgets the camera's picture, so an unplugged camera doesn't leave a frozen face behind.
    func forget() { framed = nil; mask = nil; guest = nil; guestShot = nil; seer.forget() }
    func forgetGuest() { guest = nil; guestShot = nil }

    /// True while something on top of the picture moves by itself.
    func moving(at time: Double) -> Bool {
        dress.moves || time - changedAt < 0.7 || (covered ? coverAt < 0.999 : coverAt > 0.001) || !reactions.isEmpty || timerEnds != nil || dress.clock || !captions.isEmpty
    }

    private func take(_ shot: Shot, _ time: Double) {
        guard let cam = texture(shot.buffer), let pb = Self.take(pool), let target = texture(pb), let cmd = queue.makeCommandBuffer() else { return }
        let side = (dress.turn + shot.turns) % 2 == 1
        camSize = side ? CGSize(width: cam.0.height, height: cam.0.width) : CGSize(width: cam.0.width, height: cam.0.height)
        let rc = camSize.width / camSize.height, ro = size.width / size.height
        share = (side || shot.whole) == (rc < ro) ? CGPoint(x: ro / rc, y: 1) : CGPoint(x: 1, y: rc / ro)   // the same sum as in the shader
        aim()
        var g = Framing(cam: SIMD2(Float(cam.0.width), Float(cam.0.height)), out: SIMD2(Float(size.width), Float(size.height)),
                        pan: SIMD2(Float(pan.x), Float(pan.y)), zoom: Float(zoom), turn: Float((dress.turn + shot.turns) % 4), flip: dress.mirror ? 1 : 0, whole: shot.whole ? 1 : 0)
        pass(cmd, target.0) { e in
            e.setRenderPipelineState(pFrame); e.setFragmentTexture(cam.0, index: 0)
            e.setFragmentBytes(&g, length: MemoryLayout<Framing>.stride, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        cmd.commit(); cmd.waitUntilCompleted()
        let wantsMask = dress.needsMask || peek.mask
        seer.look(pb, mask: wantsMask, face: dress.needsFace || peek.face, landmarks: dress.prop != "none" || peek.face, hands: watchHands && !covered, map: { [zoom, pan, dress, share] p in
            CGPoint(x: (dress.mirror ? 0.5 - p.x : p.x - 0.5) * share.x / zoom + pan.x, y: (p.y - 0.5) * share.y / zoom + pan.y) })
        if let hand = seer.hand { onHand?(hand) }
        if wantsMask, let m = seer.mask, let t = texture(m, .r8Unorm) { mask = t.0; maskHold = t.1 } else if !wantsMask { mask = nil }
        framed = touchUp.apply(pb, dress, seer.face?.box, ci) { Self.take(self.pool) }
    }

    /// Where the frame looks: by hand, or after the face.
    private func aim() {
        var z = dress.zoom, p = CGPoint(x: dress.panX, y: dress.panY)
        if dress.follow {
            if let f = seer.spot {   // in the camera's own frame, middle = 0
                z = min(3.2, max(1, (0.24 + 0.24 * dress.tight) / max(f.height, 0.02)))
                p = CGPoint(x: f.midX, y: f.midY - 0.07 / z)
            } else { z = 1; p = .zero }
            let k = 0.08
            z = zoom + (z - zoom) * k; p = CGPoint(x: pan.x + (p.x - pan.x) * k, y: pan.y + (p.y - pan.y) * k)
        }
        let mx = max(0, 0.5 - 0.5 * share.x / z), my = max(0, 0.5 - 0.5 * share.y / z)
        zoom = z; pan = CGPoint(x: min(mx, max(-mx, p.x)), y: min(my, max(-my, p.y)))
    }

    private func compose(_ cmd: MTLCommandBuffer, _ pic: MTLTexture, _ out: MTLTexture, _ time: Double) {
        let d = dress, behind = d.layout == .behind && d.guest != nil && guest != nil
        var back: MTLTexture?
        var u = uniforms(d, &back)
        if behind { u.mode = mask == nil ? 0 : 2; back = guest; u.backSize = SIMD2(Float(guest!.width), Float(guest!.height)); u.drift = .zero }
        prepare(cmd, pic, d, Int(u.mode))
        pass(cmd, mid) { e in
            dressed(e, pic, back, &u)
            if d.prop != "none", let f = seer.face { prop(e, d.prop, f) }
        }
        var top = mid
        if d.effect != "none" || d.air != "none" {
            pass(cmd, fx) { e in effected(e, mid, d, SIMD2(Float(size.width), Float(size.height)), time) }
            top = fx
        }
        pass(cmd, out) { e in
            if d.guest != nil, d.layout == .side, let guest {
                e.setRenderPipelineState(pQuad)
                halves(e, d.swap ? guest : top, d.swap ? top : guest)
            } else {
                e.setRenderPipelineState(pCopy); e.setFragmentTexture(top, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.setRenderPipelineState(pQuad)
                if d.guest != nil, !behind, d.layout != .behind, let guest { inset(e, guest, d) }
            }
            overlays(e, d, time)
            if let was, time - changedAt < 0.7, let old = texture(was) {
                let t = (time - changedAt) / 0.7, ease = 1 - pow(1 - t, 3)
                var q = whole(); q.kind = 1; q.round = Float(ease * hypot(size.width, size.height) / 2)
                quad(e, old.0, &q)
            }
            if coverAt > 0.001 { cover(e) }
        }
    }

    // MARK: - Passes

    private struct Framing { var cam, out, pan: SIMD2<Float>; var zoom, turn, flip, whole: Float }
    private struct Uniforms { var colour, line, rim: SIMD4<Float>; var backSize, drift: SIMD2<Float>; var light, contrast, warmth, sat, vignette, edge, rimSide, ratio: Float; var mode: Int32 }
    private struct FX { var size: SIMD2<Float>; var time, k: Float; var fx, air, place: Int32 }
    struct Quad {
        var centre, half, canvas: SIMD2<Float>
        var crop = SIMD4<Float>(0, 0, 1, 1), border = SIMD4<Float>(0, 0, 0, 0)
        var angle: Float = 0, alpha: Float = 1, round: Float = 0, width: Float = 0, grow: Float = 0
        var kind: Int32 = 0
    }

    private func pass(_ cmd: MTLCommandBuffer, _ target: MTLTexture, _ body: (MTLRenderCommandEncoder) -> Void) {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = target; d.colorAttachments[0].loadAction = .dontCare; d.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: d) else { return }
        body(e); e.endEncoding()
    }

    private func uniforms(_ d: Dress, _ back: inout MTLTexture?) -> Uniforms {
        let l = Catalog.looks.first { $0.id == d.look } ?? Catalog.looks[0]
        var mode = 0
        if mask != nil {
            switch d.back {
            case .none: mode = 0
            case .blur: mode = 1
            case .colour: mode = 3
            case .grey: mode = 4
            case .picture: if let t = picture(d.picture) { back = t; mode = 2 }
            }
        }
        var line = Catalog.paint(d.outline) ?? .zero, rim = Catalog.paint(d.rim) ?? .zero
        if mask == nil { line = .zero; rim = .zero }
        if rim.w > 0 { rim.w = Float(d.rimStrength) }
        var drift = SIMD2<Float>.zero
        if d.drift, mode == 2, let f = seer.face { drift = SIMD2(Float(f.box.midX - 0.5) * 0.07, Float(f.box.midY - 0.55) * 0.05) + SIMD2(0.0001, 0) }
        return Uniforms(colour: Catalog.rgb(d.fill), line: line, rim: rim, backSize: back.map { SIMD2(Float($0.width), Float($0.height)) } ?? SIMD2(16, 9), drift: drift,
                        light: Float(l.light + d.light), contrast: Float(l.contrast + d.contrast), warmth: Float(l.warmth + d.warmth), sat: Float(l.colour + d.colour),
                        vignette: Float(d.vignette), edge: Float(0.06 + d.edge * 0.4), rimSide: Float(d.rimSide), ratio: Float(size.width / size.height), mode: Int32(mode))
    }

    /// The blurred room, and the person's shape grown and softened, at a quarter size.
    private func prepare(_ cmd: MTLCommandBuffer, _ pic: MTLTexture, _ d: Dress, _ mode: Int) {
        guard let mask else { return }
        if mode == 1 {
            pass(cmd, roomSmall) { e in
                e.setRenderPipelineState(pRoom); e.setFragmentTexture(pic, index: 0); e.setFragmentTexture(mask, index: 1); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            MPSImageGaussianBlur(device: device, sigma: Float(1.5 + d.blur * 13)).encode(commandBuffer: cmd, sourceTexture: roomSmall, destinationTexture: blurred)
        }
        if d.outline != "none" || d.rim != "none" { shape(cmd, mask, d) }
    }

    private var grown: MTLTexture?, soft: MTLTexture?
    private func shape(_ cmd: MTLCommandBuffer, _ mask: MTLTexture, _ d: Dress) {
        func make(_ t: inout MTLTexture?) {
            if t?.width == mask.width, t?.height == mask.height { return }
            let k = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: mask.width, height: mask.height, mipmapped: false)
            k.usage = [.shaderRead, .shaderWrite]; k.storageMode = .private
            t = device.makeTexture(descriptor: k)
        }
        make(&grown); make(&soft)
        guard let grown, let soft, let joined = shapes(mask.width, mask.height) else { return }
        let unit = Double(mask.width) / 1920
        let kernel = max(3, Int((8 + d.outlineWidth * 60) * unit)) | 1
        MPSImageAreaMax(device: device, kernelWidth: kernel, kernelHeight: kernel).encode(commandBuffer: cmd, sourceTexture: mask, destinationTexture: soft)
        MPSImageGaussianBlur(device: device, sigma: Float(max(0.8, 5 * unit))).encode(commandBuffer: cmd, sourceTexture: soft, destinationTexture: grown)
        MPSImageGaussianBlur(device: device, sigma: Float(20 * unit)).encode(commandBuffer: cmd, sourceTexture: mask, destinationTexture: joined)
    }
    private var softWide: MTLTexture?
    private func shapes(_ w: Int, _ h: Int) -> MTLTexture? {
        if softWide?.width == w { return softWide }
        let k = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false)
        k.usage = [.shaderRead, .shaderWrite]; k.storageMode = .private
        softWide = device.makeTexture(descriptor: k)
        return softWide
    }

    private func dressed(_ e: MTLRenderCommandEncoder, _ pic: MTLTexture, _ back: MTLTexture?, _ u: inout Uniforms) {
        e.setRenderPipelineState(pDress)
        e.setFragmentTexture(pic, index: 0); e.setFragmentTexture(mask ?? blank, index: 1); e.setFragmentTexture(blurred, index: 2)
        e.setFragmentTexture(back ?? blank, index: 3); e.setFragmentTexture(grown ?? blank, index: 4); e.setFragmentTexture(softWide ?? blank, index: 5)
        e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    private func effected(_ e: MTLRenderCommandEncoder, _ src: MTLTexture, _ d: Dress, _ canvas: SIMD2<Float>, _ time: Double) {
        var f = FX(size: canvas, time: Float(time.truncatingRemainder(dividingBy: 3600)), k: Float(d.strength), fx: Int32(Catalog.numbers[d.effect] ?? 0),
                   air: Int32(Catalog.air.firstIndex { $0.id == d.air } ?? 0), place: mask == nil ? 0 : d.on == .me ? 1 : d.on == .room ? 2 : 0)
        e.setRenderPipelineState(pEffect); e.setFragmentTexture(src, index: 0); e.setFragmentTexture(mask ?? blank, index: 1)
        e.setFragmentBytes(&f, length: MemoryLayout<FX>.stride, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    // MARK: - On top

    private func whole() -> Quad { let c = SIMD2(Float(size.width), Float(size.height)); return Quad(centre: c / 2, half: c / 2, canvas: c) }
    private func quad(_ e: MTLRenderCommandEncoder, _ t: MTLTexture, _ q: inout Quad) {
        e.setVertexBytes(&q, length: MemoryLayout<Quad>.stride, index: 0); e.setFragmentBytes(&q, length: MemoryLayout<Quad>.stride, index: 0)
        e.setFragmentTexture(t, index: 0); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
    private func place(_ e: MTLRenderCommandEncoder, _ t: MTLTexture, _ centre: CGPoint, _ w: Double, _ h: Double, angle: Double = 0, alpha: Double = 1) {
        var q = Quad(centre: SIMD2(Float(centre.x), Float(centre.y)), half: SIMD2(Float(w / 2), Float(h / 2)), canvas: SIMD2(Float(size.width), Float(size.height)))
        q.angle = Float(angle); q.alpha = Float(alpha)
        quad(e, t, &q)
    }

    /// The part of a picture that fills a shape of this ratio.
    private static func fill(_ t: MTLTexture, _ ratio: Double) -> SIMD4<Float> {
        let r = Double(t.width) / Double(t.height)
        if r > ratio { let w = ratio / r; return SIMD4(Float(0.5 - w / 2), 0, Float(0.5 + w / 2), 1) }
        let h = r / ratio; return SIMD4(0, Float(0.5 - h / 2), 1, Float(0.5 + h / 2))
    }

    private func inset(_ e: MTLRenderCommandEncoder, _ t: MTLTexture, _ d: Dress) {
        let u = min(size.width, size.height) / 1080, wide = size.width * d.guestSize, round = d.layout == .round
        let w = round ? wide * 0.72 : wide, h = round ? w : w * 9 / 16, gap = 48 * u
        let x = d.guestCorner % 2 == 0 ? gap + w / 2 : size.width - gap - w / 2, y = d.guestCorner < 2 ? gap + h / 2 : size.height - gap - h / 2
        var q = Quad(centre: SIMD2(Float(x), Float(y)), half: SIMD2(Float(w / 2), Float(h / 2)), canvas: SIMD2(Float(size.width), Float(size.height)))
        q.crop = Self.fill(t, w / h); q.kind = 2; q.round = Float(round ? w / 2 : 26 * u); q.width = Float(7 * u); q.border = Catalog.rgb("#F7EDDD")
        quad(e, t, &q)
    }

    private func halves(_ e: MTLRenderCommandEncoder, _ a: MTLTexture, _ b: MTLTexture) {
        let w = size.width, h = size.height, gap = 6.0 * h / 1080
        var under = whole(); under.kind = 2; quad(e, blank, &under)
        for (t, x) in [(a, w / 4 - gap / 2), (b, w * 3 / 4 + gap / 2)] {
            var q = Quad(centre: SIMD2(Float(x), Float(h / 2)), half: SIMD2(Float(w / 4 - gap / 2), Float(h / 2)), canvas: SIMD2(Float(w), Float(h)))
            q.crop = Self.fill(t, (w / 2 - gap) / h); q.kind = 2
            quad(e, t, &q)
        }
    }

    private func prop(_ e: MTLRenderCommandEncoder, _ id: String, _ f: Face) {
        guard let p = Props.all[id] else { return }
        let t = drawn("prop:" + id) { Self.paint(device, 1024, 1024, Props.draw(id)) }
        let left = CGPoint(x: f.left.x * size.width, y: (1 - f.left.y) * size.height), right = CGPoint(x: f.right.x * size.width, y: (1 - f.right.y) * size.height)
        let d = max(20, hypot(right.x - left.x, right.y - left.y)), a = atan2(right.y - left.y, right.x - left.x)
        let m = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
        e.setRenderPipelineState(pQuad)
        let side = p.size * d, dx = p.dx * d, dy = p.dy * d
        place(e, t, CGPoint(x: m.x + cos(a) * dx - sin(a) * dy, y: m.y + sin(a) * dx + cos(a) * dy), side, side, angle: a)
    }

    private func overlays(_ e: MTLRenderCommandEncoder, _ d: Dress, _ time: Double) {
        let w = size.width, h = size.height, u = min(w, h) / 1080
        func text(_ key: String, _ make: () -> CGImage?, _ at: (Double, Double) -> CGPoint, alpha: Double = 1) {
            guard let t = drawn(key, limit: 24, { make().flatMap { Self.texture(device, $0) } ?? blank }) as MTLTexture?, t !== blank else { return }
            let tw = Double(t.width) * u / 2, th = Double(t.height) * u / 2   // drawn at twice the size
            place(e, t, at(tw, th), tw, th, alpha: alpha)
        }
        let name = d.name.trimmingCharacters(in: .whitespaces)
        if d.tag != "none", !name.isEmpty {
            text("tag:\(d.tag)|\(name)|\(d.line)", { Cards.tag(d.tag, name, d.line) }, { tw, th in
                d.tag == "strap" ? CGPoint(x: tw / 2, y: h - 96 * u - th / 2) : CGPoint(x: 56 * u + tw / 2, y: h - 56 * u - th / 2) })
        }
        if let ends = timerEnds {
            let s = max(0, Int(ends.timeIntervalSinceNow.rounded(.up))), t = String(format: "%d:%02d", s / 60, s % 60)
            text("clock:\(t):\(s <= 10)", { Cards.clock(t, hot: s <= 10) }, { tw, th in CGPoint(x: w - 48 * u - tw / 2, y: 48 * u + th / 2) })
        } else if d.clock {
            let t = Cards.time.string(from: Date())
            text("clock:\(t)", { Cards.clock(t, hot: false) }, { tw, th in CGPoint(x: w - 48 * u - tw / 2, y: 48 * u + th / 2) })
        }
        if !captions.isEmpty { text("cap:" + captions, { Cards.caption(captions, wide: min(1300, w * 0.84 / u) * 2) }, { _, th in CGPoint(x: w / 2, y: h - 70 * u - th / 2) }) }
        if let t = title, t.alpha > 0, !t.big.isEmpty || !t.small.isEmpty {
            text("title:\(t.big)|\(t.small)", { Cards.title(t.big, t.small, wide: w * 0.86 / u * 2) }, { tw, th in CGPoint(x: w / 2, y: h * 0.72 + (1 - t.alpha) * 40 * u) }, alpha: t.alpha)
        }
        reactions.step(time) { kind, x, y, s, angle, alpha in
            let t = drawn("emoji:" + kind) { Self.paint(device, 320, 320, Cards.sticker(kind)) }
            place(e, t, CGPoint(x: x * w, y: y * h), s * h, s * h, angle: angle, alpha: alpha)
        }
    }

    private func cover(_ e: MTLRenderCommandEncoder) {
        guard let t = picture("patch") else { return }
        e.setRenderPipelineState(pQuad)
        var q = whole()
        q.half *= 1.14; q.kind = 2
        q.centre.y += Float((coverAt - 1) * size.height * 1.3)
        q.angle = Float((1 - coverAt) * -0.09)
        quad(e, t, &q)
    }

    private func moveCover(_ dt: Double) {
        guard animateCover else { coverAt = covered ? 1 : 0; return }
        if covered {
            coverSpeed += ((1 - coverAt) * 210 - coverSpeed * 19) * dt; coverAt += coverSpeed * dt
            if abs(1 - coverAt) < 0.002, abs(coverSpeed) < 0.02 { coverAt = 1 }
        } else { coverSpeed = 0; coverAt = coverAt < 0.002 ? 0 : coverAt - dt * (2.6 + (1 - coverAt) * 3) }
        coverAt = max(0, coverAt)
    }

    private func idle(_ e: MTLRenderCommandEncoder, _ card: (String, String)) {
        e.setRenderPipelineState(pQuad)
        let t = drawn("idle:\(card.0)|\(card.1)", limit: 8) { Cards.idle(card.0, card.1, size).flatMap { Self.texture(device, $0) } ?? blank }
        var q = whole(); quad(e, t, &q)
    }

    // MARK: - Other pictures

    /// Before on the left, after on the right; only for your own eyes.
    func compared() -> CVPixelBuffer? {
        guard let last, let framed, let a = texture(last), let b = texture(framed), let out = Self.take(pool), let o = texture(out), let cmd = queue.makeCommandBuffer() else { return last }
        pass(cmd, o.0) { e in
            e.setRenderPipelineState(pCopy); e.setFragmentTexture(a.0, index: 0); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.setRenderPipelineState(pQuad)
            let c = SIMD2(Float(size.width), Float(size.height))
            var q = Quad(centre: SIMD2(c.x / 4, c.y / 2), half: SIMD2(c.x / 4, c.y / 2), canvas: c); q.crop = SIMD4(0, 0, 0.5, 1); q.kind = 2
            quad(e, b.0, &q)
            let t = drawn("line") { Self.paint(device, 2, 2) { $0.setFillColor(CGColor(srgbRed: 0.969, green: 0.929, blue: 0.867, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 2, height: 2)) } }
            var l = Quad(centre: c / 2, half: SIMD2(2.5, c.y / 2), canvas: c); quad(e, t, &l)
        }
        cmd.commit(); cmd.waitUntilCompleted()
        return out
    }

    /// The picture as it is now with something changed, on a small tile.
    func sample(_ change: (inout Dress) -> Void, at time: Double) -> CGImage? {
        guard let framed, let pic = texture(framed), let cmd = queue.makeCommandBuffer() else { return nil }
        var d = dress; d.back = .none; d.outline = "none"; d.rim = "none"; d.on = .all; change(&d)
        var back: MTLTexture?
        var u = uniforms(d, &back)
        prepare(cmd, pic.0, d, Int(u.mode))
        pass(cmd, tinyMid) { e in
            dressed(e, pic.0, back, &u)
            if d.prop != "none", let f = seer.face { prop(e, d.prop, f) }
        }
        pass(cmd, tiny) { e in effected(e, tinyMid, d, SIMD2(576, 324), time) }
        cmd.commit(); cmd.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: 192 * 108 * 4)
        tiny.getBytes(&bytes, bytesPerRow: 192 * 4, from: MTLRegionMake2D(0, 0, 192, 108), mipmapLevel: 0)
        guard let p = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: 192, height: 108, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 192 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    func jpeg(_ pb: CVPixelBuffer, _ quality: Double = 0.93) -> Data? {
        ci.jpegRepresentation(of: CIImage(cvPixelBuffer: pb), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                              options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality])
    }

    // MARK: - Textures

    private func picture(_ id: String) -> MTLTexture? {
        if let t = backs[id] { return t }
        guard let ns = NSImage(contentsOf: Catalog.url(id)), let image = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let k = min(1, 2560 / Double(max(image.width, image.height)))
        let t = Self.paint(device, Int(Double(image.width) * k), Int(Double(image.height) * k)) { g in
            g.interpolationQuality = .high; g.draw(image, in: CGRect(x: 0, y: 0, width: g.width, height: g.height)) }
        backs[id] = t; backKeys.append(id)
        if backKeys.count > 6 { let old = backKeys.first { $0 != "patch" && $0 != id }!; backs[old] = nil; backKeys.removeAll { $0 == old } }
        return t
    }

    private var artKeys: [String] = []
    private func drawn(_ key: String, limit: Int = 40, _ make: () -> MTLTexture) -> MTLTexture {
        if let t = art[key] { return t }
        let t = make()
        art[key] = t; artKeys.append(key)
        if artKeys.count > limit * 2 { for k in artKeys.prefix(limit) { art[k] = nil }; artKeys.removeFirst(limit) }
        return t
    }

    static func paint(_ device: MTLDevice, _ w: Int, _ h: Int, _ body: (CGContext) -> Void) -> MTLTexture {
        let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        body(g)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        let t = device.makeTexture(descriptor: d)!
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: g.data!, bytesPerRow: w * 4)
        return t
    }
    private static func texture(_ device: MTLDevice, _ image: CGImage) -> MTLTexture { paint(device, image.width, image.height) { $0.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)) } }

    private func texture(_ pb: CVPixelBuffer, _ format: MTLPixelFormat = .bgra8Unorm) -> (MTLTexture, CVMetalTexture)? {
        var t: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, pb, nil, format, CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), 0, &t)
        guard let t, let m = CVMetalTextureGetTexture(t) else { return nil }
        return (m, t)
    }

    static func pool(_ size: CGSize) -> CVPixelBufferPool? {
        let a: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: Int(size.width), kCVPixelBufferHeightKey: Int(size.height),
                                  kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary, kCVPixelBufferMetalCompatibilityKey: true]
        var p: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 6] as CFDictionary, a as CFDictionary, &p)
        return p
    }
    static func take(_ pool: CVPixelBufferPool) -> CVPixelBuffer? { var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b); return b }
}
