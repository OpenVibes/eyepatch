import Foundation

/// Names both halves agree on: the app that makes the picture and the camera extension that offers it.
enum Eyepatch {
    static let deviceName = "Eyepatch"
    static let deviceUID = "03AB39CB-76C5-4DDB-B166-16D296714860"
    static let sourceStreamName = "Eyepatch Video"
    static let sinkStreamName = "Eyepatch Video Input"
    static let extensionID = "com.openvibes.eyepatch.camera"
    static let width: Int32 = 1920
    static let height: Int32 = 1080
    static let fps: Int32 = 30
    /// Custom property on the source stream: "1" while a call app is using the camera, "0" otherwise.
    static let inUseSelector = "eyus"
}
