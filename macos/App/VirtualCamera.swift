import AVFoundation
import CoreMediaIO
import SystemExtensions
import os.log

private let sinkLog = Logger(subsystem: "com.openvibes.eyepatch", category: "sink")

/// Installs the Eyepatch camera extension and reports whether macOS has it switched on.
final class ExtensionInstaller: NSObject, OSSystemExtensionRequestDelegate {
    enum State: Equatable { case checking, notInstalled, installing, needsApproval, ready, needsReboot, failed(String) }

    var onState: ((State) -> Void)?
    private(set) var state = State.checking { didSet { onState?(state) } }
    private var myVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    /// Looks up what macOS knows, and installs or updates the extension when it's missing or older.
    func check(installIfNeeded: Bool) {
        let r = OSSystemExtensionRequest.propertiesRequest(forExtensionWithIdentifier: Eyepatch.extensionID, queue: .main)
        r.delegate = self
        pendingInstall = installIfNeeded
        OSSystemExtensionManager.shared.submitRequest(r)
    }
    private var pendingInstall = false

    func install() {
        state = .installing
        let r = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: Eyepatch.extensionID, queue: .main)
        r.delegate = self
        OSSystemExtensionManager.shared.submitRequest(r)
    }

    func uninstall() {
        let r = OSSystemExtensionRequest.deactivationRequest(forExtensionWithIdentifier: Eyepatch.extensionID, queue: .main)
        r.delegate = self
        OSSystemExtensionManager.shared.submitRequest(r)
    }

    func request(_ request: OSSystemExtensionRequest, foundProperties properties: [OSSystemExtensionProperties]) {
        let live = properties.filter { !$0.isUninstalling }
        if live.contains(where: { $0.isEnabled && $0.bundleVersion == myVersion }) {
            state = .ready
        } else if live.contains(where: { $0.isAwaitingUserApproval && $0.bundleVersion == myVersion }) {
            state = .needsApproval
        } else if pendingInstall {
            install()
        } else {
            state = live.contains(where: \.isEnabled) ? .ready : .notInstalled
        }
    }

    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction { .replace }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) { state = .needsApproval }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        switch result {
        case .completed:
            // A deactivation also lands here; ask again for the real picture.
            check(installIfNeeded: false)
        case .willCompleteAfterReboot: state = .needsReboot
        @unknown default: state = .ready
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        let e = error as NSError
        if e.domain == OSSystemExtensionErrorDomain, e.code == OSSystemExtensionError.Code.requestSuperseded.rawValue { return }
        if e.domain == OSSystemExtensionErrorDomain, e.code == OSSystemExtensionError.Code.extensionNotFound.rawValue, !(request.identifier.isEmpty) {
            state = .notInstalled
            return
        }
        state = .failed(e.localizedDescription)
    }
}

// MARK: - Sending frames to the camera

/// Finds the Eyepatch camera through Core Media IO and pushes finished frames into its input stream.
final class CameraSink: @unchecked Sendable {
    private(set) var connected = false
    private var deviceID: CMIOObjectID = 0
    private var sinkStream: CMIOStreamID = 0
    private var sourceStream: CMIOStreamID = 0
    private var queue: CMSimpleQueue?
    private let lock = NSLock()
    private let events = DispatchQueue(label: "eyepatch.cmio")
    private var inUseFlag: Bool?
    /// Set when macOS says the camera list changed (the extension was replaced, enabled or removed).
    private(set) var devicesChanged = false

    init() {
        // Listening keeps this process's view of Core Media IO current; without it the list goes stale.
        var a = Self.address(kCMIOHardwarePropertyDevices)
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &a, events) { [weak self] _, _ in
            guard let self else { return }
            self.lock.lock(); self.devicesChanged = true; self.lock.unlock()
            sinkLog.notice("camera list changed")
        }
    }

    func takeDevicesChanged() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let v = devicesChanged
        devicesChanged = false
        return v
    }

    /// True when a call app has the camera open, nil when that can't be told.
    func inUse() -> Bool? {
        lock.lock(); defer { lock.unlock() }
        guard connected, sourceStream != 0 else { return nil }
        if let inUseFlag { return inUseFlag }
        return readInUse()
    }

    private func readInUse() -> Bool? {
        var addr = Self.address(Self.fourCC(Eyepatch.inUseSelector))
        guard CMIOObjectHasProperty(sourceStream, &addr) else { return nil }
        var value: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard CMIOObjectGetPropertyData(sourceStream, &addr, 0, nil, size, &used, &value) == 0, let value else { return nil }
        return (value.takeRetainedValue() as String) == "1"
    }

    func connect() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if connected { return true }
        // Asking AVFoundation first makes sure the system's camera list is loaded in this process.
        let av = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices
        let all = Self.ids(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices)
        sinkLog.notice("looking for the camera: AV sees \(av.map(\.localizedName), privacy: .public), CMIO sees \(all.map { "\($0)=\(Self.string($0, kCMIOObjectPropertyName) ?? "?")" }, privacy: .public), camera access \(AVCaptureDevice.authorizationStatus(for: .video).rawValue, privacy: .public)")
        for dev in Self.ids(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices)
        where Self.string(dev, kCMIOObjectPropertyName) == Eyepatch.deviceName {
            var sink: CMIOStreamID = 0, source: CMIOStreamID = 0
            for s in Self.ids(dev, kCMIODevicePropertyStreams) {
                switch Self.string(s, kCMIOObjectPropertyName) {
                case Eyepatch.sinkStreamName: sink = s
                case Eyepatch.sourceStreamName: source = s
                default: break
                }
            }
            guard sink != 0 else { continue }
            var q: Unmanaged<CMSimpleQueue>?
            let st = CMIOStreamCopyBufferQueue(sink, { _, _, _ in }, nil, &q)
            sinkLog.notice("device \(dev, privacy: .public) sink \(sink, privacy: .public) source \(source, privacy: .public) queue status \(st, privacy: .public)")
            guard st == 0, let q else { continue }
            queue = q.takeRetainedValue()
            let start = CMIODeviceStartStream(dev, sink)
            sinkLog.notice("start stream status \(start, privacy: .public), capacity \(CMSimpleQueueGetCapacity(self.queue!), privacy: .public)")
            guard start == 0 else { queue = nil; continue }
            deviceID = dev
            sinkStream = sink
            sourceStream = source
            connected = true
            inUseFlag = nil
            if source != 0 {
                var a = Self.address(Self.fourCC(Eyepatch.inUseSelector))
                CMIOObjectAddPropertyListenerBlock(source, &a, events) { [weak self] _, _ in
                    guard let self else { return }
                    self.lock.lock()
                    if self.connected, self.sourceStream == source { self.inUseFlag = self.readInUse() }
                    let v = self.inUseFlag
                    self.lock.unlock()
                    sinkLog.notice("in use: \(String(describing: v), privacy: .public)")
                }
            }
            return true
        }
        return false
    }

    func disconnect() {
        lock.lock(); defer { lock.unlock() }
        guard connected else { return }
        CMIODeviceStopStream(deviceID, sinkStream)
        queue = nil
        connected = false
        inUseFlag = nil
    }

    func send(_ sb: CMSampleBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard connected, let queue else { return }
        if CMSimpleQueueGetCount(queue) >= CMSimpleQueueGetCapacity(queue) {
            // Drop the oldest so the camera always shows the newest picture.
            if let old = CMSimpleQueueDequeue(queue) { Unmanaged<CMSampleBuffer>.fromOpaque(old).release() }
        }
        let st = CMSimpleQueueEnqueue(queue, element: Unmanaged.passRetained(sb).toOpaque())
        sent += 1
        if st != noErr || sent % 300 == 1 { sinkLog.notice("enqueue #\(self.sent, privacy: .public) status \(st, privacy: .public) count \(CMSimpleQueueGetCount(queue), privacy: .public)") }
    }
    private var sent = 0

    /// Whether the camera still exists (it disappears while the extension is replaced).
    func stillThere() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard connected else { return false }
        return Self.ids(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices).contains(deviceID)
    }

    // MARK: CMIO helpers

    private static func address(_ selector: UInt32) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector),
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress { address(UInt32(selector)) }

    private static func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private static func ids(_ object: CMIOObjectID, _ selector: Int) -> [CMIOObjectID] {
        var addr = address(selector)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == 0, size > 0 else { return [] }
        var list = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(object, &addr, 0, nil, size, &used, &list) == 0 else { return [] }
        return list
    }

    private static func string(_ object: CMIOObjectID, _ selector: Int) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard CMIOObjectGetPropertyData(object, &addr, 0, nil, size, &used, &value) == 0, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
