import AppKit
import SwiftUI

/// The keys held on a camera's picture in Edit > Cameras, and everything that lets them go.
///
/// A camera moves for as long as a key is held, and the link renews the move before the camera's own timeout, so a
/// key-up that never arrives would leave the camera moving. Key-ups go missing when the window stops being key
/// (Command-Tab, another window, an alert) and for keys let go while Command is down. So every held key is let go,
/// and the camera stopped, when:
/// - the key itself comes up;
/// - any window of the app resigns key, or the app stops being active;
/// - Command, Option or Control goes down;
/// - the mouse goes down anywhere outside the picture (which also takes the keys away from the picture);
/// - the picture loses focus or goes away (the view calls `letGo`).
///
/// "+" and "=" are one key, as are "-" and "_": the same physical key with and without Shift. A Shift change between
/// press and release then still lets the zoom go.
@MainActor
final class CameraKeyHold {
    enum Key: Hashable { case left, right, up, down, zoomIn, zoomOut }

    /// The characters the picture listens for, Shift and no Shift.
    static let characters: Set<KeyEquivalent> = [.upArrow, .downArrow, .leftArrow, .rightArrow, "+", "=", "-", "_"]

    static func key(_ k: KeyEquivalent) -> Key? {
        switch k {
        case .leftArrow: .left
        case .rightArrow: .right
        case .upArrow: .up
        case .downArrow: .down
        case "+", "=": .zoomIn
        case "-", "_": .zoomOut
        default: nil
        }
    }

    let cameraID: UUID
    private(set) var held: Set<Key> = []
    /// Called when a click outside the picture should take the keys away from it.
    var dropFocus: (() -> Void)?
    /// The picture's own view, to tell a click inside it from one outside.
    weak var pictureView: NSView?

    private var observers: [NSObjectProtocol] = []
    private var monitor: Any?

    init(cameraID: UUID) {
        self.cameraID = cameraID
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.letGo() }
            })
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] e in
            MainActor.assumeIsolated {
                guard let self else { return }
                if e.type == .flagsChanged {
                    self.modifiersChanged(e.modifierFlags)
                } else if let v = self.pictureView, e.window === v.window {
                    self.clicked(inside: v.bounds.contains(v.convert(e.locationInWindow, from: nil)))
                }
            }
            return e
        }
    }

    /// Stops listening. The view calls this as it goes away; nothing is held after it.
    func end() {
        letGo()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// A key down, repeat or up on the picture. A key pressed with Command, Option or Control held is not a move.
    func press(_ k: KeyEquivalent, up: Bool, modifiers: EventModifiers = []) {
        guard let key = Self.key(k) else { return }
        if up {
            held.remove(key)
        } else {
            guard modifiers.isDisjoint(with: [.command, .option, .control]) else { letGo(); return }
            held.insert(key)
        }
        apply()
    }

    func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        if !flags.isDisjoint(with: [.command, .option, .control]) { letGo() }
    }

    func clicked(inside: Bool) {
        guard !inside else { return }
        letGo()
        dropFocus?()
    }

    /// Lets every held key go and stops the camera, once.
    func letGo() {
        guard !held.isEmpty else { return }
        held = []
        CameraMotion.letGo(cameraID)
    }

    /// Drives the camera from the keys held now; none held stops it.
    private func apply() {
        let pan = (held.contains(.right) ? 1.0 : 0) - (held.contains(.left) ? 1.0 : 0)
        let tilt = (held.contains(.up) ? 1.0 : 0) - (held.contains(.down) ? 1.0 : 0)
        let zoom = (held.contains(.zoomIn) ? 1.0 : 0) - (held.contains(.zoomOut) ? 1.0 : 0)
        CameraMotion.drive(cameraID, pan: pan, tilt: tilt)
        CameraMotion.zoom(cameraID, zoom)
    }
}

/// An empty view behind the picture, so the key hold can tell a click inside the picture from one outside.
struct CameraKeyHoldAnchor: NSViewRepresentable {
    var hold: CameraKeyHold?
    func makeNSView(context: Context) -> NSView { let v = NSView(); hold?.pictureView = v; return v }
    func updateNSView(_ v: NSView, context: Context) { hold?.pictureView = v }
}
