import AVFoundation
import CoreImage
import ScreenCaptureKit
import VideoToolbox

enum Health: Equatable { case off, starting, live, trouble(String) }

/// Anything that gives pictures: a hub's camera, a camera on this Mac, a screen, a film.
class Eye: NSObject {
    var onShot: ((Shot) -> Void)?
    var onHealth: ((Health) -> Void)?
    private(set) var health = Health.off
    func start() {}
    func stop() { say(.off) }
    func say(_ h: Health) { if h != health { health = h; onHealth?(h) } }

    static func make(_ key: String, hubs: [HubLink]) -> Eye? {
        if key == "screen" { return ScreenEye.shared }
        if key.hasPrefix("mac:") { return MacEye(String(key.dropFirst(4))) }
        if key.hasPrefix("file:") { return FilmEye(URL(fileURLWithPath: String(key.dropFirst(5)))) }
        guard let (link, id) = HubLink.find(key, hubs) else { return nil }
        return HubEye(link, id)
    }
}

/// A camera on a hub: Motion JPEG, or the phone's own H.264.
final class HubEye: Eye, URLSessionDataDelegate {
    private let link: HubLink, ident: String, h264: Bool
    private let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 1; q.qualityOfService = .userInteractive; return q }()
    private lazy var session = URLSession(configuration: { let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 8; c.requestCachePolicy = .reloadIgnoringLocalCacheData; return c }(), delegate: self, delegateQueue: queue)
    private var task: URLSessionDataTask?, buffer = Data(), wanted = false, last = Date.distantPast, wait = 0.6
    private let decoder = VideoDecoder()
    private static let ci = CIContext(options: [.cacheIntermediates: false])
    private var pool: CVPixelBufferPool?, poolSize = CGSize.zero, turns = 0

    init(_ link: HubLink, _ id: String) {
        self.link = link; ident = id
        h264 = link.eyes.first { $0.id == id }?.h264 ?? false
        super.init()
        decoder.onPicture = { [weak self] pb in guard let self else { return }; self.last = Date(); self.onShot?(Shot(buffer: pb, turns: self.turns)) }
    }

    override func start() { queue.addOperation { guard !self.wanted else { return }; self.wanted = true; self.connect(); self.watch() } }
    override func stop() {
        queue.addOperation { self.wanted = false; self.task?.cancel(); self.task = nil; self.session.invalidateAndCancel() }
        super.stop()
    }

    private func connect() {
        guard wanted else { return }
        task?.cancel(); buffer.removeAll(); last = Date()
        if health != .live { say(.starting) }
        let t = session.dataTask(with: link.request(link.info.legacy ? "stream" : "api/v1/eyes/\(ident)/" + (h264 ? "h264" : "stream.mjpeg")))
        task = t; t.resume()
    }
    private func watch() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in self?.queue.addOperation {
            guard let self, self.wanted else { return }
            if self.task != nil, Date().timeIntervalSince(self.last) > 7 { self.say(.starting); self.connect() }
            self.watch()
        } }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler done: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard dataTask === task else { return done(.cancel) }
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            say(.trouble(code == 401 ? "The hub no longer knows this Mac. Pair it again." : code == 404 ? "This camera is no longer there." : code == 409 || code == 503 ? "The camera can't start right now." : "The hub answered \(code)."))
            return done(.cancel)
        }
        if buffer.starts(with: [0xFF, 0xD8]) { buffer.removeAll(keepingCapacity: true) }   // a new part: the rest of the old one never came
        done(.allow)
    }
    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard t === task, wanted else { return }
        task = nil
        if let e = error as NSError?, e.code != NSURLErrorCancelled { say(.trouble(e.code == NSURLErrorTimedOut || e.code == NSURLErrorCannotConnectToHost ? "The hub doesn't answer." : e.localizedDescription)) }
        wait = min(wait * 1.6, 5)
        DispatchQueue.global().asyncAfter(deadline: .now() + wait) { [weak self] in self?.queue.addOperation { if let self, self.task == nil { self.connect() } } }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask === task else { return }
        buffer.append(data)
        if h264 { records(); return }
        // URLSession takes multipart/x-mixed-replace apart by itself: every part arrives as a bare JPEG.
        if buffer.starts(with: [0xFF, 0xD8]) {
            if buffer.suffix(2) == Data([0xFF, 0xD9]) { picture(buffer); buffer.removeAll(keepingCapacity: true) }
        } else {
            while let r = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[buffer.startIndex..<r.lowerBound], as: UTF8.self).lowercased()
                guard let line = head.components(separatedBy: "\r\n").first(where: { $0.hasPrefix("content-length:") }), let n = Int(line.dropFirst(15).trimmingCharacters(in: .whitespaces)) else { buffer.removeSubrange(..<r.upperBound); continue }
                guard buffer.distance(from: r.upperBound, to: buffer.endIndex) >= n else { break }
                let end = buffer.index(r.upperBound, offsetBy: n)
                picture(Data(buffer[r.upperBound..<end])); buffer.removeSubrange(..<end)
            }
        }
        if buffer.count > 16_000_000 { buffer.removeAll() }
    }

    private func picture(_ jpeg: Data) {
        guard let i = CIImage(data: jpeg, options: [.applyOrientationProperty: false]) else { return }
        if i.extent.size != poolSize { poolSize = i.extent.size; pool = Renderer.pool(poolSize) }
        guard let pool, let pb = Renderer.take(pool) else { return }
        Self.ci.render(i, to: pb, bounds: i.extent, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        last = Date(); wait = 0.6; say(.live)
        onShot?(Shot(buffer: pb))
    }

    /// u32 length, u8 flags (1 config, 2 key), u8 quarter turns, u16 0, u64 µs, Annex B data.
    private func records() {
        while buffer.count >= 4 {
            let n = buffer.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard n >= 12, n < 8_000_000 else { buffer.removeAll(); task?.cancel(); return }
            guard buffer.count >= 4 + n else { return }
            let r = [UInt8](buffer[buffer.startIndex + 4 ..< buffer.startIndex + 4 + n])
            buffer.removeSubrange(buffer.startIndex ..< buffer.startIndex + 4 + n)
            turns = Int(r[1]); wait = 0.6; say(.live)
            decoder.feed(Array(r[12...]))
        }
    }
}

/// H.264 (Annex B) to pictures.
final class VideoDecoder {
    var onPicture: ((CVPixelBuffer) -> Void)?
    private var session: VTDecompressionSession?, format: CMVideoFormatDescription?, sps: [UInt8] = [], pps: [UInt8] = []

    func feed(_ d: [UInt8]) {
        var units: [ArraySlice<UInt8>] = [], from = -1, i = 0
        while i + 2 < d.count {
            if d[i] == 0, d[i + 1] == 0, d[i + 2] == 1 {
                if from >= 0 { units.append(d[from ..< (i > 0 && d[i - 1] == 0 ? i - 1 : i)]) }
                from = i + 3; i += 3
            } else { i += 1 }
        }
        if from >= 0 { units.append(d[from...]) }
        var out = Data(), fresh = false
        for u in units where !u.isEmpty {
            switch u.first! & 31 {
            case 7: if sps != Array(u) { sps = Array(u); fresh = true }
            case 8: if pps != Array(u) { pps = Array(u); fresh = true }
            case 1, 5: var n = UInt32(u.count).bigEndian; out.append(Data(bytes: &n, count: 4)); out.append(contentsOf: u)
            default: break
            }
        }
        if fresh || session == nil, !sps.isEmpty, !pps.isEmpty { open() }
        guard !out.isEmpty, let session, let format else { return }
        var block: CMBlockBuffer?, sample: CMSampleBuffer?, size = out.count
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let block else { return }
        out.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }
        CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        guard let sample else { return }
        let s = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [._1xRealTimePlayback], infoFlagsOut: nil) { [weak self] status, _, image, _, _ in
            if status == noErr, let image { self?.onPicture?(image) }
        }
        if s == kVTInvalidSessionErr { self.session = nil }
    }

    private func open() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil; format = nil
        sps.withUnsafeBufferPointer { a in pps.withUnsafeBufferPointer { b in
            var p = [a.baseAddress!, b.baseAddress!], n = [a.count, b.count]
            CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: 2, parameterSetPointers: &p, parameterSetSizes: &n, nalUnitHeaderLength: 4, formatDescriptionOut: &format)
        } }
        guard let format else { return }
        let want: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: want as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
    }
}

/// A camera plugged into (or near) this Mac.
final class MacEye: Eye, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let uid: String, queue = DispatchQueue(label: "eyepatch.mac-eye", qos: .userInteractive)
    private var session: AVCaptureSession?
    init(_ uid: String) { self.uid = uid }

    static func all() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera], mediaType: .video, position: .unspecified).devices
            .filter { $0.localizedName != Eyepatch.deviceName }
    }
    override func start() {
        say(.starting)
        AVCaptureDevice.requestAccess(for: .video) { ok in self.queue.async {
            guard ok else { return self.say(.trouble("Allow the camera for Eyepatch in System Settings, Privacy & Security.")) }
            guard let device = AVCaptureDevice(uniqueID: self.uid), let input = try? AVCaptureDeviceInput(device: device) else { return self.say(.trouble("This camera isn't connected.")) }
            let s = AVCaptureSession(), out = AVCaptureVideoDataOutput()
            s.beginConfiguration()
            if s.canSetSessionPreset(.hd1920x1080) { s.sessionPreset = .hd1920x1080 } else { s.sessionPreset = .high }
            guard s.canAddInput(input), s.canAddOutput(out) else { return self.say(.trouble("Another app is holding this camera.")) }
            s.addInput(input); s.addOutput(out)
            out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true]
            out.alwaysDiscardsLateVideoFrames = true
            out.setSampleBufferDelegate(self, queue: self.queue)
            s.commitConfiguration(); s.startRunning()
            self.session = s
        } }
    }
    override func stop() { queue.async { self.session?.stopRunning(); self.session = nil }; super.stop() }
    func captureOutput(_ o: AVCaptureOutput, didOutput s: CMSampleBuffer, from c: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(s) else { return }
        say(.live); onShot?(Shot(buffer: pb))
    }
}

/// A screen or a window you pick in macOS's own picker, so Eyepatch never sees more than that.
final class ScreenEye: Eye, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    static let shared = ScreenEye()
    private var filter: SCContentFilter?, stream: SCStream?, wanted = false
    private let queue = DispatchQueue(label: "eyepatch.screen", qos: .userInteractive)

    override func start() { wanted = true; if filter == nil { choose() } else { open() } }
    override func stop() { wanted = false; let s = stream; stream = nil; Task { try? await s?.stopCapture() }; super.stop() }
    func choose() {
        say(.starting)
        let p = SCContentSharingPicker.shared
        p.add(self); p.isActive = true; p.present()
    }
    private func open() {
        guard let filter else { return }
        let c = SCStreamConfiguration(), k = min(1, 2560 / max(filter.contentRect.width, filter.contentRect.height) / CGFloat(filter.pointPixelScale))
        c.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale) * k); c.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale) * k)
        c.pixelFormat = kCVPixelFormatType_32BGRA; c.minimumFrameInterval = CMTime(value: 1, timescale: 30); c.showsCursor = true
        if let stream { Task { try? await stream.updateContentFilter(filter); try? await stream.updateConfiguration(c) }; return }
        let s = SCStream(filter: filter, configuration: c, delegate: self)
        try? s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        stream = s
        Task { do { try await s.startCapture() } catch { self.stream = nil; self.say(.trouble(error.localizedDescription)) } }
    }
    func contentSharingPicker(_ p: SCContentSharingPicker, didUpdateWith f: SCContentFilter, for s: SCStream?) { filter = f; if wanted { open() } }
    func contentSharingPicker(_ p: SCContentSharingPicker, didCancelFor s: SCStream?) { if stream == nil { say(.trouble("Nothing was picked.")) } }
    func contentSharingPickerStartDidFailWithError(_ error: Error) { say(.trouble(error.localizedDescription)) }
    func stream(_ s: SCStream, didStopWithError error: Error) { stream = nil; filter = nil; say(.trouble("The screen stopped being shared.")) }
    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pb = CMSampleBufferGetImageBuffer(b) else { return }
        say(.live); onShot?(Shot(buffer: pb, whole: true))
    }
}

/// A film or a still picture, round and round: a holding card, or a test without a camera.
final class FilmEye: Eye {
    private let url: URL, queue = DispatchQueue(label: "eyepatch.film", qos: .userInteractive)
    private var player: AVPlayer?, output: AVPlayerItemVideoOutput?, timer: DispatchSourceTimer?, still: CVPixelBuffer?, ending: NSObjectProtocol?
    init(_ url: URL) { self.url = url }

    override func start() {
        say(.starting)
        if let i = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]), let p = Renderer.pool(i.extent.size), let pb = Renderer.take(p) {
            CIContext().render(i, to: pb, bounds: i.extent, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            still = pb
        } else {
            guard FileManager.default.isReadableFile(atPath: url.path) else { return say(.trouble("The film isn't there any more.")) }
            let item = AVPlayerItem(url: url), o = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true])
            item.add(o)
            let p = AVPlayer(playerItem: item)
            p.isMuted = true; p.actionAtItemEnd = .none
            ending = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: nil) { [weak p] _ in p?.seek(to: .zero) }
            player = p; output = o; p.play()
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(still == nil ? 16 : 200))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume(); timer = t
    }
    private func tick() {
        if let still { say(.live); onShot?(Shot(buffer: still)); return }
        guard let output else { return }
        let t = output.itemTime(forHostTime: CACurrentMediaTime())
        if output.hasNewPixelBuffer(forItemTime: t), let pb = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) { say(.live); onShot?(Shot(buffer: pb)) }
    }
    override func stop() { timer?.cancel(); timer = nil; player?.pause(); player = nil; if let ending { NotificationCenter.default.removeObserver(ending) }; super.stop() }
}
