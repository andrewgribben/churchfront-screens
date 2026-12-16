import Foundation

/// Which camera is on air, worked out from the video input each camera is linked to (`Camera.inputID`).
///
/// This is information, not a lock: it drives the red On air mark, Claude asking first in Show, and tracking. A
/// slide or macro still moves a camera that is on air (the church's decision), so nothing here refuses a move.
///
/// A camera is on air when its video input shows on an enabled audience screen: on the video input layer, the media
/// layer (a screen's canvas media included), or in a prop that is up; or is the stream's own input while the stream
/// is live; or is fading out of any of those. A camera with no linked input can't be told apart, so it counts as
/// on air until one is picked (`State.noInput`).
@MainActor
enum CameraOnAir {
    enum State: String {
        case onAir = "on air"
        case free
        case noInput = "no video input picked"

        /// Whether to treat the camera as on air: on air, or not known.
        var treatAsOnAir: Bool { self != .free }
    }

    /// A live source going off air keeps showing while it fades out, until this time.
    private(set) static var leaving: [String: Date] = [:]

    /// Called by `Live` when a source leaves the video input or media layer: it still shows during the fade.
    static func noteLeaving(_ m: MediaRef?, fade seconds: Double, now: Date = Date()) {
        guard let m, [.camera, .ndi, .window].contains(m.kind) else { return }
        leaving[m.path] = now.addingTimeInterval(max(0, seconds) + 0.15)
        leaving = leaving.filter { $0.value > now }
    }

    /// Every video input source path showing now (or fading out), as above.
    static func showingPaths(now: Date = Date()) -> Set<String> {
        let store = Store.shared, live = Live.shared
        var paths = Set<String>()
        for sc in store.show.screens where sc.role == .audience && sc.enabled {
            let bottom = live.bottomLayers(forScreen: sc.id)
            if let m = bottom.input { paths.insert(m.path) }
            if let m = bottom.media { paths.insert(m.path) }
            if store.liveLook(for: sc.id).layers.contains(.props) {
                for p in store.show.props where live.props.contains(p.id) {
                    for e in p.elements { if let m = e.media { paths.insert(m.path) } }
                }
            }
        }
        if Broadcast.shared.enabled, Broadcast.shared.streaming, let m = Broadcast.shared.input { paths.insert(m.path) }
        for (p, until) in leaving where until > now { paths.insert(p) }
        return paths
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
        return d
    }
}
