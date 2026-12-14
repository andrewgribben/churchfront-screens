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
                let inUse = Live.shared.canvasMedia.values.filter { $0.kind == .video }.map(\.path)
                CanvasPlayers.shared.keep(only: Set(inUse))
            }
        }
    }
    func playOnCanvas(_ id: UUID, _ m: MediaRef?) {
        if let m { canvasMedia[id] = m } else { canvasMedia[id] = nil }
        if let m, m.kind == .video { CanvasPlayers.shared.prepare(m.path) }
        // A camera a canvas plays on its own runs while it's there (only the media layer's camera ran before).
        let store = Store.shared
        CanvasCameras.update(canvasMedia, fade: ([clearFade.seconds, store.show.mediaTransition.seconds] + store.show.screens.compactMap { $0.mediaTransition?.seconds }).max() ?? 0)
    }
}

/// Looping players for media a canvas plays on its own (the main layer's media uses the media deck's player).
/// Every screen on the canvas shares one player, so the slices stay frame for frame in step. Each looping copy
/// of the clip gets its frame output for the frame outputs (NDI, DeckLink, Lights) as soon as it exists.
final class CanvasPlayers: @unchecked Sendable {
    static let shared = CanvasPlayers()
    private let lock = NSRecursiveLock()   // the item watcher can fire while prepare holds it
    private var players: [String: AVQueuePlayer] = [:]
    private var loopers: [String: AVPlayerLooper] = [:]
    private var outputs: [String: [ObjectIdentifier: AVPlayerItemVideoOutput]] = [:]
    private var last: [String: CVPixelBuffer] = [:]
    private var watchers: [String: NSKeyValueObservation] = [:]

    @discardableResult func prepare(_ path: String) -> AVPlayer {
        lock.lock(); defer { lock.unlock() }
        if let p = players[path] { return p }
        let q = AVQueuePlayer()
        q.isMuted = true
        // A soft-looped file loops from its soft-looped copy (the players stay keyed by the file's own path).
        let looper = AVPlayerLooper(player: q, templateItem: AVPlayerItem(url: SoftLoop.shared.playableURL(path)))
        loopers[path] = looper
        players[path] = q
        // The looper makes its copies of the clip a moment after it starts: give each one its frame output the
        // moment it becomes the player's item, so the outputs have the clip's very first frame.
        watchers[path] = q.observe(\.currentItem, options: [.initial, .new]) { [weak self] player, _ in
            guard let self, let it = player.currentItem else { return }
            self.lock.lock(); self.attachOutputs(path, items: [it] + (self.loopers[path]?.loopingPlayerItems ?? [])); self.lock.unlock()
        }
        q.play()
        return q
    }
    private func attachOutputs(_ path: String, items: [AVPlayerItem]) {
        var outs = outputs[path] ?? [:]
        for it in items where outs[ObjectIdentifier(it)] == nil {
            let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ])
            it.add(o); outs[ObjectIdentifier(it)] = o
        }
        outputs[path] = outs
    }
    func player(_ path: String) -> AVPlayer { prepare(path) }
    /// The player for `path` if it is running; never starts one (the playheads only look).
    func existing(_ path: String) -> AVPlayer? { lock.lock(); defer { lock.unlock() }; return players[path] }

    /// The frame due now, for the frame outputs.
    func frame(_ path: String, hostTime: CFTimeInterval) -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        guard let q = players[path], let item = q.currentItem else { return last[path] }
        attachOutputs(path, items: (loopers[path]?.loopingPlayerItems ?? []) + [item])
        guard let out = outputs[path]?[ObjectIdentifier(item)] else { return last[path] }
        let t = out.itemTime(forHostTime: hostTime)
        if out.hasNewPixelBuffer(forItemTime: t) || last[path] == nil, let pb = out.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) { last[path] = pb }
        return last[path]
    }

    /// Players no canvas uses any more are let go.
    func keep(only paths: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        for p in players.keys where !paths.contains(p) {
            players[p]?.pause(); loopers[p]?.disableLooping()
            players[p] = nil; loopers[p] = nil; outputs[p] = nil; last[p] = nil; watchers[p] = nil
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
            if ownMedia {
                PlayerView(player: CanvasPlayers.shared.player(media.path))
            } else if let slot = MediaDeck.shared.slotIfShowing(media) {
                PlayerView(player: slot.player)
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
