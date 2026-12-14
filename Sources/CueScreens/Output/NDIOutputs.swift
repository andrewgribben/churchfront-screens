import Foundation
import CoreVideo
import NDIBridge

/// NDI out: every screen whose output is `.ndi` becomes an
/// NDI source named after it, from its own `FrameCompositor`, at 30 frames a
/// second. With alpha the picture keeps its transparency, so a lower third
/// screen keys straight into vMix, OBS or a TriCaster.
@MainActor
final class NDIOutputs {
    static let shared = NDIOutputs()

    /// Every NDI output's source name starts with the app's name: "Churchfront Screens Front".
    nonisolated static let prefix = "Churchfront Screens "

    private struct Config: Equatable { var name: String; var alpha: Bool }
    private final class Output {
        let config: Config, sink: NDISink
        var compositor: FrameCompositor
        init(config: Config, compositor: FrameCompositor, sink: NDISink) {
            self.config = config; self.compositor = compositor; self.sink = sink
        }
    }
    private var outputs: [UUID: Output] = [:]
    private(set) var running: [UUID: String] = [:]
    var lastError: String?

    func sync(screens: [ScreenConfig]) {
        var wanted: [UUID: (sender: Config, format: StageOrientation)] = [:]
        for s in screens where s.enabled {
            if case .ndi(let name, let alpha) = s.output {
                wanted[s.id] = (Config(name: name.isEmpty ? s.name : name, alpha: alpha), s.ndiOrientation)
            }
        }
        for (id, out) in outputs where wanted[id]?.sender != out.config {
            out.compositor.stop(); out.compositor.remove(out.sink); out.sink.close()
            outputs[id] = nil; running[id] = nil
        }
        for (id, route) in wanted {
            let (config, format) = route
            if let out = outputs[id] {
                guard out.compositor.width != format.width || out.compositor.height != format.height else { continue }
                // Keep the named sender available to its receivers while its frame dimensions change.
                out.compositor.stop()
                out.compositor.remove(out.sink)
                out.sink.setFormat(format)
                out.compositor = Self.compositor(screenID: id, format: format, alpha: config.alpha)
                out.compositor.add(out.sink)
                out.compositor.start()
                continue
            }
            guard NDIFeed.runtime != nil, let handle = (Self.prefix + config.name).withCString({ ndi_send_open($0) }) else {
                lastError = "NDI isn't installed on this Mac. Install the free NDI runtime from ndi.video (it comes with the NDI SDK for Apple)."
                continue
            }
            let sink = NDISink(handle: handle, format: format)
            let comp = Self.compositor(screenID: id, format: format, alpha: config.alpha)
            comp.add(sink)
            comp.start()
            outputs[id] = Output(config: config, compositor: comp, sink: sink)
            running[id] = "NDI · " + config.name + (config.alpha ? " · alpha" : "")
            lastError = nil
            Live.shared.log("NDI: sending \(config.name)")
        }
    }

    static func compositor(screenID: UUID, format: StageOrientation, alpha: Bool) -> FrameCompositor {
        FrameCompositor(screenID: screenID, width: format.width, height: format.height,
                        frameRate: NDISink.frameRate, keying: alpha)
    }

    func closeAll() {
        for (_, out) in outputs { out.compositor.stop(); out.compositor.remove(out.sink); out.sink.close() }
        outputs = [:]; running = [:]
    }
}

/// Hands compositor frames to an NDI sender.
final class NDISink: FrameSink, @unchecked Sendable {
    static let frameRateNumerator: Int32 = 30_000
    static let frameRateDenominator: Int32 = 1_000
    static let frameRate = Double(frameRateNumerator) / Double(frameRateDenominator)
    private let lock = NSLock()
    private var handle: UnsafeMutableRawPointer?
    private var format: StageOrientation
    /// One NDI send at a time across every output. libndi crashed once inside
    /// a send while another output was sending; a send is a few milliseconds, so this costs
    /// nothing at 30 fps.
    private static let sendLock = NSLock()
    init(handle: UnsafeMutableRawPointer?, format: StageOrientation) {
        self.handle = handle
        self.format = format
    }

    func setFormat(_ format: StageOrientation) {
        lock.lock(); defer { lock.unlock() }
        self.format = format
    }

    /// Portrait maintains a 30 fps signal even for a still picture. Existing landscape feeds
    /// send an unchanged frame once a second to save compression work.
    var repeatStillEvery: Double? {
        lock.lock(); defer { lock.unlock() }
        return format == .portrait ? nil : 1
    }

    func deliver(_ buffer: CVPixelBuffer) {
        lock.lock(); defer { lock.unlock() }
        Self.sendLock.lock(); defer { Self.sendLock.unlock() }
        guard let handle else { return }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        ndi_send_frame(handle, base.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetWidth(buffer)),
                       Int32(CVPixelBufferGetHeight(buffer)), Int32(CVPixelBufferGetBytesPerRow(buffer)),
                       Self.frameRateNumerator, Self.frameRateDenominator)
    }

    func close() {
        lock.lock(); defer { lock.unlock() }
        if let handle { ndi_send_close(handle) }
        handle = nil
    }
}
