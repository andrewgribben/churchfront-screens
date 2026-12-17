import SwiftUI
import AppKit

// Show > Cameras: the right column's camera tab, there only while camera control is on. Per camera its live picture
// across the column's width, its state in words ("At Piano · on air in 2 s") and its presets as small buttons (the
// number, or the name when it has one); under them all, Stop all camera
// movement (also Command-period and Cameras > Stop All Camera Movement). A camera that is on air is marked On air in red
// and its presets still work: the church decided a person may move the live camera. Under the presets, Follow a person
// (Close, Waist, Full: CameraFollowViews), which only the operator starts. Moving by hand, saving presets
// and camera setup stay in Edit > Cameras.

/// Stop all camera movement: every camera stops, a preset on its way stops short, a switch waiting for a camera is
/// dropped and every camera following a person stops following (`CameraCues.stop`). Works whatever the Show profile locks, as Clear all does.
@MainActor
enum CameraStopAll {
    static let title = "Stop All Camera Movement"
    static let keys = "Command Period"

    static func run(source: String) {
        guard Store.shared.show.cameraSettings.enabled else { return }
        CameraCues.shared.stop(nil, source: source)
    }

    /// Cameras > Stop All Camera Movement, by its key or a click. Command-period has always cancelled typing in a
    /// text box, and the menu now takes the key first, so a text box being edited is cancelled too: the cameras
    /// stop either way.
    static func fromMenu(event: NSEvent? = NSApp.currentEvent, responder: NSResponder? = NSApp.keyWindow?.firstResponder) {
        let byKey = event?.type == .keyDown
        run(source: byKey ? "key" : "menu")
        if byKey, let editing = responder as? NSTextView { editing.cancelOperation(nil) }
    }

    /// Command-period while Ask Claude is working: its panel has the key before the Cameras menu could, so the one
    /// key stops Claude and, with camera control on, every camera (Claude may be the one moving it).
    static func withClaude() {
        AskClaude.shared.stop()
        run(source: "key")
    }

    /// Help's row for the key, while camera control is on.
    static var helpRows: [(String, String)] {
        Store.shared.show.cameraSettings.enabled
            ? [(keys, "Stop all camera movement: every camera, a preset on its way, a switch waiting for one, and Follow a person. It also cancels typing in a text box, and stops Claude while Ask Claude is working")] : []
    }
}

/// A camera's state in words for Show, from what Screens knows: whether it answers, a preset on its way, a switch
/// waiting for it, where Screens last sent it, or what went wrong last.
@MainActor
enum CameraShowWords {
    enum Tone { case calm, moving, problem }

    static func state(_ c: Camera, now: Date = Date()) -> (text: String, tone: Tone) {
        let conn = CameraWords.connection(c, CameraLinks.shared.status[c.id])
        switch conn.tone {
        case .good: break
        case .bad: return (conn.text, .problem)
        case .waiting, .none: return (conn.text, .calm)
        }
        let actions = CameraPresetActions.shared
        let sent = actions.sentTo[c.id]
        // Where the camera is, or is going: the preset's travel time says when it has got there.
        let place: String? = sent.map { s in
            let name = CameraCues.presetName(c.id, s.slot)
            let travel = CameraCues.wait(c, s.slot, after: nil)
            return now.timeIntervalSince(s.at) < travel ? "Going to \(name)" : "At \(name)"
        }
        if let p = CameraCues.shared.pending[c.id] {
            let left = max(0, Int(p.switchAt.timeIntervalSince(now).rounded(.up)))
            let name = CameraCues.presetName(c.id, p.preset)
            return ((place ?? "Going to \(name)") + " · on air in \(left) s", .moving)
        }
        if let busy = actions.busy[c.id] { return (busy, .moving) }
        if let n = actions.note[c.id], n.problem, sent.map({ n.at > $0.at }) ?? true { return (n.text, .problem) }
        if let place { return (place, place.hasPrefix("Going") ? .moving : .calm) }
        return ("Ready", .calm)
    }

    /// When the words stop changing by themselves (a countdown ends, a preset's travel time is up), or nil when they
    /// aren't changing now. The line redraws twice a second until then, and once more at that time.
    static func settles(_ c: Camera, now: Date = Date()) -> Date? {
        var end: Date?
        if let p = CameraCues.shared.pending[c.id] { end = p.switchAt }
        if let s = CameraPresetActions.shared.sentTo[c.id] {
            let arrive = s.at.addingTimeInterval(CameraCues.wait(c, s.slot, after: nil))
            end = max(end ?? arrive, arrive)
        }
        guard let end, end > now else { return nil }
        return end
    }

    /// True while the words change by themselves.
    static func ticking(_ c: Camera, now: Date = Date()) -> Bool { settles(c, now: now) != nil }

    /// The times the line is drawn again: every half second from now, then the moment it settles. A finite list, so
    /// the line stops redrawing once nothing changes.
    static func redraws(until end: Date, now: Date = Date()) -> [Date] {
        let n = Int((end.timeIntervalSince(now) / 0.5).rounded(.down))
        return (0...max(0, min(n, 240))).map { now.addingTimeInterval(Double($0) * 0.5) } + [end.addingTimeInterval(0.05)]
    }
}

/// The Cameras tab in Show's right column.
struct ShowCamerasTab: View {
    /// Camera setup: Edit mode, Cameras tab.
    static func openSetup() {
        Live.shared.perform(.showMode(false), source: "operator")
        CamerasTabState.open(nil)
    }

    /// The Show profile locks the preset buttons; Stop all camera movement still works.
    var locked = false
    var store = Store.shared

    var body: some View {
        let showing = CameraOnAir.showingPaths()
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if locked { LockedNote(tab: .cameras) }
                    if store.show.cameras.isEmpty {
                        EmptyNote(text: "No cameras yet. Add them in Edit mode, Cameras.").padding(-14)
                    }
                    ForEach(store.show.cameras) { c in
                        ShowCameraCard(camera: c, onAir: CameraOnAir.state(c, showing: showing) == .onAir, locked: locked)
                    }
                    Button { ShowCamerasTab.openSetup() } label: { Label("Camera setup", systemImage: "slider.horizontal.3") }
                        .buttonStyle(.signalSecondary(height: Signal.controlSM))
                        .font(Signal.sans(12, .medium))
                        .help("Edit mode's Cameras tab: save presets, move the cameras by hand and set them up")
                        .padding(.top, 2)
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.visible)
            StopAllCamerasButton()
                .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 12)
        }
    }
}

/// One camera: its picture across the card, name, On air, state in words and preset buttons.
private struct ShowCameraCard: View {
    var camera: Camera
    var onAir: Bool
    var locked: Bool
    var actions = CameraPresetActions.shared
    var links = CameraLinks.shared

    /// As many small buttons to a row as fit: a number needs little room, a name gets more.
    private var columns: [GridItem] {
        let named = actions.rows(camera.id).contains { $0.hasOwnName }
        return [GridItem(.adaptive(minimum: named ? 72 : 40), spacing: 5)]
    }

    var body: some View {
        let c = camera
        VStack(alignment: .leading, spacing: 8) {
            picture
                .overlay(CameraFollowOutline(camera: c.id))
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Signal.rSM))
                .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(onAir ? Signal.program : Signal.line, lineWidth: onAir ? 2 : 1))
                .overlay(alignment: .topTrailing) { if onAir { OnAirTag().padding(6) } }
                .allowsHitTesting(false)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(c.name).font(Signal.sans(14, .semibold)).foregroundStyle(Signal.ink).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 4)
                stateLine
            }
            presets
            // Follow a person, under the presets (CameraFollowViews).
            CameraFollowSlot(camera: c, onAir: onAir, locked: locked)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surfaceRaised.opacity(0.7)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(c.name + (onAir ? ", on air" : ""))
    }

    @ViewBuilder private var picture: some View {
        if let p = CameraWords.picture(camera) {
            CameraPictureView(url: p.url, name: camera.name, compact: true, showsLiveSize: false, upsideDown: camera.upsideDown, login: p.login)
        } else {
            Signal.surfaceSunken.overlay(Image(systemName: "video.slash").foregroundStyle(Signal.inkSubtle))
        }
    }

    @ViewBuilder private var stateLine: some View {
        if let end = CameraShowWords.settles(camera) {
            TimelineView(.explicit(CameraShowWords.redraws(until: end))) { t in words(CameraShowWords.state(camera, now: t.date)) }
        } else {
            words(CameraShowWords.state(camera))
        }
    }

    private func words(_ s: (text: String, tone: CameraShowWords.Tone)) -> some View {
        Text(s.text)
            .font(Signal.sans(12))
            .foregroundStyle(s.tone == .problem ? Signal.warning : s.tone == .moving ? Signal.ink : Signal.inkMuted)
            .lineLimit(2).multilineTextAlignment(.trailing)
            .help(s.text)
    }

    @ViewBuilder private var presets: some View {
        let known = actions.onCamera(camera.id) != nil
        let rows = actions.rows(camera.id).filter { !known || $0.onCamera == true }
        // Where Screens last sent it, marked only while it answers: a camera that has gone quiet may be anywhere.
        let at = links.status[camera.id]?.online == true ? actions.sentTo[camera.id]?.slot : nil
        if rows.isEmpty {
            Text(known ? "No presets yet" : "Not connected")
                .font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
                .help(known ? "Save presets in Edit mode, Cameras" : "The presets show once \(camera.name) answers")
        } else {
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(rows) { r in
                    Button { recall(r) } label: {
                        Text(r.label).monospacedDigit().lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.signalSecondary(height: 26, active: r.slot == at, fill: true))
                    .font(Signal.sans(12.5, .medium))
                    .disabled(locked || !known)
                    .help(help(r))
                    .accessibilityLabel("\(camera.name) to \(r.name)" + (onAir ? ", on air" : ""))
                }
            }
        }
    }

    private func help(_ r: CameraPresetRow) -> String {
        if locked { return "Locked by the Show profile" }
        let base = r.hasOwnName ? "Send \(camera.name) to \(r.name) (preset \(r.slot))" : "Send \(camera.name) to preset \(r.slot)"
        return onAir ? base + ". \(camera.name) is on air: the screens show it moving." : base
    }

    private func recall(_ r: CameraPresetRow) {
        // As a slide's "only move it": the camera's waiting switch, if any, gives way to this.
        CameraCues.shared.run(camera: camera.id, preset: r.slot, thenSwitch: false, after: nil, source: "Show")
    }
}

/// The tab's foot: Stop all camera movement, with its key.
private struct StopAllCamerasButton: View {
    var body: some View {
        Button { CameraStopAll.run(source: "Show") } label: {
            HStack(spacing: 8) {
                Image(systemName: "stop.fill").font(.system(size: 10, weight: .semibold))
                Text("Stop all camera movement")
                Spacer(minLength: 0)
                KeyCap("⌘.")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.signalSecondary(height: Signal.controlMD, fill: true))
        .font(Signal.sans(13, .semibold))
        .help("Stops every camera now, a preset on its way, and Follow a person. A switch waiting for a camera is dropped. (\(CameraStopAll.keys))")
        .accessibilityLabel("Stop all camera movement")
    }
}
