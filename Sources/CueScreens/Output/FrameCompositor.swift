import Foundation
import SwiftUI
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import QuartzCore
import Metal
import Observation

/// Anything that takes finished frames: a DeckLink output now, NDI later.
/// `deliver` is called on the compositor's queue, once per frame, with a
/// BGRA buffer at the compositor's size. Premultiplied alpha when keying.
protocol FrameSink: AnyObject {
    func deliver(_ buffer: CVPixelBuffer)
    /// A sink that only needs a still picture again this often (seconds), so the compositor can skip rendering
    /// and delivering frames that would be the same as the last one. Nil (the default): every frame.
    var repeatStillEvery: Double? { get }
}

extension FrameSink {
    var repeatStillEvery: Double? { nil }
}

/// Renders what one screen shows into BGRA pixel buffers at a fixed size and
/// frame rate, off the main thread.
///
/// Everything but the live video is drawn by SwiftUI (`CompositeOverlay`)
/// with `ImageRenderer`, on the main actor, only when the live state changes
/// (and once a second on stage screens, for clocks and timers). The result is
/// cached. Each frame, on a background queue, Core Image lays the player's
/// current frame (aspect fill) under the cached overlay and renders into a
/// pooled `CVPixelBuffer`. Changes dissolve over the show's transition time.
///
/// Keying: only the overlay is drawn, on transparent, premultiplied, so its
/// alpha is the key (fill and key into an ATEM or Carbonite).
final class FrameCompositor: @unchecked Sendable {
    let screenID: UUID
    let width: Int
    let height: Int
    let frameRate: Double
    let keying: Bool
    /// How many screen tiles deep this is: 0 for an output, 1 for a screen shown in a stage tile, and so on.
    /// Screens nest at most two deep, as they do on the displays (`FillSourceView`).
    let depth: Int
    /// Where the whole screen's picture sits in the frame (Core Image's y runs up). The whole frame, unless
    /// the output sends one region of the screen 1:1 in its top left (an LED wall's half on each
    /// output of a group, each half read from one corner of a 1080p signal by the LED processor).
    let picture: CGRect
    /// The part of the frame that carries picture; black around it.
    let visible: CGRect
    /// True when the picture is the screen at its own size rather than scaled to the frame.
    let placed: Bool

    /// One region of a screen, in the screen's own pixels (top left origin), sent 1:1 to the frame's top left.
    struct Placement: Equatable {
        var screen: CGSize
        var region: CGRect
    }

    private let queue: DispatchQueue
    private var timer: DispatchSourceTimer?
    private let pool: CVPixelBufferPool?

    // Shared with the main actor, under `lock`.
    private let lock = NSLock()
    private var mediaTrack = LayerTrack()          // the media layer
    private var upperTrack = LayerTrack()          // slides, announcements, overlays, messages
    private var shape: ScreenShape? = nil          // region, mask and edge blend
    private var sinks: [FrameSink] = []
    /// Bumped whenever the layers or the shape change, so a still picture is known to be the same as the last.
    private var generation = 0
    private var sentGeneration = -1                // the generation of the last frame delivered (compositor queue)
    private var sentAt: CFTimeInterval = 0
    private(set) var skippedFrames = 0             // for the self-test

    @MainActor private var renderer: OverlayRenderer?

    /// What a layer shows, for the outputs.
    indirect enum Picture {
        case still(CIImage)                         // placed on the canvas, in output pixels
        case video(VideoFeed)                       // the media deck's frames
        case camera(String)                         // a camera, by its device id
        case ndi(NDIFeed)
        case window(WindowFeed)                     // another app's window, fitted
        case overlay(CIImage, videos: [PlacedFeed]) // rendered slide and the videos placed on it
        case canvas(CanvasSource, MediaCanvas, CanvasPart)   // this screen's slice of a canvas
        case over(Picture, Picture)                 // media with see-through parts over the video input
    }

    /// What a canvas plays, for the frame outputs.
    enum CanvasSource {
        case feed(VideoFeed)                        // the main media layer's player
        case loop(String)                           // a canvas player by key (CanvasPlayers): the canvas's own clip, or a mirror
        case still(CIImage)                         // a picture, at its own size
        case camera(String), ndi(NDIFeed), window(WindowFeed)
    }

    /// A video placed on a slide (stretched to its box), a camera on a stage tile (filling its box,
    /// cropped), or another screen on a stage tile (fitted, black around it), and where it sits in output pixels.
    struct PlacedFeed {
        var feed: VideoFeed?
        var camera: String? = nil
        /// The other screen's own compositor: its whole frame, every layer, as that screen's outputs send it.
        var screen: FrameCompositor? = nil
        var rect: CGRect
        init(feed: VideoFeed, rect: CGRect) { self.feed = feed; self.rect = rect }
        init(camera: String, rect: CGRect) { self.camera = camera; self.rect = rect }
        init(screen: FrameCompositor, rect: CGRect) { self.screen = screen; self.rect = rect }
        func frame(_ now: CFTimeInterval) -> CVPixelBuffer? {
            if let feed { return feed.frame(hostTime: now) }
            return camera.flatMap(CameraCaptures.frame)
        }
    }

    /// One layer's pictures, the newest last, each part way through its change.
    struct LayerTrack {
        struct Entry {
            var key: AnyHashable?
            var picture: Picture?
            var start: CFTimeInterval
            var transition: Transition
            var created: CFTimeInterval = 0   // when it arrived, so a picture that never readies stops being waited for
        }
        var entries: [Entry] = []

        /// A new key is a change with `transition`; the same key replaces the
        /// picture in place (an edit to what is already showing).
        mutating func set(key: AnyHashable?, picture: Picture?, transition: Transition, now: CFTimeInterval) {
            if let last = entries.indices.last, entries[last].key == key {
                entries[last].picture = picture
                return
            }
            if entries.isEmpty || (entries.last?.picture == nil && picture == nil) {
                entries = [Entry(key: key, picture: picture, start: entries.isEmpty ? -1e9 : now, transition: transition)]
                return
            }
            entries.append(Entry(key: key, picture: picture, start: now, transition: transition, created: now))
        }

        /// A canvas video that has no frame yet (its player opened at the change) holds its change
        /// back, so the old picture stays up instead of dissolving over black; at most 2.5 s.
        mutating func holdUntilReady(_ now: CFTimeInterval) {
            guard entries.count > 1, let i = entries.indices.last, now - entries[i].created < 2.5,
                  case .canvas(.loop(let path), _, _)? = entries[i].picture.map(Self.top),
                  CanvasPlayers.shared.frame(path, hostTime: now) == nil else { return }
            entries[i].start = now
        }

        /// The media of a picture stacked over the video input; the picture itself otherwise.
        static func top(_ p: Picture) -> Picture {
            if case .over(let t, _) = p { return t }
            return p
        }

        func progress(_ e: Entry, _ now: CFTimeInterval) -> Double {
            let d = e.transition.seconds
            return d < 0.01 ? 1 : (now - e.start) / d
        }

        mutating func prune(_ now: CFTimeInterval) {
            guard let i = entries.lastIndex(where: { progress($0, now) >= 1 }), i > 0 else { return }
            entries.removeFirst(i)
        }
    }

    static let context: CIContext = {
        let opts: [CIContextOption: Any] = [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .cacheIntermediates: false,
        ]
        if let dev = MTLCreateSystemDefaultDevice() { return CIContext(mtlDevice: dev, options: opts) }
        return CIContext(options: opts)
    }()
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    init(screenID: UUID, width: Int, height: Int, frameRate: Double, keying: Bool, placement: Placement? = nil, depth: Int = 0) {
        self.depth = depth
        self.screenID = screenID
        self.width = max(16, width)
        self.height = max(16, height)
        self.frameRate = frameRate > 1 ? frameRate : 30
        self.keying = keying
        let fw = CGFloat(max(16, width)), fh = CGFloat(max(16, height))
        if let p = placement, let r = Self.usable(p, frameWidth: fw, frameHeight: fh) {
            // The region's top left lands on the frame's top left; the rest of the screen falls outside.
            picture = CGRect(x: -r.minX, y: fh + r.minY - p.screen.height, width: p.screen.width, height: p.screen.height)
            visible = CGRect(x: 0, y: fh - r.height, width: r.width, height: r.height)
            placed = true
        } else {
            picture = CGRect(x: 0, y: 0, width: fw, height: fh)
            visible = picture
            placed = false
        }
        queue = DispatchQueue(label: "CueScreens.compositor.\(screenID.uuidString.prefix(8))", qos: .userInteractive)
        var p: CVPixelBufferPool?
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: self.width,
            kCVPixelBufferHeightKey as String: self.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey as String: 3] as CFDictionary,
                                attrs as CFDictionary, &p)
        pool = p
    }

    // MARK: Sinks

    func add(_ sink: FrameSink) {
        lock.lock(); defer { lock.unlock() }
        if !sinks.contains(where: { $0 === sink }) { sinks.append(sink) }
    }

    func remove(_ sink: FrameSink) {
        lock.lock(); defer { lock.unlock() }
        sinks.removeAll { $0 === sink }
    }

    // MARK: Running

    /// Starts watching the live state and delivering frames to the sinks.
    @MainActor func start() {
        guard renderer == nil else { return }
        let r = OverlayRenderer(compositor: self)
        renderer = r
        r.start()
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        let interval = 1.0 / frameRate
        t.schedule(deadline: .now(), repeating: .nanoseconds(Int(interval * 1_000_000_000)),
                   leeway: .microseconds(500))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t
        t.resume()
    }

    /// Watches the live state and keeps the layers current, without a timer or sinks: for a screen shown in
    /// another output's stage tile, whose frames that output takes with `frameImage` as it composes its own.
    @MainActor func startLayers() {
        guard renderer == nil else { return }
        let r = OverlayRenderer(compositor: self)
        renderer = r
        r.start()
    }

    /// Stops the timer and the observation. Waits for a frame in progress.
    @MainActor func stop() {
        renderer?.stop()
        renderer = nil
        timer?.cancel()
        timer = nil
        queue.sync {}
    }

    /// Renders the overlay now, on the main actor, without the timer.
    /// For tests and one-off snapshots.
    @MainActor func refreshOverlay() {
        if let renderer {
            renderer.renderNow()
        } else {
            let snapshot = OverlayRenderer(compositor: self)
            snapshot.renderNow()
            snapshot.stop()
        }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        lock.lock()
        let targets = sinks
        let gen = generation
        // Every sink only needs a still picture now and then, and nothing on this screen moves (no video, no
        // camera, no transition part way): the frame would be the last one again, so skip rendering and sending it.
        let every = targets.isEmpty ? nil : targets.map(\.repeatStillEvery).reduce(Double?.some(.infinity)) { a, b in
            guard let a, let b else { return nil }; return min(a, b)
        }
        let still = every != nil && gen == sentGeneration && now - sentAt < every! && isStill(at: now)
        lock.unlock()
        if still { skippedFrames &+= 1; return }
        guard let buffer = renderFrame(hostTime: now) else { return }
        sentGeneration = gen; sentAt = now
        for s in targets { s.deliver(buffer) }
    }

    /// True when what this screen shows can't change by itself: no transition part way and no moving picture.
    /// Called under `lock`.
    private func isStill(at now: CFTimeInterval) -> Bool {
        for track in [mediaTrack, upperTrack] {
            if track.entries.count > 1 { return false }
            for e in track.entries {
                if track.progress(e, now) < 1 { return false }
                if let p = e.picture, !Self.isStill(p) { return false }
            }
        }
        return true
    }

    static func isStill(_ p: Picture) -> Bool {
        switch p {
        case .still: return true
        case .overlay(_, let videos): return videos.isEmpty
        case .canvas(.still, _, _): return true
        case .over(let top, let bottom): return isStill(top) && isStill(bottom)
        case .video, .camera, .ndi, .window, .canvas: return false
        }
    }

    // MARK: Called by the overlay renderer (main actor)

    /// When each layer last changed, and how many pictures it holds, for the self-test.
    var debugLayers: (mediaStart: CFTimeInterval, mediaCount: Int, upperStart: CFTimeInterval, upperCount: Int) {
        lock.lock(); defer { lock.unlock() }
        return (mediaTrack.entries.last?.start ?? 0, mediaTrack.entries.count, upperTrack.entries.last?.start ?? 0, upperTrack.entries.count)
    }

    fileprivate func setLayers(media: (key: AnyHashable?, picture: Picture?, transition: Transition),
                               upper: (key: AnyHashable?, picture: Picture?, transition: Transition),
                               shape: ScreenShape?) {
        lock.lock(); defer { lock.unlock() }
        let now = CACurrentMediaTime()
        generation &+= 1
        mediaTrack.set(key: media.key, picture: media.picture, transition: media.transition, now: now)
        upperTrack.set(key: upper.key, picture: upper.picture, transition: upper.transition, now: now)
        self.shape = shape
    }

    // MARK: Compositing (any thread)

    /// One frame for now: the video under the overlay, dissolving from the
    /// previous state while a transition runs. Nil only if the pool fails.
    func renderFrame(hostTime: CFTimeInterval = CACurrentMediaTime()) -> CVPixelBuffer? {
        guard let pool else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let image = frameImage(hostTime: hostTime)

        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out else { return nil }
        CVBufferSetAttachment(out, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(out, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        // Wait for the GPU, so the bytes are final before a sink reads them.
        let dest = CIRenderDestination(pixelBuffer: out)
        dest.colorSpace = Self.sRGB
        dest.alphaMode = .premultiplied
        do {
            _ = try Self.context.startTask(toRender: image, from: bounds, to: dest, at: .zero).waitUntilCompleted()
        } catch {
            return nil
        }
        return out
    }

    /// The frame for now as a picture in output pixels (origin at zero), not yet rendered: what `renderFrame`
    /// sends, and what a stage tile showing this screen lays in.
    func frameImage(hostTime: CFTimeInterval = CACurrentMediaTime()) -> CIImage {
        lock.lock()
        mediaTrack.holdUntilReady(hostTime)
        mediaTrack.prune(hostTime)
        upperTrack.prune(hostTime)
        let media = mediaTrack, upper = upperTrack, shape = self.shape
        lock.unlock()

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        var image = layerImage(media, opaque: true, at: hostTime)
        image = layerImage(upper, opaque: false, at: hostTime).composited(over: image)
        if let s = shape, !s.isPlain {
            image = ScreenShaping.apply(s, to: image, size: bounds.size, keying: keying)
        }
        if !keying {
            image = image.composited(over: CIImage(color: .black).cropped(to: bounds))
        }
        image = image.cropped(to: visible)
        if placed && !keying { image = image.composited(over: CIImage(color: .black).cropped(to: bounds)) }
        return image
    }

    /// The placement's region in whole pixels, when it lies inside its screen and fits the frame; nil otherwise
    /// (the output then scales the whole screen to fill the frame, as before).
    static func usable(_ p: Placement, frameWidth fw: CGFloat, frameHeight fh: CGFloat) -> CGRect? {
        let r = p.region.integral
        guard p.screen.width >= 16, p.screen.height >= 16, r.width >= 16, r.height >= 16,
              r.minX >= 0, r.minY >= 0, r.maxX <= p.screen.width, r.maxY <= p.screen.height,
              r.width <= fw, r.height <= fh else { return nil }
        return r
    }

    /// Where the 1920 by 1080 canvas sits in the picture, letterboxed (words and overlays keep their places).
    var canvasRect: CGRect { canvasRect(for: canvasSize) }

    func canvasRect(for designSize: CGSize) -> CGRect {
        let s = min(picture.width / designSize.width, picture.height / designSize.height)
        let w = designSize.width * s, h = designSize.height * s
        return CGRect(x: picture.midX - w / 2, y: picture.midY - h / 2, width: w, height: h)
    }

    /// Where the media layer draws: the 1920 by 1080 design scaled to cover a placed picture (as the canvas does for
    /// windows), the overflow cropped; the letterboxed canvas otherwise, as before.
    var mediaRect: CGRect {
        guard placed else { return canvasRect }
        let s = max(picture.width / canvasSize.width, picture.height / canvasSize.height)
        let w = canvasSize.width * s, h = canvasSize.height * s
        return CGRect(x: picture.midX - w / 2, y: picture.midY - h / 2, width: w, height: h)
    }

    /// One layer at `now`: each picture still showing, drawn part way through
    /// its change (`Transition.look`, as the screens draw it).
    private func layerImage(_ track: LayerTrack, opaque: Bool, at now: CFTimeInterval) -> CIImage {
        var out = CIImage.empty()
        let list = track.entries
        for (i, e) in list.enumerated() {
            guard let pic = e.picture else { continue }
            let next = i + 1 < list.count ? list[i + 1] : nil
            let look = Transition.look(own: e.transition, enter: track.progress(e, now),
                                       next: next?.transition, exit: next.map { track.progress($0, now) },
                                       nextIsEmpty: next.map { $0.picture == nil } ?? false, opaque: opaque)
            guard look.visible else { continue }
            let img = apply(look, to: image(of: pic, at: now))
            let mixes = !opaque && i > 0 && next == nil && (e.transition.kind == .dissolve || e.transition.kind == .zoom) && look.opacity < 1
            if mixes {
                // An even mix of the two pictures, so what both show stays put.
                let f = CIFilter.additionCompositing()
                f.inputImage = img
                f.backgroundImage = out
                out = f.outputImage ?? img.composited(over: out)
            } else {
                out = img.composited(over: out)
            }
        }
        return out
    }

    private func image(of pic: Picture, at now: CFTimeInterval) -> CIImage {
        switch pic {
        case .still(let img): return img
        case .over(let top, let bottom): return image(of: top, at: now).composited(over: image(of: bottom, at: now))
        case .video(let feed): return feed.frame(hostTime: now).map { videoImage($0) } ?? .empty()
        case .camera(let id): return CameraCaptures.frame(id).map { videoImage($0) } ?? .empty()
        case .ndi(let f): return f.frame().map { videoImage($0) } ?? .empty()
        case .window(let f): return f.frame().map { videoImage($0, fit: true) } ?? .empty()
        case .canvas(let src, let c, let part):
            let img: CIImage?
            switch src {
            case .feed(let f): img = f.frame(hostTime: now).map { CIImage(cvPixelBuffer: $0) }
            case .loop(let path): img = CanvasPlayers.shared.frame(path, hostTime: now).map { CIImage(cvPixelBuffer: $0) }
            case .still(let i): img = i
            case .camera(let id): img = CameraCaptures.frame(id).map { CIImage(cvPixelBuffer: $0) }
            case .ndi(let f): img = f.frame().map { CIImage(cvPixelBuffer: $0) }
            case .window(let f): img = f.frame().map { CIImage(cvPixelBuffer: $0) }
            }
            return img.map { CanvasCompositing.image($0, canvas: c, part: part, in: placed ? picture : canvasRect) } ?? .empty()
        case .overlay(let overlay, let videos):
            var img = CIImage.empty()
            for v in videos {
                if let other = v.screen {
                    // Another screen's whole frame, fitted in its tile on black (as `CanvasFit` draws it on a display).
                    let e = CGRect(x: 0, y: 0, width: other.width, height: other.height)
                    let s = min(v.rect.width / e.width, v.rect.height / e.height)
                    let w = e.width * s, h = e.height * s
                    img = other.frameImage(hostTime: now)
                        .transformed(by: CGAffineTransform(scaleX: s, y: s))
                        .transformed(by: CGAffineTransform(translationX: v.rect.midX - w / 2, y: v.rect.midY - h / 2))
                        .composited(over: CIImage(color: .black).cropped(to: v.rect))
                        .cropped(to: v.rect)
                        .composited(over: img)
                    continue
                }
                guard let pb = v.frame(now) else { continue }
                let src = CIImage(cvPixelBuffer: pb)
                let e = src.extent
                guard e.width > 0, e.height > 0 else { continue }
                if v.camera != nil {
                    // A camera fills its tile, cropped, as it does on a screen.
                    let s = max(v.rect.width / e.width, v.rect.height / e.height)
                    let w = e.width * s, h = e.height * s
                    img = src.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                        .transformed(by: CGAffineTransform(scaleX: s, y: s))
                        .transformed(by: CGAffineTransform(translationX: v.rect.midX - w / 2, y: v.rect.midY - h / 2))
                        .cropped(to: v.rect)
                        .composited(over: img)
                    continue
                }
                img = src.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                    .transformed(by: CGAffineTransform(scaleX: v.rect.width / e.width, y: v.rect.height / e.height))
                    .transformed(by: CGAffineTransform(translationX: v.rect.minX, y: v.rect.minY))
                    .composited(over: img)
            }
            return overlay.composited(over: img)
        }
    }

    /// `Transition.Look` in output pixels (Core Image's y runs up).
    private func apply(_ look: Transition.Look, to src: CIImage) -> CIImage {
        let r = canvasRect
        var img = src
        if abs(look.scale - 1) > 0.0001 {
            img = img.transformed(by: CGAffineTransform(translationX: -r.midX, y: -r.midY)
                .concatenating(CGAffineTransform(scaleX: look.scale, y: look.scale))
                .concatenating(CGAffineTransform(translationX: r.midX, y: r.midY)))
        }
        if look.offset != .zero {
            img = img.transformed(by: CGAffineTransform(translationX: look.offset.dx * r.width, y: -look.offset.dy * r.height))
        }
        if let v = look.reveal {
            img = img.cropped(to: CGRect(x: r.minX + v.minX * r.width, y: r.minY + (1 - v.maxY) * r.height,
                                         width: v.width * r.width, height: v.height * r.height))
        }
        if look.opacity < 0.999 {
            let a = CGFloat(max(0, look.opacity))
            let f = CIFilter.colorMatrix()
            f.inputImage = img
            f.rVector = CIVector(x: a, y: 0, z: 0, w: 0)
            f.gVector = CIVector(x: 0, y: a, z: 0, w: 0)
            f.bVector = CIVector(x: 0, y: 0, z: a, w: 0)
            f.aVector = CIVector(x: 0, y: 0, z: 0, w: a)
            img = f.outputImage ?? img
        }
        return img
    }

    /// The player's frame, aspect filled into the canvas.
    /// A frame filling the canvas, or fitted inside it (`fit`: an app's window, so nothing is cut off).
    private func videoImage(_ pb: CVPixelBuffer, fit: Bool = false) -> CIImage {
        let src = CIImage(cvPixelBuffer: pb)
        let r = fit ? canvasRect : mediaRect
        let e = src.extent
        guard e.width > 0, e.height > 0 else { return .empty() }
        let s = fit ? min(r.width / e.width, r.height / e.height) : max(r.width / e.width, r.height / e.height)
        let w = e.width * s, h = e.height * s
        return src
            .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: s, y: s))
            .transformed(by: CGAffineTransform(translationX: r.midX - w / 2, y: r.midY - h / 2))
            .cropped(to: placed ? picture : r)
    }

    /// Places the rendered overlay (already canvas sized in pixels) on the canvas.
    fileprivate func overlayImage(_ cg: CGImage, media: Bool = false, designSize: CGSize = canvasSize) -> CIImage {
        let r = media ? mediaRect : canvasRect(for: designSize)
        let img = CIImage(cgImage: cg)
        let sx = r.width / CGFloat(cg.width), sy = r.height / CGFloat(cg.height)
        return img.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY))
    }
}

// MARK: - Overlay rendering on the main actor

/// Re-renders `CompositeOverlay` when anything it shows changes.
@MainActor
private final class OverlayRenderer {
    unowned let compositor: FrameCompositor
    private var running = false
    private var pending = false
    private var clock: Timer?
    private var generation = 0
    /// Draws 30 times a second while words build or keep moving.
    private var buildTimer: Timer?
    private var movingUntil: Date?
    /// A clock or timer token is showing: redraw once a second, as stage screens do.
    private var ticks = false

    init(compositor: FrameCompositor) {
        self.compositor = compositor
    }

    func start() {
        running = true
        renderNow()
        // Common modes, so stage clocks keep ticking while a menu is open.
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.running, self.isStage || self.ticks else { return }
                self.render(transition: 0)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }

    func stop() {
        running = false
        generation += 1
        clock?.invalidate()
        clock = nil
        buildTimer?.invalidate()
        buildTimer = nil
        for m in held { ElementPlayers.shared.release(m) }
        held = []
        for m in heldFeeds { FillFeeds.shared.release(m) }
        heldFeeds = []
        for id in heldCameras { CameraCaptures.existing(id)?.release() }
        heldCameras = []
        for t in screenTiles.values { t.stop() }
        screenTiles = [:]
    }

    /// Videos placed on the slides showing, kept playing for this output.
    private var held: [MediaRef] = []
    private var heldFeeds: [MediaRef] = []
    private var heldCameras: [String] = []              // a stage layout's camera tiles
    /// A stage layout's screen tiles: each screen's own compositor, at the tile's size, keyed by screen and size.
    private var screenTiles: [String: FrameCompositor] = [:]
    private var lastSlideKey: AnyHashable?
    private var lastAnnounceKey: AnyHashable?
    private var lastMediaKey: AnyHashable?
    private var lastUpperKey: AnyHashable?

    private var screen: ScreenConfig? { Store.shared.show.screens.first { $0.id == compositor.screenID } }
    private var isStage: Bool { screen?.role == .stage }

    /// Reads everything the overlay depends on, so observation sees it.
    private func touch() {
        let live = Live.shared, store = Store.shared
        _ = live.slide; _ = live.announcement; _ = live.media; _ = live.videoInput; _ = live.props
        _ = live.message; _ = live.stageMessage; _ = live.logo; _ = live.timers
        _ = live.mediaTransitionNow; _ = live.slideTransitionNow
        _ = live.canvasMedia; _ = live.stageLayouts
        _ = store.show; _ = store.presentations
        _ = TestPatterns.shared.active
        _ = live.slideClicks
    }

    private func observe() {
        guard running else { return }
        let gen = generation
        withObservationTracking { touch() } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.running, self.generation == gen else { return }
                    self.scheduleRender()
                }
            }
        }
    }

    /// Coalesces a burst of changes into one render on the next run loop turn.
    private func scheduleRender() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.pending = false
                guard self.running else { return }
                self.renderNow()
            }
        }
    }

    /// Renders and starts watching again (observation fires once per change).
    func renderNow() {
        generation += 1
        observe()
        render(transition: nil)
    }

    /// `cut` is for the stage clock's once a second refresh: no transition.
    private func render(transition: Double?) {
        let c = compositor
        let live = Live.shared, store = Store.shared
        let look = store.liveLook(for: c.screenID)
        let screen = self.screen
        let stageLayout = isStage ? store.effectiveStageLayout(for: screen) : nil
        let designSize = stageLayout?.size ?? canvasSize
        let r = c.canvasRect(for: designSize)

        // Everything above the media layer, drawn by SwiftUI with the placed
        // videos left out (they are laid in frame by frame underneath).
        // Stage screens draw their live items; presentation screens draw a
        // snapshot of what is live. Nothing is drawn when nothing is up:
        // `ImageRenderer` hands back an old, uncleared picture for a view that
        // draws nothing (a cleared output showed words from minutes before).
        let snapshot = isStage ? nil : OverlaySnapshot.take(screenID: c.screenID)
        let scale = r.width / designSize.width
        var overlay = CIImage.empty()
        var content: AnyView?
        if let stageLayout {
            content = AnyView(OverlayStage(layout: stageLayout).environment(\.fillDepth, c.depth))
        } else if let snapshot, !snapshot.isEmpty {
            content = AnyView(SnapshotOverlay(snapshot: snapshot))
        }
        if let content,
           let cg = Self.draw(AnyView(content.environment(\.buildNow, Date()).environment(\.screenContext, c.screenID)),
                              scale: scale, designSize: designSize) {
            overlay = c.overlayImage(cg, designSize: designSize)
        }

        // The media layer, keyed by what it shows.
        var mediaKey: AnyHashable? = nil
        var mediaPicture: FrameCompositor.Picture? = nil
        let screenCanvas = store.mediaCanvas(forScreen: screen?.id)
        let bottom = isStage ? (media: nil, input: nil) : live.bottomLayers(look: look, canvas: screenCanvas)
        if !isStage, look.layers.contains(.media), let canvas = screenCanvas, let m = live.media(onCanvas: canvas) {
            // This screen's slice of its canvas.
            mediaKey = AnyHashable([m.id, canvas.id])
            let own = live.canvasMedia[canvas.id] != nil
            let part = screen?.canvasPart ?? CanvasPart()
            switch m.kind {
            case .video:
                // The canvas's own clip, or the deck's video (a mirror at the canvas's shape when its adjust needs one).
                switch CanvasVideo.source(m, part: part, own: own) {
                case .clip(let k)?: mediaPicture = c.keying ? nil : .canvas(.loop(k), canvas, part)
                case .deck(let slot)?: mediaPicture = c.keying ? nil : .canvas(.feed(slot.feed), canvas, part)
                case nil: break
                }
            case .image:
                // An adjusted picture is fitted, moved and coloured across the whole canvas first (it then has the
                // canvas's shape, so placing it crops nothing); a plain one fills the canvas as it is.
                let still = CanvasCompositing.adjustedStill(m, part: part, scale: CanvasCompositing.stillScale(part.canvasDesignSize(), upTo: scale))
                    ?? ImageCache.shared.image(m.path)
                if let img = still, let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    mediaPicture = .canvas(.still(CIImage(cgImage: cg)), canvas, part)
                }
            case .color:
                mediaPicture = .still(CIImage(color: CIColor(cgColor: (RGBA(hex: m.path) ?? .black).color.cgColor ?? .black)).cropped(to: c.placed ? c.picture : r))
            case .camera: mediaPicture = c.keying ? nil : .canvas(.camera(CameraCaptures.id(of: m)), canvas, part)
            case .ndi: mediaPicture = c.keying ? nil : .canvas(.ndi(NDIFeed.feed(for: m)), canvas, part)
            case .window: mediaPicture = c.keying ? nil : .canvas(.window(WindowFeed.feed(for: m)), canvas, part)
            case .audio, .web: mediaKey = nil
            }
        } else if !isStage, screenCanvas == nil, look.layers.contains(.media), let m = live.media ?? (live.logo ? store.show.logo : nil) {
            mediaKey = AnyHashable(m.id)
            switch m.kind {
            case .video:
                if let slot = MediaDeck.shared.slotIfShowing(m) {
                    mediaPicture = c.keying ? nil : .video(slot.feed)
                } else if let still = AdjustedImages.shared.image(m, size: canvasSize, scale: scale),
                          let cg = still.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    mediaPicture = .still(c.overlayImage(cg, media: true))          // a video logo, as its still
                }
            case .camera: mediaPicture = c.keying ? nil : .camera(CameraCaptures.id(of: m))
            case .ndi: mediaPicture = c.keying ? nil : .ndi(NDIFeed.feed(for: m))
            case .window: mediaPicture = c.keying ? nil : .window(WindowFeed.feed(for: m))
            case .color:
                mediaPicture = .still(CIImage(color: CIColor(cgColor: (RGBA(hex: m.path) ?? .black).color.cgColor ?? .black)).cropped(to: c.placed ? c.picture : r))
            case .image:
                if let img = AdjustedImages.shared.image(m, size: canvasSize, scale: scale),
                   let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    mediaPicture = .still(c.overlayImage(cg, media: true))
                }
            case .audio, .web: mediaKey = nil
            }
        }
        // The video input layer, under the media layer: it shows when the media layer has nothing here, or has
        // media with see-through parts (`Live.bottomLayers`). Then the two are one picture with one key, so a
        // logo fading in or out over the camera leaves the camera whole underneath.
        if let m = bottom.input {
            var inputPicture: FrameCompositor.Picture? = nil
            var inputKey: AnyHashable? = AnyHashable(m.id)
            switch m.kind {
            case .camera: inputPicture = c.keying ? nil : .camera(CameraCaptures.id(of: m))
            case .ndi: inputPicture = c.keying ? nil : .ndi(NDIFeed.feed(for: m))
            case .window: inputPicture = c.keying ? nil : .window(WindowFeed.feed(for: m))
            default: inputKey = nil
            }
            if let inputKey {
                if mediaKey == nil {
                    mediaKey = inputKey
                    mediaPicture = inputPicture
                } else {
                    mediaKey = AnyHashable([mediaKey, inputKey])
                    if let top = mediaPicture, let under = inputPicture { mediaPicture = .over(top, under) }
                    else { mediaPicture = mediaPicture ?? inputPicture }
                }
            }
        }

        // Placed videos on the live slide and announcement.
        var placed: [(MediaRef, Box)] = []
        if !isStage {
            if look.layers.contains(.slide), look.themeID == nil, let ps = live.currentSlide { placed += Self.videos(ps.slide) }
            if look.layers.contains(.announcements), let ps = live.playSlide(live.announcement) { placed += Self.videos(ps.slide) }
        }
        let newHeld = placed.map(\.0)
        for (m, b) in placed { _ = ElementPlayers.shared.retain(m, size: CGSize(width: b.w, height: b.h)) }
        for m in held { ElementPlayers.shared.release(m) }
        held = newHeld
        func rect(_ b: Box) -> CGRect {
            CGRect(x: r.minX + b.x * scale, y: r.minY + (designSize.height - b.y - b.h) * scale,
                   width: b.w * scale, height: b.h * scale)
        }
        var feeds: [FrameCompositor.PlacedFeed] = placed.compactMap { m, b in
            ElementPlayers.shared.feed(m).map { FrameCompositor.PlacedFeed(feed: $0, rect: rect(b)) }
        }

        // A stage layout's camera tiles: each camera held while the layout shows it, its frames laid under the
        // picture (which leaves a hole there) every frame.
        let cams = FrameCompositor.cameraTiles(stageLayout)
        let camIDs = cams.map(\.0)
        for id in camIDs { CameraCaptures.capture(id).retain() }
        for id in heldCameras { CameraCaptures.existing(id)?.release() }
        heldCameras = camIDs
        feeds += cams.map { FrameCompositor.PlacedFeed(camera: $0.0, rect: rect($0.1)) }

        // A stage layout's screen tiles: the screen's whole frame from its own compositor, the same picture its
        // outputs send (media, video input, words, props and placed videos, live), laid under the hole the
        // tile leaves, every frame. Drawing the screen into this picture instead left out its video layers.
        var tiles: [String: FrameCompositor] = [:]
        for (id, b) in FrameCompositor.screenTiles(stageLayout, own: c.screenID, depth: c.depth) {
            let tile = rect(b)
            let shown = store.show.screens.first { $0.id == id }?.previewSize ?? canvasSize
            let s = min(tile.width / max(1, shown.width), tile.height / max(1, shown.height))
            let w = max(16, Int((shown.width * s).rounded())), h = max(16, Int((shown.height * s).rounded()))
            let key = "\(id.uuidString) \(w)x\(h)"
            let other = tiles[key] ?? screenTiles[key] ?? {
                let o = FrameCompositor(screenID: id, width: w, height: h, frameRate: c.frameRate, keying: false, depth: c.depth + 1)
                o.startLayers()
                return o
            }()
            tiles[key] = other
            feeds.append(FrameCompositor.PlacedFeed(screen: other, rect: tile))
        }
        for (key, old) in screenTiles where tiles[key] == nil { old.stop() }
        screenTiles = tiles

        // The upper layers change with the slide's transition when the slide
        // changed, the announcement's when that did, else the show's.
        let slideKey: AnyHashable? = live.currentSlide.map { AnyHashable([AnyHashable($0.slide.id), AnyHashable(store.show.lookID)]) }
        let announceKey: AnyHashable? = live.playSlide(live.announcement).map { AnyHashable($0.slide.id) }
        // A screen's own fades win over everything else.
        let ownWords = screen?.slideTransition
        var upperTransition = ownWords ?? store.show.slideTransition
        if slideKey != lastSlideKey {
            // Build out, or a lower third's own motion, is the change.
            upperTransition = snapshot?.leaving != nil || snapshot?.slide?.lowerThird != nil ? .cut : ownWords ?? live.slideTransitionNow
        }
        else if announceKey != lastAnnounceKey { upperTransition = ownWords ?? live.announceTransitionNow }
        lastSlideKey = slideKey
        lastAnnounceKey = announceKey
        let upperKey: AnyHashable = isStage ? AnyHashable("stage")
            : AnyHashable([slideKey, announceKey, AnyHashable(live.props), AnyHashable(live.message?.text), AnyHashable(store.show.lookID),
                           AnyHashable(TestPatterns.shared.active[c.screenID])])

        // Hold the live feeds the objects fill with while this output shows them.
        let fillFeeds = snapshot?.feeds ?? []
        for m in fillFeeds { FillFeeds.shared.retain(m) }
        for m in heldFeeds { FillFeeds.shared.release(m) }
        heldFeeds = fillFeeds
        keepDrawingWhileMoving(snapshot?.movingUntil)
        ticks = snapshot?.ticks ?? false

        // A redraw for a clock or a text build cuts only what didn't change: a change it happens to catch first
        // still gets its transition.
        let mediaCut = transition == 0 && mediaKey == lastMediaKey
        let upperCut = isStage || (transition == 0 && upperKey == lastUpperKey)
        lastMediaKey = mediaKey
        lastUpperKey = upperKey
        c.setLayers(media: (mediaKey, mediaPicture, mediaCut ? .cut : screen?.mediaTransition ?? live.mediaTransitionNow),
                    upper: (upperKey, .overlay(overlay, videos: feeds), upperCut ? .cut : upperTransition),
                    shape: screen?.shape)
    }

    /// Text builds have no timeline in a rendered frame: draw again until the words stop, then once more. The main
    /// thread can be busy for longer than a build (every screen laying out a long verse at once), so the last frame
    /// drawn may be from part way through; the frame after the end is the finished one, and it is the one that stays.
    private func keepDrawingWhileMoving(_ until: Date?) {
        movingUntil = until
        guard let until, until > Date() else {
            buildTimer?.invalidate(); buildTimer = nil
            return
        }
        guard buildTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.running else { return }
                guard let u = self.movingUntil, u > Date() else {
                    self.buildTimer?.invalidate(); self.buildTimer = nil
                    // The words have stopped: draw them finished.
                    if self.movingUntil != nil { self.render(transition: 0) }
                    return
                }
                self.render(transition: 0)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        buildTimer = t
    }

    /// Draws `content` (canvas sized) into a bitmap made and cleared here,
    /// never into one `ImageRenderer` keeps and reuses.
    static func draw(_ content: AnyView, scale: CGFloat, designSize: CGSize) -> CGImage? {
        let w = Int((designSize.width * scale).rounded()), h = Int((designSize.height * scale).rounded())
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: FrameCompositor.sRGB,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        let renderer = ImageRenderer(content: content.frame(width: designSize.width, height: designSize.height))
        renderer.proposedSize = ProposedViewSize(designSize)
        renderer.render { _, paint in
            ctx.scaleBy(x: scale, y: scale)
            paint(ctx)
        }
        return ctx.makeImage()
    }

    private static func videos(_ slide: Slide) -> [(MediaRef, Box)] {
        slide.elements.compactMap { e in
            guard e.kind == .media, let m = e.media, m.kind == .video else { return nil }
            return (m, e.box)
        }
    }
}

extension FrameCompositor {
    /// The cameras a stage layout's tiles show, and where.
    static func cameraTiles(_ layout: StageLayout?) -> [(String, Box)] {
        (layout?.items ?? []).compactMap { i in i.kind == .camera ? i.cameraID.map { ($0, i.box) } : nil }
    }

    /// The screens a stage layout's tiles show on an output at `depth`, and where. A tile showing its own screen,
    /// a screen that isn't there, or one nested too deep draws its stand-in instead, as on the displays.
    @MainActor static func screenTiles(_ layout: StageLayout?, own: UUID?, depth: Int) -> [(UUID, Box)] {
        (layout?.items ?? []).compactMap { i in showsScreen(i, own: own, depth: depth) ? i.screenID.map { ($0, i.box) } : nil }
    }

    /// True when an output lays this tile's screen in from that screen's compositor.
    @MainActor static func showsScreen(_ item: StageItem, own: UUID?, depth: Int) -> Bool {
        guard item.kind == .screen, let id = item.screenID, id != own, depth < 2 else { return false }
        return Store.shared.show.screens.contains { $0.id == id }
    }

    /// Draws a view as the outputs do (for the self-tests).
    @MainActor static func drawForTest(_ content: AnyView, scale: CGFloat, designSize: CGSize) -> CGImage? {
        OverlayRenderer.draw(content, scale: scale, designSize: designSize)
    }
}
