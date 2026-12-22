import CoreImage
import Vision

/// The face nearest the camera. Points are shares of the picture with the origin at the bottom left, as Vision gives them.
struct Face {
    var box: CGRect
    var left: CGPoint, right: CGPoint   // the eyes, as they sit in the picture
    static func mix(_ a: Face, _ b: Face, _ k: Double) -> Face {
        func m(_ x: CGPoint, _ y: CGPoint) -> CGPoint { CGPoint(x: x.x + (y.x - x.x) * k, y: x.y + (y.y - x.y) * k) }
        return Face(box: CGRect(x: a.box.minX + (b.box.minX - a.box.minX) * k, y: a.box.minY + (b.box.minY - a.box.minY) * k,
                                width: a.box.width + (b.box.width - a.box.width) * k, height: a.box.height + (b.box.height - a.box.height) * k),
                    left: m(a.left, b.left), right: m(a.right, b.right))
    }
}

/// Finds the person, the face and raised hands in a picture, on this Mac.
final class Seer {
    private(set) var mask: CVPixelBuffer?
    private(set) var face: Face?
    /// The face in the camera's own frame (middle = 0), so following it doesn't chase itself.
    private(set) var spot: CGRect?
    private(set) var hand: String?

    private let person: VNGeneratePersonSegmentationRequest = {
        let r = VNGeneratePersonSegmentationRequest()
        r.qualityLevel = .balanced; r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return r
    }()
    private let marks = VNDetectFaceLandmarksRequest(), boxes = VNDetectFaceRectanglesRequest(), hands = VNDetectHumanHandPoseRequest()
    private let sequence = VNSequenceRequestHandler()
    private var n = 0, missing = 0, held: (String, Int) = ("", 0), quietUntil = 0

    init() { hands.maximumHandCount = 2 }

    func forget() { mask = nil; face = nil; spot = nil; hand = nil }

    func look(_ pb: CVPixelBuffer, mask wantsMask: Bool, face wantsFace: Bool, landmarks: Bool, hands wantsHands: Bool, map: (CGPoint) -> CGPoint) {
        n += 1; hand = nil
        var asks: [VNRequest] = []
        if wantsMask { asks.append(person) }
        let faces: VNImageBasedRequest = landmarks ? marks : boxes
        if wantsFace, landmarks || n % 2 == 0 { asks.append(faces) }
        if wantsHands, n % 5 == 0, n > quietUntil { asks.append(hands) }
        guard !asks.isEmpty else { return }
        try? sequence.perform(asks, on: pb)
        if wantsMask { mask = person.results?.first?.pixelBuffer }
        if asks.contains(where: { $0 === faces }) { found((landmarks ? marks.results : boxes.results) ?? [], CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb)), map) }
        if asks.contains(where: { $0 === hands }) { read(hands.results ?? []) }
    }

    private func found(_ list: [VNFaceObservation], _ size: CGSize, _ map: (CGPoint) -> CGPoint) {
        guard let f = list.max(by: { $0.boundingBox.width < $1.boundingBox.width }) else {
            missing += 1
            if missing > 12 { face = nil }
            if missing > 40 { spot = nil }
            return
        }
        missing = 0
        let b = f.boundingBox
        func middle(_ r: VNFaceLandmarkRegion2D?) -> CGPoint? {
            guard let p = r?.normalizedPoints, !p.isEmpty else { return nil }
            let c = p.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
            return CGPoint(x: b.minX + c.x / Double(p.count) * b.width, y: b.minY + c.y / Double(p.count) * b.height)
        }
        let one = middle(f.landmarks?.leftEye) ?? CGPoint(x: b.minX + b.width * 0.31, y: b.minY + b.height * 0.68)
        let two = middle(f.landmarks?.rightEye) ?? CGPoint(x: b.minX + b.width * 0.69, y: b.minY + b.height * 0.68)
        let next = Face(box: b, left: one.x < two.x ? one : two, right: one.x < two.x ? two : one)
        // Small moves are smoothed away, big ones followed at once.
        let far = face.map { hypot($0.box.midX - b.midX, $0.box.midY - b.midY) / max(b.width, 0.01) } ?? 1
        face = face.map { Face.mix($0, next, min(1, 0.35 + far * 4)) } ?? next
        let p = map(CGPoint(x: b.minX, y: b.minY)), q = map(CGPoint(x: b.maxX, y: b.maxY))
        spot = CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(q.x - p.x), height: abs(q.y - p.y))
    }

    /// A sign has to be held for three looks, and then there's a pause.
    private func read(_ list: [VNHumanHandPoseObservation]) {
        let sign = list.lazy.compactMap(Self.sign).first ?? ""
        held = sign == held.0 ? (sign, held.1 + 1) : (sign, 1)
        if !sign.isEmpty, held.1 == 3 { hand = sign; held = ("", 0); quietUntil = n + 75 }
    }

    private static func sign(_ o: VNHumanHandPoseObservation) -> String? {
        guard let p = try? o.recognizedPoints(.all) else { return nil }
        func at(_ j: VNHumanHandPoseObservation.JointName) -> CGPoint? { p[j].flatMap { $0.confidence > 0.4 ? CGPoint(x: $0.location.x * 16, y: $0.location.y * 9) : nil } }
        guard let wrist = at(.wrist), let palm = at(.middleMCP) else { return nil }
        let unit = hypot(palm.x - wrist.x, palm.y - wrist.y)
        func out(_ tip: VNHumanHandPoseObservation.JointName, _ base: VNHumanHandPoseObservation.JointName) -> Bool? {
            guard let t = at(tip), let b = at(base) else { return nil }
            return hypot(t.x - wrist.x, t.y - wrist.y) > hypot(b.x - wrist.x, b.y - wrist.y) + unit * 0.45
        }
        guard let index = out(.indexTip, .indexMCP), let middle = out(.middleTip, .middleMCP), let ring = out(.ringTip, .ringMCP), let little = out(.littleTip, .littleMCP) else { return nil }
        if index, middle, !ring, !little { return "confetti" }                    // a peace sign
        if !index, !middle, !ring, !little, let t = at(.thumbTip), let b = at(.thumbMP), t.y - b.y > unit * 0.35, t.y > palm.y + unit * 0.4 { return "thumbs" }
        if index, little, !middle, !ring { return "fire" }                        // horns
        return nil
    }
}

/// Light on the face, softer skin, less grain and a sharper picture. Runs only when one of them is on.
final class TouchUp {
    private var gamma = 1.0, n = 0, fixes: [CIFilter] = [], fixedAt = -100
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!

    func apply(_ pb: CVPixelBuffer, _ d: Dress, _ face: CGRect?, _ ci: CIContext, _ take: () -> CVPixelBuffer?) -> CVPixelBuffer {
        n += 1
        guard d.faceLight > 0 || d.autoLight || d.softSkin > 0 || d.clean > 0 || d.sharpen > 0 || abs(gamma - 1) > 0.01 else { return pb }
        let src = CIImage(cvPixelBuffer: pb), ext = src.extent, u = ext.height / 1080
        var p = src
        if d.clean > 0 { p = p.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.004 + d.clean * 0.05, "inputSharpness": 0.35]) }
        let f = face.map { CGRect(x: $0.minX * ext.width, y: $0.minY * ext.height, width: $0.width * ext.width, height: $0.height * ext.height) }
        if d.autoLight {
            if n - fixedAt > 45 {
                fixes = p.transformed(by: CGAffineTransform(scaleX: 0.25, y: 0.25)).autoAdjustmentFilters(options: [.redEye: false]).filter { $0.name != "CICrop" && $0.name != "CIAffineTransform" }
                fixedAt = n
            }
            for x in fixes { x.setValue(p, forKey: kCIInputImageKey); if let o = x.outputImage { p = o.cropped(to: ext) } }
        }
        if d.faceLight > 0, let f {
            if n % 3 == 0 {
                let r = f.insetBy(dx: f.width * 0.25, dy: f.height * 0.2).intersection(ext)
                if !r.isEmpty, let l = luma(p, r, ci), l > 0.02, l < 0.98 { gamma += (min(1.35, max(0.45, log(0.42 + 0.24 * d.faceLight) / log(l))) - gamma) * 0.2 }
            }
        } else { gamma += (1 - gamma) * 0.06 }
        if abs(gamma - 1) > 0.005 { p = p.applyingFilter("CIGammaAdjust", parameters: ["inputPower": gamma]) }
        if d.softSkin > 0, let f {   // flat areas of the face are smoothed; eyes, mouth and hair stay sharp
            let smooth = p.clampedToExtent().applyingGaussianBlur(sigma: 3.5 * u).cropped(to: ext)
            let edges = p.applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 6]).applyingFilter("CIMaximumComponent")
                .clampedToExtent().applyingGaussianBlur(sigma: 2 * u).cropped(to: ext).applyingFilter("CIColorInvert")
            let k = d.softSkin * 0.9
            let oval = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": CIVector(x: f.midX, y: f.midY), "inputRadius0": f.width * 0.35, "inputRadius1": f.width * 0.75,
                                                                       "inputColor0": CIColor(red: k, green: k, blue: k), "inputColor1": CIColor.black])!.outputImage!
                .transformed(by: CGAffineTransform(translationX: -f.midX, y: -f.midY).concatenating(CGAffineTransform(scaleX: 1, y: 1.3)).concatenating(CGAffineTransform(translationX: f.midX, y: f.midY)))
                .cropped(to: ext)
            p = smooth.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: p, kCIInputMaskImageKey: oval.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: edges])])
        }
        if d.sharpen > 0 { p = p.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: d.sharpen * 1.4, kCIInputRadiusKey: 1.6 * u]) }
        guard let out = take() else { return pb }
        ci.render(p.cropped(to: ext), to: out, bounds: ext, colorSpace: space)
        return out
    }

    private func luma(_ i: CIImage, _ r: CGRect, _ ci: CIContext) -> Double? {
        let a = i.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: r)])
        var p = [UInt8](repeating: 0, count: 4)
        ci.render(a, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: a.extent.minX, y: a.extent.minY, width: 1, height: 1), format: .RGBA8, colorSpace: space)
        return (0.2126 * Double(p[0]) + 0.7152 * Double(p[1]) + 0.0722 * Double(p[2])) / 255
    }
}
