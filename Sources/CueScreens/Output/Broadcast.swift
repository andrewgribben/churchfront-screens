import AVFoundation
import CoreVideo
import Foundation
import Observation

/// Record and stream a screen: what any screen shows
/// (usually the Stream screen, lower thirds and all), at 1920 by 1080 and 30
/// frames a second, with sound from an audio input (the console's USB, Dante
/// Virtual Soundcard, a capture card).
///
/// Recording is built in (H.264 and AAC in a .mov, in the folder and at the quality set in Settings, Library
/// and Backups). It can start with the stream (which can go live by the clock: GoLiveScheduler) or from an action.
/// Streaming sends the same picture to YouTube, Facebook, Resi or any RTMP
/// address: encoded here (the hardware H.264 encoder and AAC, StreamEncoder) and
/// sent on by ffmpeg (Homebrew's, or one placed beside the app) without
/// re-encoding. Stream keys live in the keychain.
@MainActor
@Observable
final class Broadcast {
    static let shared = Broadcast()

    enum Destination: String, CaseIterable, Identifiable {
        case youtube = "YouTube", facebook = "Facebook", custom = "Custom RTMP"
        var id: String { rawValue }
        var server: String {
            switch self {
            case .youtube: "rtmp://a.rtmp.youtube.com/live2"
            case .facebook: "rtmps://live-api-s.facebook.com:443/rtmp"
            case .custom: ""
            }
        }
    }

    // which screen to send; nil = the Stream screen, else the first audience screen. Kept on this Mac.
    var screenID: UUID? = UserDefaults.standard.string(forKey: "broadcastScreen").flatMap(UUID.init) {
        didSet { UserDefaults.standard.set(screenID?.uuidString, forKey: "broadcastScreen") }
    }
    // nil = no sound. Kept on this Mac since it moved to Settings, Audio.
    var audioDeviceID: String? = UserDefaults.standard.string(forKey: "recordAudioDevice") {
        didSet { UserDefaults.standard.set(audioDeviceID, forKey: "recordAudioDevice") }
    }
    /// Which of each input's channels the recording and stream take, by device id (the first two when a device
    /// has none saved). Kept on this Mac with the device choice.
    var channelPicks: [String: AudioChannelPick] = (UserDefaults.standard.data(forKey: "recordAudioChannels")
        .flatMap { try? JSONDecoder().decode([String: AudioChannelPick].self, from: $0) }) ?? [:] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(channelPicks), forKey: "recordAudioChannels") }
    }

    /// The channels taken from a device, fitted to how many it has.
    func channels(for id: String?) -> AudioChannelPick {
        guard let id else { return AudioChannelPick() }
        return (channelPicks[id] ?? AudioChannelPick()).fitted(to: Self.channelCount(id))
    }

    /// The channels the chosen input's sound is taken from.
    var audioChannels: AudioChannelPick {
        get { channels(for: audioDeviceID) }
        set { if let id = audioDeviceID { channelPicks[id] = newValue.fitted(to: Self.channelCount(id)) } }
    }

    /// How many input channels a device has (an XR18's USB has 18). 2 when it can't be told.
    static func channelCount(_ id: String) -> Int {
        if let d = AudioInputs.inputs().first(where: { $0.uid == id }) { return d.channels }
        if let d = AVCaptureDevice(uniqueID: id),
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(d.activeFormat.formatDescription)?.pointee, asbd.mChannelsPerFrame > 0 {
            return Int(asbd.mChannelsPerFrame)
        }
        return 2
    }
    /// Where Go live sends, kept on this Mac so a scheduled go-live after a relaunch uses the one last picked.
    var destination: Destination = Broadcast.savedDestination() {
        didSet { UserDefaults.standard.set(destination.rawValue, forKey: "broadcastDestination") }
    }
    /// The destination last picked; before one was ever saved, Custom RTMP when a custom address is set, else YouTube.
    static func savedDestination(_ d: UserDefaults = .standard) -> Destination {
        if let s = d.string(forKey: "broadcastDestination"), let v = Destination(rawValue: s) { return v }
        return (d.string(forKey: "broadcastCustomServer") ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? .youtube : .custom
    }

    // MARK: Recording settings (kept on this Mac, beside the recordings folder)

    /// The recording's own size and bitrate. The stream has its own (Stream setup's preset and bitrate); the
    /// two never share a setting. Each is H.264 from the same 1920 by 1080 picture.
    enum RecordQuality: String, CaseIterable, Identifiable {
        case high = "High", standard = "Standard", low = "Small"
        var id: String { rawValue }
        var width: Int { self == .low ? 1280 : 1920 }
        var height: Int { self == .low ? 720 : 1080 }
        var kbps: Int { switch self { case .high: 20_000; case .standard: 12_000; case .low: 5_000 } }
        /// Picture and sound, roughly, for the operator.
        var gigabytesPerHour: Double { Double(kbps + 192) * 1000 / 8 * 3600 / 1_000_000_000 }
        var text: String { "\(height)p, \(kbps / 1000) Mbps, about " + String(format: "%.0f", gigabytesPerHour.rounded()) + " GB an hour" }
        var about: String {
            switch self {
            case .high: "For editing afterwards or a big screen"
            case .standard: "Full HD at the quality of a good YouTube upload"
            case .low: "Smaller files, for an archive or a long day"
            }
        }
        static func named(_ s: String) -> RecordQuality? {
            let l = s.lowercased()
            return allCases.first { $0.rawValue.lowercased() == l || $0.id.lowercased() == l }
                ?? (["medium", "normal", "1080p"].contains(l) ? .standard : ["low", "720p"].contains(l) ? .low : ["best", "1080p high"].contains(l) ? .high : nil)
        }
    }
    var recordQuality: RecordQuality = RecordQuality(rawValue: UserDefaults.standard.string(forKey: "recordQuality") ?? "") ?? .standard {
        didSet { UserDefaults.standard.set(recordQuality.rawValue, forKey: "recordQuality") }
    }
    /// Start a recording whenever a stream starts, and stop it when the operator ends the stream. A recording
    /// already running when the stream starts is left alone, and goes on after the stream ends.
    var recordWithStream: Bool = UserDefaults.standard.bool(forKey: "recordWithStream") {
        didSet { UserDefaults.standard.set(recordWithStream, forKey: "recordWithStream") }
    }

    /// What started the recording running now, so only that stops it by itself: the stream ending stops only
    /// a recording the stream started.
    enum RecordingStarter: String { case operatorOrControl = "operator", stream }
    private(set) var recordingStarter: RecordingStarter?

    /// What started the stream running now: the go-live schedule ends only a stream it started.
    enum StreamStarter: String { case operatorOrControl = "operator", schedule }
    private(set) var streamStarter: StreamStarter?
    /// When the go-live schedule ends the stream it started.
    var streamEndsAt: Date?

    var customServer = UserDefaults.standard.string(forKey: "broadcastCustomServer") ?? "" {
        didSet { UserDefaults.standard.set(customServer, forKey: "broadcastCustomServer") }
    }

    // MARK: Streaming on this Mac

    /// This Mac encodes the live stream. Off: no capture or encoder runs, and the Stream panel says so with Turn on.
    var enabled: Bool = UserDefaults.standard.bool(forKey: "broadcastEnabled") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "broadcastEnabled")
            if !enabled { if streaming { stopStreaming() }; detachInput() }
            else { applyInput() }
        }
    }
    /// The destinations that go live together (ticked in the Stream panel's Setup). One encode, sent to each (ffmpeg's tee).
    var destinations: Set<Destination> = Broadcast.savedDestinations() {
        didSet { UserDefaults.standard.set(destinations.map(\.rawValue), forKey: "broadcastDestinations") }
    }
    /// The destinations last turned on; before any were, the one destination last picked (so a church that set
    /// Custom RTMP and then turned streaming on goes on sending there, not to YouTube).
    static func savedDestinations(_ d: UserDefaults = .standard) -> Set<Destination> {
        if let saved = d.stringArray(forKey: "broadcastDestinations") { return Set(saved.compactMap(Destination.init)) }
        return [savedDestination(d)]
    }
    /// Picks where going live sends: the one destination, and that one alone of the destinations ticked.
    func send(to d: Destination) {
        destination = d
        destinations = [d]
    }
    enum Preset: String, CaseIterable, Identifiable {
        case hd720 = "720p30", hd1080 = "1080p30", hd1080p60 = "1080p60"
        var id: String { rawValue }
        var fps: Int { self == .hd1080p60 ? 60 : 30 }
        var size: (Int, Int) { self == .hd720 ? (1280, 720) : (1920, 1080) }
        var kbps: Int { switch self { case .hd720: 3000; case .hd1080: 6000; case .hd1080p60: 9000 } }
    }
    var preset: Preset = Preset(rawValue: UserDefaults.standard.string(forKey: "broadcastPreset") ?? "") ?? .hd1080 {
        didSet { UserDefaults.standard.set(preset.rawValue, forKey: "broadcastPreset"); bitrateKbps = preset.kbps }
    }
    var bitrateKbps: Int = (UserDefaults.standard.object(forKey: "broadcastKbps") as? Int) ?? 6000 {
        didSet { UserDefaults.standard.set(bitrateKbps, forKey: "broadcastKbps") }
    }
    /// The camera, capture card or NDI source under the stream's graphics. It plays as the stream screen's
    /// own media (a canvas just for that screen), so the screen's look puts lower thirds and overlays over it.
    var input: MediaRef? = UserDefaults.standard.data(forKey: "broadcastInput").flatMap { try? JSONDecoder().decode(MediaRef.self, from: $0) } {
        didSet { UserDefaults.standard.set(input.flatMap { try? JSONEncoder().encode($0) }, forKey: "broadcastInput") }
    }
    /// What ffmpeg reports while streaming: the bitrate going out and frames it dropped; and frames the app dropped
    /// rather than fall behind.
    private(set) var outKbps: Double = 0
    private(set) var encoderDrops = 0
    private(set) var framesDropped = 0
    private static let canvasKey = "broadcastCanvas"

    var hasKey: (Destination) -> Bool { { d in d == .custom ? !Broadcast.shared.customServer.isEmpty : Keychain.get(Broadcast.keyAccount + "." + d.rawValue) != nil } }
    func setKey(_ key: String, for d: Destination) { Keychain.set(Self.keyAccount + "." + d.rawValue, key) }

    /// The stream screen picked in Broadcast setup; nil until one is picked, so nothing is ever put on a room screen by accident.
    var streamScreen: ScreenConfig? { screenID.flatMap { id in Store.shared.show.screens.first { $0.id == id } } }

    /// Makes a Stream screen with no output of its own, for the encoder only.
    func makeStreamScreen() {
        let s = ScreenConfig(name: "Stream")
        Store.shared.editShow { $0.screens.append(s) }
        screenID = s.id
        applyInput()
    }

    func setInput(_ m: MediaRef?) { input = m; applyInput() }

    /// Puts the input on the stream screen: a canvas just for it, playing the input.
    func applyInput() {
        guard enabled, let s = streamScreen else { return }
        let store = Store.shared
        guard let m = input else { detachInput(); return }
        var canvasID = UserDefaults.standard.string(forKey: Self.canvasKey).flatMap(UUID.init)
        if canvasID == nil || store.canvas(canvasID) == nil {
            var c = MediaCanvas(name: "Stream input", width: s.width, height: s.height)
            c.followsMain = false
            store.editShow { $0.canvases.append(c) }
            canvasID = c.id
            UserDefaults.standard.set(c.id.uuidString, forKey: Self.canvasKey)
        }
        guard let cid = canvasID else { return }
        store.editShow { sh in
            if let i = sh.screens.firstIndex(where: { $0.id == s.id }) { sh.screens[i].canvasID = cid; sh.screens[i].canvasPart = nil }
        }
        Live.shared.perform(.canvasMedia(canvas: cid, media: m), source: "broadcast")
    }

    private func detachInput() {
        guard let cid = UserDefaults.standard.string(forKey: Self.canvasKey).flatMap(UUID.init) else { return }
        Live.shared.perform(.canvasMedia(canvas: cid, media: nil), source: "broadcast")
    }

    static func isStreamAddress(_ s: String) -> Bool {
        let l = s.lowercased()
        guard l.hasPrefix("rtmp://") || l.hasPrefix("rtmps://") else { return false }
        return isSafeKey(s)
    }
    /// A stream address on this Mac (127.0.0.1, localhost or ::1): the only kind a test copy sends to.
    static func isLocalAddress(_ s: String) -> Bool {
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), scheme == "rtmp" || scheme == "rtmps",
              let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else { return false }
        return ["127.0.0.1", "localhost", "::1"].contains(host)
    }
    /// A test copy goes live only to this Mac, whatever its settings or keys say, so trying the stream from a copy
    /// can never put anything on the church's real destination.
    static func checkTestCopyTarget(_ url: String, testCopy: Bool = TestCopy.isTestCopy) throws {
        guard testCopy, !isLocalAddress(url) else { return }
        throw Problem("This is a test copy of Churchfront Screens: it streams only to this Mac (rtmp://127.0.0.1/...). Set a Custom RTMP address here.")
    }
    static func isSafeKey(_ s: String) -> Bool {
        !s.contains { "|[]".contains($0) || $0.isWhitespace || $0.isNewline }
    }

    /// The RTMP address for each destination that is on and has what it needs.
    func targets() throws -> [(Destination, String)] {
        try destinations.sorted { $0.rawValue < $1.rawValue }.map { d in
            let server = (d == .custom ? customServer : d.server).trimmingCharacters(in: .whitespaces)
            guard !server.isEmpty else { throw Problem("Give the RTMP address for the custom destination.") }
            // ffmpeg would also write to files or extra outputs given another kind of address (security review).
            guard Self.isStreamAddress(server) else { throw Problem("The stream address has to start with rtmp:// or rtmps://.") }
            let key = keyLookup(Self.keyAccount + "." + d.rawValue)
            if d != .custom && (key ?? "").isEmpty { throw Problem("Add the \(d.rawValue) stream key first.") }
            if let key, !Self.isSafeKey(key) { throw Problem("The \(d.rawValue) stream key has characters a stream key can't have.") }
            let url = key.map { server.hasSuffix("/") ? server + $0 : server + "/" + $0 } ?? server
            try Self.checkTestCopyTarget(url)
            return (d, url)
        }
    }

    private(set) var recording = false
    private(set) var recordingURL: URL?
    private(set) var recordStarted: Date?
    private(set) var streaming = false
    private(set) var streamStarted: Date?
    private(set) var lastError: String?
    /// Why the stream stopped by itself (ffmpeg failed or lost the server); nil once it starts again or the
    /// operator ends it. The top bar shows it.
    private(set) var streamFailure: String?
    /// Why the last recording didn't start, until one does (the Presentation API's capture status reports it).
    private(set) var recordFailure: String?
    private(set) var framesSent = 0
    /// The sound input's peak in dB, both channels, while recording or streaming.
    private(set) var inputLevels: (Float, Float) = (-80, -80)
    @ObservationIgnored private var levelSink: LevelSink?
    @ObservationIgnored private var levelTimer: Timer?

    @ObservationIgnored private var compositor: FrameCompositor?
    @ObservationIgnored private var recorder: Recorder?
    @ObservationIgnored private var streamer: Streamer?
    /// Counts streams started, so an old stream's ffmpeg ending late can never stop a newer stream.
    @ObservationIgnored private var streamGeneration = 0
    @ObservationIgnored private var audio: AudioCapture?

    static let keyAccount = "broadcast.streamkey"
    /// Where going live reads the stream keys: the keychain. The self-tests put in one that has none, so a check of
    /// "no stream key" can never find this Mac's real key and go live with it.
    @ObservationIgnored var keyLookup: (String) -> String? = { Keychain.get($0) }
    var hasStreamKey: Bool { Keychain.get(Self.keyAccount + "." + destination.rawValue) != nil }
    func setStreamKey(_ key: String) { Keychain.set(Self.keyAccount + "." + destination.rawValue, key) }

    static var audioDevices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    static var ffmpeg: String? {
        let beside = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("ffmpeg").path
        let inside = Bundle.main.resourceURL?.appendingPathComponent("ffmpeg").path ?? ""
        return [inside, beside, "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    var screen: ScreenConfig? {
        let screens = Store.shared.show.screens
        return screens.first { $0.id == screenID } ?? screens.first { $0.name.lowercased().contains("stream") }
            ?? screens.first { $0.role == .audience }
    }

    // MARK: Starting and stopping

    private func ensurePipeline() throws {
        guard compositor == nil else { return }
        guard let s = screen else { throw Problem("There's no screen to send. Add one in Settings, Screens.") }
        let c = FrameCompositor(screenID: s.id, width: 1920, height: 1080, frameRate: Double(enabled ? preset.fps : 30), keying: false)
        c.start()
        compositor = c
        if let id = audioDeviceID {
            let a = AudioCapture(uid: id, channels: channels(for: id))
            do { try a.start() } catch {
                // A sound input that isn't there leaves the picture going, with silence; the log says why.
                Live.shared.log("Sound input: " + error.localizedDescription + " Going on without sound.")
                return
            }
            audio = a
            let ls = LevelSink()
            a.add(ls)
            levelSink = ls
            levelTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { _ in
                MainActor.assumeIsolated {
                    let b = Broadcast.shared
                    guard let p = b.levelSink?.take() else { return }
                    func db(_ v: Float) -> Float { v > 0 ? max(-80, 20 * log10(v)) : -80 }
                    b.inputLevels = (max(db(p.0), b.inputLevels.0 - 1.5), max(db(p.1), b.inputLevels.1 - 1.5))
                }
            }
        }
    }

    private func teardownIfIdle() {
        guard !recording && !streaming else { return }
        compositor?.stop(); compositor = nil
        audio?.stop(); audio = nil
        levelTimer?.invalidate(); levelTimer = nil; levelSink = nil
        inputLevels = (-80, -80)
    }

    /// `ask`: the operator is there to be asked about a recordings folder that can't be found.
    func startRecording(ask: Bool = true, by starter: RecordingStarter = .operatorOrControl) throws {
        guard !recording else { return }
        do { try beginRecording(ask: ask, by: starter); recordFailure = nil } catch { recordFailure = error.localizedDescription; throw error }
    }

    private func beginRecording(ask: Bool, by starter: RecordingStarter) throws {
        // The folder first, so a missing drive doesn't leave the pipeline running for nothing.
        let dir = try LibraryLocation.recordingsFolderForRecording(ask: ask)
        try ensurePipeline()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        // Named by the second it starts; one started in the same second as another gets " 2" and so on.
        let base = "\(screen?.name ?? "Program") \(f.string(from: Date()))"
        var url = dir.appendingPathComponent(base + ".mov")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = dir.appendingPathComponent("\(base) \(n).mov"); n += 1 }
        let r = try Recorder(url: url, withAudio: audio != nil, quality: recordQuality, fps: enabled ? preset.fps : 30)
        recorder = r
        compositor?.add(r)
        audio?.add(r)
        recording = true
        recordingURL = url
        recordStarted = Date()
        recordingStarter = starter
        lastError = nil
        Live.shared.log("Recording \(screen?.name ?? "the program") to \(url.lastPathComponent)" + (starter == .stream ? " (with the stream)" : ""))
    }

    func stopRecording() {
        guard recording, let r = recorder else { return }
        compositor?.remove(r)
        audio?.remove(r)
        recorder = nil
        recording = false
        recordingStarter = nil
        r.finish { url in
            Task { @MainActor in Live.shared.log("Saved \(url.lastPathComponent)") }
        }
        teardownIfIdle()
    }

    /// Where going live would send, or why it can't: ffmpeg missing, no destination, no stream key, no screen.
    /// Starting checks this first, and the go-live schedule shows its reason in the warning instead of trying.
    func streamTargets(key given: String? = nil) throws -> (ffmpeg: String, urls: [String]) {
        guard let ff = Self.ffmpeg else {
            throw Problem("Streaming needs ffmpeg on this Mac (brew install ffmpeg), or ffmpeg placed beside \(AppIdentity.name).")
        }
        if enabled {
            // Going live sends to every destination that's on, from one encode.
            guard streamScreen != nil else { throw Problem("Pick the stream screen in Stream, Setup first.") }
            let t = try targets()
            guard !t.isEmpty else { throw Problem("Turn on at least one destination.") }
            return (ff, t.map(\.1))
        }
        let key = (given ?? keyLookup(Self.keyAccount + "." + destination.rawValue)).flatMap { $0.isEmpty ? nil : $0 }
        let server = (destination == .custom ? customServer : destination.server).trimmingCharacters(in: .whitespaces)
        guard !server.isEmpty else { throw Problem("Give the RTMP address for a custom destination.") }
        guard Self.isStreamAddress(server) else { throw Problem("The stream address has to start with rtmp:// or rtmps://.") }
        if destination != .custom && key == nil { throw Problem("Add the \(destination.rawValue) stream key first.") }
        if let key, !Self.isSafeKey(key) { throw Problem("The \(destination.rawValue) stream key has characters a stream key can't have.") }
        guard screen != nil else { throw Problem("There's no screen to send. Add one in Settings, Screens.") }
        let url = key.map { server.hasSuffix("/") ? server + $0 : server + "/" + $0 } ?? server
        try Self.checkTestCopyTarget(url)
        return (ff, [url])
    }

    /// Why going live wouldn't work now, or nil when it would.
    var goLiveProblem: String? {
        do { _ = try streamTargets(); return nil } catch { return error.localizedDescription }
    }

    func startStreaming(key given: String? = nil, by starter: StreamStarter = .operatorOrControl) throws {
        guard !streaming else { return }
        let (ff, urls) = try streamTargets(key: given)
        for u in urls { try Self.checkTestCopyTarget(u) }      // the last word before ffmpeg starts
        try ensurePipeline()
        outKbps = 0; encoderDrops = 0; framesDropped = 0
        let size = enabled ? preset.size : (1920, 1080)
        let opts = Streamer.Options(fps: enabled ? preset.fps : 30, kbps: enabled ? bitrateKbps : 6000, width: size.0, height: size.1)
        streamGeneration += 1
        let generation = streamGeneration
        let s = try Streamer(ffmpeg: ff, targets: urls, options: opts, withSound: audio != nil,
                             onProgress: { kbps, drops, local in
                                 Task { @MainActor in
                                     let b = Broadcast.shared
                                     guard b.streamGeneration == generation else { return }
                                     b.outKbps = kbps; b.encoderDrops = drops; b.framesDropped = local
                                 }
                             }) { [weak self] message in
            Task { @MainActor in self?.streamFailed(message, generation: generation) }
        }
        streamer = s
        compositor?.add(s)
        audio?.add(s)
        streaming = true
        streamStarted = Date()
        streamStarter = starter
        streamEndsAt = nil
        streamFailure = nil
        lastError = nil
        Live.shared.log("Streaming \(screen?.name ?? "the program") to " + destinationText + " (" + urls.map(Self.serverText).joined(separator: ", ") + ")"
                        + (starter == .schedule ? " (on schedule)" : ""))
        recordAlongside()
    }

    /// A stream address cut to its server, to show where a stream goes without its key: "rtmp://live.restream.io".
    static func serverText(_ url: String) -> String {
        guard let u = URL(string: url), let scheme = u.scheme, let host = u.host else { return "?" }
        return scheme + "://" + host + (u.port.map { ":\($0)" } ?? "")
    }
    /// The servers going live would send to now, or nil when it couldn't go live.
    var streamServers: [String]? { (try? streamTargets())?.urls.map(Self.serverText) }

    /// The streamer's counts (frames in, encoded and dropped; sound packets), while streaming.
    var streamStats: [String: Any] { streamer?.stats ?? [:] }
    /// The sound input's rate, channels, frames read and failed reads, while it runs.
    var audioInfo: (rate: Double, channels: Int, frames: Int64, failedReads: Int)? { audio?.info }

    /// Where the stream goes, for the operator: "YouTube" or "Facebook, YouTube".
    var destinationText: String { enabled ? destinations.map(\.rawValue).sorted().joined(separator: ", ") : destination.rawValue }

    /// The stream numbered `generation` failed: stops it if it is the one running now. An earlier stream's ffmpeg
    /// ending late once stopped the stream that replaced it about ten seconds after it started.
    func streamFailed(_ ffmpegMessage: String, generation: Int) {
        guard streaming, streamGeneration == generation else { return }
        let message = Self.readableFailure(ffmpegMessage)
        lastError = message
        Live.shared.log("Stream: \(message)")
        stopStreaming(failed: message)
    }
    /// The number of the stream running now (or last run).
    var currentStreamGeneration: Int { streamGeneration }

    /// With "Record when streaming" on, a stream that starts starts a recording too, unless one is running.
    private func recordAlongside() {
        guard recordWithStream, !recording else { return }
        do { try startRecording(ask: false, by: .stream) } catch {
            lastError = "Streaming, but the recording didn't start: " + error.localizedDescription
            Live.shared.log(lastError!)
        }
    }

    /// `failed`: why the stream stopped by itself. A recording the stream started goes on then (the room is
    /// still worth having on disk) and stops when the operator ends the stream or the recording.
    func stopStreaming(failed: String? = nil) {
        guard streaming, let s = streamer else { return }
        compositor?.remove(s)
        audio?.remove(s)
        s.stop()
        streamer = nil
        streaming = false
        streamStarter = nil
        streamEndsAt = nil
        streamFailure = failed
        if failed == nil, recordingStarter == .stream { stopRecording() }
        teardownIfIdle()
    }

    /// ffmpeg's error output as a sentence for the operator: what happened, then ffmpeg's first error line.
    static func readableFailure(_ ffmpeg: String) -> String {
        let lines = ffmpeg.split(whereSeparator: \.isNewline).map { line -> String in
            var l = String(line)
            while l.hasPrefix("["), let r = l.range(of: "] ") { l = String(l[r.upperBound...]) }    // "[rtmp @ 0x...] "
            return l.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        let all = lines.joined(separator: " ").lowercased()
        let what: String? = all.contains("broken pipe") || all.contains("connection reset") || all.contains("end of file")
            ? "The connection to the stream server dropped."
            : all.contains("connection refused") ? "The stream server refused the connection."
            : all.contains("timed out") || all.contains("timeout") ? "The stream server didn't answer."
            : all.contains("not found") || all.contains("unauthorized") || all.contains("forbidden") ? "The stream server turned the stream down; check the stream key."
            : nil
        let first = lines.first { l in ["error", "fail", "refused", "denied", "invalid", "broken", "cannot"].contains { l.lowercased().contains($0) } } ?? lines.last ?? ""
        let detail = String(first.prefix(160))
        guard let what else { return detail.isEmpty ? "ffmpeg stopped." : detail }
        return detail.isEmpty ? what : what + " (" + detail + ")"
    }

    /// The operator dismissed a failed stream's message. A recording it started keeps going until stopped.
    func clearStreamFailure() { streamFailure = nil }

    /// A stream that couldn't start at all (the encoder or sound input wouldn't open) shows as failed, as one that
    /// stopped by itself does, so a go-live nobody pressed doesn't fail without a sign.
    func noteStreamFailure(_ message: String) {
        guard !streaming else { return }
        streamFailure = message
        lastError = message
    }

    /// End the stream (End stream, stream stop, an action): stops it, or after it failed, clears the failure and
    /// stops the recording it started, as ending it would have.
    func endStream() {
        if streaming { stopStreaming(); return }
        guard streamFailure != nil else { return }
        streamFailure = nil
        if recordingStarter == .stream { stopRecording() }
    }

    /// Quitting: ends the stream and finishes the recording's file, waiting for it (up to 5 s), so a recording
    /// running at quit is a whole, playable .mov.
    func finishForQuit() {
        if streaming { stopStreaming() }
        guard recording, let r = recorder else { return }
        compositor?.remove(r)
        audio?.remove(r)
        recorder = nil
        recording = false
        recordingStarter = nil
        let done = DispatchSemaphore(value: 0)
        r.finish { _ in done.signal() }
        _ = done.wait(timeout: .now() + 5)
        teardownIfIdle()
    }

    struct Problem: LocalizedError { var message: String; init(_ m: String) { message = m }; var errorDescription: String? { message } }
}

// MARK: - Recorder

/// H.264 video (and AAC sound when there is an input) into a .mov, timed by
/// the host clock so picture and sound line up.
final class Recorder: FrameSink, AudioSink, @unchecked Sendable {
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audioIn: AVAssetWriterInput?
    private let lock = NSLock()
    private var started = false
    private var finished = false
    private var lastTime: CMTime = .invalid
    let url: URL

    init(url: URL, withAudio: Bool, quality: Broadcast.RecordQuality = .standard, fps: Int = 30) throws {
        self.url = url
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        // Frames come at 1920 by 1080; a smaller size is scaled by the writer, the whole picture kept.
        video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: quality.width, AVVideoHeightKey: quality.height,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: quality.kbps * 1000, AVVideoExpectedSourceFrameRateKey: fps,
                                              AVVideoMaxKeyFrameIntervalKey: fps * 2],
        ])
        video.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        writer.add(video)
        if withAudio {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000,
            ])
            a.expectsMediaDataInRealTime = true
            writer.add(a)
            audioIn = a
        } else {
            audioIn = nil
        }
        guard writer.startWriting() else { throw writer.error ?? Broadcast.Problem("Couldn't start the recording.") }
    }

    private func now() -> CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    func deliver(_ buffer: CVPixelBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !finished else { return }
        let t = now()
        if !started { writer.startSession(atSourceTime: t); started = true }
        guard video.isReadyForMoreMediaData, t > lastTime || !lastTime.isValid else { return }
        if adaptor.append(buffer, withPresentationTime: t) { lastTime = t }
    }

    func deliver(audio sample: CMSampleBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !finished, started, let a = audioIn, a.isReadyForMoreMediaData else { return }
        a.append(sample)
    }

    func finish(_ done: @escaping @Sendable (URL) -> Void) {
        lock.lock()
        finished = true
        lock.unlock()
        video.markAsFinished()
        audioIn?.markAsFinished()
        let url = self.url
        writer.finishWriting { done(url) }
    }
}

// MARK: - Streamer

/// The stream: this app encodes (StreamEncoder: the hardware H.264 encoder and AAC) and writes FLV into ffmpeg's
/// input; ffmpeg sends it on to each destination unchanged (-c copy), which takes it a few megabits a second.
/// Sound comes from the app's own capture of the input (AudioCapture), never ffmpeg's.
final class Streamer: FrameSink, AudioSink, StreamOutput, @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let lock = NSLock()
    private var open = true
    private var stopped = false
    private var failed = false
    private let queue = DispatchQueue(label: "cuescreens.stream", qos: .userInitiated)
    private var pending = 0                        // bytes queued for ffmpeg, not yet written
    private var lastMoved = CACurrentMediaTime()   // when a write last finished, or the queue was last empty
    private var watchdog: DispatchSourceTimer?
    private var encoder: StreamEncoder?
    private let onFail: @Sendable (String) -> Void

    struct Options: Equatable {
        var fps = 30
        var kbps = 6000
        var width = 1920
        var height = 1080
    }
    /// How long ffmpeg may take nothing (the server stopped reading, the connection hung) before the stream counts as failed.
    static let stallLimit: TimeInterval = 20

    init(ffmpeg: String, targets: [String], options: Options = Options(), withSound: Bool,
         onProgress: (@Sendable (Double, Int, Int) -> Void)? = nil, onFail: @escaping @Sendable (String) -> Void) throws {
        self.onFail = onFail
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = Self.arguments(targets: targets)
        process.standardInput = input
        // A write after ffmpeg has gone (it failed, or lost the server) gets an error, not SIGPIPE, which would end
        // the whole app; the stream's failure is reported from ffmpeg's exit instead.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        // This app's ends of the pipes stay out of ffmpeg: holding its own input's write end, ffmpeg never saw the
        // input end and kept streaming after the stream was ended.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
        let out = Pipe()
        _ = fcntl(out.fileHandleForReading.fileDescriptor, F_SETFD, FD_CLOEXEC)
        process.standardOutput = out
        var buffer = ""
        var kbps = 0.0
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            guard let self else { return }
            buffer += String(data: h.availableData, encoding: .utf8) ?? ""
            while let r = buffer.range(of: "\n") {
                let line = String(buffer[..<r.lowerBound]); buffer.removeSubrange(..<r.upperBound)
                if line.hasPrefix("bitrate="), let v = Double(line.dropFirst(8).replacingOccurrences(of: "kbits/s", with: "")) { kbps = v }
                if line.hasPrefix("drop_frames="), let d = Int(line.dropFirst(12)) {
                    onProgress?(kbps, d, self.encoder?.framesDropped ?? 0)
                }
            }
        }
        let err = Pipe()
        _ = fcntl(err.fileHandleForReading.fileDescriptor, F_SETFD, FD_CLOEXEC)
        process.standardError = err
        process.terminationHandler = { [weak self] p in
            let msg = String(data: err.fileHandleForReading.availableData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // Ended by stop(): not a failure, whatever ffmpeg's exit status.
            self?.fail(msg.isEmpty ? "ffmpeg stopped (\(p.terminationStatus))" : String(msg.suffix(4000)))
        }
        encoder = try StreamEncoder(settings: .init(fps: options.fps, kbps: options.kbps, width: options.width, height: options.height),
                                    output: self, withSound: withSound)
        try process.run()
        let w = DispatchSource.makeTimerSource(queue: .global())
        w.schedule(deadline: .now() + 2, repeating: 2)
        w.setEventHandler { [weak self] in self?.checkMoving() }
        watchdog = w
        w.resume()
    }

    /// ffmpeg's arguments: FLV from this app on its input, sent to each destination as it is.
    static func arguments(targets: [String]) -> [String] {
        var args = ["-hide_banner", "-loglevel", "error", "-nostats", "-progress", "pipe:1",
                    // No -fflags nobuffer: with it ffmpeg drops what it read while finding the streams, the
                    // first second of picture.
                    "-probesize", "1000000", "-analyzeduration", "1000000",
                    "-f", "flv", "-i", "pipe:0", "-map", "0", "-c", "copy"]
        if targets.count == 1, let target = targets.first {
            args += ["-f", target.hasPrefix("rtmp") ? "flv" : "mpegts", target]
        } else {
            // One encode, sent to each destination; one that fails doesn't stop the others.
            args += ["-f", "tee", targets.map { "[f=\($0.hasPrefix("rtmp") ? "flv" : "mpegts"):onfail=ignore]\($0)" }.joined(separator: "|")]
        }
        return args
    }

    func deliver(_ buffer: CVPixelBuffer) { encoder?.deliver(buffer) }
    func deliver(audio sample: CMSampleBuffer) { encoder?.deliver(audio: sample) }

    /// Frames the encoder dropped because ffmpeg wasn't keeping up, and the encoder's counts, for the status.
    var stats: [String: Any] {
        guard let e = encoder else { return [:] }
        return ["frames_in": e.framesIn, "frames_encoded": e.framesEncoded, "frames_dropped": e.framesDropped,
                "audio_packets": e.audioPackets, "audio_resyncs": e.audioResyncs, "hardware_encoder": e.isHardware]
    }

    // MARK: StreamOutput

    func send(_ data: Data) {
        lock.lock()
        guard open else { lock.unlock(); return }
        if pending == 0 { lastMoved = CACurrentMediaTime() }
        pending += data.count
        lock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            try? self.input.fileHandleForWriting.write(contentsOf: data)
            self.lock.lock(); self.pending -= data.count; self.lastMoved = CACurrentMediaTime(); self.lock.unlock()
        }
    }

    var backlog: Int { lock.lock(); defer { lock.unlock() }; return pending }

    /// ffmpeg took nothing for `stallLimit` with the stream waiting: the server stopped reading (once the
    /// connection hung half closed and viewers saw black while the app kept waiting). Reported as a failure.
    private func checkMoving() {
        lock.lock()
        let stuck = open && pending > 0 && CACurrentMediaTime() - lastMoved > Self.stallLimit
        lock.unlock()
        if stuck { fail("The stream server stopped taking the stream (nothing could be sent for \(Int(Self.stallLimit)) seconds).") }
    }

    /// Reports the stream's failure once, unless it was ended on purpose.
    private func fail(_ message: String) {
        lock.lock()
        let report = !stopped && !failed
        failed = true
        lock.unlock()
        if report { onFail(message) }
    }

    /// Seconds ffmpeg gets to finish after the stream ends before it is told to stop (SIGTERM), and then made to.
    static let finishGrace: TimeInterval = 3
    static let killAfter: TimeInterval = 6

    var isRunning: Bool { process.isRunning }

    /// Ends the stream: the encoder's last frames go out, then ffmpeg's input closes so it finishes cleanly.
    /// The stop and the kill after it don't wait on the write queue: a write stuck there (ffmpeg no longer
    /// reading) once left ffmpeg sending to the server after the stream had ended.
    func stop() {
        lock.lock(); stopped = true; lock.unlock()
        watchdog?.cancel(); watchdog = nil
        encoder?.finish()
        lock.lock(); open = false; lock.unlock()
        queue.async { [input] in try? input.fileHandleForWriting.close() }
        let process = self.process
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.finishGrace) { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.killAfter) {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }
}

// MARK: - Audio

protocol AudioSink: AnyObject { func deliver(audio: CMSampleBuffer) }

/// Which two of an input's channels the recording and stream take (numbered from 1, as on the console).
/// A stereo pair puts one channel on the left and one on the right (usually neighbours, like 13 and 14 of an
/// XR18's USB); two mono channels are mixed together into the middle (each at half, so the sum doesn't clip),
/// with the second left out for a single mono channel.
struct AudioChannelPick: Codable, Hashable {
    enum Mode: String, Codable, CaseIterable { case pair, mono }
    var mode: Mode = .pair
    var left = 1                 // the pair's left; mono: the first channel
    var right = 2                // the pair's right; mono: the second (0: none)

    init(mode: Mode = .pair, left: Int = 1, right: Int = 2) { self.mode = mode; self.left = left; self.right = right }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = (try? c.decode(Mode.self, forKey: .mode)) ?? .pair
        left = (try? c.decode(Int.self, forKey: .left)) ?? 1
        right = (try? c.decode(Int.self, forKey: .right)) ?? 2
    }

    /// Kept to the channels a device has: one with a single channel takes it on both sides.
    func fitted(to channels: Int) -> AudioChannelPick {
        let n = max(1, channels)
        var p = self
        p.left = min(max(1, left), n)
        if mode == .pair {
            p.right = n == 1 ? 1 : min(max(1, right), n)
        } else {
            p.right = right <= 0 || n == 1 ? 0 : min(right, n)
        }
        return p
    }

    /// The first two channels as left and right, which is what a two channel device gives anyway.
    func isPassThrough(deviceChannels: Int) -> Bool { deviceChannels == 2 && mode == .pair && left == 1 && right == 2 }

    var text: String {
        switch mode {
        case .pair:
            if left == right { return "Channel \(left) on both sides" }
            return left + 1 == right ? "Channels \(left) and \(right), stereo" : "Channel \(left) left, channel \(right) right"
        case .mono: return right > 0 ? "Channels \(left) and \(right), mono" : "Channel \(left), mono"
        }
    }

    /// The left and right of one frame from `value(channel)` (channels from 0).
    @inline(__always) func mix(_ value: (Int) -> Float) -> (Float, Float) {
        switch mode {
        case .pair: return (value(left - 1), value(right - 1))
        case .mono:
            let m = right > 0 ? (value(left - 1) + value(right - 1)) * 0.5 : value(left - 1)
            return (m, m)
        }
    }

    /// "13-14" or "13,14" (a stereo pair), "mono 13" or "mono 13,14".
    static func parse(_ s: String) -> AudioChannelPick? {
        var t = s.lowercased().trimmingCharacters(in: .whitespaces)
        let mono = t.hasPrefix("mono")
        if mono { t = String(t.dropFirst(4)) }
        t = t.replacingOccurrences(of: "channels", with: "").replacingOccurrences(of: "channel", with: "").replacingOccurrences(of: "ch", with: "")
        let nums = t.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.filter { $0 > 0 }
        guard let a = nums.first, nums.count <= 2 else { return nil }
        if mono { return AudioChannelPick(mode: .mono, left: a, right: nums.count > 1 ? nums[1] : 0) }
        return AudioChannelPick(mode: .pair, left: a, right: nums.count > 1 ? nums[1] : a + 1)
    }

    /// The chosen channels of a sound buffer from the device, as a stereo buffer (32 bit float, interleaved),
    /// timed as the original. Reads float, 16, 24 and 32 bit integer, interleaved or not.
    func stereo(from sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard let fmt = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM, asbd.mChannelsPerFrame > 0 else { return nil }
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0 else { return nil }
        var size = 0
        _ = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample, bufferListSizeNeededOut: &size, bufferListOut: nil, bufferListSize: 0,
                                                                    blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard size > 0 else { return nil }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { raw.deallocate() }
        let abl = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample, bufferListSizeNeededOut: nil, bufferListOut: abl, bufferListSize: size,
                blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
                blockBufferOut: &block) == noErr else { return nil }
        let buffers = UnsafeMutableAudioBufferListPointer(abl)
        let channels = Int(asbd.mChannelsPerFrame)
        let split = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let bits = Int(asbd.mBitsPerChannel)
        let step = split ? Int(asbd.mBytesPerFrame) : Int(asbd.mBytesPerFrame) / channels      // bytes per sample
        guard step > 0 else { return nil }
        let pick = fitted(to: channels)
        var out = [Float](repeating: 0, count: frames * 2)
        for f in 0..<frames {
            let (l, r) = pick.mix { c in
                guard c >= 0, c < channels else { return 0 }
                let buf = split ? buffers[c] : buffers[0]
                guard let p = buf.mData else { return 0 }
                let at = (split ? f : f * channels + c) * step
                guard at + step <= Int(buf.mDataByteSize) else { return 0 }
                if isFloat && bits == 32 { return p.loadUnaligned(fromByteOffset: at, as: Float.self) }
                if isFloat && bits == 64 { return Float(p.loadUnaligned(fromByteOffset: at, as: Double.self)) }
                switch (bits, step) {
                case (16, _): return Float(p.loadUnaligned(fromByteOffset: at, as: Int16.self)) / 32768
                case (24, 3):
                    let b = p.advanced(by: at).assumingMemoryBound(to: UInt8.self)
                    let v = Int32(bitPattern: (UInt32(b[0]) << 8) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 24))
                    return Float(v) / 2147483648
                case (_, 4): return Float(p.loadUnaligned(fromByteOffset: at, as: Int32.self)) / 2147483648
                default: return 0
                }
            }
            out[f * 2] = l; out[f * 2 + 1] = r
        }
        return Self.stereoBuffer(out, frames: frames, rate: asbd.mSampleRate, at: CMSampleBufferGetPresentationTimeStamp(sample))
    }

    /// Interleaved 32 bit float stereo samples as a sound buffer.
    static func stereoBuffer(_ samples: [Float], frames: Int, rate: Double, at pts: CMTime) -> CMSampleBuffer? {
        var asbd = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                               mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2,
                                               mBitsPerChannel: 32, mReserved: 0)
        var fmt: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                             extensions: nil, formatDescriptionOut: &fmt) == noErr, let fmt else { return nil }
        let bytes = frames * 8
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block else { return nil }
        let ok = samples.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }
        guard ok == noErr else { return nil }
        var sb: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: fmt, sampleCount: frames,
                                                                   presentationTimeStamp: pts, packetDescriptions: nil, sampleBufferOut: &sb) == noErr else { return nil }
        return sb
    }
}

/// Sound from an input device, for the recording, the stream and the meter: the chosen two of its channels, as
/// stereo (32 bit float, interleaved), stamped by the host clock. Read through Core Audio's HAL (HALAudioInput),
/// which takes every channel cleanly from an 18 channel XR18 where AVFoundation's capture lost samples.
final class AudioCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var sinks: [AudioSink] = []
    private var input: HALAudioInput?
    let uid: String
    let channels: AudioChannelPick

    init(uid: String, channels: AudioChannelPick = AudioChannelPick()) {
        self.uid = uid
        self.channels = channels
    }

    /// The input's sample rate and what it has read (for the status).
    var info: (rate: Double, channels: Int, frames: Int64, failedReads: Int)? {
        guard let i = input else { return nil }
        let c = i.counts
        return (i.sampleRate, i.channels, c.frames, c.failedReads)
    }

    func start() throws {
        guard let id = AudioInputs.deviceID(uid: uid) else { throw Broadcast.Problem("The sound input isn't connected.") }
        // Core Audio gives silence until the microphone is allowed; ask, as AVFoundation's capture did.
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
        let i = HALAudioInput(deviceID: id, pick: channels) { [weak self] samples, frames, rate, host in
            guard let self, let sound = AudioChannelPick.stereoBuffer(samples, frames: frames, rate: rate,
                                                                      at: CMClockMakeHostTimeFromSystemUnits(host)) else { return }
            self.lock.lock(); let targets = self.sinks; self.lock.unlock()
            for s in targets { s.deliver(audio: sound) }
        }
        try i.start()
        input = i
    }

    func stop() { input?.stop(); input = nil }
    func add(_ s: AudioSink) { lock.lock(); sinks.append(s); lock.unlock() }
    func remove(_ s: AudioSink) { lock.lock(); sinks.removeAll { $0 === s }; lock.unlock() }
}

/// Peaks of the incoming sound, for the meter.
final class LevelSink: AudioSink, @unchecked Sendable {
    private let lock = NSLock()
    private var peak: (Float, Float) = (0, 0)

    func deliver(audio sample: CMSampleBuffer) {
        var list = AudioBufferList()
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample, bufferListSizeNeededOut: nil, bufferListOut: &list,
                bufferListSize: MemoryLayout<AudioBufferList>.size, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
                flags: 0, blockBufferOut: &block) == noErr,
              let fmt = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee,
              let data = list.mBuffers.mData else { return }
        let channels = max(1, Int(asbd.mChannelsPerFrame))
        var p: [Float] = [0, 0]
        if asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0 {
            let n = Int(list.mBuffers.mDataByteSize) / 4
            let f = data.assumingMemoryBound(to: Float.self)
            for i in 0..<n { let c = min(1, i % channels); p[c] = max(p[c], abs(f[i])) }
        } else if asbd.mBitsPerChannel == 16 {
            let n = Int(list.mBuffers.mDataByteSize) / 2
            let s = data.assumingMemoryBound(to: Int16.self)
            for i in 0..<n { let c = min(1, i % channels); p[c] = max(p[c], abs(Float(s[i]) / 32768)) }
        } else if asbd.mBitsPerChannel == 32 {
            let n = Int(list.mBuffers.mDataByteSize) / 4
            let s = data.assumingMemoryBound(to: Int32.self)
            for i in 0..<n { let c = min(1, i % channels); p[c] = max(p[c], abs(Float(s[i]) / 2147483648)) }
        }
        if channels == 1 { p[1] = p[0] }
        lock.lock(); peak = (max(peak.0, p[0]), max(peak.1, p[1])); lock.unlock()
    }

    func take() -> (Float, Float) { lock.lock(); defer { peak = (0, 0); lock.unlock() }; return peak }
}
