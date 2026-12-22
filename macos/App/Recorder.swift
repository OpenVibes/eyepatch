import AVFoundation

/// Writes the finished picture and the finished voice to a film.
final class Recorder: @unchecked Sendable {
    var onFailure: ((String) -> Void)?
    private let queue = DispatchQueue(label: "eyepatch.recorder", qos: .userInitiated)
    private var writer: AVAssetWriter?, video: AVAssetWriterInput?, audio: AVAssetWriterInput?, adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var url: URL?, began = CMTime.invalid, last = CMTime.invalid, on = false
    struct Failure: LocalizedError { let errorDescription: String? }

    func start(to url: URL, sound: Bool, size: CGSize = CGSize(width: 1920, height: 1080)) throws {
        try queue.sync {
            guard !on else { throw Failure(errorDescription: "Eyepatch is already recording.") }
            let w = try AVAssetWriter(outputURL: url, fileType: .mov)
            w.movieFragmentInterval = CMTime(value: 10, timescale: 1)   // a crash loses ten seconds, not the film
            let v = AVAssetWriterInput(mediaType: .video, outputSettings: Self.h264(size, 12_000_000))
            v.expectsMediaDataInRealTime = true
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.aac)
            a.expectsMediaDataInRealTime = true
            guard w.canAdd(v) else { throw Failure(errorDescription: "The film can't be written there.") }
            w.add(v); if sound { w.add(a) }
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            guard w.startWriting() else { throw Failure(errorDescription: w.error?.localizedDescription ?? "The film can't be written.") }
            writer = w; video = v; audio = sound ? a : nil; self.url = url; began = .invalid; last = .invalid; on = true
        }
    }
    static func h264(_ size: CGSize, _ rate: Int) -> [String: Any] {
        [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
         AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
         AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: rate, AVVideoExpectedSourceFrameRateKey: 30, AVVideoMaxKeyFrameIntervalDurationKey: 2, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]]
    }
    static let aac: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: soundRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 160_000]

    func push(picture pb: CVPixelBuffer, at t: CMTime) {
        queue.async {
            guard self.on, let w = self.writer, let v = self.video, w.status == .writing else { return }
            if !self.began.isValid { w.startSession(atSourceTime: t); self.began = t }
            guard !self.last.isValid || t > self.last, v.isReadyForMoreMediaData else { return }
            if self.adaptor?.append(pb, withPresentationTime: t) == true { self.last = t } else { self.fail() }
        }
    }
    func push(sound b: CMSampleBuffer) {
        queue.async {
            guard self.on, self.began.isValid, let a = self.audio, self.writer?.status == .writing, CMSampleBufferGetPresentationTimeStamp(b) >= self.began, a.isReadyForMoreMediaData else { return }
            if !a.append(b) { self.fail() }
        }
    }
    func stop(_ done: @escaping (URL?, String?) -> Void) {
        queue.async {
            guard self.on, let w = self.writer, let url = self.url else { return done(nil, nil) }
            self.on = false
            guard self.last.isValid, w.status == .writing else {
                w.cancelWriting(); try? FileManager.default.removeItem(at: url); self.clear()
                return done(nil, "No picture came in, so nothing was recorded.")
            }
            self.video?.markAsFinished(); self.audio?.markAsFinished()
            w.endSession(atSourceTime: self.last)
            w.finishWriting { let ok = w.status == .completed, why = w.error?.localizedDescription; self.queue.async { self.clear() }; done(ok ? url : nil, ok ? nil : why ?? "The film couldn't be finished.") }
        }
    }
    func stopAndWait() { let s = DispatchSemaphore(value: 0); stop { _, _ in s.signal() }; _ = s.wait(timeout: .now() + 5) }
    private func fail() { let why = writer?.error?.localizedDescription ?? "writing failed"; on = false; clear(); onFailure?("The recording stopped: \(why)") }
    private func clear() { writer = nil; video = nil; audio = nil; adaptor = nil; url = nil }
}
