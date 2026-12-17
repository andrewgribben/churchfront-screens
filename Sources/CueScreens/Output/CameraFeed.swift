import AVFoundation
import AppKit
import CoreVideo
import SwiftUI

// MARK: - Formats

/// A size and frame rate the operator picked for one camera (Settings, Video inputs). Kept on this Mac,
/// by the camera's id, since it belongs to the hardware rather than the library.
struct CameraFormatChoice: Codable, Hashable {
    var width: Int
    var height: Int
    var fps: Double

    var sizeText: String { "\(width) × \(height)" }
    var text: String { "\(width) × \(height) at \(CameraFormats.rateText(fps))" }
}

/// One format a camera offers: its picture size and the frame rates it runs at (often several ranges,
/// sometimes single rates such as 30 and 60).
struct CameraFormatOption: Hashable {
    var width: Int
    var height: Int
    var rates: [ClosedRange<Double>]

    var maxFps: Double { rates.map(\.upperBound).max() ?? 0 }
    func supports(_ fps: Double) -> Bool { rates.contains { fps >= $0.lowerBound - 0.01 && fps <= $0.upperBound + 0.01 } }
    /// The fastest rate up to the limit this format can run at; nil when every rate it has is faster.
    func best(upTo limit: Double) -> Double? {
        let ok = rates.compactMap { r -> Double? in r.lowerBound <= limit + 0.01 ? min(r.upperBound, limit) : nil }
        return ok.max()
    }
}

/// Choosing a camera's format: what the operator picked when the camera offers it, otherwise the best it
/// has up to 1080p60 (the largest picture up to 1920 by 1080, then the fastest rate up to 60). Capture
/// used to ask for a 1080p preset and leave the rate to the camera, which ran USB webcams at 30.
enum CameraFormats {
    static let key = "cameraFormats"
    static let maxWidth = 1920, maxHeight = 1080
    static let maxFps = 60.0
    /// Rates offered in Settings, where the camera runs them.
    static let commonRates: [Double] = [60, 59.94, 50, 30, 29.97, 25, 24]

    static func choice(for id: String) -> CameraFormatChoice? {
        guard let d = UserDefaults.standard.data(forKey: key),
              let all = try? JSONDecoder().decode([String: CameraFormatChoice].self, from: d) else { return nil }
        return all[id]
    }

    /// Saves (nil: back to the best) and puts it on the camera now if it's running.
    static func set(_ c: CameraFormatChoice?, for id: String) {
        var all = (UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: CameraFormatChoice].self, from: $0) }) ?? [:]
        all[id] = c
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: key)
        CameraCaptures.existing(id)?.reconfigure()
    }

    /// The format to use (an index into `options`) and the frame rate.
    static func pick(_ options: [CameraFormatOption], choice: CameraFormatChoice?) -> (index: Int, fps: Double)? {
        if let c = choice, let i = options.firstIndex(where: { $0.width == c.width && $0.height == c.height && $0.supports(c.fps) }) {
            return (i, c.fps)
        }
        let fits = options.indices.filter { options[$0].width <= maxWidth && options[$0].height <= maxHeight && options[$0].best(upTo: maxFps) != nil }
        if let i = fits.max(by: { a, b in
            let x = options[a], y = options[b]
            if x.width * x.height != y.width * y.height { return x.width * x.height < y.width * y.height }
            // Same size: the faster one; on a tie the camera's earlier format (the list is the camera's own order).
            let fx = x.best(upTo: maxFps) ?? 0, fy = y.best(upTo: maxFps) ?? 0
            return fx != fy ? fx < fy : a > b
        }) {
            return (i, options[i].best(upTo: maxFps) ?? options[i].maxFps)
        }
        // Nothing within 1080p60 (a 4K-only device): its smallest picture, at the slowest rate it has.
        guard let i = options.indices.min(by: { options[$0].width * options[$0].height < options[$1].width * options[$1].height }) else { return nil }
        return (i, options[i].best(upTo: maxFps) ?? options[i].rates.map(\.lowerBound).min() ?? 30)
    }

    static func options(_ d: AVCaptureDevice) -> [CameraFormatOption] {
        d.formats.map { f in
            let dims = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            return CameraFormatOption(width: Int(dims.width), height: Int(dims.height),
                                      rates: f.videoSupportedFrameRateRanges.map { min($0.minFrameRate, $0.maxFrameRate)...max($0.minFrameRate, $0.maxFrameRate) })
        }
    }

    /// The picture sizes a camera offers, largest first.
    static func sizes(_ options: [CameraFormatOption]) -> [(width: Int, height: Int)] {
        var seen = Set<[Int]>()
        return options.sorted { $0.width * $0.height > $1.width * $1.height }
            .filter { seen.insert([$0.width, $0.height]).inserted }
            .map { ($0.width, $0.height) }
    }

    /// The usual frame rates a camera runs at in one size, fastest first, plus its own top rate.
    static func rates(_ options: [CameraFormatOption], width: Int, height: Int) -> [Double] {
        let mine = options.filter { $0.width == width && $0.height == height }
        var out = commonRates.filter { r in mine.contains { $0.supports(r) } }
        for m in mine.map(\.maxFps) where !out.contains(where: { abs($0 - m) < 0.01 }) { out.append(m) }
        return out.sorted(by: >)
    }

    static func rateText(_ fps: Double) -> String {
        (abs(fps.rounded() - fps) < 0.005 ? String(Int(fps.rounded())) : String(format: "%.2f", fps)) + " fps"
    }

    /// Puts the format on the device; call inside the session's configuration, after its input is added.
    @discardableResult
    static func apply(to d: AVCaptureDevice, choice: CameraFormatChoice?) -> String? {
        let formats = d.formats
        guard let (i, fps) = pick(options(d), choice: choice), i < formats.count else { return nil }
        let f = formats[i]
        do { try d.lockForConfiguration() } catch { return nil }
        defer { d.unlockForConfiguration() }
        d.activeFormat = f
        // The range's own duration where the rate is its end (a 59.94 range's top is not exactly 1/60 s).
        if let r = f.videoSupportedFrameRateRanges.first(where: { fps >= $0.minFrameRate - 0.01 && fps <= $0.maxFrameRate + 0.01 }) {
            let dur: CMTime = abs(r.maxFrameRate - fps) < 0.01 ? r.minFrameDuration
                : abs(r.minFrameRate - fps) < 0.01 ? r.maxFrameDuration
                : CMTime(value: 1000, timescale: CMTimeScale((fps * 1000).rounded()))
            d.activeVideoMinFrameDuration = dur
            d.activeVideoMaxFrameDuration = dur
        }
        let dims = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
        return "\(dims.width) × \(dims.height) at \(rateText(fps))"
    }
}

// MARK: - One capture per camera

/// One camera's capture session. Everything that shows a camera (the media layer, a canvas, an object
/// fill, a stage tile) holds it here, so a camera used in several places runs one session, and several
/// cameras run at once. It runs while anything holds it.
final class CameraCapture: NSObject, @unchecked Sendable, AVCaptureVideoDataOutputSampleBufferDelegate {
    let deviceID: String
    let session = AVCaptureSession()
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var last: CVPixelBuffer?
    private var users = 0
    private var configured = false
    private var activeFormat: String?

    init(deviceID: String) {
        self.deviceID = deviceID
        queue = DispatchQueue(label: "cuescreens.camera." + deviceID)
    }

    /// How many things hold it now.
    var holders: Int { lock.lock(); defer { lock.unlock() }; return users }
    /// The size and rate it runs at, once running.
    var format: String? { lock.lock(); defer { lock.unlock() }; return activeFormat }
    var isRunning: Bool { session.isRunning }

    /// Whether a session with these may start: it needs its camera and somewhere to send the pictures.
    static func canStart(inputs: Int, outputs: Int) -> Bool { inputs > 0 && outputs > 0 }

    func retain() {
        lock.lock(); users += 1; let first = users == 1; lock.unlock()
        if deviceID.hasPrefix("test:") { return }          // the self-tests' made-up cameras: counted, never opened
        if first { begin() } else { queue.async { if !self.session.isRunning, self.holders > 0 { self.configure() } } }
    }

    func release() {
        lock.lock(); users = max(0, users - 1); let none = users == 0; lock.unlock()
        guard none else { return }
        queue.async {
            guard self.holders == 0 else { return }
            if self.session.isRunning { self.session.stopRunning() }
            self.lock.lock(); self.last = nil; self.lock.unlock()
        }
    }

    /// The format changed in Settings: set it again while running.
    func reconfigure() {
        queue.async { if self.holders > 0 { self.configure() } }
    }

    private func begin() {
        AVCaptureDevice.requestAccess(for: .video) { ok in
            guard ok else {
                Task { @MainActor in Live.shared.log("Camera access is off. Turn it on in System Settings, Privacy and Security, Camera.") }
                return
            }
            self.queue.async { if self.holders > 0 { self.configure() } }
        }
    }

    private func configure() {
        guard let device = CameraFeed.devices().first(where: { $0.uniqueID == deviceID }) ?? AVCaptureDevice(uniqueID: deviceID),
              let input = try? AVCaptureDeviceInput(device: device) else {
            Task { @MainActor in Live.shared.log("That video input isn't connected.") }
            return
        }
        session.beginConfiguration()
        for i in session.inputs { session.removeInput(i) }
        for o in session.outputs { session.removeOutput(o) }
        if session.canAddInput(input) { session.addInput(input) }
        let out = AVCaptureVideoDataOutput()
        // Only the pixel format: no size here, so frames come at the camera's own format's size.
        out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        out.alwaysDiscardsLateVideoFrames = true
        out.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(out) { session.addOutput(out) }
        // The format goes on the device after its input is in the session, or the session's preset wins.
        let fmt = CameraFormats.apply(to: device, choice: CameraFormats.choice(for: deviceID))
        if fmt == nil { session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high }
        session.commitConfiguration()
        lock.lock(); activeFormat = fmt; configured = true; lock.unlock()
        // A device another app holds can't be added; starting a session with an output and no input throws and
        // quit the app, so it is left stopped and said instead.
        guard Self.canStart(inputs: session.inputs.count, outputs: session.outputs.count) else {
            Task { @MainActor in Live.shared.log("That video input couldn't be opened. Another app may be using it.") }
            return
        }
        if !session.isRunning { session.startRunning() }
        // Starting can put the preset's format back on some devices: set it once more while running.
        if fmt != nil {
            session.beginConfiguration()
            CameraFormats.apply(to: device, choice: CameraFormats.choice(for: deviceID))
            session.commitConfiguration()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock(); last = pb; lock.unlock()
    }

    /// The newest frame.
    func frame() -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        return last
    }

    #if DEBUG
    func setTestFrame(_ buffer: CVPixelBuffer?) {
        precondition(deviceID.hasPrefix("test:"))
        lock.lock(); defer { lock.unlock() }
        last = buffer
    }
    #endif
}

/// Every camera's capture, made the first time something asks and kept for the app's life (preview
/// layers hold the session, so it stays the same object across stops and starts).
enum CameraCaptures {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var all: [String: CameraCapture] = [:]

    static func capture(_ id: String) -> CameraCapture {
        lock.lock(); defer { lock.unlock() }
        if let c = all[id] { return c }
        let c = CameraCapture(deviceID: id)
        all[id] = c
        return c
    }

    static func existing(_ id: String) -> CameraCapture? {
        lock.lock(); defer { lock.unlock() }
        return all[id]
    }

    /// The cameras something holds now.
    static var held: [CameraCapture] {
        lock.lock(); defer { lock.unlock() }
        return all.values.filter { $0.holders > 0 }
    }

    /// The device id a media ref names.
    static func id(of m: MediaRef) -> String { m.path.hasPrefix("camera:") ? String(m.path.dropFirst(7)) : m.path }

    static func frame(_ id: String) -> CVPixelBuffer? { existing(id)?.frame() }
}

// MARK: - The media layer's camera

/// Live video in: a camera or capture card (Blackmagic UltraStudio, Elgato, a webcam, Desk View) on the
/// media layer, under the slides, like any background. This follows one camera at a time (the shared one is
/// the media layer's); the capture itself is the camera's `CameraCapture`, shared with anything else showing it.
final class CameraFeed: @unchecked Sendable {
    static let shared = CameraFeed()
    /// The video input layer's camera, held apart from the media layer's so each layer can show its own.
    static let input = CameraFeed()

    private let lock = NSLock()
    private var held: CameraCapture?

    var deviceID: String? { lock.lock(); defer { lock.unlock() }; return held?.deviceID }

    /// Cameras and capture devices on this Mac.
    static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    static func ref(for d: AVCaptureDevice) -> MediaRef {
        MediaRef(path: "camera:" + d.uniqueID, kind: .camera, loop: true, muted: true)
    }

    /// Names to show, told apart when two cameras have the same one (two webcams both called "USB Video"
    /// become "USB Video" and "USB Video 2", in the order the Mac lists them).
    static func names(_ list: [(id: String, name: String)]) -> [String: String] {
        var count: [String: Int] = [:]
        var out: [String: String] = [:]
        let repeated = Dictionary(grouping: list, by: \.name).filter { $0.value.count > 1 }
        for d in list {
            count[d.name, default: 0] += 1
            let n = count[d.name]!
            out[d.id] = repeated[d.name] != nil && n > 1 ? "\(d.name) \(n)" : d.name
        }
        return out
    }

    static func displayNames() -> [String: String] { names(devices().map { ($0.uniqueID, $0.localizedName) }) }

    static func displayName(_ id: String) -> String? { displayNames()[id] }

    static func name(of m: MediaRef) -> String {
        displayName(CameraCaptures.id(of: m)) ?? "Video input"
    }

    /// Starts capture from the device a media ref names. Asks for camera access the first time. The camera it
    /// showed before keeps running for `keepOldFor` seconds, so a fade from one camera to another has both.
    @MainActor
    func start(_ m: MediaRef, keepOldFor: Double = 0) {
        let id = CameraCaptures.id(of: m)
        if let h = held, h.deviceID == id {
            if !h.isRunning { h.release(); h.retain() }      // unplugged and back: open it again
            return
        }
        // The screens engine has the camera: a capture card may take only one app.
        guard !ScreensEngineLink.outputsElsewhere else { return }
        let c = CameraCaptures.capture(id)
        c.retain()
        lock.lock(); let old = held; held = c; lock.unlock()
        guard let old else { return }
        if keepOldFor > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + keepOldFor + 0.5) { old.release() } } else { old.release() }
    }

    func stop() {
        lock.lock(); let old = held; held = nil; lock.unlock()
        old?.release()
    }

    /// The newest frame.
    func frame() -> CVPixelBuffer? {
        lock.lock(); let h = held; lock.unlock()
        return h?.frame()
    }
}

/// Cameras that canvases play on their own (the stream screen's camera, say), held while a canvas shows them.
@MainActor
enum CanvasCameras {
    private static var held: Set<String> = []

    /// Called whenever the canvases' own media changes. A camera no canvas shows any more is let go after
    /// the longest fade, so it doesn't go black while fading out.
    static func update(_ media: [UUID: MediaRef], fade: Double) {
        let want = Set(media.values.filter { $0.kind == .camera }.map(CameraCaptures.id(of:)))
        guard !ScreensEngineLink.outputsElsewhere else { return }
        for id in want.subtracting(held) { CameraCaptures.capture(id).retain() }
        let gone = held.subtracting(want)
        held = want
        guard !gone.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + fade + 0.5) {
            for id in gone { CameraCaptures.existing(id)?.release() }
        }
    }
}

/// A camera on a screen: a preview layer on that camera's session, filling the box. `holds` keeps the camera
/// running while the view is up (stage tiles); the media layer and canvases hold theirs already. An input set
/// Upside down (Settings, Video inputs) is turned half round by a transform on the layer holding the preview,
/// which the window server applies as it draws, so nothing is copied.
struct CameraLayerView: NSViewRepresentable {
    var deviceID: String
    var holds = false
    /// Read where the view is made, so a change in Settings redraws the views showing that input.
    var upsideDown: Bool

    init(media: MediaRef, holds: Bool = false) { self.init(deviceID: CameraCaptures.id(of: media), holds: holds) }
    init(deviceID: String, holds: Bool = false) {
        self.deviceID = deviceID; self.holds = holds
        upsideDown = Store.shared.show.isUpsideDown(input: deviceID)
    }

    final class Coordinator {
        var layer: AVCaptureVideoPreviewLayer?
        var turn: CALayer?
        var held: String?
        deinit { if let h = held { CameraCaptures.existing(h)?.release() } }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.black.cgColor
        let turn = Self.turnLayer(in: v)
        let layer = AVCaptureVideoPreviewLayer(session: CameraCaptures.capture(deviceID).session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = turn.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        turn.addSublayer(layer)
        Self.setTurn(turn, upsideDown)
        context.coordinator.layer = layer
        context.coordinator.turn = turn
        hold(context.coordinator)
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let c = context.coordinator
        if c.layer?.session !== CameraCaptures.capture(deviceID).session {
            c.layer?.session = CameraCaptures.capture(deviceID).session
        }
        if let t = c.turn { Self.setTurn(t, upsideDown) }
        hold(c)
    }

    /// A layer filling the view whose sublayers can be turned about its middle. A view's own layer turns about
    /// its corner, so the turn is put on this one instead.
    static func turnLayer(in v: NSView) -> CALayer {
        let turn = CALayer()
        turn.frame = v.bounds
        turn.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        v.layer?.addSublayer(turn)
        return turn
    }

    static func setTurn(_ turn: CALayer, _ upsideDown: Bool) {
        let t = upsideDown ? CATransform3DMakeRotation(.pi, 0, 0, 1) : CATransform3DIdentity
        guard !CATransform3DEqualToTransform(turn.sublayerTransform, t) else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        turn.sublayerTransform = t
        CATransaction.commit()
    }

    private func hold(_ c: Coordinator) {
        let want = holds && !ScreensEngineLink.outputsElsewhere ? deviceID : nil
        guard c.held != want else { return }
        if let w = want { CameraCaptures.capture(w).retain() }
        if let old = c.held { CameraCaptures.existing(old)?.release() }
        c.held = want
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        if let h = coordinator.held { CameraCaptures.existing(h)?.release() }
        coordinator.held = nil
    }
}
