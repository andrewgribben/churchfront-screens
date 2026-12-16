import Foundation
import Observation

/// Which camera is on air, worked out from the video input each camera is linked to (`Camera.inputID`).
///
/// This is information, not a lock: it drives the red On air mark, Claude asking first in Show, and tracking. A
/// slide or macro still moves a camera that is on air (the church's decision), so nothing here refuses a move.
///
/// A camera is on air when its video input shows on an enabled audience screen, in any layer that screen's live look
/// draws: the video input layer, the media layer (a canvas's media included), the live slide or announcement (a
/// picture-in-picture box, a shape filled with the source, or its theme's background), or a prop that is up (its
/// boxes and filled shapes); or is the stream's own input while the stream is live; or is fading out of any of those
/// (a cut to another camera, a prop taken down, a look or slide change). A camera with no linked input can't be told
/// apart, so it counts as on air until one is picked (`State.noInput`).
@MainActor
enum CameraOnAir {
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
        let now = withObservationTracking { watchingCameras ? showingNow() : [] } onChange: {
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
    private static func settle(_ now: Set<String>, at time: Date) {
        let gone = lastShowing.subtracting(now)
        if !gone.isEmpty {
            let until = time.addingTimeInterval(fadeSeconds + 0.15)
            for p in gone { leaving[p] = until }
        }
        lastShowing = now
        leaving = leaving.filter { $0.value > time && !now.contains($0.key) }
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
    static func showingNow() -> Set<String> {
        let store = Store.shared, live = Live.shared
        var paths = Set<String>()
        func add(_ elements: [SlideElement]) { for m in FillFeeds.sources(elements) { paths.insert(m.path) } }
        func addTheme(_ t: Theme) { if let m = t.media { paths.insert(m.path) } }
        let props = store.show.props.filter { live.props.contains($0.id) }
        for sc in store.show.screens where sc.role == .audience && sc.enabled {
            let look = store.liveLook(for: sc.id)
            let bottom = live.bottomLayers(forScreen: sc.id)
            if let m = bottom.input { paths.insert(m.path) }
            if let m = bottom.media { paths.insert(m.path) }
            if let s = ShownSlide.live(look: look) { add(s.slide.elements); if s.lowerThird == nil { addTheme(s.theme) } }
            if look.layers.contains(.announcements), let ps = live.playSlide(live.announcement), let p = live.presentation(for: live.announcement) {
                add(ps.slide.elements); addTheme(store.theme(for: p))
            }
            if look.layers.contains(.props) { for p in props { add(p.elements) } }
        }
        if Broadcast.shared.enabled, Broadcast.shared.streaming, let m = Broadcast.shared.input { paths.insert(m.path) }
        return paths
    }

    /// Every video input source path showing now or still fading out, as above.
    static func showingPaths(now: Date = Date()) -> Set<String> {
        let showing = showingNow()
        settle(showing, at: now)
        return showing.union(leaving.filter { $0.value > now }.keys)
    }

    static func state(_ c: Camera, showing: Set<String>) -> State {
        guard let input = c.inputID else { return .noInput }
        return showing.contains(input) ? .onAir : .free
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
        if !unknown.isEmpty { d["not_known"] = unknown; d["not_known_why"] = "no video input picked in Settings, Video inputs; counted as on air" }
        if show.cameraSettings.practice { d["practice"] = "on: nothing is sent to the cameras (the operator's switch in Edit > Cameras)" }
        return d
    }
}
