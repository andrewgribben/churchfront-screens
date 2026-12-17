import CoreImage
import Foundation

/// One video input's own options (Settings, Video inputs), kept in show.json by the input's device id, as the
/// format and sound channel choices are kept by it. Two capture boxes of the same make have different ids, so
/// each keeps its own.
struct VideoInputOptions: Codable, Hashable {
    /// The picture comes in upside down (a camera hung upside down, its HDMI into a capture box): Screens turns it
    /// half round wherever the input shows, on the screens and in everything sent from them. Nothing on the camera
    /// changes. A PTZ camera's own Upside down (Edit > Cameras) turns only its control picture in the camera panels.
    var upsideDown = false

    init(upsideDown: Bool = false) { self.upsideDown = upsideDown }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        upsideDown = (try? c.decode(Bool.self, forKey: .upsideDown)) ?? false
    }

    /// Every option is as a new input has it, so the entry need not be kept.
    var isDefault: Bool { self == VideoInputOptions() }
}

extension ShowConfig {
    /// Drops entries that keep nothing, so show.json only lists inputs with an option set.
    mutating func settleVideoInputs() {
        videoInputs = videoInputs.filter { !$0.key.isEmpty && !$0.value.isDefault }
    }

    func isUpsideDown(input id: String) -> Bool { videoInputs[id]?.upsideDown ?? false }
}

/// The inputs to turn, as the render threads read them: a copy of the show's options, set by the store whenever
/// they change, behind a lock (frames are drawn off the main thread).
enum VideoInputTurn {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var turned: Set<String> = []

    static func update(_ options: [String: VideoInputOptions]) {
        let now = Set(options.filter { $0.value.upsideDown }.keys)
        lock.lock(); defer { lock.unlock() }
        turned = now
    }

    /// The input with this device id is turned upside down.
    static func isUpsideDown(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return turned.contains(id)
    }

    /// A frame turned half round in place (same extent), a transform Core Image folds into the draw it is part
    /// of, so a turned input costs no copy of its own.
    static func turned(_ img: CIImage) -> CIImage {
        let e = img.extent
        guard !e.isInfinite, e.width > 0, e.height > 0 else { return img }
        return img.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: e.minX + e.maxX, ty: e.minY + e.maxY))
    }

    /// A camera's newest frame as a picture, the right way up.
    static func image(_ id: String) -> CIImage? {
        CameraCaptures.frame(id).map { image($0, id: id) }
    }

    static func image(_ pb: CVPixelBuffer, id: String) -> CIImage {
        let img = CIImage(cvPixelBuffer: pb)
        return isUpsideDown(id) ? turned(img) : img
    }
}
