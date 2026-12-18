import AppKit
import SwiftUI

/// Moving a camera from its picture in Show > Cameras, as on a trackpad.
///
/// Drag: once the pointer has moved a few points from where it went down (`dragStart`), the camera pans and tilts
/// towards the pointer, faster the further it is from that point: nothing inside a small dead zone, full speed at
/// `reach` of the picture's width or more. Right and up on the picture are right and up for the camera; a camera hung
/// upside down reverses its own pan and tilt, so its turned picture moves the same way and nothing is turned here. A
/// press that never gets that far is a click (pick a person while following, or the first half of a double-click).
///
/// Scroll and pinch: the camera zooms while the scroll or pinch goes on (up or apart is in) and stops a moment after
/// the last of it (`zoomIdle`), or as soon as a trackpad says the gesture ended.
///
/// Requests are throttled: a new speed goes out only when it differs by a step (`step`) and no more often than
/// `minInterval`, with the latest speed sent once the interval is up. The link renews a move before the camera's own
/// timeout, so a still pointer keeps the camera going at the same speed.
///
/// Never left moving: the camera stops when the button comes up, when the card's window or the app loses focus, when the
/// pointer leaves the window, when the Show profile locks the tab or the camera stops answering mid-drag, and when
/// the card goes away. A drag or zoom ends Follow a person on that camera, as any move by hand does. Practice mode is
/// handled by the camera's link (written down, nothing sent); a camera on air moves (the church's decision).
@MainActor
final class CameraPictureDrive {
    /// How far the pointer moves before a press counts as a drag, in points.
    static let dragStart: CGFloat = 4
    /// No movement this close to where the pointer went down, in points.
    static let deadZone: CGFloat = 6
    /// Full speed this far from where the pointer went down, as a share of the picture's width (at least `minReach`).
    static let reach: CGFloat = 0.3
    static let minReach: CGFloat = 48
    /// Speeds are rounded to this step, so a pointer that barely moves sends nothing new.
    static let step = 0.05
    /// Fewest seconds between two requests to the camera while the speed changes.
    static var minInterval: TimeInterval = 0.1
    /// A zoom from scrolling stops this long after the last scroll.
    static var zoomIdle: TimeInterval = 0.25

    /// Where requests go: the camera, through `CameraMotion` (and so its practice gate). Tests give their own.
    struct Output {
        var drive: @MainActor (UUID, Double, Double) -> Void = { CameraMotion.drive($0, pan: $1, tilt: $2) }
        var zoom: @MainActor (UUID, Double) -> Void = { CameraMotion.zoom($0, $1) }
        var letGo: @MainActor (UUID) -> Void = { CameraMotion.letGo($0) }
        var stopFollowing: @MainActor (UUID) -> Void = { id in
            if CameraTracking.shared.isFollowing(id) { CameraTracking.shared.movedElsewhere(id, how: "it was moved by hand") }
        }
    }

    let cameraID: UUID
    var output = Output()
    /// Whether the picture may move the camera now: not locked by the Show profile, and the camera answers.
    var allowed: () -> Bool
    /// Told when a drag starts or ends, for the pointer's look.
    var onDragging: ((Bool) -> Void)?

    /// Where the pointer went down, while the button is down and the press hasn't been cancelled.
    private(set) var origin: CGPoint?
    /// The press has become a drag.
    private(set) var dragging = false
    /// The press was cut short (focus lost, pointer left the window, locked): nothing more until the button comes up.
    private(set) var cancelled = false
    /// What the camera was last told, and what is wanted once the interval is up.
    private(set) var sentMove = (pan: 0.0, tilt: 0.0)
    private var wantMove = (pan: 0.0, tilt: 0.0)
    private(set) var sentZoom = 0.0
    private var wantZoom = 0.0
    /// Something non-zero has gone to the camera since the last stop, so a stop is owed.
    private(set) var moveOwed = false
    private(set) var zoomOwed = false
    private var lastSend = Date.distantPast
    private var trailing: Task<Void, Never>?
    private var zoomTimer: Task<Void, Never>?
    /// While dragging, whether the picture may still move the camera is looked at again this often, so a pointer
    /// held still doesn't keep a camera moving after the tab is locked or the camera stops answering.
    static var recheck: TimeInterval = 0.25
    private var watch: Task<Void, Never>?

    // The picture's own view (to tell where a scroll lands), and what is listened to while the card is there.
    weak var pictureView: NSView?
    private var observers: [NSObjectProtocol] = []
    private var monitor: Any?
    /// Who has the trackpad scroll gesture under way: true when it began on the picture (zooming), false when it
    /// began elsewhere (the column scrolls), nil between gestures.
    private var scrollOwner: Bool?
    /// The last scroll-wheel tick outside the picture: a wheel still turning as the column brings a picture under the
    /// pointer keeps scrolling the column.
    private var lastScrollElsewhere = Date.distantPast
    static let wheelCarriesOn: TimeInterval = 0.4

    init(cameraID: UUID, allowed: @escaping () -> Bool) {
        self.cameraID = cameraID
        self.allowed = allowed
    }

    // MARK: Speeds

    /// Pan and tilt (-1…1, right and up positive) for the pointer `offset` from where it went down, on a picture
    /// `width` points wide: nothing inside the dead zone, then rising evenly to full speed at the reach, rounded to
    /// `step`.
    static func speeds(offset: CGSize, width: CGFloat) -> (pan: Double, tilt: Double) {
        let full = max(minReach, width * reach)
        func axis(_ d: CGFloat) -> Double {
            let past = abs(d) - deadZone
            guard past > 0 else { return 0 }
            let v = min(1, Double(past / max(1, full - deadZone)))
            return rounded(d < 0 ? -v : v)
        }
        // Down on the screen is negative tilt.
        return (axis(offset.width), axis(-offset.height))
    }

    /// Where the drag stick ends for the pointer at `to`: the pointer itself, held back on each axis to the distance
    /// that gives full speed, so the line never promises more speed than the camera is sent.
    static func stickEnd(from: CGPoint, to: CGPoint, width: CGFloat) -> CGPoint {
        let full = max(minReach, width * reach)
        func clamp(_ d: CGFloat) -> CGFloat { min(full, max(-full, d)) }
        return CGPoint(x: from.x + clamp(to.x - from.x), y: from.y + clamp(to.y - from.y))
    }

    /// The zoom speed for one scroll: up is in. A trackpad's precise deltas set the speed by how fast the fingers
    /// move; a mouse wheel's ticks zoom at a steady speed.
    static func zoomSpeed(scrollY dy: Double, precise: Bool) -> Double {
        guard dy != 0, dy.isFinite else { return 0 }
        let v = precise ? min(1, 0.35 + abs(dy) / 25) : 0.7
        return rounded(dy > 0 ? v : -v)
    }

    /// The zoom speed for one step of a pinch: apart is in.
    static func zoomSpeed(magnification m: Double) -> Double {
        guard m != 0, m.isFinite else { return 0 }
        let v = min(1, 0.35 + abs(m) * 12)
        return rounded(m > 0 ? v : -v)
    }

    private static func rounded(_ v: Double) -> Double {
        let n = (1 / step).rounded()
        return (v * n).rounded() / n
    }

    // MARK: Dragging

    /// The button went down at `p` on the picture.
    func pressed(at p: CGPoint) {
        origin = p
        dragging = false
        cancelled = false
    }

    /// The pointer moved to `p` with the button down, on a picture `size` big. Returns whether the press is a drag
    /// (so the button coming up isn't a click).
    @discardableResult
    func moved(to p: CGPoint, size: CGSize) -> Bool {
        guard !cancelled, let o = origin else { return dragging || cancelled }
        let offset = CGSize(width: p.x - o.x, height: p.y - o.y)
        if !dragging {
            guard hypot(offset.width, offset.height) >= Self.dragStart else { return false }
            guard allowed() else { cancel(); return true }
            dragging = true
            onDragging?(true)
            output.stopFollowing(cameraID)
            let every = Self.recheck
            watch = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(every * 1_000_000_000))
                    guard !Task.isCancelled, let self, self.dragging else { return }
                    if !self.allowed() { self.cancel(); return }
                }
            }
        } else if !allowed() {
            cancel()
            return true
        }
        let s = Self.speeds(offset: offset, width: size.width)
        wantMove = s
        sendSoon()
        return true
    }

    /// The button came up. Returns whether the press was a drag (or a cancelled one), so it isn't taken as a click.
    @discardableResult
    func released() -> Bool {
        let wasDrag = dragging || cancelled
        endDrag()
        origin = nil
        cancelled = false
        return wasDrag
    }

    /// Ends the press now and stops the camera; the rest of it is ignored until the button comes up.
    func cancel() {
        guard origin != nil else { return }
        endDrag()
        cancelled = true
    }

    private func endDrag() {
        watch?.cancel(); watch = nil
        if dragging { onDragging?(false) }
        dragging = false
        wantMove = (0, 0)
        stopMove()
    }

    // MARK: Zooming

    /// One scroll on the picture (`dy` as AppKit gives it, up positive). Returns whether it zoomed.
    @discardableResult
    func scrolled(dy: Double, precise: Bool) -> Bool {
        let v = Self.zoomSpeed(scrollY: dy, precise: precise)
        guard v != 0 else { return false }
        return zoomBy(v)
    }

    /// One step of a pinch on the picture. Returns whether it zoomed.
    @discardableResult
    func magnified(_ m: Double) -> Bool {
        let v = Self.zoomSpeed(magnification: m)
        guard v != 0 else { return false }
        return zoomBy(v)
    }

    private func zoomBy(_ v: Double) -> Bool {
        guard allowed() else { stopZoom(); return false }
        if !zoomOwed && sentZoom == 0 && wantZoom == 0 { output.stopFollowing(cameraID) }
        wantZoom = v
        sendSoon()
        zoomTimer?.cancel()
        let wait = Self.zoomIdle
        zoomTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, wait) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.stopZoom()
        }
        return true
    }

    /// The scroll or pinch ended: the zoom stops now.
    func zoomEnded() { stopZoom() }

    // MARK: Sending

    /// Stops everything this picture set going: the drag, the zoom and anything waiting to be sent.
    func letGo() {
        if origin != nil { cancel() }
        stopZoom()
        stopMove()
    }

    /// Whether anything this picture set going hasn't been stopped yet.
    var moving: Bool { moveOwed || zoomOwed }

    private func sendSoon() {
        let now = Date()
        let wait = Self.minInterval - now.timeIntervalSince(lastSend)
        if wait <= 0 { flush(); return }
        guard trailing == nil else { return }
        trailing = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.trailing = nil
            self.flush()
        }
    }

    /// Sends the wanted speeds that differ from what was sent.
    private func flush() {
        var sent = false
        if wantMove != sentMove {
            if wantMove == (0, 0) && moveOwed {
                // Back inside the dead zone: the pan and tilt stop, a zoom carries on.
                output.drive(cameraID, 0, 0)
            } else if wantMove != (0, 0) {
                output.drive(cameraID, wantMove.pan, wantMove.tilt)
                moveOwed = true
            }
            sentMove = wantMove
            sent = true
        }
        if wantZoom != sentZoom {
            if wantZoom != 0 {
                output.zoom(cameraID, wantZoom)
                zoomOwed = true
            }
            sentZoom = wantZoom
            sent = true
        }
        if sent { lastSend = Date() }
    }

    /// Stops the pan and tilt: the whole camera when no zoom is running, else just those.
    private func stopMove() {
        wantMove = (0, 0)
        guard moveOwed else { sentMove = (0, 0); return }
        moveOwed = false
        sentMove = (0, 0)
        if zoomOwed { output.drive(cameraID, 0, 0) } else { finish() }
    }

    private func stopZoom() {
        zoomTimer?.cancel(); zoomTimer = nil
        wantZoom = 0
        guard zoomOwed else { sentZoom = 0; return }
        zoomOwed = false
        sentZoom = 0
        if moveOwed { output.zoom(cameraID, 0) } else { finish() }
    }

    /// Nothing is moving: one full stop (pan, tilt and zoom), and nothing left waiting to go.
    private func finish() {
        trailing?.cancel(); trailing = nil
        output.letGo(cameraID)
        lastSend = Date()
    }

    // MARK: Listening while the card is there

    /// Starts listening for focus changes and for scrolls and pinches over the picture.
    func begin() {
        guard monitor == nil else { return }
        let center = NotificationCenter.default
        // The card's own window stops being key (another window of the app, a sheet, an alert), or the app stops
        // being active. Another window of the app resigning key while this one stays key is no reason to stop.
        observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let window, window === self.pictureView?.window else { return }
                self.letGo()
            }
        })
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.letGo() }
        })
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] e in
            let used = MainActor.assumeIsolated { self.map { $0.handle(e) == nil } ?? false }
            return used ? nil : e
        }
    }

    /// Stops listening and stops the camera if this picture had it moving. The card calls this as it goes away.
    func end() {
        letGo()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Whether a window point is over the part of the picture that shows.
    private func over(_ e: NSEvent) -> Bool {
        guard let v = pictureView, let w = v.window, e.window === w, w.isVisible else { return false }
        return v.visibleRect.contains(v.convert(e.locationInWindow, from: nil))
    }

    /// One scroll or pinch event, as far as the picture cares.
    struct ScrollEvent {
        enum Kind { case wheel, trackpad, momentum, pinch }
        enum Phase { case begins, goes, ends }
        var kind: Kind
        var phase: Phase = .goes
        /// Over the part of the picture that shows.
        var over: Bool
        var dy = 0.0
        var precise = false
        var magnification = 0.0

        init(kind: Kind, phase: Phase = .goes, over: Bool, dy: Double = 0, precise: Bool = false, magnification: Double = 0) {
            self.kind = kind; self.phase = phase; self.over = over; self.dy = dy; self.precise = precise; self.magnification = magnification
        }

        init?(_ e: NSEvent, over: Bool) {
            func phase(_ p: NSEvent.Phase) -> Phase {
                p.contains(.began) || p.contains(.mayBegin) ? .begins : p.contains(.ended) || p.contains(.cancelled) ? .ends : .goes
            }
            switch e.type {
            case .magnify:
                self.init(kind: .pinch, phase: phase(e.phase), over: over, magnification: Double(e.magnification))
            case .scrollWheel:
                let dy = Double(e.scrollingDeltaY), precise = e.hasPreciseScrollingDeltas
                if !e.momentumPhase.isEmpty { self.init(kind: .momentum, phase: phase(e.momentumPhase), over: over) }
                else if e.phase.isEmpty { self.init(kind: .wheel, over: over, dy: dy, precise: precise) }
                else { self.init(kind: .trackpad, phase: phase(e.phase), over: over, dy: dy, precise: precise) }
            default:
                return nil
            }
        }
    }

    /// A scroll or pinch anywhere in the app: over the picture it zooms and is kept from the column; anywhere else
    /// it goes on as usual. Returns nil for an event the picture used.
    private func handle(_ e: NSEvent) -> NSEvent? {
        guard let s = ScrollEvent(e, over: over(e)) else { return e }
        return take(s) ? nil : e
    }

    /// Whether the picture takes this scroll or pinch (zooming, or swallowing the rest of a gesture it took), so
    /// the column doesn't scroll. A trackpad gesture belongs to where it began: one begun on the column keeps
    /// scrolling the column when a picture slides under the pointer, and its momentum never zooms. A mouse wheel
    /// still turning from scrolling the column does the same for a moment (`wheelCarriesOn`).
    func take(_ s: ScrollEvent, now: Date = Date()) -> Bool {
        switch s.kind {
        case .pinch:
            guard s.over || zoomOwed else { return false }
            if s.phase == .ends { zoomEnded(); return true }
            return magnified(s.magnification) || zoomOwed
        case .momentum:
            let mine = scrollOwner == true
            if s.phase == .ends { scrollOwner = nil }
            return mine
        case .wheel:
            guard s.over, now.timeIntervalSince(lastScrollElsewhere) > Self.wheelCarriesOn else {
                lastScrollElsewhere = now
                return false
            }
            return scrolled(dy: s.dy, precise: s.precise)
        case .trackpad:
            if s.phase == .begins || scrollOwner == nil { scrollOwner = s.over && allowed() }
            guard scrollOwner == true else { return false }
            if s.phase == .ends { zoomEnded(); return true }
            scrolled(dy: s.dy, precise: s.precise)
            return true
        }
    }

    /// Whether the pointer of the current mouse event is outside its window, which ends a drag.
    static func pointerLeftWindow(_ event: NSEvent? = nil) -> Bool {
        let e = event ?? NSApp.currentEvent
        // Only a drag event says where the pointer is now; anything else (a key, a timer) says nothing about it.
        guard let e, e.type == .leftMouseDragged, let w = e.window else { return false }
        return !NSRect(origin: .zero, size: w.frame.size).contains(e.locationInWindow)
    }
}

/// An empty view behind the picture, so scrolls and pinches can be told to land on it.
struct CameraPictureDriveAnchor: NSViewRepresentable {
    var drive: CameraPictureDrive?
    func makeNSView(context: Context) -> CameraPictureAnchorView { let v = CameraPictureAnchorView(); v.drive = drive; drive?.pictureView = v; return v }
    func updateNSView(_ v: CameraPictureAnchorView, context: Context) { v.drive = drive; drive?.pictureView = v }
}

/// The anchor's view: where the picture is in its window, and whose picture it is.
final class CameraPictureAnchorView: NSView {
    weak var drive: CameraPictureDrive?
}
