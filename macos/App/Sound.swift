import AVFoundation
import CoreAudio
import Speech

private func fault(_ s: String) -> NSError { NSError(domain: "Eyepatch", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }
let soundRate = 48_000.0

/// Anything that gives sound: a hub's microphone or one on this Mac. Always 48 kHz, one channel.
class Ear: NSObject {
    var onSound: (([Float]) -> Void)?
    var onHealth: ((Health) -> Void)?
    private(set) var health = Health.off
    func start() {}
    func stop() { say(.off) }
    func say(_ h: Health) { if h != health { health = h; onHealth?(h) } }
    static func make(_ key: String, hubs: [HubLink]) -> Ear? {
        if key.hasPrefix("mac:") { return MacEar(String(key.dropFirst(4))) }
        guard let (link, id) = HubLink.find(key, hubs) else { return nil }
        return HubEar(link, id)
    }
}

final class HubEar: Ear, URLSessionDataDelegate {
    private let link: HubLink, ident: String
    private let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 1; q.qualityOfService = .userInteractive; return q }()
    private lazy var session = URLSession(configuration: { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 8; return c }(), delegate: self, delegateQueue: queue)
    private var task: URLSessionDataTask?, carry = Data(), wanted = false, last = Date.distantPast
    init(_ link: HubLink, _ id: String) { self.link = link; ident = id }
    override func start() { queue.addOperation { guard !self.wanted else { return }; self.wanted = true; self.connect(); self.watch() } }
    override func stop() { queue.addOperation { self.wanted = false; self.task?.cancel(); self.task = nil; self.session.invalidateAndCancel() }; super.stop() }
    private func connect() {
        guard wanted else { return }
        task?.cancel(); carry.removeAll(); last = Date(); say(.starting)
        let t = session.dataTask(with: link.request(link.info.legacy ? "audio" : "api/v1/ears/\(ident)/stream.pcm?clean=off"))
        task = t; t.resume()
    }
    private func watch() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in self?.queue.addOperation {
            guard let self, self.wanted else { return }
            if self.task == nil || Date().timeIntervalSince(self.last) > 5 { self.connect() }
            self.watch()
        } }
    }
    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive r: URLResponse, completionHandler done: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard t === task else { return done(.cancel) }
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 { say(.trouble(code == 404 ? "This microphone is no longer there." : "The microphone can't start right now.")); return done(.cancel) }
        done(.allow)
    }
    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
        guard t === task else { return }
        task = nil
        if let e = e as NSError?, e.code != NSURLErrorCancelled { say(.trouble("The hub doesn't answer.")) }
    }
    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) {
        guard t === task else { return }
        carry.append(d)
        let n = carry.count / 2
        guard n > 0 else { return }
        var out = [Float](repeating: 0, count: n)
        carry.withUnsafeBytes { let p = $0.bindMemory(to: Int16.self); for i in 0..<n { out[i] = Float(Int16(littleEndian: p[i])) / 32768 } }
        carry = Data(carry.dropFirst(n * 2)); last = Date()
        say(.live); onSound?(out)
    }
}

final class MacEar: Ear, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let uid: String, queue = DispatchQueue(label: "eyepatch.mac-ear", qos: .userInteractive)
    private var session: AVCaptureSession?
    init(_ uid: String) { self.uid = uid }
    static func all() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices.filter { !$0.uniqueID.hasPrefix("Eyepatch_") }
    }
    override func start() {
        say(.starting)
        AVCaptureDevice.requestAccess(for: .audio) { ok in self.queue.async {
            guard ok else { return self.say(.trouble("Allow the microphone for Eyepatch in System Settings, Privacy & Security.")) }
            guard let d = AVCaptureDevice(uniqueID: self.uid), let i = try? AVCaptureDeviceInput(device: d) else { return self.say(.trouble("This microphone isn't connected.")) }
            let s = AVCaptureSession(), o = AVCaptureAudioDataOutput()
            o.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: soundRate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false]
            o.setSampleBufferDelegate(self, queue: self.queue)
            guard s.canAddInput(i), s.canAddOutput(o) else { return self.say(.trouble("Another app is holding this microphone.")) }
            s.addInput(i); s.addOutput(o); s.startRunning(); self.session = s
        } }
    }
    override func stop() { queue.async { self.session?.stopRunning(); self.session = nil }; super.stop() }
    func captureOutput(_ o: AVCaptureOutput, didOutput b: CMSampleBuffer, from c: AVCaptureConnection) {
        guard let block = CMSampleBufferGetDataBuffer(b) else { return }
        let n = CMBlockBufferGetDataLength(block) / 4
        guard n > 0 else { return }
        var out = [Float](repeating: 0, count: n)
        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * 4, destination: &out)
        say(.live); onSound?(out)
    }
}

/// The voice on its way out: noise filter, gate, tone, evening out, a character if you like, and a limiter at the end.
final class VoiceBox: @unchecked Sendable {
    private var set = Voice(), wanted = Voice()
    private let lock = NSLock()
    private var denoiser: OpaquePointer? = rnnoise_create(nil)
    private var pending: [Float] = [], ready: [Float] = []
    private var engine: AVAudioEngine?, eq: AVAudioUnitEQ?, press: AVAudioUnitEffect?, out: AVAudioPCMBuffer?, feed = Feed()
    private var gateLevel: Float = 0, open: Float = 1, phase = 0.0, tail: [Float] = []
    private var pads: [(sound: [Float], at: Int)] = []
    private(set) var quietBy: Float = 0     // how much the noise filter takes away, in dB

    private final class Feed { var samples: [Float] = [] }
    deinit { if let denoiser { rnnoise_destroy(denoiser) } }

    func use(_ v: Voice) { lock.withLock { wanted = v } }
    func play(_ sound: [Float]) { lock.withLock { pads.append((sound, 0)); if pads.count > 6 { pads.removeFirst() } } }

    func process(_ input: [Float]) -> [Float] {
        let v = lock.withLock { wanted }
        if v.character != set.character || (v.filter == .isolation) != (set.filter == .isolation) || engine == nil { set = v; build() } else if v != set { set = v; tune() }
        var x = v.filter == .rnnoise ? denoise(input) : input
        gate(&x, Float(v.gate))
        x = chain(x)
        if v.character == "robot" { for i in x.indices { phase += 2 * .pi * 52 / soundRate; x[i] = x[i] * Float(0.35 + 0.95 * sin(phase)) } ; phase = phase.truncatingRemainder(dividingBy: 2 * .pi) }
        let g = Float(v.volume)
        mix(&x, g)
        return delayed(x, Int(v.delay * soundRate / 1000))
    }

    private func denoise(_ input: [Float]) -> [Float] {
        pending += input
        var before: Float = 1e-9, after: Float = 1e-9
        var a = [Float](repeating: 0, count: 480), b = a
        while pending.count >= 480 {
            for i in 0..<480 { a[i] = pending[i] * 32768; before += pending[i] * pending[i] }
            pending.removeFirst(480)
            _ = rnnoise_process_frame(denoiser, &b, a)
            for s in b { let y = s / 32768; ready.append(y); after += y * y }
        }
        if after > 1e-8 || before > 1e-8 { quietBy += (min(40, max(0, 10 * log10(before / after))) - quietBy) * 0.1 }
        let n = min(input.count, ready.count)
        defer { ready.removeFirst(n) }
        return [Float](repeating: 0, count: input.count - n) + ready.prefix(n)
    }

    private func gate(_ x: inout [Float], _ amount: Float) {
        guard amount > 0 else { open = 1; return }
        let threshold = pow(10, (-62 + amount * 32) / 20) as Float
        for i in x.indices {
            gateLevel = max(abs(x[i]), gateLevel * 0.9996)
            open += ((gateLevel > threshold ? 1 : 0.03) - open) * (gateLevel > threshold ? 0.02 : 0.0006)
            x[i] *= open
        }
    }

    private static func effect(_ type: OSType, _ sub: OSType) -> AVAudioUnitEffect {
        AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: type, componentSubType: sub, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
    }
    private func build() {
        let e = AVAudioEngine(), f = AVAudioFormat(standardFormatWithSampleRate: soundRate, channels: 1)!
        do { try e.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 1024) } catch { engine = nil; return }
        let feed = Feed(); self.feed = feed
        var nodes: [AVAudioNode] = [AVAudioSourceNode(format: f) { _, _, frames, list in
            let p = UnsafeMutableAudioBufferListPointer(list)[0].mData!.assumingMemoryBound(to: Float.self), n = min(Int(frames), feed.samples.count)
            for i in 0..<n { p[i] = feed.samples[i] }
            for i in n..<max(n, Int(frames)) { p[i] = 0 }
            feed.samples.removeFirst(n)
            return noErr
        }]
        if set.filter == .isolation {   // Apple's own model, on this Mac
            let u = Self.effect(kAudioUnitType_Effect, kAudioUnitSubType_AUSoundIsolation)
            AudioUnitSetParameter(u.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0)
            AudioUnitSetParameter(u.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), kAudioUnitScope_Global, 0, Float(kAUSoundIsolationSoundType_Voice), 0)
            nodes.append(u)
        }
        let q = AVAudioUnitEQ(numberOfBands: 4), c = Self.effect(kAudioUnitType_Effect, kAudioUnitSubType_DynamicsProcessor)
        eq = q; press = c
        nodes += [q, c]
        func pitch(_ cents: Float) { let p = AVAudioUnitTimePitch(); p.pitch = cents; p.overlap = 12; nodes.append(p); feed.samples = [Float](repeating: 0, count: 4096) }
        func dirt(_ p: AVAudioUnitDistortionPreset, _ wet: Float, _ gain: Float) { let d = AVAudioUnitDistortion(); d.loadFactoryPreset(p); d.wetDryMix = wet; d.preGain = gain; nodes.append(d) }
        switch set.character {
        case "deep": pitch(-520)
        case "tiny": pitch(720)
        case "robot": pitch(-140)
        case "alien": pitch(330); dirt(.speechAlienChatter, 32, -6)
        case "radio": dirt(.speechRadioTower, 34, -4)
        case "cave": let r = AVAudioUnitReverb(); r.loadFactoryPreset(.cathedral); r.wetDryMix = 42; nodes.append(r)
        default: break
        }
        nodes.append(Self.effect(kAudioUnitType_Effect, kAudioUnitSubType_PeakLimiter))
        nodes.forEach(e.attach)
        for (a, b) in zip(nodes, nodes.dropFirst()) { e.connect(a, to: b, format: f) }
        e.connect(nodes.last!, to: e.mainMixerNode, format: f)
        tune()
        do { try e.start(); engine = e; out = AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: 1024) } catch { engine = nil }
    }

    private func tune() {
        func band(_ i: Int, _ t: AVAudioUnitEQFilterType, _ f: Float, _ g: Float = 0, _ w: Float = 1) { guard let b = eq?.bands[i] else { return }; b.filterType = t; b.frequency = f; b.gain = g; b.bandwidth = w; b.bypass = false }
        let tone = set.character == "radio" ? "phone" : set.tone
        eq?.bands.forEach { $0.bypass = true }
        switch tone {
        case "warm": band(0, .highPass, 70); band(1, .lowShelf, 200, 4); band(2, .parametric, 3000, -1, 1.2); band(3, .highShelf, 7500, -2.5)
        case "clear": band(0, .highPass, 95); band(1, .parametric, 280, -3, 1.2); band(2, .parametric, 3400, 4, 1.4); band(3, .highShelf, 9500, 3.5)
        case "deep": band(0, .highPass, 45); band(1, .lowShelf, 140, 6.5); band(2, .parametric, 420, -2, 1); band(3, .parametric, 2600, 2, 1.2)
        case "phone": band(0, .highPass, 380); band(1, .lowPass, 3100); band(2, .parametric, 1500, 5, 1.4)
        default: band(0, .highPass, 70)
        }
        guard let u = press?.audioUnit else { return }
        let even = Float(set.even)
        func put(_ p: Int, _ v: Float) { AudioUnitSetParameter(u, AudioUnitParameterID(p), kAudioUnitScope_Global, 0, v, 0) }
        put(Int(kDynamicsProcessorParam_Threshold), -8 - even * 22); put(Int(kDynamicsProcessorParam_HeadRoom), 24 - even * 18)
        put(Int(kDynamicsProcessorParam_ExpansionRatio), 1); put(Int(kDynamicsProcessorParam_AttackTime), 0.006); put(Int(kDynamicsProcessorParam_ReleaseTime), 0.14)
        put(Int(kDynamicsProcessorParam_OverallGain), even * 11)
    }

    private func chain(_ x: [Float]) -> [Float] {
        guard let engine, let out else { return x }
        feed.samples += x
        var y: [Float] = []
        y.reserveCapacity(x.count)
        while y.count < x.count {
            let n = AVAudioFrameCount(min(1024, x.count - y.count))
            guard (try? engine.renderOffline(n, to: out)) == .success, let p = out.floatChannelData?[0], out.frameLength > 0 else { return y + x.suffix(x.count - y.count) }
            y += UnsafeBufferPointer(start: p, count: Int(out.frameLength))
        }
        return y
    }

    private func mix(_ x: inout [Float], _ g: Float) {
        lock.lock(); defer { lock.unlock() }
        for i in x.indices { x[i] *= g }
        for p in pads.indices { let n = min(x.count, pads[p].sound.count - pads[p].at); for i in 0..<max(0, n) { x[i] += pads[p].sound[pads[p].at + i] * 0.7 }; pads[p].at += max(0, n) }
        pads.removeAll { $0.at >= $0.sound.count }
        for i in x.indices { x[i] = min(1, max(-1, x[i])) }
    }

    private func delayed(_ x: [Float], _ n: Int) -> [Float] {
        if n <= 0 { tail.removeAll(); return x }
        if tail.count < n { tail = [Float](repeating: 0, count: n - tail.count) + tail } else if tail.count > n { tail.removeFirst(tail.count - n) }
        tail += x
        defer { tail.removeFirst(x.count) }
        return Array(tail.prefix(x.count))
    }
}

/// Times sound on the clock the pictures use, so a recording keeps them together.
final class Stamper: @unchecked Sendable {
    private var anchor = CMTime.invalid, count: Int64 = 0, format: CMAudioFormatDescription?
    init() {
        var a = AudioStreamBasicDescription(mSampleRate: soundRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &a, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    }
    func buffer(_ s: [Float]) -> CMSampleBuffer? {
        let scale = CMTimeScale(soundRate), arrived = CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(value: CMTimeValue(s.count), timescale: scale))
        var pts = anchor.isValid ? CMTimeAdd(anchor, CMTime(value: count, timescale: scale)) : .invalid
        if !pts.isValid || abs(CMTimeSubtract(pts, arrived).seconds) > 0.15 { anchor = arrived; count = 0; pts = arrived }
        count += Int64(s.count)
        var block: CMBlockBuffer?, out: CMSampleBuffer?
        guard let format, CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: s.count * 4, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: s.count * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block else { return nil }
        _ = s.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: s.count * 4) }
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: s.count, presentationTimeStamp: pts, packetDescriptions: nil, sampleBufferOut: &out)
        return out
    }
}

/// The Eyepatch Microphone (macos/audio-driver.sh): call apps listen to it; Eyepatch plays into its hidden other end.
enum CallMic {
    static let microphone = "Eyepatch_UID", feed = "Eyepatch_2_UID", place = "/Library/Audio/Plug-Ins/HAL/EyepatchAudio.driver"
    static func device(_ uid: String) -> AudioDeviceID? {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var u = uid as CFString, id = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let s = withUnsafePointer(to: &u) { AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, UInt32(MemoryLayout<CFString>.size), $0, &size, &id) }
        return s == noErr && id != kAudioObjectUnknown ? id : nil
    }
    static var installed: Bool { device(microphone) != nil && device(feed) != nil }
    /// Some app is listening to the Eyepatch Microphone right now.
    static var inUse: Bool {
        guard let id = device(microphone) else { return false }
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var on: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &on) == noErr && on != 0
    }
}

/// Plays sound as it comes in, into the call microphone or your headphones. Keeps about 60 ms in hand.
final class Speaker: @unchecked Sendable {
    private let uid: String?, engine = AVAudioEngine(), lock = NSLock()
    private var node: AVAudioSourceNode?, ring = [Float](repeating: 0, count: 48_000), at = 0, count = 0, primed = false
    private(set) var running = false
    var volume: Float = 1
    init(_ uid: String?) { self.uid = uid }

    func push(_ s: [Float]) {
        guard running else { return }
        lock.withLock {
            for x in s { ring[(at + count) % ring.count] = x; if count < ring.count { count += 1 } else { at = (at + 1) % ring.count } }
            if count > 12_000 { at = (at + count - 2_880) % ring.count; count = 2_880 }
        }
    }
    func start() throws {
        guard !running else { return }
        lock.withLock { count = 0; primed = false }
        if let uid {
            guard var id = CallMic.device(uid), let unit = engine.outputNode.audioUnit else { throw fault("The Eyepatch Microphone isn't installed.") }
            guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else { throw fault("The Eyepatch Microphone can't be opened.") }
        }
        if node == nil {
            let f = AVAudioFormat(standardFormatWithSampleRate: soundRate, channels: 1)!
            let n = AVAudioSourceNode(format: f) { [weak self] _, _, frames, list in
                let p = UnsafeMutableAudioBufferListPointer(list)[0].mData!.assumingMemoryBound(to: Float.self)
                if let self { self.fill(p, Int(frames)) } else { p.update(repeating: 0, count: Int(frames)) }
                return noErr
            }
            engine.attach(n); engine.connect(n, to: engine.mainMixerNode, format: f); node = n
        }
        engine.prepare(); try engine.start(); running = true
    }
    func stop() { if running { engine.stop(); running = false } }
    private func fill(_ out: UnsafeMutablePointer<Float>, _ frames: Int) {
        lock.lock(); defer { lock.unlock() }
        if !primed, count >= 2_880 { primed = true }
        let n = primed ? min(frames, count) : 0
        for i in 0..<n { out[i] = ring[(at + i) % ring.count] * volume }
        at = (at + n) % ring.count; count -= n
        if n < frames { (out + n).update(repeating: 0, count: frames - n); primed = false }
    }
}

/// Speech to captions, on this Mac.
final class Captioner: @unchecked Sendable {
    var onText: ((String) -> Void)?
    private let recognizer = SFSpeechRecognizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?, task: SFSpeechRecognitionTask?, began = Date(), last = Date.distantPast, running = false
    private let queue = DispatchQueue(label: "eyepatch.captions"), format = AVAudioFormat(standardFormatWithSampleRate: soundRate, channels: 1)!

    /// Answers with a sentence when captions can't work here.
    func start(_ done: @escaping (String?) -> Void) {
        SFSpeechRecognizer.requestAuthorization { ok in DispatchQueue.main.async {
            guard ok == .authorized else { return done("Allow speech recognition for Eyepatch in System Settings, Privacy & Security.") }
            guard let r = self.recognizer, r.supportsOnDeviceRecognition else { return done("This Mac can't turn speech into words by itself yet. Switch on Dictation in System Settings, Keyboard.") }
            self.queue.async { self.running = true; self.open() }
            done(nil)
        } }
    }
    func stop() { queue.async { self.running = false; self.task?.cancel(); self.request?.endAudio(); self.task = nil; self.request = nil }; onText?("") }
    private func open() {
        task?.finish(); request?.endAudio()
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true; r.shouldReportPartialResults = true; r.addsPunctuation = true
        request = r; began = Date()
        task = recognizer?.recognitionTask(with: r) { [weak self] result, error in
            guard let self else { return }
            if let t = result?.bestTranscription.formattedString, !t.isEmpty { self.last = Date(); self.onText?(Self.tail(t)) }
            if error != nil { self.queue.asyncAfter(deadline: .now() + 0.4) { if self.running, self.request === r { self.open() } } }
        }
    }
    static func tail(_ t: String) -> String {   // the last two lines or so, from the start of a word
        guard t.count > 84 else { return t }
        let end = t.suffix(84)
        return end.firstIndex(of: " ").map { String(end[end.index(after: $0)...]) } ?? String(end)
    }
    func push(_ s: [Float]) {
        queue.async {
            guard self.running, let r = self.request, let b = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(s.count)) else { return }
            b.frameLength = AVAudioFrameCount(s.count)
            s.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: s.count) }
            r.append(b)
            let quiet = Date().timeIntervalSince(self.last)
            if quiet > 2.8, quiet < 1000 { self.last = .distantPast; self.onText?(""); self.open() } else if Date().timeIntervalSince(self.began) > 50, quiet > 0.8 { self.open() }
        }
    }
}
