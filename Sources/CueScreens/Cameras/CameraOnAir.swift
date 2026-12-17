import Foundation
import Observation

/// Which camera is on air: the camera whose switch macro put its picture up. A camera's picture is the live source its
/// switch macro plays (`airInput`); only a camera with no switch macro (or one that plays no live source) falls back to
/// the video input it is linked to (`Camera.inputID`). Two capture dongles of the same make show up under the same
/// name and are told apart only by a number, so the linked input can easily name the other camera's dongle while the
/// macro, which the operator checks by eye, plays the right one.
///
/// This is information, not a lock: it drives the red On air mark, Claude asking first in Show, and tracking. A
/// slide or macro still moves a camera that is on air (the church's decision), so nothing here refuses a move.
///
/// A camera is on air when its video input shows on an enabled audience screen, in any layer that screen's live look
/// draws: the video input layer, the media layer (a canvas's media included), the live slide or announcement (a
/// picture-in-picture box, a shape filled with the source, or its theme's background), or a prop that is up (its
/// boxes and filled shapes); or is the stream's own input while the stream is live. A camera with no linked input
/// can't be told apart, so it counts as on air until one is picked (`State.noInput`).
///
/// A dissolve shows both pictures for its length, but only the incoming camera is said to be on air, from its first
/// frame: the cards, get_now and get_cameras never show two cameras on air at once (the owner's decision). The
/// outgoing camera is still partly on the screens until the fade ends, so it is quietly kept as leaving
/// (`isLeaving`), with no mark anywhere. Only the automatic moves that would treat it as free wait for the fade to
/// end (`untilLeft`): a slide or macro camera action recalling a preset on it, and Claude moving it. Nothing the
/// operator does waits: their preset presses, arrow moves and a Follow a person they started go at once. Anything fading out
/// without a new camera coming in (a prop taken down, a look or slide change) is leaving the same way. The fade's
/// end changes nothing a view watches, so `Changes` is bumped then and every view that asked redraws.
/// When two cameras play the same source, the one whose switch macro ran last is the one on air.
@MainActor
enum CameraOnAir {
    /// Bumped when a fade-out ends, or a camera's switch macro runs: the views that read on air redraw.
    @Observable @MainActor final class Changes {
        static let shared = Changes()
        var count = 0
    }

    /// The camera whose switch macro ran last (by any means: a double-click, its button, a key, a slide), or nil.
    private(set) static var lastSwitched: UUID?

    /// Called by Live each time a macro runs: notes the camera it is the switch macro of, if any.
    static func macroRan(_ id: UUID) {
        guard let c = Store.shared.show.cameras.first(where: { $0.switchMacroID == id }), lastSwitched != c.id else { return }
        lastSwitched = c.id
        Changes.shared.count += 1
    }

    /// The live source (camera, NDI or window) a macro puts up on the video input layer: the last one it plays there,
    /// through the macros it runs. Only when it plays none there does a live source it plays on the media layer
    /// count, so a background NDI or window source on the media layer is never taken for the camera.
    static func input(ofMacro id: UUID, in show: ShowConfig) -> String? {
        var seen = Set<UUID>()
        func walk(_ id: UUID) -> (input: String?, media: String?) {
            guard seen.insert(id).inserted, let m = show.macros.first(where: { $0.id == id }) else { return (nil, nil) }
            var input: String?, media: String?
            let live: [MediaKind] = [.camera, .ndi, .window]
            for a in m.actions {
                switch a {
                case .playVideoInput(let r): if live.contains(r.kind) { input = r.path }
                case .playMedia(let r): if live.contains(r.kind) { media = r.path }
                case .macro(let inner):
                    let found = walk(inner)
                    if let p = found.input { input = p }
                    if let p = found.media { media = p }
                default: break
                }
            }
            return (input, media)
        }
        let found = walk(id)
        return found.input ?? found.media
    }

    /// The source that shows the camera: what its switch macro plays, else its linked video input.
    static func airInput(_ c: Camera, in show: ShowConfig = Store.shared.show) -> String? {
        if let mid = c.switchMacroID, let p = input(ofMacro: mid, in: show) { return p }
        return c.inputID
    }

    /// The source the camera's switch macro plays when it isn't the linked video input, or nil when they agree (or
    /// either is missing). On air goes by the macro's; setup shows a warning for it.
    static func macroDisagrees(_ c: Camera, in show: ShowConfig = Store.shared.show) -> String? {
        guard let linked = c.inputID, let mid = c.switchMacroID, let played = input(ofMacro: mid, in: show), played != linked else { return nil }
        return played
    }
    enum State: String {
        case onAir = "on air"
        case free
        case noInput = "no video input picked"

        /// Whether to treat the camera as on air: on air, or not known.
        var treatAsOnAir: Bool { self != .free }
    }

    /// A source that has just stopped showing keeps showing while it fades out, until this time.
    private(set) static var leaving: [String: Date] = [:]
    /// The sources showing at the last look, to tell which ones have just gone.
    private static var lastShowing: Set<String> = []
    /// Of those, the ones shown only on the video input or media layer, and every one on those layers. A source there
    /// that another live source replaces (a camera switch) fades with the media transition alone, so after a cut it is
    /// gone at once and never leaving; one that goes some other way (a look change, a clear) keeps the longest fade.
    private static var lastLayersOnly: Set<String> = []
    private static var lastLayers: Set<String> = []
    private static var watching = false

    /// Follows the screens from launch, so a source that stops showing is remembered for its fade even when nobody
    /// asks at that moment. Each change to what is live or to the show reads the sources again (cheap: no drawing).
    static func startWatching() {
        guard !watching else { return }
        watching = true
        observe()
    }

    private static func observe() {
        // With camera control off or no cameras there is nothing to follow; only those two are watched then.
        let now = withObservationTracking { watchingCameras ? sources() : Sources() } onChange: {
            DispatchQueue.main.async { MainActor.assumeIsolated { observe() } }
        }
        settle(now, at: Date())
    }

    /// Whether there are cameras to follow: camera control on and at least one camera.
    private static var watchingCameras: Bool {
        let show = Store.shared.show
        return show.cameraSettings.enabled && !show.cameras.isEmpty
    }

    /// Records what has stopped showing since the last look, as leaving until its fade ends.
    private static func settle(_ found: Sources, at time: Date) {
        let now = found.all
        let gone = lastShowing.subtracting(now)
        var latest: Date?
        if !gone.isEmpty {
            let longest = fadeSeconds, media = Live.shared.mediaOverlap
            let replaced = !found.layers.subtracting(lastLayers).isEmpty
            for p in gone {
                let secs = replaced && lastLayersOnly.contains(p) ? media : longest
                guard secs > 0 else { continue }
                let until = time.addingTimeInterval(secs + 0.15)
                leaving[p] = max(until, leaving[p] ?? until)
                latest = max(until, latest ?? until)
            }
        }
        lastShowing = now
        lastLayersOnly = found.layersOnly
        lastLayers = found.layers
        leaving = leaving.filter { $0.value > time && !now.contains($0.key) }
        // Once the fade is over, the moves waiting for it go, and every view reading on air draws again.
        if let latest {
            DispatchQueue.main.asyncAfter(deadline: .now() + latest.timeIntervalSince(time) + 0.05) {
                MainActor.assumeIsolated { fadeEnded() }
            }
        }
    }

    /// A fade-out's time is up: drop it and tell the views. Always tells them, even when a read in between (which
    /// settles too) has already dropped it: that read left nothing for the views to watch, so they'd keep the old mark.
    static func fadeEnded(now: Date = Date()) {
        leaving = leaving.filter { $0.value > now }
        Changes.shared.count += 1
    }

    /// The longest fade anything on the audience screens uses: the media fade (with each screen's own), the words'
    /// fade (the show's, each screen's own), at least half a second (a clear always fades that long).
    static var fadeSeconds: Double {
        let store = Store.shared
        let screens = store.show.screens.filter { $0.enabled && $0.role == .audience }
        return ([Live.shared.mediaOverlap, store.show.slideTransition.seconds, 0.6]
                + screens.compactMap { $0.slideTransition?.seconds }).max() ?? 0.6
    }

    /// Every live source path showing on the audience screens or the stream at this moment, fades not counted.
    static func showingNow() -> Set<String> { sources().all }

    /// The live sources showing now: all of them, and those shown only on the video input or media layer.
    struct Sources: Equatable {
        var all: Set<String> = []
        var layers: Set<String> = []
        var layersOnly: Set<String> = []
    }

    private static func sources() -> Sources {
        let store = Store.shared, live = Live.shared
        var paths = Set<String>(), layers = Set<String>()
        func add(_ elements: [SlideElement]) { for m in FillFeeds.sources(elements) { paths.insert(m.path) } }
        func addTheme(_ t: Theme) { if let m = t.media { paths.insert(m.path) } }
        let props = store.show.props.filter { live.props.contains($0.id) }
        for sc in store.show.screens where sc.role == .audience && sc.enabled {
            let look = store.liveLook(for: sc.id)
            let bottom = live.bottomLayers(forScreen: sc.id)
            if let m = bottom.input { layers.insert(m.path) }
            if let m = bottom.media { layers.insert(m.path) }
            if let s = ShownSlide.live(look: look) { add(s.slide.elements); if s.lowerThird == nil { addTheme(s.theme) } }
            if look.layers.contains(.announcements), let ps = live.playSlide(live.announcement), let p = live.presentation(for: live.announcement) {
                add(ps.slide.elements); addTheme(store.theme(for: p))
            }
            if look.layers.contains(.props) { for p in props { add(p.elements) } }
        }
        if Broadcast.shared.enabled, Broadcast.shared.streaming, let m = Broadcast.shared.input { paths.insert(m.path) }
        return Sources(all: paths.union(layers), layers: layers, layersOnly: layers.subtracting(paths))
    }

    /// Every live source path showing now, as above, fades not counted: what On air shows.
    static func showingPaths(now: Date = Date()) -> Set<String> {
        _ = Changes.shared.count
        let found = sources()
        settle(found, at: now)
        return found.all
    }

    /// Every live source path showing now or still fading out: what may still be seen on the screens.
    static func showingOrLeavingPaths(now: Date = Date()) -> Set<String> {
        let showing = showingPaths(now: now)
        return showing.union(leaving.filter { $0.value > now }.keys)
    }

    /// The camera is not on air but its picture is still fading out of the screens. Never shown; moves wait for it.
    static func isLeaving(_ c: Camera, now: Date = Date()) -> Bool {
        let showing = showingPaths(now: now)
        guard state(c, showing: showing) == .free else { return false }
        return state(c, showing: showing.union(leaving.filter { $0.value > now }.keys)) == .onAir
    }

    /// When the camera's picture will have faded out, or nil when it isn't leaving.
    static func leavingUntil(_ c: Camera, now: Date = Date()) -> Date? {
        guard isLeaving(c, now: now), let input = airInput(c) else { return nil }
        return leaving[input]
    }

    /// Waits while the camera is leaving, so a move never shows on the screens during a dissolve. Returns at once when
    /// it isn't. Each wait is bounded by the fade, and it looks again after it (a quick switch back and away again
    /// starts a new fade); the whole wait never goes past a few fades, so nothing waits for ever.
    static func untilLeft(_ id: UUID) async {
        let giveUp = Date().addingTimeInterval(fadeSeconds * 4 + 1)
        while Date() < giveUp, let c = Store.shared.show.camera(id), let until = leavingUntil(c) {
            let wait = min(until, giveUp).timeIntervalSinceNow + 0.02
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        }
    }

    static func state(_ c: Camera, showing: Set<String>) -> State {
        let show = Store.shared.show
        guard let input = airInput(c, in: show) else { return .noInput }
        guard showing.contains(input) else { return .free }
        // Another camera on the same source: the one switched to last has it.
        let sharing = show.cameras.filter { $0.id != c.id && airInput($0, in: show) == input }
        if !sharing.isEmpty, let last = lastSwitched, last != c.id, sharing.contains(where: { $0.id == last }) { return .free }
        return .onAir
    }

    static func state(_ c: Camera) -> State { state(c, showing: showingPaths()) }

    /// The cameras on air now, in the library's order. Cameras with no video input picked are left out.
    static func onAir() -> [Camera] {
        let showing = showingPaths()
        return Store.shared.show.cameras.filter { state($0, showing: showing) == .onAir }
    }

    /// For get_now: the cameras on air by name, and those that can't be told (no video input picked). Nil when
    /// camera control is off or there are no cameras.
    static func report() -> [String: Any]? {
        let show = Store.shared.show
        guard show.cameraSettings.enabled, !show.cameras.isEmpty else { return nil }
        let showing = showingPaths()
        var d: [String: Any] = ["on_air": show.cameras.filter { state($0, showing: showing) == .onAir }.map(\.name)]
        let unknown = show.cameras.filter { state($0, showing: showing) == .noInput }.map(\.name)
        if !unknown.isEmpty { d["not_known"] = unknown; d["not_known_why"] = "no switch macro that plays a video input, and no video input picked, in Settings, Video inputs; counted as on air" }
        if show.cameraSettings.practice { d["practice"] = "on: nothing is sent to the cameras (the operator's switch in Edit > Cameras)" }
        return d
    }
}
