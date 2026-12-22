import AppKit
import CoreMediaIO
import CoreVideo
import CoreText
import IOKit.audio
import os.log

private let log = Logger(subsystem: Eyepatch.extensionID, category: "camera")
private let inUseProperty = CMIOExtensionProperty(rawValue: "4cc_\(Eyepatch.inUseSelector)_glob_0000")

private func hostNanos() -> UInt64 {
    UInt64(CMClockGetTime(CMClockGetHostTimeClock()).seconds * Double(NSEC_PER_SEC))
}

// MARK: - Device

/// One camera with two streams: the app pushes finished frames into the sink, call apps read the source.
final class DeviceSource: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!
    private var source: StreamSource!
    private var sink: StreamSource!
    private let queue = DispatchQueue(label: "eyepatch.camera", qos: .userInteractive)

    private var sourceRunning = false
    private var sinkRunning = false
    fileprivate var sinkClient: CMIOExtensionClient?
    private var lastSinkFrame: UInt64 = 0
    private var consumed = 0
    private var misses = 0
    private var idleTimer: DispatchSourceTimer?
    private var placeholder: CVPixelBuffer?
    private var formatDescription: CMFormatDescription!

    init(localizedName: String) {
        super.init()
        device = CMIOExtensionDevice(localizedName: localizedName, deviceID: UUID(uuidString: Eyepatch.deviceUID)!,
                                     legacyDeviceID: Eyepatch.deviceUID, source: self)
        CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: kCVPixelFormatType_32BGRA,
                                       width: Eyepatch.width, height: Eyepatch.height, extensions: nil,
                                       formatDescriptionOut: &formatDescription)
        let frame = CMTime(value: 1, timescale: Eyepatch.fps)
        let format = CMIOExtensionStreamFormat(formatDescription: formatDescription, maxFrameDuration: frame,
                                               minFrameDuration: frame, validFrameDurations: nil)
        source = StreamSource(name: Eyepatch.sourceStreamName, format: format, direction: .source, owner: self)
        sink = StreamSource(name: Eyepatch.sinkStreamName, format: format, direction: .sink, owner: self)
        do {
            try device.addStream(source.stream)
            try device.addStream(sink.stream)
        } catch {
            fatalError("Couldn't add the streams: \(error)")
        }
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.deviceTransportType, .deviceModel] }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let p = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) { p.transportType = kIOAudioDeviceTransportTypeVirtual }
        if properties.contains(.deviceModel) { p.model = "Eyepatch" }
        return p
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}

    var inUse: Bool { sourceRunning }

    // MARK: source (call apps)

    func startSource() {
        queue.async { [self] in
            sourceRunning = true
            source.stream.notifyPropertiesChanged([inUseProperty: CMIOExtensionPropertyState<AnyObject>(value: "1" as NSString)])
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(100))
            t.setEventHandler { [weak self] in self?.sendPlaceholderIfIdle() }
            t.resume()
            idleTimer = t
            log.notice("source started")
        }
    }

    func stopSource() {
        queue.async { [self] in
            sourceRunning = false
            idleTimer?.cancel()
            idleTimer = nil
            source.stream.notifyPropertiesChanged([inUseProperty: CMIOExtensionPropertyState<AnyObject>(value: "0" as NSString)])
            log.notice("source stopped")
        }
    }

    /// While the app sends nothing, call apps see a card that says how to start Eyepatch.
    private func sendPlaceholderIfIdle() {
        guard sourceRunning, hostNanos() - lastSinkFrame > 600_000_000 else { return }
        if placeholder == nil { placeholder = Self.makePlaceholder() }
        if let pb = placeholder { send(pb) }
    }

    private func send(_ pb: CVPixelBuffer) {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Eyepatch.fps), presentationTimeStamp: now,
                                        decodeTimeStamp: .invalid)
        var fmt: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb, formatDescriptionOut: &fmt)
        var sb: CMSampleBuffer?
        guard let fmt, CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pb,
                                                                formatDescription: fmt, sampleTiming: &timing,
                                                                sampleBufferOut: &sb) == noErr, let sb else { return }
        source.stream.send(sb, discontinuity: [], hostTimeInNanoseconds: UInt64(now.seconds * Double(NSEC_PER_SEC)))
    }

    // MARK: sink (the Eyepatch app)

    func startSink() {
        queue.async { [self] in
            sinkRunning = true
            log.notice("sink started")
            consume()
        }
    }

    func stopSink() {
        queue.async { [self] in
            sinkRunning = false
            log.notice("sink stopped")
        }
    }

    private func consume() {
        guard sinkRunning, let client = sinkClient else { return }
        sink.stream.consumeSampleBuffer(from: client) { [weak self] sbuf, seq, _, _, err in
            guard let self else { return }
            self.queue.async {
                guard let sbuf else {
                    self.misses += 1
                    if self.misses == 1 || self.misses % 20000 == 0 { log.notice("consume: no buffer (\(self.misses, privacy: .public)) \(String(describing: err), privacy: .public)") }
                    self.queue.asyncAfter(deadline: .now() + .milliseconds(4)) { self.consume() }
                    return
                }
                let now = hostNanos()
                self.lastSinkFrame = now
                self.consumed += 1
                if self.consumed % 300 == 1 { log.notice("consumed \(self.consumed, privacy: .public) frames") }
                self.sink.stream.notifyScheduledOutputChanged(CMIOExtensionScheduledOutput(sequenceNumber: seq,
                                                                                           hostTimeInNanoseconds: now))
                if self.sourceRunning, let pb = CMSampleBufferGetImageBuffer(sbuf) { self.send(pb) }
                self.consume()
            }
        }
    }

    // MARK: placeholder card

    private static func makePlaceholder() -> CVPixelBuffer? {
        let w = Int(Eyepatch.width), h = Int(Eyepatch.height)
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
        guard CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // The patch itself: whoever is watching sees that the camera is covered, not broken.
        if let url = Bundle.main.url(forResource: "patch", withExtension: "jpg"), let image = NSImage(contentsOf: url)?
            .cgImage(forProposedRect: nil, context: nil, hints: nil) {
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        } else {
            ctx.setFillColor(CGColor(srgbRed: 0.357, green: 0.063, blue: 0.125, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
        func draw(_ text: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, y: CGFloat) {
            let attr = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: NSColor(srgbRed: 0.969, green: 0.929, blue: 0.867, alpha: alpha)])
            let line = CTLineCreateWithAttributedString(attr)
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.textPosition = CGPoint(x: (CGFloat(w) - CGFloat(width)) / 2, y: y)
            CTLineDraw(line, ctx)
        }
        draw("Eyepatch is resting", size: 54, weight: .bold, alpha: 0.95, y: 104)
        draw("Open Eyepatch on this Mac to start the camera.", size: 30, weight: .regular, alpha: 0.7, y: 52)
        return pb
    }
}

// MARK: - Streams

final class StreamSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private let format: CMIOExtensionStreamFormat
    private weak var owner: DeviceSource?
    private let isSink: Bool

    init(name: String, format: CMIOExtensionStreamFormat, direction: CMIOExtensionStream.Direction, owner: DeviceSource) {
        self.format = format
        self.owner = owner
        self.isSink = direction == .sink
        super.init()
        stream = CMIOExtensionStream(localizedName: name, streamID: UUID(), direction: direction, clockType: .hostTime, source: self)
    }

    var formats: [CMIOExtensionStreamFormat] { [format] }

    var availableProperties: Set<CMIOExtensionProperty> {
        isSink
            ? [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize,
               .streamSinkBuffersRequiredForStartup, .streamSinkBufferUnderrunCount, .streamSinkEndOfData]
            : [.streamActiveFormatIndex, .streamFrameDuration, inUseProperty]
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let p = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { p.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { p.frameDuration = CMTime(value: 1, timescale: Eyepatch.fps) }
        if properties.contains(.streamSinkBufferQueueSize) { p.sinkBufferQueueSize = 1 }
        if properties.contains(.streamSinkBuffersRequiredForStartup) { p.sinkBuffersRequiredForStartup = 1 }
        if properties.contains(inUseProperty) {
            p.setPropertyState(CMIOExtensionPropertyState(value: ((owner?.inUse ?? false) ? "1" : "0") as NSString),
                               forProperty: inUseProperty)
        }
        return p
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        if isSink { owner?.sinkClient = client }
        log.notice("authorized \(self.isSink ? "sink" : "source", privacy: .public) for pid \(client.pid, privacy: .public)")
        return true
    }

    func startStream() throws {
        isSink ? owner?.startSink() : owner?.startSource()
    }

    func stopStream() throws {
        isSink ? owner?.stopSink() : owner?.stopSource()
    }
}

// MARK: - Provider

final class ProviderSource: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private var deviceSource: DeviceSource!

    init(clientQueue: DispatchQueue?) {
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
        deviceSource = DeviceSource(localizedName: Eyepatch.deviceName)
        do {
            try provider.addDevice(deviceSource.device)
        } catch {
            fatalError("Couldn't add the device: \(error)")
        }
    }

    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {}

    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }

    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let p = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) { p.manufacturer = "OpenVibes" }
        return p
    }

    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}
}
