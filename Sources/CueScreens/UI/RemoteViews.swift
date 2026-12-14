import SwiftUI
import AppKit

// Ready for Stream Deck and Companion: Help's Remote commands page, and the indicator in the top bar that says
// whether a remote is there and what it last sent.

/// Help, Remote commands: how to connect, whether remotes may go live, the app's own text commands, and the
/// Presentation API requests it answers. Built from RemoteCommands, the list the self-tests check.
struct RemoteCommandsHelp: View {
    var store = Store.shared
    var services = ControlServices.shared
    @State private var copied: String?

    var body: some View {
        let c = store.show.control
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Companion, a Stream Deck, a switcher or a script can run the screens with these. Click a command to copy it.")
                    .font(Signal.sans(13)).fixedSize(horizontal: false, vertical: true)
                connect(c)
                ForEach(RemoteCommands.text, id: \.title) { section($0) }
                apiSection(c)
                Text("Words are matched without case, names exactly first, then by how they start. Older words (overlay, mode, group) still work.")
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func connect(_ c: ControlSettings) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Caps("Connect")
                Spacer()
                Button("Change in Settings…") { UIState.shared.openSettings(.automation, tab: "Network") }.buttonStyle(.signalLink).font(Signal.sans(12))
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(RemoteCommands.connections(c), id: \.name) { w in
                    GridRow {
                        Circle().fill(w.on ? Signal.success : Signal.inkSubtle).frame(width: 7, height: 7)
                        Text(w.name).font(Signal.sans(12, .semibold))
                        Text(w.on ? w.how : "Off").font(Signal.sans(12)).foregroundStyle(w.on ? Signal.ink : Signal.inkSubtle)
                    }
                }
            }
            HStack(spacing: 8) {
                Image(systemName: c.allowRemoteGoLive ? "dot.radiowaves.left.and.right" : "lock.fill").font(.system(size: 11))
                    .foregroundStyle(c.allowRemoteGoLive ? Signal.warning : Signal.inkMuted)
                Text(c.allowRemoteGoLive ? "Remotes can go live." : "Remotes can't go live. Ending the stream always works.")
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
    }

    private func section(_ s: RemoteCommands.Section) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Caps(s.title)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                ForEach(s.entries, id: \.command) { e in
                    GridRow(alignment: .firstTextBaseline) {
                        copyable(e.command, copy: e.examples[0]).frame(width: 250, alignment: .leading)
                        Text(e.does).font(Signal.sans(12)).fixedSize(horizontal: false, vertical: true)
                        Text(e.key.map(KeyMap.current(forDefault:)) ?? "").font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                        Text(e.examples.dropFirst().joined(separator: ", ")).font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func apiSection(_ c: ControlSettings) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Caps("Presentation API")
                Text(c.proPresenterAPIEnabled ? "Port \(c.proPresenterAPIPort)" : "Off").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
            }
            Text("The requests ProPresenter publishes for its network API, answered on a port of this app's own, so Companion's ProPresenter module works unchanged. <id> takes a name too.")
                .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                ForEach(RemoteCommands.presentationAPI, id: \.path) { e in
                    GridRow(alignment: .firstTextBaseline) {
                        Text(e.method).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                        copyable(e.path, copy: e.path)
                        Text(e.does).font(Signal.sans(12)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func copyable(_ shown: String, copy: String) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(copy, forType: .string)
            copied = copy
        } label: {
            HStack(spacing: 4) {
                Text(shown).font(Signal.sans(12)).foregroundStyle(Signal.ink)
                if copied == copy { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Signal.success) }
            }
        }
        .buttonStyle(.plain)
        .help("Copy \"\(copy)\"")
    }
}

/// The top bar's remote indicator: grey while a remote could connect, green while one is connected or sent a
/// command in the last two minutes, a flash as each command arrives, amber when the last one was refused or not
/// understood. A click shows who is connected and the last commands, with links to Help and Settings.
struct RemoteIndicator: View {
    var services = ControlServices.shared
    var compact = false
    @State private var open = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let state = services.remoteState(at: ctx.date)
            let last = services.lastRemote
            let fresh = last.map { ctx.date.timeIntervalSince($0.at) < 1.5 } ?? false
            let failed = last.map { !$0.ok && ctx.date.timeIntervalSince($0.at) < 30 } ?? false
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    // A remote control, not the broadcast waves: the GO LIVE capsule beside it is the stream.
                    Image(systemName: "av.remote").font(.system(size: 11))
                    Circle().fill(dot(state, failed: failed)).frame(width: 6, height: 6)
                    if !compact { LabelText("Remote", size: 11) }
                }
                .foregroundStyle(fresh ? Signal.accent : (state == .off ? Signal.inkSubtle : Signal.inkMuted))
                .padding(.horizontal, 6).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(fresh ? Signal.accentSoft : .clear))
                .contentShape(Rectangle())
                .animation(.easeOut(duration: 0.3), value: fresh)
            }
            .buttonStyle(.plain)
            .help(Self.summary(state, last: last))
            .accessibilityLabel(Self.summary(state, last: last))
        }
        .popover(isPresented: $open, arrowEdge: .bottom) { RemotePopover() }
    }

    private func dot(_ s: ControlServices.RemoteState, failed: Bool) -> Color {
        if failed { return Signal.warning }
        switch s {
        case .off: return .clear
        case .waiting: return Signal.inkSubtle
        case .connected: return Signal.success
        }
    }

    static func summary(_ s: ControlServices.RemoteState, last: ControlServices.Command?) -> String {
        let head: String
        switch s {
        case .off: head = "Remote control is off"
        case .waiting: head = "No remote connected"
        case .connected: head = "Remote connected"
        }
        guard let last else { return head }
        return head + ". Last: \(last.text) from \(last.source) at \(last.at.formatted(date: .omitted, time: .standard))" + (last.ok ? "" : " (\(last.result))")
    }
}

/// Who is connected, and the last remote commands.
struct RemotePopover: View {
    var services = ControlServices.shared
    var store = Store.shared

    var body: some View {
        let c = store.show.control
        VStack(alignment: .leading, spacing: 12) {
            Text("Remote").font(Signal.sans(14, .bold))
            VStack(alignment: .leading, spacing: 5) {
                ForEach(NetworkPage.list.filter { ControlServices.remoteSources.contains($0.key) }, id: \.key) { s in
                    let st = services.status[s.key] ?? "Off"
                    let peers = services.peers[s.key] ?? []
                    HStack(spacing: 8) {
                        Circle().fill(!peers.isEmpty ? Signal.success : st.lowercased().hasPrefix("listening") ? Signal.inkSubtle : .clear)
                            .overlay(Circle().stroke(Signal.lineStrong)).frame(width: 7, height: 7)
                        Text(s.name).font(Signal.sans(12, .semibold)).frame(width: 120, alignment: .leading)
                        Text(!peers.isEmpty ? "Connected: " + Set(peers).sorted().joined(separator: ", ") : st)
                            .font(Signal.sans(11)).foregroundStyle(Signal.inkMuted).lineLimit(1)
                    }
                }
            }
            Hairline()
            VStack(alignment: .leading, spacing: 4) {
                Caps("Last commands")
                let recent = services.recent.filter { ControlServices.remoteSources.contains($0.source) }.suffix(6).reversed()
                if recent.isEmpty { Text("None yet.").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle) }
                ForEach(Array(recent)) { r in
                    HStack(spacing: 8) {
                        Text(r.at.formatted(date: .omitted, time: .standard)).font(Signal.mono(11)).foregroundStyle(Signal.inkSubtle)
                        Text(r.source).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted).frame(width: 100, alignment: .leading)
                        Text(r.text).font(Signal.sans(11)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(r.result).font(Signal.sans(11)).foregroundStyle(r.ok ? Signal.success : Signal.warning)
                    }
                }
            }
            Text(c.allowRemoteGoLive ? "Remotes can go live." : "Remotes can't go live.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
            HStack {
                Button("Remote commands…") { UIState.shared.openHelp(.remote) }
                Spacer()
                Button("Settings…") { UIState.shared.openSettings(.automation, tab: "Network") }
            }
        }
        .padding(16)
        .frame(width: 440)
    }
}
