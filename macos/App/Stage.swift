import AVFoundation
import AppKit

/// Can show what a change would look like.
protocol Sampler: AnyObject {
    func sample(_ change: @escaping (inout Dress) -> Void, _ done: @escaping (CGImage) -> Void)
    func peek(mask: Bool, face: Bool)
}

/// Keeps the picture going: takes the newest camera picture thirty times a second, dresses it and hands it on.
final class Stage: Sampler, @unchecked Sendable {
    let layer = AVSampleBufferDisplayLayer(), second = AVSampleBufferDisplayLayer()
    var onPicture: ((CMSampleBuffer, CVPixelBuffer, CMTime) -> Void)?
    var onStats: ((Double, Double, CGSize?) -> Void)?
    var onHand: ((String) -> Void)?

    private let queue = DispatchQueue(label: "eyepatch.stage", qos: .userInteractive)
    private let renderer: Renderer
    private let lock = NSLock()
    private var shot: Shot?, guest: Shot?, lastGuest: Shot?, mainKey = "", dirty = true
    private var timer: DispatchSourceTimer?, compare = false, secondOn = false
    private var delivered = 0.0, times: [Double] = [], cost = 0.0, told = 0.0, inSize: CGSize?

    init() throws {
        renderer = try Renderer()
        for l in [layer, second] { l.videoGravity = .resizeAspect; l.backgroundColor = CGColor.hex(0x0C0708) }
        renderer.onHand = { [weak self] h in self?.onHand?(h) }
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0 / 30, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in autoreleasepool { self?.tick() } }
        t.resume(); timer = t
    }

    func push(_ s: Shot) { lock.withLock { shot = s } }
    func push(guest s: Shot) { lock.withLock { guest = s } }
    private func change(_ body: @escaping (Renderer) -> Void) { queue.async { body(self.renderer); self.dirty = true } }
    func use(_ d: Dress) { change { $0.dress = d } }
    func turnTo(_ d: Dress) { change { $0.change(at: CACurrentMediaTime()); $0.dress = d } }
    func cover(_ on: Bool) { change { $0.covered = on } }
    func say(_ caption: String) { change { $0.captions = caption } }
    func count(down to: Date?) { change { $0.timerEnds = to } }
    func react(_ kind: String) { change { $0.reactions.throwIn(kind, at: CACurrentMediaTime()) } }
    func watch(hands: Bool) { change { $0.watchHands = hands } }
    func card(_ c: (String, String)?) { change { $0.idleCard = c } }
    func forget() { lock.withLock { shot = nil }; change { $0.forget() } }
    func forgetGuest() { lock.withLock { guest = nil }; change { $0.forgetGuest() } }
    func peek(mask: Bool = false, face: Bool = false) { change { $0.peek = (mask, face) } }
    func compare(_ on: Bool) { queue.async { self.compare = on; self.dirty = true } }
    func mirrorTo(second on: Bool) { queue.async { self.secondOn = on; self.dirty = true } }

    private func tick() {
        lock.lock(); let s = shot, g = guest; shot = nil; guest = nil; lock.unlock()
        let now = CACurrentMediaTime()
        guard s != nil || g != nil || dirty || renderer.moving(at: now) || now - delivered > 0.4 else { return }
        dirty = false
        guard let pb = renderer.draw(s, guest: g, at: now) else { return }
        let t = CMClockGetTime(CMClockGetHostTimeClock())
        delivered = now
        if let sample = Self.sample(pb, t, now: false) { onPicture?(sample, pb, t) }
        if let shown = compare ? renderer.compared() : pb, let sample = Self.sample(shown, t, now: true) { Self.show(sample, layer) }
        if secondOn, let sample = Self.sample(pb, t, now: true) { Self.show(sample, second) }
        cost = cost * 0.9 + (CACurrentMediaTime() - now) * 100
        if let s { times.append(now); inSize = CGSize(width: CVPixelBufferGetWidth(s.buffer), height: CVPixelBufferGetHeight(s.buffer)) }
        times.removeAll { now - $0 > 2 }
        if now - told > 0.5 { told = now; onStats?(times.count > 1 ? Double(times.count - 1) / (times.last! - times.first!) : 0, cost, times.isEmpty ? nil : inSize) }
    }

    private static func show(_ s: CMSampleBuffer, _ l: AVSampleBufferDisplayLayer) { let r = l.sampleBufferRenderer; if r.status == .failed { r.flush() }; r.enqueue(s) }

    /// Pictures for the call camera must not say "display now": its input quietly drops them after the first.
    static func sample(_ pb: CVPixelBuffer, _ t: CMTime, now: Bool) -> CMSampleBuffer? {
        var f: CMFormatDescription?, s: CMSampleBuffer?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &f)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Eyepatch.fps), presentationTimeStamp: t, decodeTimeStamp: .invalid)
        guard let f, CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: f, sampleTiming: &timing, sampleBufferOut: &s) == noErr else { return nil }
        if now, let s, let a = CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: true), CFArrayGetCount(a) > 0 {
            CFDictionarySetValue(unsafeBitCast(CFArrayGetValueAtIndex(a, 0), to: CFMutableDictionary.self), Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return s
    }

    /// A small tile of the picture with something changed.
    func sample(_ change: @escaping (inout Dress) -> Void, _ done: @escaping (CGImage) -> Void) {
        queue.async { if let i = self.renderer.sample(change, at: CACurrentMediaTime()) { DispatchQueue.main.async { done(i) } } }
    }
    func still(_ done: @escaping (Data?, CGImage?) -> Void) {
        queue.async {
            let d = self.renderer.last.flatMap { self.renderer.jpeg($0) }
            DispatchQueue.main.async { done(d, d.flatMap { NSBitmapImageRep(data: $0)?.cgImage }) }
        }
    }
}
