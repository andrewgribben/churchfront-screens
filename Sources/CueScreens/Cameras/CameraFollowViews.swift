import SwiftUI
import AppKit

/// Proof that the operator pressed one of Show's Follow a person buttons or clicked a person in a camera's picture.
/// Its only makers are `CameraFollowSlot` and `CameraPictureClickLayer` below (and debug self-tests), so no slide,
/// macro, remote command or connector tool can start a camera following someone or change who it follows.
struct OperatorTap {
    let source: String
    fileprivate init(source: String) { self.source = source }

    #if DEBUG
    static let forTests = OperatorTap(source: "test")
    #endif
}

/// Follow a person on a camera's card in Show > Cameras: Close, Waist and Full are toggles. Pressing one starts
/// following whoever is nearest the middle of the picture, framed that way; pressing another changes the shot; pressing
/// the lit one stops following. What following is doing shows in the card's state, top right (`CameraFollowWords`).
/// Works on the camera that is on air: the operator chose to (the church's decision).
struct CameraFollowSlot: View {
    var camera: Camera
    var onAir: Bool
    var locked: Bool
    var tracking = CameraTracking.shared
    var links = CameraLinks.shared

    /// Practice sends nothing to the cameras, so following can't start (`CameraTracking.practiceRefusal`).
    private var practising: Bool { Store.shared.show.cameraSettings.practice }

    var body: some View {
        let state = tracking.states[camera.id]
        HStack(spacing: 5) {
            // One mark for the row, so the shots read as Follow a person and not as more presets.
            Image(systemName: "person.fill.viewfinder")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(state != nil ? Signal.ink : Signal.inkMuted)
                .frame(width: 20)
                .help("Follow a person")
                .accessibilityHidden(true)
            ForEach(ShotSize.allCases) { size in
                let on = state?.size == size
                Button { tracking.press(camera.id, size: size, by: OperatorTap(source: "Show")) } label: {
                    Text(size.word).frame(maxWidth: .infinity)
                }
                .buttonStyle(.signalToggle(height: ShowCameraCardMetrics.buttonHeight, on: on, fill: true))
                .font(ShowCameraCardMetrics.buttonFont)
                // A lit button can always be pressed to stop following.
                .disabled(!on && (locked || practising || links.status[camera.id]?.online != true))
                .help(help(size, on: on, following: state != nil))
                .accessibilityLabel("\(camera.name) follow a person, \(size.word)" + (onAir ? ", on air" : ""))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Follow a person")
    }

    private func help(_ size: ShotSize, on: Bool, following: Bool) -> String {
        if on { return "Following, framed \(size.longName). Click to stop following: \(camera.name) holds still." }
        if locked { return "Locked by the Show profile" }
        if practising { return "Practice is on (Edit > Cameras): no camera follows a person while practising" }
        if following { return "Frame them \(size.longName). Click another person in the picture to follow them instead." }
        let base = "Follow a person: \(camera.name) follows whoever is nearest the middle of its picture, framed \(size.longName)"
        return onAir ? base + ". \(camera.name) is on air: the screens show it moving." : base
    }
}

/// What following is doing, for the card's state slot: a short phrase, the full sentence for its tooltip, and whether
/// it is a problem. A stop or a refusal shows for a few seconds and then clears by itself; a stop the operator made
/// with the lit button shows nothing (the button going dark says it).
@MainActor
enum CameraFollowWords {
    /// How long a stop or a refusal stays in the card's state.
    static var shownFor: TimeInterval = 6

    static func state(_ c: Camera, onAir: Bool, now: Date = Date()) -> (text: String, detail: String, problem: Bool)? {
        let tracking = CameraTracking.shared
        if let s = tracking.states[c.id] {
            let shot = "framed \(s.size.longName)" + (onAir ? ". On air." : ".")
            switch s.phase {
            case .looking: return ("Looking for someone", "Looking for someone in the picture to follow, " + shot, false)
            case .following: return ("Following", "Following, " + shot, false)
            case .searching: return ("Can't see them", "Can't see them: holding still.", true)
            case .lost: return ("Lost them", "Lost sight of them: holding still until they're back.", true)
            }
        }
        if CameraPractice.isOn {
            return ("Practice", "Practice is on (Edit > Cameras): nothing is sent to the cameras and none can follow a person.", false)
        }
        if let r = tracking.refused[c.id], now.timeIntervalSince(r.at) < shownFor {
            return ("Couldn't follow", "Couldn't start following: \(r.text)", true)
        }
        if let e = tracking.ended[c.id], e.text != "the operator stopped it", now.timeIntervalSince(e.at) < shownFor {
            return (short(e.text), "Stopped following: \(e.text).", e.problem)
        }
        return nil
    }

    /// When the state slot's follow words clear by themselves, or nil when nothing is waiting to clear.
    static func clears(_ c: Camera, now: Date = Date()) -> Date? {
        let tracking = CameraTracking.shared
        guard tracking.states[c.id] == nil else { return nil }
        let at = [tracking.refused[c.id]?.at, tracking.ended[c.id]?.at].compactMap { $0 }.max()
        guard let end = at?.addingTimeInterval(shownFor), end > now else { return nil }
        return end
    }

    /// A stop's reason in a word or two.
    static func short(_ why: String) -> String {
        if why.contains("no one was found") { return "No one found" }
        if why.contains("lost sight") { return "Lost them" }
        if why.contains("picture stopped") { return "Picture stopped" }
        if why.contains("stopped answering") { return "Not answering" }
        return "Stopped following"
    }
}

/// Double-clicking a camera's picture in Show puts it on air by running its switch macro, as the macro's own button
/// in Macros, a key or Companion would (its transitions and every other step included).
@MainActor
enum CameraGoLive {
    /// Why a double-click wouldn't put the camera on air, or nil when it would.
    static func refusal(_ c: Camera) -> String? {
        guard let mid = c.switchMacroID, Store.shared.show.macros.contains(where: { $0.id == mid }) else {
            return "\(c.name) has no switch macro. Pick one in Settings, Video inputs."
        }
        return nil
    }

    /// Runs the camera's switch macro. Returns why it didn't, or nil.
    @discardableResult
    static func run(_ c: Camera, source: String = "Show") -> String? {
        if let why = refusal(c) { Live.shared.log("\(source): \(why)"); return why }
        guard let mid = c.switchMacroID else { return nil }
        Live.shared.perform(.macro(mid), source: source)
        return nil
    }
}

/// Tells a click from a double-click on a camera's picture. A double-click puts the camera on air; a single click
/// waits out the double-click interval first, so the first click of a double-click never also picks a person.
@MainActor
final class CameraPictureClicks {
    /// How long a click waits to find out whether a second one follows (the Mac's own setting).
    var interval: () -> TimeInterval = { NSEvent.doubleClickInterval }
    private let single: (CGPoint) -> Void
    private let double: () -> Void
    private var generation = 0

    init(single: @escaping (CGPoint) -> Void, double: @escaping () -> Void) {
        self.single = single
        self.double = double
    }

    /// A click at `p` (0 to 1 from the top left of the picture as shown). `count` is the click's count from the
    /// mouse event: 2 is the second click of a double-click; a third click (3 and on) does nothing, so a
    /// triple-click never runs the switch macro twice.
    func click(at p: CGPoint, count: Int) {
        generation += 1
        if count == 2 { double(); return }
        if count > 2 { return }
        let g = generation, wait = interval()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, wait) * 1_000_000_000))
            guard let self, self.generation == g else { return }
            self.single(p)
        }
    }

    /// Where a click lands on the picture, from 0 to 1 from the top left. The picture of a camera that hangs upside
    /// down is turned half round on screen and its people are found in the turned picture, so the point on screen
    /// is already the point in the picture people are found in: nothing is turned here.
    nonisolated static func unit(_ location: CGPoint, in size: CGSize) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(x: min(1, max(0, location.x / size.width)), y: min(1, max(0, location.y / size.height)))
    }
}

/// Over a camera's picture in Show > Cameras: double-click puts the camera on air (its switch macro); while it is
/// following someone, a click on another person follows them instead, at the same shot. Dragging moves the camera
/// and scrolling or pinching zooms it (`CameraPictureDrive`); a press only becomes a drag once the pointer has moved
/// a few points, so clicks and double-clicks work as before.
struct CameraPictureClickLayer: View {
    var camera: Camera
    var locked: Bool
    var tracking = CameraTracking.shared
    var links = CameraLinks.shared
    @State private var clicks: CameraPictureClicks?
    @State private var drive: CameraPictureDrive?
    @State private var hovering = false
    @State private var dragging = false
    @State private var handCursor = false
    /// While dragging: where the press began and where the pointer is, drawn as a small stick (`CameraDragStick`).
    @State private var stick: (from: CGPoint, to: CGPoint)?
    @GestureState private var pressing = false

    /// The picture can move the camera: not locked, and the camera answers.
    private var canMove: Bool { !locked && links.status[camera.id]?.online == true }

    var body: some View {
        GeometryReader { g in
            Color.clear
                .contentShape(Rectangle())
                .background(CameraPictureDriveAnchor(drive: drive))
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($pressing) { _, state, _ in state = true }
                    .onChanged { v in
                        let d = driver()
                        if d.origin == nil { d.pressed(at: v.startLocation) }
                        if CameraPictureDrive.pointerLeftWindow() { d.cancel(); return }
                        d.moved(to: v.location, size: g.size)
                        stick = d.dragging ? d.origin.map { ($0, CameraPictureDrive.stickEnd(from: $0, to: v.location, width: g.size.width)) } : nil
                    }
                    .onEnded { v in
                        stick = nil
                        let d = driver()
                        guard !d.released() else { return }
                        let count = NSApp.currentEvent?.clickCount ?? 1
                        handler().click(at: CameraPictureClicks.unit(v.location, in: g.size), count: count)
                    })
        }
        // A press the system took away without the button coming up (the view went, another gesture won) lets the
        // camera go. Looked at once the button's own handling is done, so a click is still a click.
        .onChange(of: pressing) { _, down in
            guard !down, let d = drive else { return }
            DispatchQueue.main.async { if d.origin != nil { d.released() } }
        }
        .overlay { if let stick { CameraDragStick(from: stick.from, to: stick.to).allowsHitTesting(false) } }
        // Under the pointer the picture's edge brightens, as the buttons' do.
        .overlay(RoundedRectangle(cornerRadius: Signal.rSM).strokeBorder(Signal.inkSubtle, lineWidth: 1)
            .opacity((hovering || dragging) && !locked ? 1 : 0).allowsHitTesting(false))
        .onHover { inside in
            hovering = inside
            updateCursor()
        }
        .onChange(of: canMove) { _, _ in updateCursor() }
        .onAppear { driver().begin() }
        .onDisappear {
            drive?.end()
            if handCursor { NSCursor.pop(); handCursor = false }
        }
        .contextMenu {
            Button("Put \(camera.name) on Air") { CameraGoLive.run(camera) }
                .disabled(locked || CameraGoLive.refusal(camera) != nil)
            if tracking.isFollowing(camera.id) {
                Button("Stop Following") { tracking.stop(camera.id, why: "the operator stopped it") }
            }
        }
        .help(help)
        .accessibilityElement()
        .accessibilityLabel("\(camera.name) picture")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Put on air") { if !locked { CameraGoLive.run(camera) } }
    }

    /// An open hand over a picture that can move its camera, a closed one while dragging.
    private func updateCursor() {
        let want = hovering && canMove
        if want && !handCursor { NSCursor.openHand.push(); handCursor = true }
        if !want && handCursor && !dragging { NSCursor.pop(); handCursor = false }
    }

    private func driver() -> CameraPictureDrive {
        if let drive { return drive }
        let id = camera.id
        let made = CameraPictureDrive(cameraID: id) { Self.canMoveNow(id) }
        made.onDragging = { on in
            dragging = on
            if !on { stick = nil }
            if on { NSCursor.closedHand.set() } else { (handCursor ? NSCursor.openHand : NSCursor.arrow).set(); updateCursor() }
        }
        drive = made
        return made
    }

    /// Whether the picture may move camera `id` now: the Show profile doesn't lock the tab and the camera answers.
    /// Read on every move, since the drag outlives a change of profile.
    static func canMoveNow(_ id: UUID) -> Bool {
        !lockedNow() && CameraLinks.shared.status[id]?.online == true
    }

    /// One short line (the owner's rule for tooltips): what a click does now, else what dragging and a double-click do.
    private var help: String {
        if locked { return "Locked by the Show profile" }
        if tracking.isFollowing(camera.id) { return "Click a person to follow them" }
        let live = CameraGoLive.refusal(camera) == nil
        if canMove { return live ? "Drag to move, scroll to zoom, double-click for on air" : "Drag to move, scroll to zoom" }
        return CameraGoLive.refusal(camera) ?? "Double-click to put \(camera.name) on air"
    }

    private func handler() -> CameraPictureClicks {
        if let clicks { return clicks }
        let id = camera.id
        let made = CameraPictureClicks(single: { Self.single(id, at: $0) }, double: { Self.double(id) })
        clicks = made
        return made
    }

    /// Whether the Show profile locks the Cameras tab now. Read on every click, since the click handler outlives a
    /// change of profile.
    static func lockedNow() -> Bool { UIState.shared.gate(.cameras) != .open }

    /// A single click, once the double-click interval has passed: while following, follow the person under it.
    @discardableResult
    static func single(_ id: UUID, at p: CGPoint) -> Bool {
        guard !lockedNow() else { return false }
        return CameraTracking.shared.follow(id, personAt: p, by: OperatorTap(source: "Show"))
    }

    /// A double-click: the camera's switch macro. Returns whether it ran.
    @discardableResult
    static func double(_ id: UUID) -> Bool {
        guard !lockedNow(), let c = Store.shared.show.camera(id) else { return false }
        return CameraGoLive.run(c) == nil
    }
}

/// A drag on a camera's picture, drawn as a joystick's stick: a ring where the press began and a line to the
/// pointer. The longer the line, the faster the camera turns; it stops growing at full speed
/// (`CameraPictureDrive.stickEnd`).
struct CameraDragStick: View {
    var from: CGPoint
    var to: CGPoint

    var body: some View {
        ZStack {
            Path { p in p.move(to: from); p.addLine(to: to) }
                .stroke(Signal.accent.opacity(0.9), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            Circle().stroke(Signal.accent, lineWidth: 1.5).frame(width: 12, height: 12).position(from)
            Circle().fill(Signal.accent).frame(width: 6, height: 6).position(to)
        }
        .shadow(color: .black.opacity(0.5), radius: 1)
        .accessibilityHidden(true)
    }
}

/// The followed person's outline over a camera's picture.
struct CameraFollowOutline: View {
    var camera: UUID
    var tracking = CameraTracking.shared

    var body: some View {
        GeometryReader { g in
            if let b = tracking.states[camera]?.outline {
                RoundedRectangle(cornerRadius: 2)
                    .stroke(Signal.accent, lineWidth: 1.5)
                    .frame(width: b.width * g.size.width, height: b.height * g.size.height)
                    .position(x: b.midX * g.size.width, y: b.midY * g.size.height)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
