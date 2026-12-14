import Foundation
import Observation

/// Starts and restarts every way in: MIDI, RossTalk, TCP, UDP, OSC and HTTP,
/// per the show's control settings.
@MainActor
@Observable
final class ControlServices {
    static let shared = ControlServices()

    /// Service name ("MIDI", "RossTalk", "TCP", "UDP", "OSC", "HTTP") to
    /// "Listening on 7788", "Off" or the error.
    var status: [String: String] = [:]
    static let serviceNames = ["MIDI", "RossTalk", "TCP", "UDP", "OSC", "HTTP", "Presentation API"]
    /// The last text commands in from any service, newest last, for Settings, Control, Network and the remote indicator.
    /// A command that came in. `refused` holds why one that was understood was not run (going live from a
    /// remote while that is off), so the lists can tell it from one that wasn't understood.
    struct Command: Identifiable {
        let id = UUID(); let at: Date; let source: String; let text: String; let ok: Bool; var refused: String? = nil
        /// The word the command lists show: ok, refused or unknown.
        var result: String { ok ? "ok" : refused != nil ? "refused" : "unknown" }
    }
    var recent: [Command] = []
    func note(_ text: String, source: String, ok: Bool, refused: String? = nil) {
        recent.append(Command(at: Date(), source: source, text: text, ok: ok, refused: refused))
        if recent.count > 60 { recent.removeFirst(recent.count - 60) }
    }

    // MARK: Remotes

    /// The ways a remote (Companion, a Stream Deck, a switcher, a script) reaches the app, by service name.
    static let remoteSources: Set<String> = ["TCP", "UDP", "OSC", "HTTP", "RossTalk", "Presentation API"]
    /// The addresses with a connection open now, by service (the connection-based ones: TCP, HTTP, RossTalk and
    /// the Presentation API, whose status stream Companion keeps open).
    var peers: [String: [String]] = [:]
    func setPeers(_ name: String, _ list: [String]) { peers[name] = list.isEmpty ? nil : list }
    /// The newest command from a remote.
    var lastRemote: Command? { recent.last { Self.remoteSources.contains($0.source) } }
    /// Seconds a remote counts as there after its last command, for the ones that don't keep a connection open
    /// (UDP, OSC, a Stream Deck sending one HTTP request a press).
    static let recentWindow: TimeInterval = 120
    enum RemoteState: Equatable { case off, waiting, connected }
    /// Off while no service a remote uses is listening; connected while one has a connection open or sent a
    /// command in the last two minutes; waiting otherwise.
    func remoteState(at now: Date = Date()) -> RemoteState {
        let listening = Self.remoteSources.contains { (status[$0] ?? "").lowercased().hasPrefix("listening") }
        if peers.values.contains(where: { !$0.isEmpty }) { return .connected }
        if let last = lastRemote, now.timeIntervalSince(last.at) < Self.recentWindow { return .connected }
        return listening ? .waiting : .off
    }

    @ObservationIgnored private let rossTalk = RossTalk.makeServer()
    @ObservationIgnored private let tcp = NetworkControl.makeTCPServer()
    @ObservationIgnored private let udp = NetworkControl.makeUDPServer()
    @ObservationIgnored private let osc = NetworkControl.makeOSCServer()
    @ObservationIgnored private let http = HTTPServer(name: "HTTP")
    @ObservationIgnored private let presentationAPI: HTTPServer = { let s = HTTPServer(name: "Presentation API"); s.compatAPI = true; return s }()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var running: ControlSettings? = nil

    /// Starts everything enabled. Safe to call more than once.
    func start() {
        guard !started else { return }
        started = true
        apply(Store.shared.show.control)
    }

    /// Stops everything and starts it again with the current settings.
    func restart() {
        started = true
        stopAll()
        apply(Store.shared.show.control)
    }

    /// Restarts only what changed since the last start. For a settings UI
    /// that calls it on every edit.
    func settingsChanged() {
        guard started else { return }
        let new = Store.shared.show.control
        guard let old = running else { apply(new); return }
        NetAccess.update(new)
        if old.allowRemoteControl != new.allowRemoteControl || old.allowedHosts != new.allowedHosts {
            // Narrowing who may connect also ends sessions that are already open.
            for s in [rossTalk, tcp, udp, osc, http, presentationAPI] as [NetServer] { s.revalidate() }
            PlaybackSync.shared.revalidate()
            DirectorFeed.shared.revalidate()
        }
        if old.midiEnabled != new.midiEnabled || old.midiSources != new.midiSources {
            new.midiEnabled ? startMIDI() : stopMIDI()
        }
        if old.rossTalkEnabled != new.rossTalkEnabled || old.rossTalkPort != new.rossTalkPort {
            toggle(rossTalk, new.rossTalkEnabled, new.rossTalkPort, udp: false)
        }
        if old.tcpEnabled != new.tcpEnabled || old.tcpPort != new.tcpPort {
            toggle(tcp, new.tcpEnabled, new.tcpPort, udp: false)
        }
        if old.udpEnabled != new.udpEnabled || old.udpPort != new.udpPort {
            toggle(udp, new.udpEnabled, new.udpPort, udp: true)
        }
        if old.oscEnabled != new.oscEnabled || old.oscPort != new.oscPort {
            toggle(osc, new.oscEnabled, new.oscPort, udp: true)
        }
        if old.httpEnabled != new.httpEnabled || old.httpPort != new.httpPort {
            toggle(http, new.httpEnabled, new.httpPort, udp: false)
        }
        if old.proPresenterAPIEnabled != new.proPresenterAPIEnabled || old.proPresenterAPIPort != new.proPresenterAPIPort {
            toggle(presentationAPI, new.proPresenterAPIEnabled, new.proPresenterAPIPort, udp: false)
        }
        if old.syncEnabled != new.syncEnabled || old.syncPort != new.syncPort { PlaybackSync.shared.start() }
        GuideInput.shared.apply()
        VocalFollow.shared.apply()
        ProPresenterFollow.shared.apply()
        running = new
    }

    func stopAll() {
        for s in [rossTalk, tcp, udp, osc, http, presentationAPI] as [NetServer] { s.stop() }
        stopMIDI()
        PlaybackSync.shared.stop()
        GuideInput.shared.stop()
        VocalFollow.shared.stop()
        ProPresenterFollow.shared.stop()
        running = nil
    }

    private func apply(_ c: ControlSettings) {
        NetAccess.update(c)
        if c.midiEnabled { startMIDI() } else { stopMIDI() }
        toggle(rossTalk, c.rossTalkEnabled, c.rossTalkPort, udp: false)
        toggle(tcp, c.tcpEnabled, c.tcpPort, udp: false)
        toggle(udp, c.udpEnabled, c.udpPort, udp: true)
        toggle(osc, c.oscEnabled, c.oscPort, udp: true)
        toggle(http, c.httpEnabled, c.httpPort, udp: false)
        toggle(presentationAPI, c.proPresenterAPIEnabled, c.proPresenterAPIPort, udp: false)
        PlaybackSync.shared.start()
        GuideInput.shared.apply()
        VocalFollow.shared.apply()
        ProPresenterFollow.shared.apply()
        running = c
    }

    private func toggle(_ s: NetServer, _ enabled: Bool, _ setPort: Int, udp: Bool) {
        if enabled {
            // A test copy never listens on the installed app's ports (ControlPorts).
            let port = ControlPorts.listening(setPort)
            if port != setPort { controlLog("\(s.name): test copy, listening on \(port) instead of the installed app's \(setPort)") }
            status[s.name] = "Starting on \(port)"
            s.start(port: port, udp: udp)
        } else {
            s.stop()
        }
    }

    private func startMIDI() {
        let m = MIDIService.shared
        m.start()
        status["MIDI"] = m.status
        if m.status.hasPrefix("Listening") { Live.shared.log("MIDI: \(m.status.lowercased())") }
    }

    private func stopMIDI() {
        MIDIService.shared.stop()
        status["MIDI"] = "Off"
    }

    func setStatus(_ name: String, _ value: String) {
        status[name] = value
    }

    /// The remote's address, for showing in settings.
    var remoteURL: String? {
        let c = Store.shared.show.control
        guard c.httpEnabled else { return nil }
        let host = ProcessInfo.processInfo.hostName
        return "http://\(host):\(ControlPorts.listening(c.httpPort))/"
    }
}
