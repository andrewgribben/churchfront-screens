import SwiftUI
import AVFoundation

// The Stream panel, for churches where this Mac is the live stream encoder: a camera, capture card or
// switcher comes in, the stream screen's look puts the graphics over it, and it goes out by RTMP to one or
// more destinations, with a copy recorded here. Off by default (Settings, Video Inputs, or Turn on here); a church
// with its own encoder sends the Alpha Key to its switcher instead. Off, the pages still show, under a line saying so.
// The panel opens beside the right column of Show or Edit, or over it on a narrow window
// (the Go live button at the far right of the top bar, Control-Command-3, View > Stream, or the stream command), so the slides and monitors stay in
// view while the stream runs. Closing it changes nothing about the stream.

struct StreamPanel: View {
    /// Wide enough for the Live page's preview and stats; it covers the right column, never the monitors.
    static let width: CGFloat = 420
    @Bindable var ui = UIState.shared
    var b = Broadcast.shared

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            // Streaming off on this Mac still shows both pages, so every option can be seen and set before turning it on.
            // Show mode's Record gate locked: the panel opens to watch the stream, and its buttons are off.
            let locked = ui.gate(.record) == .locked
            if locked { lockedNotice; Hairline() }
            if !b.enabled { offNotice.disabled(locked); Hairline() }
            Group {
                if ui.broadcastPage == .live {
                    BroadcastLivePage()
                } else {
                    BroadcastSetupPage()
                }
            }
            .disabled(locked)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
        .background(Signal.surface)
        .overlay(alignment: .leading) { Rectangle().fill(Signal.line).frame(width: 1) }
        .shadow(color: .black.opacity(0.35), radius: 14, x: -4)
        .onExitCommand { ui.streamPanel = false }
    }

    /// STREAM and its state, the Live and Setup pages, the recordings folder, and close.
    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 12)).foregroundStyle(Signal.accent)
                Text("STREAM").font(Signal.sans(13, .bold)).tracking(13 * 0.09)
                if b.enabled {
                    Tally(state: b.streaming ? .program : .off,
                          label: b.streaming ? "On air" + (b.streamStarted.map { " · " + GoLiveControl.elapsed($0, now: Live.shared.now) } ?? "") : "Off air")
                }
                Spacer()
                Button { revealRecordings() } label: { Image(systemName: "film").foregroundStyle(Signal.inkSubtle) }
                    .buttonStyle(.plain).help("Show the recordings folder in the Finder")
                Button { ui.streamPanel = false } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Signal.inkSubtle)
                        .frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Close the Stream panel (Control-Command-3). The stream keeps going.")
                .accessibilityLabel("Close the Stream panel")
            }
            pageTabs
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Signal.chrome)
    }

    /// Live and Setup, the page shown in the accent fill and outline so it reads at a glance.
    private var pageTabs: some View {
        HStack(spacing: 2) {
            ForEach(UIState.BroadcastPage.allCases, id: \.self) { page in
                let on = ui.broadcastPage == page
                Button { ui.broadcastPage = page } label: {
                    Text(page.rawValue)
                        .font(Signal.sans(13, on ? .semibold : .medium))
                        .foregroundStyle(on ? Signal.accent : Signal.inkMuted)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(on ? Signal.accentSoft : .clear))
                        .overlay(RoundedRectangle(cornerRadius: Signal.rSM).strokeBorder(on ? Signal.accent : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityLabel("Stream \(page.rawValue)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surfaceSunken))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
    }

    /// Record locked in Show mode (View > Customize Show Mode): why the buttons below don't work, and the way round.
    private var lockedNotice: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Signal.warning)
            VStack(alignment: .leading, spacing: 3) {
                Text("Locked in Show mode").font(Signal.sans(13, .semibold))
                Text("Going live and recording are locked here. Switch to Edit to use them, or change it in View, Customize Show Mode.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Signal.warningSoft)
        .accessibilityElement(children: .combine)
    }

    /// Streaming off on this Mac: one line and the switch to turn it on, above the pages rather than instead of them.
    private var offNotice: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Streaming is off on this Mac").font(Signal.sans(13, .semibold))
                Text("Turn it on when this Mac encodes the stream. With a separate encoder, leave it off and key the Alpha output.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Turn on") { b.enabled = true }
                .help("Turn on streaming from this Mac (Settings, Video inputs has the same switch)")
                .accessibilityLabel("Turn on Stream")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Signal.warning.opacity(0.12))
    }

    private func revealRecordings() {
        let dir = LibraryLocation.recordingsFolder
        // A chosen folder that isn't there isn't made again (it may be on an unplugged drive).
        if !LibraryLocation.recordingsFolderMissing { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        NSWorkspace.shared.open(LibraryLocation.recordingsFolderMissing ? dir.deletingLastPathComponent() : dir)
    }
}

// MARK: - Live

struct BroadcastLivePage: View {
    var b = Broadcast.shared
    var store = Store.shared
    var live = Live.shared
    @State private var error: String?
    @State private var confirmEnd = false
    @State private var confirmGoLive = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // On air or off air, and for how long, is in the panel's header.
                Text(subtitle).font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
                if let s = b.streamScreen {
                    ScreenComposite(screenID: s.id)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .background(Signal.surfaceSunken)
                        .clipShape(RoundedRectangle(cornerRadius: Signal.rMD))
                        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(b.streaming ? Signal.program : Signal.line, lineWidth: b.streaming ? 2 : 1))
                    Text("The stream: \(b.input?.name ?? "no input") with \(s.name)'s look over it (\(store.currentLook.name)).")
                        .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
                } else {
                    KitPanel {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Pick the stream screen and its input first.").font(Signal.sans(13))
                            Button("Open setup") { UIState.shared.broadcastPage = .setup }
                        }
                    }
                }
                if let error { Notice(tone: .danger, title: "The stream stopped", text: error) }
                else if let failure = b.streamFailure {
                    // Shown on the GO LIVE button too, until dismissed here or the stream goes live again.
                    VStack(alignment: .leading, spacing: 6) {
                        Notice(tone: .danger, title: "The stream stopped by itself", text: failure)
                        Button("Dismiss") { b.clearStreamFailure() }.controlSize(.small)
                    }
                }
                else if let e = b.lastError { Notice(tone: .warning, title: "Last stream problem", text: e) }
                HStack(spacing: 8) {
                    if b.streaming {
                        Button { confirmEnd = true } label: {
                            Text("End broadcast").font(Signal.sans(13, .semibold)).frame(maxWidth: .infinity).frame(height: 40)
                                .foregroundStyle(Signal.danger)
                                .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.danger))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    } else {
                        // Going live asks first, here as on the GO LIVE button.
                        PrimaryButton(title: "Go live", icon: "dot.radiowaves.left.and.right", height: Signal.controlLG) { confirmGoLive = true }
                            .frame(maxWidth: .infinity)
                    }
                    PillButton(title: b.recording ? "Stop recording" : "Record", active: b.recording, height: Signal.controlLG) {
                        do { b.recording ? b.stopRecording() : try b.startRecording(); error = nil } catch { self.error = error.localizedDescription }
                    }
                }
                HStack(spacing: 8) {
                    stat("Bitrate", b.streaming ? String(format: "%.1f Mbps", b.outKbps / 1000) : "–", note: b.streaming ? "target \(b.bitrateKbps / 1000) Mbps" : "off air")
                    stat("Dropped", b.streaming ? "\(b.encoderDrops + b.framesDropped)" : "–", note: "frames")
                    stat("Recording", b.recording ? elapsed(b.recordStarted) : "–", note: b.recording ? "to Movies" : "off")
                }
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel("Destinations")
                    ForEach(Broadcast.Destination.allCases) { d in
                        let on = b.destinations.contains(d)
                        HStack(spacing: 10) {
                            Circle().fill(b.streaming && on ? Signal.program : .clear)
                                .overlay(Circle().stroke(b.streaming && on ? .clear : Signal.lineStrong))
                                .frame(width: 9, height: 9)
                            Text(d.rawValue).font(Signal.sans(13, .semibold))
                            Spacer()
                            Text(!on ? "Off" : (b.streaming ? "Sending" : (b.hasKey(d) ? "Ready" : "Needs a key"))).font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                        }
                        .frame(height: 26)
                    }
                }
                graphics
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel("Stream sound", trailing: b.audioDeviceID.flatMap { id in Broadcast.audioDevices.first { $0.uniqueID == id }?.localizedName } ?? "None")
                    LevelMeter(levels: b.inputLevels).frame(height: 12)
                    Text("The meter moves while live or recording.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                }
            }
            .padding(16)
        }
        .confirmationDialog("End the broadcast?", isPresented: $confirmEnd) {
            Button("End broadcast", role: .destructive) { b.stopStreaming() }
        } message: { Text("Every destination stops. The recording keeps going until you stop it.") }
        .confirmationDialog("Go live to \(b.destinationText)?", isPresented: $confirmGoLive) {
            Button("Go live now") { goLive() }
        } message: {
            Text("Sends \(b.screen?.name ?? "the stream screen") now" + (b.recordWithStream && !b.recording ? ", and starts a recording." : "."))
        }
    }

    private var subtitle: String {
        b.streaming ? "Sending to " + b.destinations.map(\.rawValue).sorted().joined(separator: " and ") + "." : "Ready when you are. Go live sends to every destination that's on."
    }

    /// What's on the stream: the words, and each overlay with a button to put it up or take it down.
    @ViewBuilder private var graphics: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Graphics on the stream")
            if let s = b.streamScreen {
                let look = store.currentLook
                let li = store.show.looks.firstIndex { $0.id == look.id }
                Toggle("Slide words follow the slides", isOn: Binding(get: { look.look(for: s.id).layers.contains(.slide) }, set: { on in
                    guard let li else { return }
                    store.editShow { sh in
                        var sl = sh.looks[li].look(for: s.id)
                        if on { sl.layers.insert(.slide) } else { sl.layers.remove(.slide) }
                        sh.looks[li].screens[s.id] = sl
                    }
                }))
                .toggleStyle(.switch).controlSize(.small).font(Signal.sans(12))
            }
            if store.show.props.isEmpty {
                Text("No props yet. Make lower thirds and a logo bug as props in Edit.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
            }
            ForEach(store.show.props) { p in
                let up = live.props.contains(p.id)
                HStack(spacing: 10) {
                    Text(p.name).font(Signal.sans(13, .semibold)).lineLimit(1)
                    Spacer()
                    Button(up ? "Clear" : "Take") { live.perform(.toggleProp(p.id), source: "broadcast") }.controlSize(.small)
                }
                .padding(.horizontal, 10).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(up ? Signal.accentSoft : Signal.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(up ? Signal.accent : .clear))
            }
        }
    }

    private func stat(_ label: String, _ value: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Signal.caption).foregroundStyle(Signal.inkSubtle)
            Text(value).font(Signal.mono(16)).lineLimit(1).minimumScaleFactor(0.7)
            Text(note).font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surfaceRaised))
    }

    private func goLive() {
        do { try b.startStreaming(); error = nil } catch { self.error = error.localizedDescription }
    }

    private func elapsed(_ t: Date?) -> String {
        guard let t else { return "0:00" }
        _ = live.now
        return Live.format(seconds: Date().timeIntervalSince(t))
    }
}

// MARK: - Setup

struct BroadcastSetupPage: View {
    var b = Broadcast.shared
    var store = Store.shared
    @State private var cameras: [AVCaptureDevice] = []
    @State private var ndi: [String] = []
    @State private var keys: [Broadcast.Destination: String] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Tally(state: b.streaming ? .program : (ready ? .preview : .off), label: b.streaming ? "On air" : (ready ? "Ready" : "Not ready"))
                    Text("This Mac is the encoder: an input comes in, the stream screen's look puts graphics over it, and it goes out by RTMP.")
                        .font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
                }
                flow
                inputPanel
                destinationsPanel
                encoderPanel
                soundPanel
                recordingPanel
                remotesPanel
            }
            .padding(16)
        }
        .onAppear {
            cameras = CameraFeed.devices()
            ndi = NDIFeed.runtime == nil ? [] : NDIFeed.shared.sources()
        }
    }

    private var ready: Bool { b.streamScreen != nil && b.input != nil && (try? b.targets())?.isEmpty == false }

    /// The four steps, two by two in the panel's width.
    private var flow: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                flowCard("1 · In", b.input?.name ?? "No input yet", b.input == nil ? "Pick a camera, capture card or NDI source." : "Under the graphics on the stream screen.")
                flowCard("2 · Graphics", b.streamScreen.map { "\($0.name), look \(store.currentLook.name)" } ?? "No stream screen", "Lower thirds and props come from the screen's look, set in Edit.")
            }
            GridRow {
                flowCard("3 · Encode", "\(b.preset.rawValue) · \(b.bitrateKbps / 1000) Mbps", "H.264 on the Mac's hardware encoder.")
                flowCard("4 · Out", b.destinations.isEmpty ? "No destinations" : b.destinations.map(\.rawValue).sorted().joined(separator: " + "), "Record a copy from the Live page.")
            }
        }
    }

    private func flowCard(_ step: String, _ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(step).font(Signal.sans(11, .semibold)).foregroundStyle(Signal.accent)
            Text(title).font(Signal.sans(13, .bold)).lineLimit(2)
            Text(sub).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10).frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
    }

    private var inputPanel: some View {
        KitPanel(title: "Input and stream screen") {
            VStack(alignment: .leading, spacing: 12) {
                FieldRow("Stream screen") {
                    HStack {
                        Picker("", selection: Binding(get: { b.screenID }, set: { b.screenID = $0; b.applyInput() })) {
                            Text("Pick one").tag(UUID?.none)
                            ForEach(store.show.screens.filter { $0.role == .audience }) { Text($0.name).tag(Optional($0.id)) }
                        }.labelsHidden()
                        if !store.show.screens.contains(where: { $0.name.lowercased() == "stream" }) {
                            Button("Make a Stream screen") { b.makeStreamScreen() }.buttonStyle(.signalQuiet)
                        }
                    }
                }
                FieldRow("Input") {
                    Picker("", selection: Binding(get: { b.input?.path ?? "" }, set: { path in
                        b.setInput(path.isEmpty ? nil : (inputs.first { $0.path == path }))
                    })) {
                        Text("None").tag("")
                        ForEach(inputs, id: \.path) { m in Text((m.kind == .ndi ? "NDI · " : "") + m.name).tag(m.path) }
                    }.labelsHidden()
                }
                Text("Pick a screen with no output of its own, or make one. Its look decides what goes over the input: set it under Edit, Looks. The input's port is set in Settings, Video Inputs.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var inputs: [MediaRef] { cameras.map(CameraFeed.ref(for:)) + ndi.map(NDIFeed.ref(for:)) }

    private var destinationsPanel: some View {
        KitPanel(title: "Destinations", note: "All go live together", padded: false) {
            VStack(spacing: 0) {
                ForEach(Broadcast.Destination.allCases) { d in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(get: { b.destinations.contains(d) }, set: { on in if on { b.destinations.insert(d) } else { b.destinations.remove(d) } }))
                                .toggleStyle(.switch).controlSize(.small).labelsHidden()
                            VStack(alignment: .leading, spacing: 1) {
                                Text(d.rawValue).font(Signal.sans(13, .semibold))
                                Text(d == .custom ? (b.customServer.isEmpty ? "No address yet" : b.customServer) : d.server).font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
                            }
                            Spacer()
                            StatusChip(b.hasKey(d) ? (d == .custom ? "Address saved" : "Key saved") : "Needs a key", b.hasKey(d) ? .good : .off)
                        }
                        if b.destinations.contains(d) {
                            HStack(spacing: 8) {
                                if d == .custom {
                                    TextField("rtmp://server/app", text: Binding(get: { b.customServer }, set: { b.customServer = $0 })).textFieldStyle(.roundedBorder)
                                }
                                SecureField(d == .custom ? "Stream key (optional)" : "Stream key", text: Binding(get: { keys[d] ?? "" }, set: { keys[d] = $0 }))
                                    .textFieldStyle(.roundedBorder)
                                Button("Save") { b.setKey(keys[d] ?? "", for: d); keys[d] = "" }.disabled((keys[d] ?? "").isEmpty)
                            }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .overlay(alignment: .bottom) { Hairline() }
                }
                Text("Keys are kept in this Mac's keychain.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var encoderPanel: some View {
        KitPanel(title: "Encoder") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("", selection: Binding(get: { b.preset }, set: { b.preset = $0 })) {
                    ForEach(Broadcast.Preset.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented)
                FieldRow("Video") { Text("H.264, Apple hardware encoder") }
                FieldRow("Bitrate") {
                    HStack(spacing: 6) {
                        TextField("kbps", value: Binding(get: { b.bitrateKbps }, set: { b.bitrateKbps = max(500, min(20000, $0)) }), format: .number)
                            .textFieldStyle(.roundedBorder).frame(width: 90)
                        Text("kbps").foregroundStyle(Signal.inkSubtle)
                    }
                }
                FieldRow("Keyframes") { Text("every 2 s").font(Signal.sans(12)) }
                FieldRow("Audio") { Text("AAC, 160 kbps, stereo") }
                FieldRow("Upload needed") { Text(uploadNeeded).font(Signal.mono(12)) }
                if Broadcast.ffmpeg == nil {
                    Notice(tone: .warning, title: "ffmpeg isn't on this Mac", text: "Streaming needs it: brew install ffmpeg, or place ffmpeg beside \(AppIdentity.name).")
                }
            }
        }
    }

    /// The upload speed the stream needs: video and audio bitrate per destination, with 50% headroom.
    private var uploadNeeded: String {
        let n = max(1, b.destinations.count)
        let kbps = Double(b.bitrateKbps + 160) * Double(n) * 1.5
        let mbps = Int((kbps / 1000).rounded())
        return "about \(mbps) Mbps for \(n) destination" + (n == 1 ? "" : "s")
    }

    private var soundPanel: some View {
        KitPanel(title: "Stream sound") {
            VStack(alignment: .leading, spacing: 10) {
                FieldRow("Input") {
                    Picker("", selection: Binding(get: { b.audioDeviceID ?? "" }, set: { b.audioDeviceID = $0.isEmpty ? nil : $0 })) {
                        Text("None (silent)").tag("")
                        ForEach(Broadcast.audioDevices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                    }.labelsHidden()
                }
                if let id = b.audioDeviceID {
                    FieldRow("Channels") { AudioChannelPicker(deviceID: id) }
                }
                Text("Usually the console's stream mix, over Dante or USB (an XR18's USB sends 18 channels: pick the two with the stream mix). The same input is listed in Settings, Audio.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Record when streaming, the recording's quality and its folder: the same settings as Settings, Library and
    /// backups, kept on this Mac.
    private var recordingPanel: some View {
        KitPanel(title: "Recording") {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Record when streaming", isOn: Binding(get: { b.recordWithStream }, set: { b.recordWithStream = $0 }))
                    .toggleStyle(.switch).controlSize(.small).font(Signal.sans(12))
                    .help("Going live starts a recording too, and ending the stream stops it. A recording already running is left alone.")
                FieldRow("Quality") {
                    Picker("", selection: Binding(get: { b.recordQuality }, set: { b.recordQuality = $0 })) {
                        ForEach(Broadcast.RecordQuality.allCases) { q in Text("\(q.rawValue): \(q.text)").tag(q) }
                    }
                    .labelsHidden().disabled(b.recording)
                    .help(b.recording ? "Stop recording before changing its quality." : b.recordQuality.about)
                }
                FieldRow("Folder") {
                    Text(LibraryLocation.recordingsFolder.path).font(Signal.sans(11)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(LibraryLocation.recordingsFolderMissing ? Signal.warning : Signal.inkMuted)
                        .help(LibraryLocation.recordingsFolder.path)
                }
                HStack(spacing: 12) {
                    Button("Change folder or schedule…") { UIState.shared.openSettings(.library) }
                        .buttonStyle(.signalLink)
                        .help("Settings, Library and backups: the recordings folder and going live by the clock")
                }
                Text("This is the file on disk; the stream's quality is under Encoder.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @State private var askRemoteGoLive = false

    /// Let remotes go live: the same switch as Settings, Control, Network. Turning it on asks first.
    private var remotesPanel: some View {
        KitPanel(title: "Remotes") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Let remotes go live", isOn: Binding(get: { store.show.control.allowRemoteGoLive }, set: { on in
                    if on { askRemoteGoLive = true } else { store.editShow { $0.control.allowRemoteGoLive = false } }
                }))
                .toggleStyle(.switch).controlSize(.small).font(Signal.sans(12))
                Text("Off, a Stream Deck or Companion \"go live\" is refused, so a mis-pressed key can't start the stream. Ending it always works.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Let remotes go live?", isPresented: $askRemoteGoLive) {
            Button("Let remotes go live") { store.editShow { $0.control.allowRemoteGoLive = true } }
        } message: { Text("A Stream Deck, Companion or the phone remote can then start the stream without asking here.") }
    }
}
