import Foundation
import SwiftUI
import AVFoundation
import CoreImage

// MARK: - Canvases: content across several screens, and different media on different screens
//
// A canvas is a media surface of any size, as Resolume's composition or ProVideoPlayer's canvas: one 5760 by 1080
// picture stretched across three LED walls, say. Each screen chooses a canvas and the part of it it shows; the
// canvas's media plays once and every screen on it shows its own slice, in step. A canvas plays its own media, or,
// with nothing of its own, the show's main media layer stretched across it. A screen on no canvas works as before.
// Words, overlays and messages stay per screen, from its look: only the media layer comes from the canvas.

struct MediaCanvas: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var width: Int = 5760
    var height: Int = 1080
    var followsMain = true               // with no media of its own, the main media layer across the whole canvas
    var spans = true                     // off, each screen on it shows its own media, as if it weren't on a canvas

    init(name: String, width: Int = 5760, height: Int = 1080) { self.name = name; self.width = width; self.height = height }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Canvas"
        width = max(16, (try? c.decode(Int.self, forKey: .width)) ?? 5760)
        height = max(16, (try? c.decode(Int.self, forKey: .height)) ?? 1080)
        followsMain = (try? c.decode(Bool.self, forKey: .followsMain)) ?? true
        spans = (try? c.decode(Bool.self, forKey: .spans)) ?? true
    }
    var aspect: Double { Double(width) / Double(max(1, height)) }
    var sizeText: String { "\(width) × \(height)" }
}

/// The part of its canvas a screen shows, 0...1 of the canvas's width and height (top left origin).
struct CanvasPart: Codable, Hashable {
    var x: Double = 0, y: Double = 0, w: Double = 1, h: Double = 1
    var isWhole: Bool { x == 0 && y == 0 && w == 1 && h == 1 }
    /// The n-th of `count` equal slices across, as LED walls or projectors side by side usually are.
    static func slice(_ i: Int, of count: Int) -> CanvasPart {
        let n = max(1, count)
        return CanvasPart(x: Double(min(i, n - 1)) / Double(n), y: 0, w: 1 / Double(n), h: 1)
    }
    /// The whole canvas in the space a screen is drawn in (1920 by 1080 points): the size at which this part
    /// fills the screen. A canvas the screen's size is the screen's own size.
    func canvasDesignSize(_ screen: CGSize = canvasSize) -> CGSize {
        CGSize(width: screen.width / max(0.01, w), height: screen.height / max(0.01, h))
    }
}

extension Store {
    func canvas(_ id: UUID?) -> MediaCanvas? { id.flatMap { i in show.canvases.first { $0.id == i } } }
    /// The canvas a screen's media layer comes from right now: none while its canvas isn't spanning.
    func mediaCanvas(forScreen id: UUID?) -> MediaCanvas? {
        canvas(show.screens.first { $0.id == id }?.canvasID).flatMap { $0.spans ? $0 : nil }
    }
}

extension Store {
    /// The whole-canvas sizes (screen points) the screens on canvas `id` draw it at: one for a canvas cut into
    /// equal parts, the screen's own size with no screen on it.
    func canvasDesignSizes(_ id: UUID) -> [CGSize] {
        let sizes = show.screens.filter { $0.canvasID == id }.map { ($0.canvasPart ?? CanvasPart()).canvasDesignSize() }
        var out: [CGSize] = []
        for s in sizes where !out.contains(where: { CanvasVideo.sameShape($0, s) }) { out.append(s) }
        return out.isEmpty ? [canvasSize] : out
    }
    /// The canvas player keys canvas `id` uses for its own clip `m`.
    func canvasClipKeys(_ id: UUID, _ m: MediaRef) -> [String] { canvasDesignSizes(id).map { CanvasPlayers.key(m, design: $0) } }
}

extension Live {
    nonisolated(unsafe) static var canvasReleaseGeneration = 0
    /// What a canvas shows now: its own media, else (when it follows) the main media layer.
    func media(onCanvas c: MediaCanvas) -> MediaRef? {
        if let m = canvasMedia[c.id] { return m }
        return c.followsMain ? (media ?? (logo ? Store.shared.show.logo : nil)) : nil
    }
    /// Players for canvas videos nothing plays any more are let go once the fade out is over
    /// (each held a looping AVPlayer forever before). Called whenever `canvasMedia` changes.
    func releaseUnusedCanvasPlayers() {
        // After the longest media fade any screen uses, and only for the newest change: an earlier change's
        // release used to let go of a clip still fading out of a later change, which then dropped to black.
        let store = Store.shared
        let fade = ([clearFade.seconds, store.show.mediaTransition.seconds] + store.show.screens.compactMap { $0.mediaTransition?.seconds }).max() ?? 0
        Self.canvasReleaseGeneration += 1
        let generation = Self.canvasReleaseGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + fade + 3.5) {
            MainActor.assumeIsolated {
                guard generation == Live.canvasReleaseGeneration else { return }
                let inUse = Live.shared.canvasMedia.flatMap { id, m in m.kind == .video ? Store.shared.canvasClipKeys(id, m) : [] }
                CanvasPlayers.shared.keep(only: Set(inUse))
            }
        }
    }
    func playOnCanvas(_ id: UUID, _ m: MediaRef?) {
        if let m { canvasMedia[id] = m } else { canvasMedia[id] = nil }
        if let m, m.kind == .video { for d in Store.shared.canvasDesignSizes(id) { CanvasPlayers.shared.prepare(m, design: d) } }
        // A camera a canvas plays on its own runs while it's there (only the media layer's camera ran before).
        let store = Store.shared
        CanvasCameras.update(canvasMedia, fade: ([clearFade.seconds, store.show.mediaTransition.seconds] + store.show.screens.compactMap { $0.mediaTransition?.seconds }).max() ?? 0)
    }
}

/// Players for canvas videos. Each is keyed by `CanvasPlayers.key(_:design:)`: the file's path for a clip with no
/// picture change, else the path, its adjust and the whole canvas's size, because an adjusted clip is fitted, moved
/// and coloured across the whole canvas inside its player (an `AVVideoComposition` the canvas's shape), so every
/// screen on the canvas shows its slice of one adjusted picture and the fill that places it crops nothing.
///
/// Two kinds:
/// - A canvas's own clip loops on its own player. Every screen on the canvas shares it, so the slices stay frame
///   for frame in step.
/// - A main-layer video with a picture change, on a canvas of another shape than the screen, plays a mirror: a
///   second, muted player of the same file at the canvas's shape, kept at the media deck's time and rate (the
///   deck's own frames are adjusted at 16:9, which a canvas of another shape would crop). It follows the deck's
///   pauses, seeks, loops and holds, and is let go a few seconds after the deck stops showing that video.
///
/// Each player item gets its frame output for the frame outputs (NDI, DeckLink, Lights) as soon as it exists.
final class CanvasPlayers: @unchecked Sendable {
    static let shared = CanvasPlayers()
    private let lock = NSRecursiveLock()   // the item watcher can fire while prepare holds it

    private final class Entry {
        let path: String
        let player: AVPlayer
        var looper: AVPlayerLooper?
        var outputs: [ObjectIdentifier: AVPlayerItemVideoOutput] = [:]
        var last: CVPixelBuffer?
        var watcher: NSKeyValueObservation?
        var follows: MediaRef?              // a mirror: the main-layer media whose deck player it keeps time with
        var gone: CFTimeInterval?           // a mirror: since when the deck no longer shows its media
        var synced: CFTimeInterval = -1     // a mirror: when it was last put to the deck's time
        init(path: String, player: AVPlayer) { self.path = path; self.player = player }
    }
    private var entries: [String: Entry] = [:]
    private var mirrorTimer: Timer?

    /// The key a canvas video plays under: its path when its picture is unchanged, else its path, adjust and the
    /// whole canvas's size in screen points.
    static func key(_ m: MediaRef, design: CGSize) -> String {
        guard let a = m.adjust, a.changesPicture else { return m.path }
        return "\(m.path)|\(Int(design.width.rounded()))x\(Int(design.height.rounded()))|\(a.hashValue)"
    }
    /// The pixel size an adjusted canvas clip is rendered at: the whole canvas at one pixel per screen point (as the
    /// media deck renders a screen's 1920 by 1080), smaller for canvases past 8192 pixels a side; even, for the codecs.
    static func renderSize(design: CGSize) -> CGSize {
        let s = CanvasCompositing.stillScale(design, upTo: 1)
        func even(_ v: CGFloat) -> CGFloat { max(16, (v * s / 2).rounded() * 2) }
        return CGSize(width: even(design.width), height: even(design.height))
    }
    /// An item for `m` whose frames are adjusted across a whole canvas of `design` points; a plain item without an adjust.
    private static func item(_ url: URL, _ m: MediaRef?, design: CGSize) -> AVPlayerItem {
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        if let a = m?.adjust, a.changesPicture {
            let size = renderSize(design: design)
            item.videoComposition = MediaFilter.composition(for: asset, a, renderSize: size, pointScale: size.width / max(1, design.width))
        }
        return item
    }

    /// The canvas's own clip at its path, unadjusted (kept for callers that only know a path).
    @discardableResult func prepare(_ path: String) -> AVPlayer {
        prepare(path: path, key: path, media: nil, design: canvasSize)
    }
    /// A canvas's own clip `m` on a canvas whose whole picture is `design` points: its key.
    @discardableResult func prepare(_ m: MediaRef, design: CGSize) -> String {
        let k = Self.key(m, design: design)
        prepare(path: m.path, key: k, media: m, design: design)
        return k
    }
    @discardableResult private func prepare(path: String, key: String, media: MediaRef?, design: CGSize) -> AVPlayer {
        lock.lock(); defer { lock.unlock() }
        if let e = entries[key] { return e.player }
        let q = AVQueuePlayer()
        q.isMuted = true
        let e = Entry(path: path, player: q)
        // A soft-looped file loops from its soft-looped copy (the players stay keyed by the file's own path).
        e.looper = AVPlayerLooper(player: q, templateItem: Self.item(SoftLoop.shared.playableURL(path), media, design: design))
        entries[key] = e
        watch(key, e)
        q.play()
        return q
    }
    /// The looper makes its copies of the clip a moment after it starts: give each one its frame output the
    /// moment it becomes the player's item, so the outputs have the clip's very first frame.
    private func watch(_ key: String, _ e: Entry) {
        e.watcher = e.player.observe(\.currentItem, options: [.initial, .new]) { [weak self, weak e] player, _ in
            guard let self, let e, let it = player.currentItem else { return }
            self.lock.lock(); self.attachOutputs(e, items: [it] + (e.looper?.loopingPlayerItems ?? [])); self.lock.unlock()
        }
    }
    private func attachOutputs(_ e: Entry, items: [AVPlayerItem]) {
        for it in items where e.outputs[ObjectIdentifier(it)] == nil {
            let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ])
            it.add(o); e.outputs[ObjectIdentifier(it)] = o
        }
    }

    /// The main-layer video `m`, adjusted across a whole canvas of `design` points, kept in step with the media
    /// deck's player for it: its key.
    @MainActor @discardableResult func mirror(_ m: MediaRef, design: CGSize) -> String {
        let k = "main|\(m.id)|" + Self.key(m, design: design)
        lock.lock(); defer { lock.unlock() }
        if entries[k] != nil { return k }
        let p = AVPlayer()
        p.isMuted = true
        p.actionAtItemEnd = .pause
        p.automaticallyWaitsToMinimizeStalling = false      // so it can be set to the deck's time at a host time
        let item = Self.item(SoftLoop.shared.url(for: m), m, design: design)
        if let out = m.adjust?.outPoint, out > (m.adjust?.inPoint ?? 0) {
            item.forwardPlaybackEndTime = CMTime(seconds: out, preferredTimescale: 600)
        }
        p.replaceCurrentItem(with: item)
        let e = Entry(path: m.path, player: p)
        e.follows = m
        entries[k] = e
        watch(k, e)
        syncMirrors()
        if mirrorTimer == nil {
            let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.syncMirrors() } }
            RunLoop.main.add(t, forMode: .common)
            mirrorTimer = t
        }
        return k
    }

    /// Each mirror to its deck player's time and rate; a mirror whose video the deck no longer shows pauses, and is
    /// let go 3 s later (after any fade out).
    @MainActor func syncMirrors() {
        lock.lock(); defer { lock.unlock() }
        let now = CACurrentMediaTime()
        for (k, e) in entries {
            guard let m = e.follows else { continue }
            guard let slot = MediaDeck.shared.slotIfShowing(m) else {
                e.player.pause()
                if let g = e.gone { if now - g > 3 { drop(k) } } else { e.gone = now }
                continue
            }
            e.gone = nil
            if Self.follow(e.player, slot.player, since: now - e.synced) { e.synced = now }
        }
        if !entries.values.contains(where: { $0.follows != nil }) { mirrorTimer?.invalidate(); mirrorTimer = nil }
    }
    /// Puts `dst` to `src`'s time and rate when they differ by more than a frame or two. Not again within half a
    /// second of the last time (a seek takes a moment to show in `currentTime`). True when it moved `dst`.
    static func follow(_ dst: AVPlayer, _ src: AVPlayer, since last: CFTimeInterval = .infinity) -> Bool {
        guard last > 0.5, dst.currentItem?.status == .readyToPlay, src.currentItem?.status == .readyToPlay else { return false }
        let st = src.currentTime(), dt = dst.currentTime()
        guard st.isNumeric, dt.isNumeric else { return false }
        let drift = abs(st.seconds - dt.seconds)
        if src.rate == 0 {
            guard dst.rate != 0 || drift > 0.02 else { return false }
            dst.pause()
            dst.seek(to: st, toleranceBefore: .zero, toleranceAfter: .zero)
            return true
        }
        guard dst.rate != src.rate || drift > 0.06 else { return false }
        dst.setRate(src.rate, time: st, atHostTime: CMClockGetTime(CMClockGetHostTimeClock()))
        return true
    }

    func player(_ path: String) -> AVPlayer { prepare(path) }
    /// The player under `key` if it is running; never starts one.
    func player(key: String) -> AVPlayer? { lock.lock(); defer { lock.unlock() }; return entries[key]?.player }
    /// A canvas clip's player for `path` if it is running (the plain one first); never starts one (the playheads
    /// only look). Mirrors of the main layer are not canvas clips.
    func existing(_ path: String) -> AVPlayer? { all(path).first }
    /// Every canvas clip playing `path` (one per adjust and canvas shape), the plain one first.
    func all(_ path: String) -> [AVPlayer] {
        lock.lock(); defer { lock.unlock() }
        return entries.filter { $0.value.path == path && $0.value.follows == nil }
            .sorted { ($0.key == path ? 0 : 1, $0.key) < ($1.key == path ? 0 : 1, $1.key) }.map(\.value.player)
    }

    /// The frame due now, for the frame outputs.
    func frame(_ key: String, hostTime: CFTimeInterval) -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        guard let e = entries[key] else { return nil }
        guard let item = e.player.currentItem else { return e.last }
        attachOutputs(e, items: (e.looper?.loopingPlayerItems ?? []) + [item])
        guard let out = e.outputs[ObjectIdentifier(item)] else { return e.last }
        let t = out.itemTime(forHostTime: hostTime)
        if out.hasNewPixelBuffer(forItemTime: t) || e.last == nil, let pb = out.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) { e.last = pb }
        return e.last
    }

    /// Canvas clips no canvas uses any more are let go, by player key (mirrors go by themselves).
    func keep(only keys: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        for (k, e) in entries where e.follows == nil && !keys.contains(k) { drop(k) }
    }
    private func drop(_ k: String) {
        guard let e = entries.removeValue(forKey: k) else { return }
        e.player.pause(); e.looper?.disableLooping(); e.watcher = nil
        e.player.replaceCurrentItem(with: nil)
    }

    /// How many players are loaded, and how many of them mirror the main layer, for tests.
    var loaded: (all: Int, mirrors: Int) {
        lock.lock(); defer { lock.unlock() }
        return (entries.count, entries.values.filter { $0.follows != nil }.count)
    }
}

/// Where a screen's slice of a canvas gets a video from.
enum CanvasVideo {
    case clip(String)               // a canvas player (`CanvasPlayers`), by key: the canvas's own clip, or a mirror
    case deck(MediaDeck.Slot)       // the media deck's own player: a main-layer video whose frames already fit

    /// The canvas's own clip, or the main layer's video, for a screen showing `part` of its canvas. The deck's
    /// player serves the main layer unless the video has a picture change and the canvas is another shape than the
    /// screen (its frames are adjusted at the screen's 16:9); nil when the deck isn't playing it.
    @MainActor static func source(_ m: MediaRef, part: CanvasPart, own: Bool) -> CanvasVideo? {
        let design = part.canvasDesignSize()
        if own { return .clip(CanvasPlayers.shared.prepare(m, design: design)) }
        guard let slot = MediaDeck.shared.slotIfShowing(m) else { return nil }
        guard m.adjust?.changesPicture == true, !sameShape(design, canvasSize) else { return .deck(slot) }
        return .clip(CanvasPlayers.shared.mirror(m, design: design))
    }
    static func sameShape(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5 }

    @MainActor var player: AVPlayer? {
        switch self {
        case .clip(let k): return CanvasPlayers.shared.player(key: k)
        case .deck(let s): return s.player
        }
    }
}

/// A screen's slice of a canvas, in the 1920 by 1080 space the screens are drawn in: the whole canvas is drawn
/// at the size that makes the slice fill the screen, and moved so the slice sits in view.
struct CanvasPartView: View {
    var media: MediaRef
    var canvas: MediaCanvas
    var part: CanvasPart
    var ownMedia: Bool                    // the canvas's own media (its own player), not the main media layer's

    var body: some View {
        let whole = part.canvasDesignSize()
        let cw = whole.width, ch = whole.height
        ZStack(alignment: .topLeading) {
            content.frame(width: cw, height: ch).clipped()
                .offset(x: -part.x * cw, y: -part.y * ch)
        }
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .clipped()
    }

    @ViewBuilder private var content: some View {
        switch media.kind {
        case .video:
            // The canvas's own clip, or the deck's video (a mirror at the canvas's shape when its adjust needs one).
            if let p = CanvasVideo.source(media, part: part, own: ownMedia)?.player {
                PlayerView(player: p)
            } else {
                LoopVideo(path: media.path)
            }
        case .image:
            // The media's own fit, zoom, offsets, flips and colour, laid across the whole canvas (as a screen
            // on no canvas lays them across itself); a plain picture fills it.
            if media.adjust?.changesPicture == true,
               let img = CanvasCompositing.adjustedStill(media, part: part, scale: CanvasCompositing.stillScale(part.canvasDesignSize(), upTo: 1.5)) {
                Image(nsImage: img).resizable()
            } else if let img = ImageCache.shared.image(media.path) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            }
        case .color:
            (RGBA(hex: media.path) ?? .black).color
        case .camera:
            CameraLayerView(media: media)
        case .ndi:
            NDILayerView()
        case .window:
            WindowLayerView()
        case .audio, .web:
            EmptyView()
        }
    }
}

/// The frame outputs' version: the canvas picture aspect filled across the whole canvas, which is placed so this
/// screen's slice covers `r` (output pixels, Core Image's y up).
enum CanvasCompositing {
    /// A picture with a picture change (`MediaAdjust.changesPicture`) adjusted into the whole canvas at once, so
    /// fit, stretch, zoom and offsets apply to the canvas as one picture and every screen on it shows its slice of
    /// that. The result has the canvas's shape, so `image(_:canvas:part:in:)` places it without cropping. `scale`
    /// is pixels per point; the offsets and blur are in screen points, as on a screen on no canvas.
    @MainActor static func adjustedStill(_ m: MediaRef, part: CanvasPart, scale: CGFloat) -> NSImage? {
        guard m.adjust?.changesPicture == true else { return nil }
        return AdjustedImages.shared.image(m, size: part.canvasDesignSize(), scale: scale)
    }
    /// Pixels per point for a whole-canvas still: `wanted`, kept under 8192 pixels a side for very wide canvases.
    static func stillScale(_ whole: CGSize, upTo wanted: CGFloat) -> CGFloat {
        min(wanted, 8192 / max(1, max(whole.width, whole.height)))
    }
    static func image(_ src: CIImage, canvas: MediaCanvas, part: CanvasPart, in r: CGRect) -> CIImage {
        let e = src.extent
        guard e.width > 0, e.height > 0 else { return .empty() }
        let cw = r.width / CGFloat(max(0.01, part.w)), ch = r.height / CGFloat(max(0.01, part.h))
        let cx = r.minX - CGFloat(part.x) * cw, cy = r.minY - CGFloat(1 - part.y - part.h) * ch
        let s = max(cw / e.width, ch / e.height)
        let w = e.width * s, h = e.height * s
        return src.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: s, y: s))
            .transformed(by: CGAffineTransform(translationX: cx + (cw - w) / 2, y: cy + (ch - h) / 2))
            .cropped(to: r)
    }
}
