import Foundation

/// Moving a camera by hand: the Cameras tab's move pad, arrow keys, zoom and focus buttons, and Claude's camera tools
/// all come through here to the camera's link (`CameraLinks`). Directions are -1, 0 or 1 (or anything between); the
/// camera's own speed setting scales pan, tilt and zoom. A camera with no link (camera control off, no address) is
/// left alone and nothing is sent.
///
/// A camera that is on air is not refused here: the church decided a person may move the live camera. Claude asks
/// the operator first in Show (`CameraMoveTools`).
@MainActor
enum CameraMotion {
    private static func link(_ id: UUID) -> PTZLink? { CameraLinks.shared.link(for: id) }
    private static func speed(_ id: UUID) -> Double { Store.shared.show.camera(id)?.speed ?? Camera.defaultSpeed }

    /// Pans and tilts until called again with 0, 0 (or `stop`). `speed` overrides the camera's own.
    static func drive(_ id: UUID, pan: Double, tilt: Double, speed s: Double? = nil) {
        let k = s ?? speed(id)
        if pan != 0 || tilt != 0 {
            CameraPresetActions.shared.forgetSent(id)
            CameraTracking.shared.movedElsewhere(id, how: "it was moved by hand")
        }
        link(id)?.drive(pan: pan * k, tilt: tilt * k)
    }

    /// Zooms in (positive) or out (negative) until called with 0.
    static func zoom(_ id: UUID, _ direction: Double, speed s: Double? = nil) {
        let k = s ?? speed(id)
        if direction != 0 {
            CameraPresetActions.shared.forgetSent(id)
            CameraTracking.shared.movedElsewhere(id, how: "it was zoomed by hand")
        }
        // Zoom takes the speed as it is (no curve), so a slow camera still zooms visibly.
        link(id)?.zoom(direction == 0 ? 0 : direction * max(0.2, k))
    }

    /// Pulls focus nearer (negative) or further (positive); 0 stops. A pull nobody renews within two seconds stops
    /// by itself, so a held button calls this again every second.
    static func focus(_ id: UUID, _ speed: Double) {
        link(id)?.focus(speed)
        if speed != 0 { CamerasTabState.shared.autoFocus[id] = false }
    }

    static func autoFocus(_ id: UUID, _ on: Bool) {
        link(id)?.autoFocus(on)
        CamerasTabState.shared.autoFocus[id] = on
    }

    static func focusOnce(_ id: UUID) { link(id)?.focusOnce() }
    static func home(_ id: UUID) {
        CameraPresetActions.shared.forgetSent(id)
        CameraTracking.shared.movedElsewhere(id, how: "it was sent home")
        link(id)?.home()
    }

    /// Stops every movement of the camera now (pan, tilt, zoom and focus): a stop someone asked for. A preset on its
    /// way stops short, a recall still waiting its turn is dropped, and the camera is no longer said to be at it.
    static func stop(_ id: UUID) {
        CameraPresetActions.shared.stopped(id)
        CameraTracking.shared.stop(id, why: "the camera was stopped")
        link(id)?.stopMoving()
    }

    /// The end of a move by hand (a key let go, the end of Claude's timed move): stops that move, and leaves a recall
    /// asked for meanwhile alone.
    static func letGo(_ id: UUID) {
        link(id)?.stopMoving()
    }
}
