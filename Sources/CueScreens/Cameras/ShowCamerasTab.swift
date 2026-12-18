import SwiftUI
import AppKit

// Show > Cameras: the right column's camera tab, there only while camera control is on. Per camera its live picture
// across the column's width (double-click it to put the camera on air; while following, click a person to follow
// them; drag it to move the camera, scroll to zoom), its state in a few words ("At Piano · on air in 2 s", "Following", "No one found") with the full sentence in
// its tooltip, its presets as small buttons (the number, or the name when it has one) and, in the same size and style,
// Follow a person's Close, Waist and Full toggles (CameraFollowViews), which only the operator starts. Whatever is on
// (the preset it is at, the shot it follows with) is lit in the strong selection colour. Under them all, Stop all
// camera movement (also Command-period and Cameras > Stop All Camera Movement). A camera that is on air is marked On
// air in red and its presets still work: the church decided a person may move the live camera. Dragging the picture
// moves the camera and scrolling over it zooms (`CameraPictureDrive`); the move pad, focus, saving presets and camera
// setup stay in Edit > Cameras.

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

    /// A few words for the card's top right (`text`), and the full sentence for its tooltip (`detail`).
    static func state(_ c: Camera, now: Date = Date()) -> (text: String, tone: Tone, detail: String) {
        let conn = CameraWords.connection(c, CameraLinks.shared.status[c.id])
        switch conn.tone {
        case .good: break
        case .bad: return ("Not answering", .problem, conn.text)
        case .waiting, .none: return (conn.text, .calm, conn.text)
        }
        let actions = CameraPresetActions.shared
        let sent = actions.sentTo[c.id]
        // Where the camera is, or is going: the preset's travel time says when it has got there.
        let place: String? = sent.map { s in
            let name = presetWord(c.id, s.slot)
            let travel = CameraCues.wait(c, s.slot, after: nil)
            return now.timeIntervalSince(s.at) < travel ? "Going to \(name)" : "At \(name)"
        }
        if let p = CameraCues.shared.pending[c.id] {
            let left = max(0, Int(p.switchAt.timeIntervalSince(now).rounded(.up)))
            let name = presetWord(c.id, p.preset)
            let t = (place ?? "Going to \(name)") + " · on air in \(left) s"
            return (t, .moving, t)
        }
        if let busy = actions.busy[c.id] {
            // "Going to preset 2…" from the engine says just the number here, as the buttons do.
            let t = busy.hasPrefix("Going to preset ") ? "Going to " + busy.dropFirst("Going to preset ".count) : busy
            return (t, .moving, busy)
        }
        if let n = actions.note[c.id], n.problem, sent.map({ n.at > $0.at }) ?? true { return ("Didn't move", .problem, n.text) }
        if let place { return (place, place.hasPrefix("Going") ? .moving : .calm, place) }
        return ("Ready", .calm, "\(c.name) is ready")
    }

    /// A preset as the card says it: its own name, else just its number, never "Preset 2".
    static func presetWord(_ camera: UUID, _ slot: PresetSlot) -> String {
        CameraPresetActions.shared.rows(camera).first { $0.slot == slot }?.label ?? "\(slot)"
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

/// The card's buttons: presets and the shot toggles share one height and type size.
enum ShowCameraCardMetrics {
    static let buttonHeight: CGFloat = 28
    static let buttonFont = Signal.sans(12.5, .medium)
}

/// One camera: its picture across the card, name, On air, state in words, preset buttons and the shot toggles.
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
            // The picture itself takes no clicks; the layer over it tells a click on a person from a double-click.
            picture
                .allowsHitTesting(false)
                .overlay(CameraFollowOutline(camera: c.id))
                .overlay(CameraPictureClickLayer(camera: c, locked: locked))
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Signal.rSM))
                .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(onAir ? Signal.program : Signal.line, lineWidth: onAir ? 2 : 1).allowsHitTesting(false))
                .overlay(alignment: .topTrailing) { if onAir { OnAirTag().padding(6).allowsHitTesting(false) } }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(c.name).font(Signal.sans(14, .semibold)).foregroundStyle(Signal.ink).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 4)
                stateLine
            }
            presets
            // Follow a person: Close, Waist and Full, under the presets (CameraFollowViews).
            CameraFollowSlot(camera: c, onAir: onAir, locked: locked)
            zoom
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surfaceRaised.opacity(0.7)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(c.name + (onAir ? ", on air" : ""))
    }

    /// Wider and Closer, held to zoom, as in Edit > Cameras. Zooming by hand ends Follow a person, as any move by
    /// hand does. A camera on air can be zoomed (the church allows it); the help says so.
    private var zoom: some View {
        let id = camera.id
        let on = !locked && links.status[id]?.online == true
        let air = onAir ? " \(camera.name) is on air: the screens show it zooming." : ""
        func help(_ what: String) -> String {
            if locked { return "Locked by the Show profile" }
            if !on { return "Zooms once \(camera.name) answers" }
            return "Hold to zoom \(what)" + (onAir ? ".\(air)" : "")
        }
        return HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(Signal.inkMuted)
                .frame(width: 20)
                .help("Zoom")
                .accessibilityHidden(true)
            HoldButton(title: "Wider", help: help("out"), fill: true, enabled: on,
                       accessibilityName: "\(camera.name) zoom out" + (onAir ? ", on air" : "")) { ShowCameraZoom.hold(id, -1, $0) }
            HoldButton(title: "Closer", help: help("in"), fill: true, enabled: on,
                       accessibilityName: "\(camera.name) zoom in" + (onAir ? ", on air" : "")) { ShowCameraZoom.hold(id, 1, $0) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom")
    }

    @ViewBuilder private var picture: some View {
        if let p = CameraWords.picture(camera) {
            CameraPictureView(url: p.url, name: camera.name, compact: true, showsLiveSize: false, upsideDown: camera.upsideDown, login: p.login)
        } else {
            Signal.surfaceSunken.overlay(Image(systemName: "video.slash").foregroundStyle(Signal.inkSubtle))
        }
    }

    /// The card's state, top right: what following is doing while it does something worth saying (or a stop, for a
    /// few seconds), else the camera's own state.
    @ViewBuilder private var stateLine: some View {
        let ends = [CameraShowWords.settles(camera).map { CameraShowWords.redraws(until: $0) }, CameraFollowWords.clears(camera).map { [$0.addingTimeInterval(0.05)] }]
            .compactMap { $0 }.flatMap { $0 }
        if ends.isEmpty {
            words(now: Date())
        } else {
            // Drawn now, then at each time the words change by themselves.
            TimelineView(.explicit([Date()] + ends.sorted())) { t in words(now: t.date) }
        }
    }

    private func words(now: Date) -> some View {
        let follow = CameraFollowWords.state(camera, onAir: onAir, now: now)
        let own = CameraShowWords.state(camera, now: now)
        // A camera problem (not answering) outranks following's words.
        let useFollow = follow != nil && own.tone != .problem
        let text = useFollow ? follow!.text : own.text
        let detail = useFollow ? follow!.detail : own.detail
        let problem = useFollow ? follow!.problem : own.tone == .problem
        return Text(text)
            .font(Signal.sans(12))
            .foregroundStyle(problem ? Signal.warning : (useFollow || own.tone == .moving) ? Signal.ink : Signal.inkMuted)
            .lineLimit(1).truncationMode(.tail)
            .help(detail)
            .accessibilityLabel(detail)
    }

    @ViewBuilder private var presets: some View {
        let known = actions.onCamera(camera.id) != nil
        let rows = actions.rows(camera.id).filter { !known || $0.onCamera == true }
        // Where Screens last sent it, marked only while it answers and isn't following someone: a camera that has
        // gone quiet, or is turning after a person, may be anywhere.
        let still = links.status[camera.id]?.online == true && !CameraTracking.shared.isFollowing(camera.id)
        let at = still ? actions.sentTo[camera.id]?.slot : nil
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
                    .buttonStyle(.signalToggle(height: ShowCameraCardMetrics.buttonHeight, on: r.slot == at, fill: true))
                    .font(ShowCameraCardMetrics.buttonFont)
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

/// The Show card's Wider and Closer: pressed, the camera zooms that way (out is -1, in is 1) until let go.
@MainActor
enum ShowCameraZoom {
    static func hold(_ id: UUID, _ direction: Double, _ down: Bool) {
        CameraMotion.zoom(id, down ? direction : 0)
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
