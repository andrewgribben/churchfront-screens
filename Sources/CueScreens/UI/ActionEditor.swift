import SwiftUI

/// Edits a list of actions: a slide's actions, a macro, or a mapping's one action.
struct ActionListEditor: View {
    @Binding var actions: [Action]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(actions.enumerated()), id: \.offset) { i, _ in
                HStack(alignment: .top) {
                    ActionEditor(action: Binding(get: { actions[safe: i] ?? .next }, set: { if actions.indices.contains(i) { actions[i] = $0 } }))
                    VStack {
                        Button { if i > 0 { actions.swapAt(i, i - 1) } } label: { Image(systemName: "chevron.up") }
                        Button { if i < actions.count - 1 { actions.swapAt(i, i + 1) } } label: { Image(systemName: "chevron.down") }
                    }.buttonStyle(.signalQuiet).font(.system(size: 9))
                    Button(role: .destructive) { actions.remove(at: i) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.signalQuiet)
                }
                .padding(8).background(RoundedRectangle(cornerRadius: 6).fill(Signal.surfaceRaised))
            }
            AddActionMenu { actions.append($0) }
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

struct AddActionMenu: View {
    var title = "Add action"
    var add: (Action) -> Void
    var store = Store.shared
    var body: some View {
        Menu(title) {
            Section("Slides") {
                Button("Next slide") { add(.next) }
                Button("Previous slide") { add(.previous) }
                Button("Next playlist item") { add(.nextItem) }
                Button("Previous playlist item") { add(.previousItem) }
                Button("Go to group") { add(.triggerGroup(name: "Chorus")) }
                if let pl = store.show.playlists.first { Button("Trigger playlist item") { add(.triggerPlaylistItem(playlist: pl.id, item: 0, slide: 0)) } }
            }
            Section("Layers") {
                Button("Clear all") { add(.clearAll) }
                ForEach(Layer.allCases) { l in Button("Clear \(l.title.lowercased())") { add(.clear(l)) } }
                Button("Clear to logo") { add(.clearToLogo) }
                if let l = store.show.looks.first { Button("Change look") { add(.setLook(l.id)) } }
                if let l = store.show.stageLayouts.first { Button("Stage layout") { add(.setStageLayout(screen: nil, layout: l.id)) } }
                if let p = store.show.props.first { Button("Toggle prop") { add(.toggleProp(p.id)) } }
                if let m = store.show.messages.first { Button("Show message") { add(.showMessage(m.id, [:])) } }
                Button("Hide message") { add(.hideMessage) }
                Button("Stage message") { add(.stageMessage("Two minutes")) }
                Button("Hide stage message") { add(.hideStageMessage) }
            }
            Section("Timers and media") {
                if let t = store.show.timers.first {
                    Button("Start timer") { add(.startTimer(t.id)) }
                    Button("Stop timer") { add(.stopTimer(t.id)) }
                    Button("Reset timer") { add(.resetTimer(t.id)) }
                }
                if let m = store.show.media.first { Button("Play media") { add(.playMedia(m)) } }
                if let d = CameraFeed.devices().first { Button("Video input") { add(.playVideoInput(CameraFeed.ref(for: d))) } }
                Button("Pause media") { add(.pauseMedia) }
                Button("Resume media") { add(.resumeMedia) }
                if let m = store.show.macros.first { Button("Run macro") { add(.macro(m.id)) } }
                Button("Wait") { add(.wait(1)) }
            }
            if store.show.cameraSettings.enabled, let c = store.show.cameras.first {
                Section("Cameras") {
                    Button("Camera to a preset, then switch") { add(.cameraPreset(camera: c.id, preset: CameraStepMenu.firstPreset(c), thenSwitch: true, after: nil)) }
                    Button("Camera to a preset, only move it") { add(.cameraPreset(camera: c.id, preset: CameraStepMenu.firstPreset(c), thenSwitch: false, after: nil)) }
                    Button("Stop every camera") { add(.cameraStop(nil)) }
                }
            }
            Section("Record and stream") {
                Button("Start recording") { add(.record(true)) }
                Button("Stop recording") { add(.record(false)) }
                Button("Toggle recording") { add(.record(nil)) }
                Button("Go live") { add(.stream(true)) }
                Button("End the stream") { add(.stream(false)) }
                Button("Toggle the stream") { add(.stream(nil)) }
            }
            Section("Send to other gear") {
                Button("MIDI") { add(.sendMIDI(port: "", kind: .noteOn, channel: 1, number: 60, value: 127)) }
                Button("RossTalk") { add(.sendRossTalk(host: "", port: 7788, command: "GPI 1")) }
                Button("OSC") { add(.sendOSC(host: "", port: 8000, address: "/cue/go", args: [])) }
                Button("Lightkey cue") { add(.sendOSC(host: "127.0.0.1", port: Lightkey.port, address: Lightkey.address(page: "Page", cue: "Cue"), args: [])) }
                Button("TCP text") { add(.sendTCP(host: "", port: 9000, text: "")) }
                Button("UDP text") { add(.sendUDP(host: "", port: 9000, text: "")) }
                Button("HTTP request") { add(.http(method: "GET", url: "http://", body: "")) }
            }
        }
        .fixedSize()
    }
}

struct ActionEditor: View {
    @Binding var action: Action
    var store = Store.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(action.title).font(Signal.sans(12, .semibold)).lineLimit(1)
            fields.font(Signal.sans(11)).textFieldStyle(.roundedBorder)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var fields: some View {
        switch action {
        case .triggerGroup(let name):
            TextField("Group name", text: Binding(get: { name }, set: { action = .triggerGroup(name: $0) }))
        case .triggerSlide(let pid, let i):
            HStack {
                presentationPicker(pid) { action = .triggerSlide(presentation: $0, index: i) }
                intField("Slide", i + 1) { action = .triggerSlide(presentation: pid, index: max(0, $0 - 1)) }
            }
        case .triggerPlaylistItem(let pl, let item, let s):
            HStack {
                Picker("", selection: Binding(get: { pl }, set: { action = .triggerPlaylistItem(playlist: $0, item: item, slide: s) })) {
                    ForEach(store.show.playlists) { Text($0.name).tag($0.id) }
                }.labelsHidden()
                intField("Item", item + 1) { action = .triggerPlaylistItem(playlist: pl, item: max(0, $0 - 1), slide: s) }
                intField("Slide", s + 1) { action = .triggerPlaylistItem(playlist: pl, item: item, slide: max(0, $0 - 1)) }
            }
        case .clear(let l):
            Picker("", selection: Binding(get: { l }, set: { action = .clear($0) })) {
                ForEach(Layer.allCases) { Text($0.title).tag($0) }
            }.labelsHidden()
        case .setLook(let id):
            Picker("", selection: Binding(get: { id }, set: { action = .setLook($0) })) {
                ForEach(store.show.looks) { Text($0.name).tag($0.id) }
            }.labelsHidden()
        case .setStageLayout(let screen, let id):
            HStack {
                Picker("", selection: Binding(get: { id }, set: { action = .setStageLayout(screen: screen, layout: $0) })) {
                    ForEach(store.show.stageLayouts) { Text($0.name).tag($0.id) }
                }.labelsHidden()
                Picker("", selection: Binding(get: { screen }, set: { action = .setStageLayout(screen: $0, layout: id) })) {
                    Text("Every stage screen").tag(UUID?.none)
                    ForEach(store.show.screens.filter { $0.role == .stage }) { Text($0.name).tag(Optional($0.id)) }
                }.labelsHidden()
            }
        case .macro(let id):
            Picker("", selection: Binding(get: { id }, set: { action = .macro($0) })) {
                ForEach(store.show.macros) { Text($0.name).tag($0.id) }
            }.labelsHidden()
        case .toggleProp(let id):
            Picker("", selection: Binding(get: { id }, set: { action = .toggleProp($0) })) {
                ForEach(store.show.props) { Text($0.name).tag($0.id) }
            }.labelsHidden()
        case .showMessage(let id, let values):
            Picker("", selection: Binding(get: { id }, set: { action = .showMessage($0, values) })) {
                ForEach(store.show.messages) { Text($0.name).tag($0.id) }
            }.labelsHidden()
            if let def = store.show.messages.first(where: { $0.id == id }) {
                ForEach(def.tokens, id: \.self) { t in
                    TextField(t, text: Binding(get: { values[t] ?? def.start(t) }, set: { var v = values; v[t] = $0; action = .showMessage(id, v) }))
                }
            }
        case .stageMessage(let s):
            TextField("Message", text: Binding(get: { s }, set: { action = .stageMessage($0) }))
        case .startTimer(let id), .stopTimer(let id), .resetTimer(let id):
            Picker("", selection: Binding(get: { id }, set: { v in
                switch action {
                case .startTimer: action = .startTimer(v)
                case .stopTimer: action = .stopTimer(v)
                default: action = .resetTimer(v)
                }
            })) {
                ForEach(store.show.timers) { Text($0.name).tag($0.id) }
            }.labelsHidden()
        case .playMedia(let m):
            Picker("", selection: Binding(get: { m }, set: { action = .playMedia($0) })) {
                ForEach(store.show.media) { Text($0.name).tag($0) }
                if !store.show.media.contains(m) { Text(m.name).tag(m) }
            }.labelsHidden()
        case .playVideoInput(let m):
            // The cameras on this Mac and the bin's live sources (NDI, windows).
            let sources = CameraFeed.devices().map(CameraFeed.ref(for:)) + store.show.media.filter { [.ndi, .window].contains($0.kind) }
            Picker("", selection: Binding(get: { m.path }, set: { p in if let s = sources.first(where: { $0.path == p }) { action = .playVideoInput(s) } })) {
                ForEach(sources, id: \.path) { Text($0.name).tag($0.path) }
                if !sources.contains(where: { $0.path == m.path }) { Text(m.name).tag(m.path) }
            }.labelsHidden()
        case .cameraPreset(let c, let p, let sw, let after):
            CameraActionFields(camera: c, preset: p, thenSwitch: sw, after: after) { action = $0 }
        case .cameraStop(let id):
            Picker("", selection: Binding(get: { id }, set: { action = .cameraStop($0) })) {
                Text("Every camera").tag(UUID?.none)
                ForEach(store.show.cameras) { Text($0.name).tag(Optional($0.id)) }
            }.labelsHidden()
        case .record(let on):
            onOffToggle(on, start: "Start", stop: "Stop") { action = .record($0) }
        case .stream(let on):
            onOffToggle(on, start: "Go live", stop: "End") { action = .stream($0) }
            if on != false {
                Text("Goes live with no question asked, to the destinations set in the Stream panel's Setup (GO LIVE, Setup).")
                    .foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
        case .wait(let s):
            HStack {
                TextField("", value: Binding(get: { s }, set: { action = .wait($0) }), format: .number).frame(width: 60)
                Text("seconds")
            }
        case .sendMIDI(let port, let kind, let ch, let n, let v):
            HStack {
                TextField("Port (blank for all)", text: Binding(get: { port }, set: { action = .sendMIDI(port: $0, kind: kind, channel: ch, number: n, value: v) }))
                Picker("", selection: Binding(get: { kind }, set: { action = .sendMIDI(port: port, kind: $0, channel: ch, number: n, value: v) })) {
                    ForEach(MIDIMessageKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 130)
            }
            HStack {
                intField("Ch", ch) { action = .sendMIDI(port: port, kind: kind, channel: min(16, max(1, $0)), number: n, value: v) }
                intField("Number", n) { action = .sendMIDI(port: port, kind: kind, channel: ch, number: min(127, max(0, $0)), value: v) }
                intField("Value", v) { action = .sendMIDI(port: port, kind: kind, channel: ch, number: n, value: min(127, max(0, $0))) }
            }
        case .sendTCP(let h, let p, let t):
            hostPort(h, p) { action = .sendTCP(host: $0, port: $1, text: t) }
            TextField("Text", text: Binding(get: { t }, set: { action = .sendTCP(host: h, port: p, text: $0) }))
        case .sendUDP(let h, let p, let t):
            hostPort(h, p) { action = .sendUDP(host: $0, port: $1, text: t) }
            TextField("Text", text: Binding(get: { t }, set: { action = .sendUDP(host: h, port: p, text: $0) }))
        case .sendOSC(let h, let p, let a, let args) where Lightkey.parse(a) != nil && args.isEmpty:
            // A Lightkey cue: asked for by page and cue name, Lightkey on this Mac unless an address is given.
            let lk = Lightkey.parse(a)!
            hostPort(h, p) { action = .sendOSC(host: $0, port: $1, address: a, args: args) }
            HStack {
                TextField("Lightkey page", text: Binding(get: { lk.page }, set: { action = .sendOSC(host: h, port: p, address: Lightkey.address(page: $0, cue: lk.cue), args: []) }))
                TextField("Cue", text: Binding(get: { lk.cue }, set: { action = .sendOSC(host: h, port: p, address: Lightkey.address(page: lk.page, cue: $0), args: []) }))
            }
            .help("The Lightkey page and cue names as Lightkey shows them. Lightkey listens for OSC on port 21600.")
        case .sendOSC(let h, let p, let a, let args):
            hostPort(h, p) { action = .sendOSC(host: $0, port: $1, address: a, args: args) }
            HStack {
                TextField("Address", text: Binding(get: { a }, set: { action = .sendOSC(host: h, port: p, address: $0, args: args) }))
                TextField("Arguments, space separated", text: Binding(get: { args.joined(separator: " ") },
                                                                      set: { action = .sendOSC(host: h, port: p, address: a, args: $0.split(separator: " ").map(String.init)) }))
            }
        case .sendRossTalk(let h, let p, let c):
            hostPort(h, p) { action = .sendRossTalk(host: $0, port: $1, command: c) }
            TextField("Command, like GPI 1 or CC 1:4", text: Binding(get: { c }, set: { action = .sendRossTalk(host: h, port: p, command: $0) }))
        case .http(let m, let u, let b):
            HStack {
                Picker("", selection: Binding(get: { m }, set: { action = .http(method: $0, url: u, body: b) })) {
                    ForEach(["GET", "POST", "PUT"], id: \.self) { Text($0).tag($0) }
                }.labelsHidden().frame(width: 80)
                TextField("URL", text: Binding(get: { u }, set: { action = .http(method: m, url: $0, body: b) }))
            }
            if m != "GET" { TextField("Body", text: Binding(get: { b }, set: { action = .http(method: m, url: u, body: $0) })) }
        default:
            EmptyView()
        }
    }

    /// Start, stop or toggle, for recording and the stream.
    private func onOffToggle(_ on: Bool?, start: String, stop: String, set: @escaping (Bool?) -> Void) -> some View {
        Picker("", selection: Binding(get: { on.map { $0 ? 1 : 0 } ?? 2 }, set: { set($0 == 2 ? nil : $0 == 1) })) {
            Text(start).tag(1)
            Text(stop).tag(0)
            Text("Toggle").tag(2)
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
    }

    private func presentationPicker(_ id: UUID, set: @escaping (UUID) -> Void) -> some View {
        Picker("", selection: Binding(get: { id }, set: set)) {
            ForEach(store.presentations) { Text($0.name).tag($0.id) }
        }.labelsHidden()
    }

    private func intField(_ label: String, _ v: Int, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 3) {
            Text(label).foregroundStyle(Signal.inkMuted)
            TextField("", value: Binding(get: { v }, set: set), format: .number).frame(width: 56)
        }
    }

    private func hostPort(_ h: String, _ p: Int, set: @escaping (String, Int) -> Void) -> some View {
        HStack {
            TextField("Address", text: Binding(get: { h }, set: { set($0, p) }))
            TextField("Port", value: Binding(get: { p }, set: { set(h, $0) }), format: .number.grouping(.never)).frame(width: 70)
        }
    }
}
