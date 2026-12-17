import Foundation
import Observation
import AppKit

/// One connection (`PTZLink`) per camera, for everything in Screens that talks to a camera: the Edit > Cameras tab,
/// presets, the connector's camera tools and, later, slide actions and Show. It follows the library: a link is made
/// for each camera with an address while camera control is on, made again when its address, port or login changes,
/// and stopped (camera left still) when the camera is removed or camera control is turned off.
///
/// Practice mode is enforced here, in one place: every link handed out is the camera's link inside a `PracticeGate`,
/// which writes down instead of sending while practice is on (`CameraPractice`). Nothing outside this file holds a
/// camera's real link.
///
/// What each camera says about itself (answering or not, why not, its model and its presets) is kept here in
/// `status`, so views can show it without holding a link.
@MainActor
@Observable
final class CameraLinks {
    static let shared = CameraLinks()

    /// What a camera last said about itself.
    struct Status: Equatable {
        /// The camera answers.
        var online = false
        /// Why it doesn't, in words an operator can act on; nil once connected.
        var problem: String?
        /// Who made it and its model ("Tenveo PTZ"), once connected.
        var model: String?
        /// The camera's own presets by slot, with the camera's name for each, as last read.
        var presets: [PresetSlot: String] = [:]
        /// When the link to it was last (re)started, for "Checking…".
        var since = Date.distantPast
    }

    /// Each camera's state by its id. A camera with no link (no address, or camera control off) has none.
    private(set) var status: [UUID: Status] = [:]

    /// The links by camera, with what each was made from, so a change elsewhere in the camera (its name, speed)
    /// leaves the connection alone.
    @ObservationIgnored private var links: [UUID: (key: Key, link: PTZLink, gate: PracticeGate)] = [:]
    /// Practice as last seen, to stop anything Screens had moving at the moment it is turned on.
    @ObservationIgnored private var practicing = false
    @ObservationIgnored private var watching = false
    @ObservationIgnored private var loginObserver: NSObjectProtocol?

    private struct Key: Equatable {
        var host: String
        var port: Int
    }

    /// For tests: how a link is made (a link to the pretend camera, or a fake). Nil: an `ONVIFLink` with the
    /// camera's Keychain login.
    @ObservationIgnored var factory: ((Camera) -> PTZLink)?

    private init() {}

    // MARK: Following the library

    /// Follows the library from launch. With camera control off or no cameras it holds nothing and sends nothing.
    func startWatching() {
        guard !watching else { return }
        watching = true
        loginObserver = NotificationCenter.default.addObserver(forName: CameraLogin.changed, object: nil, queue: .main) { note in
            guard let id = note.object as? UUID else { return }
            MainActor.assumeIsolated { CameraLinks.shared.restart(id) }
        }
        observe()
    }

    private func observe() {
        let (wanted, practice) = withObservationTracking {
            (Self.wanted(Store.shared.show), Store.shared.show.cameraSettings.practice)
        } onChange: {
            DispatchQueue.main.async { MainActor.assumeIsolated { CameraLinks.shared.observe() } }
        }
        sync(wanted)
        practiceChanged(practice)
    }

    /// Practice turned on: a move Screens already had going (a held arrow key, Claude's timed move, a camera following a person) would otherwise
    /// carry on, since the gate now keeps its stop from the camera. So the real links are told to stop once, as
    /// practice starts; a link with nothing moving sends nothing.
    func practiceChanged(_ on: Bool) {
        defer { practicing = on }
        guard on != practicing else { return }
        CameraPractice.shared.forgetAllMoves()
        if on {
            CameraTracking.shared.practiceStarted()
            for (_, e) in links { e.link.stopMoving() }
            Live.shared.log("Camera practice is on: nothing will be sent to the cameras")
        } else {
            Live.shared.log("Camera practice is off: camera commands go to the cameras again")
        }
    }

    /// The cameras that should have a link: camera control on, and an address typed.
    private static func wanted(_ show: ShowConfig) -> [UUID: Camera] {
        guard show.cameraSettings.enabled else { return [:] }
        return Dictionary(show.cameras.filter(\.hasAddress).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Makes, remakes and stops links so there is exactly one per wanted camera, each for its current address.
    func sync() { sync(Self.wanted(Store.shared.show)) }

    private func sync(_ wanted: [UUID: Camera]) {
        for (id, entry) in links where wanted[id] == nil || wanted[id].map(Self.key) != entry.key {
            entry.link.stop(then: nil)
            links[id] = nil
            status[id] = nil
        }
        for (id, cam) in wanted where links[id] == nil {
            open(cam)
        }
    }

    private static func key(_ c: Camera) -> Key { Key(host: c.host, port: c.port) }

    private func open(_ cam: Camera) {
        let link = factory?(cam) ?? ONVIFLink(host: cam.host, port: UInt16(clamping: cam.port), login: {
            CameraLogin.load(cam.id).map { ONVIFCredential(user: $0.user, password: $0.password) }
        })
        let id = cam.id
        // While practising, a link that (re)connects sends nothing, not even the stop it may owe.
        (link as? ONVIFLink)?.holdsCommands = { MainActor.assumeIsolated { CameraPractice.isOn } }
        status[id] = Status(since: Date())
        link.onState = { [weak self] online in self?.update(id) { $0.online = online; if online { $0.problem = nil } } }
        link.onProblem = { [weak self] p in self?.update(id) { $0.problem = p?.description } }
        link.onModel = { [weak self] m in self?.update(id) { $0.model = m.isEmpty ? nil : m } }
        link.onPresets = { [weak self] p in self?.update(id) { $0.presets = p } }
        links[id] = (Self.key(cam), link, PracticeGate(camera: id, real: link))
        link.start()
    }

    /// Callbacks come on the main queue (the link's queue).
    private nonisolated func update(_ id: UUID, _ body: @escaping (inout Status) -> Void) {
        MainActor.assumeIsolated {
            guard links[id] != nil, var s = status[id] else { return }
            body(&s)
            if s != status[id] { status[id] = s }
        }
    }

    // MARK: Using a link

    /// The camera's link, or nil when it has none (camera control off, no address, or not a camera). It is always
    /// the practice gate, so practice mode holds for every route that sends to a camera.
    func link(for id: UUID) -> PTZLink? { links[id]?.gate }

    /// For tests: the camera's real link, behind its gate.
    func realLink(for id: UUID) -> PTZLink? { links[id]?.link }

    /// Connects to the camera again from the start (Check camera, or a new login): the camera is left still first.
    func restart(_ id: UUID) {
        guard let entry = links[id], let cam = Store.shared.show.camera(id) else { return }
        entry.link.stop(then: nil)
        links[id] = nil
        status[id] = nil
        open(cam)
    }

    /// Stops every camera's movement now. Always allowed (while practising, written down instead).
    func stopAll() {
        for (_, e) in links { e.gate.stopMoving() }
    }

    /// Leaves every camera still and drops the links (quitting). `done` runs once each link's stops have gone out
    /// after anything still on its way, or after `limit` seconds, whichever comes first.
    func shutDown(limit: TimeInterval = 1.5, _ done: @escaping () -> Void) {
        let all = links.values.map(\.link)
        links = [:]
        status = [:]
        guard !all.isEmpty else { done(); return }
        var left = all.count, finished = false
        let finish = { if !finished { finished = true; done() } }
        for l in all {
            l.stop(then: { left -= 1; if left == 0 { finish() } })
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { finish() }
    }

    /// Whether any link exists (quitting waits for their stops only then).
    var hasLinks: Bool { !links.isEmpty }

    /// For tests: drops every link without waiting, and forgets the factory.
    func resetForTests() {
        for (_, e) in links { e.link.stop(then: nil) }
        links = [:]
        status = [:]
        factory = nil
    }
}
