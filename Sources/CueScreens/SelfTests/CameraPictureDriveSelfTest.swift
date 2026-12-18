// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit

/// Moving a camera from its picture in Show > Cameras (`CameraPictureDrive`), part of the CAMERAS suite (and so of
/// BUGFIX), against a recording output (nothing reaches a camera): a press only becomes a drag past a few points, so
/// clicks and double-clicks stay clicks; speed follows the distance from where the pointer went down, with a dead
/// zone and a cap, right and up as on the picture; requests are throttled with the latest speed sent; the camera
/// stops on release, focus loss and the pointer leaving the window; scrolling and pinching zoom and stop shortly
/// after; a drag or zoom ends Follow a person; and nothing is sent while the picture may not move the camera.
extension BugfixSelfTest {
    @MainActor static func cameraPictureDrive(_ check: (String, Bool) -> Void) async {
        let wasInterval = CameraPictureDrive.minInterval, wasIdle = CameraPictureDrive.zoomIdle
        defer { CameraPictureDrive.minInterval = wasInterval; CameraPictureDrive.zoomIdle = wasIdle }
        CameraPictureDrive.minInterval = 0.15
        CameraPictureDrive.zoomIdle = 0.2
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

        final class Log {
            var drives: [(pan: Double, tilt: Double)] = [], zooms: [Double] = [], stops = 0, unfollows = 0
            var all: Int { drives.count + zooms.count + stops }
        }
        let id = UUID()
        var allowed = true
        func made() -> (CameraPictureDrive, Log) {
            let log = Log()
            let d = CameraPictureDrive(cameraID: id) { allowed }
            d.output = .init(drive: { _, p, t in log.drives.append((p, t)) }, zoom: { _, z in log.zooms.append(z) },
                             letGo: { _ in log.stops += 1 }, stopFollowing: { _ in log.unfollows += 1 })
            return (d, log)
        }
        let size = CGSize(width: 300, height: 169)   // reach: 90 points
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }

        // Speeds: nothing in the dead zone, rising to full at the reach, capped beyond; right and up are positive.
        let s = CameraPictureDrive.speeds
        check("pictureDrive.speed.deadZone", s(CGSize(width: 5, height: -5), 300) == (0, 0))
        check("pictureDrive.speed.full", s(CGSize(width: 90, height: 0), 300) == (1, 0) && s(CGSize(width: 0, height: -400), 300) == (0, 1))
        check("pictureDrive.speed.half", near(s(CGSize(width: 48, height: 0), 300).pan, 0.5))
        check("pictureDrive.speed.direction", s(CGSize(width: -60, height: 60), 300).pan < 0 && s(CGSize(width: -60, height: 60), 300).tilt < 0
              && s(CGSize(width: 60, height: -60), 300).pan > 0 && s(CGSize(width: 60, height: -60), 300).tilt > 0)
        check("pictureDrive.speed.smallPicture", s(CGSize(width: 48, height: 0), 100) == (1, 0))
        // The drawn stick stops growing at full speed (90 points on a 300-point picture), on each axis.
        let o = CGPoint(x: 150, y: 80)
        check("pictureDrive.stick.clamped", CameraPictureDrive.stickEnd(from: o, to: CGPoint(x: 400, y: -100), width: 300) == CGPoint(x: 240, y: -10)
              && CameraPictureDrive.stickEnd(from: o, to: CGPoint(x: 120, y: 120), width: 300) == CGPoint(x: 120, y: 120)
              && CameraPictureDrive.stickEnd(from: o, to: CGPoint(x: 0, y: 80), width: 100) == CGPoint(x: 102, y: 80))
        check("pictureDrive.speed.stepped", s(CGSize(width: 30, height: 0), 300).pan == s(CGSize(width: 30.4, height: 0), 300).pan)

        // A click and a double-click: the pointer moves less than the drag start, nothing is sent, both are clicks.
        do {
            let (d, log) = made()
            d.pressed(at: CGPoint(x: 100, y: 80))
            let moved = d.moved(to: CGPoint(x: 102, y: 81), size: size)
            let click1 = !d.released()
            d.pressed(at: CGPoint(x: 101, y: 80))
            d.moved(to: CGPoint(x: 103, y: 80), size: size)
            let click2 = !d.released()
            check("pictureDrive.click.staysClick", !moved && click1 && click2 && log.all == 0 && log.unfollows == 0)
        }

        // A drag: past the start it is a drag (not a click), ends Follow a person once, and drives at the speed for
        // the distance; the same speed again sends nothing; release stops once and sends nothing after.
        do {
            let (d, log) = made()
            d.pressed(at: CGPoint(x: 100, y: 80))
            let isDrag = d.moved(to: CGPoint(x: 160, y: 80), size: size)
            check("pictureDrive.drag.starts", isDrag && d.dragging && log.unfollows == 1)
            check("pictureDrive.drag.speedForDistance", log.drives.count == 1 && near(log.drives[0].pan, 0.65) && log.drives[0].tilt == 0)
            // Quick moves within the interval: held back, and only the latest goes once it is up.
            d.moved(to: CGPoint(x: 170, y: 80), size: size)
            d.moved(to: CGPoint(x: 100, y: 20), size: size)
            let heldBack = log.drives.count == 1
            await sleep(0.3)
            check("pictureDrive.drag.throttled", heldBack && log.drives.count == 2 && log.drives[1].pan == 0 && log.drives[1].tilt > 0.5)
            d.moved(to: CGPoint(x: 100.2, y: 20), size: size)
            await sleep(0.2)
            check("pictureDrive.drag.sameSpeedNothing", log.drives.count == 2)
            // Back inside the dead zone: the pan and tilt stop, the press is still a drag.
            d.moved(to: CGPoint(x: 102, y: 82), size: size)
            await sleep(0.2)
            check("pictureDrive.drag.deadZoneStops", log.drives.count == 3 && log.drives[2] == (0, 0) && d.dragging)
            d.moved(to: CGPoint(x: 40, y: 80), size: size)
            await sleep(0.2)
            let wasClick = !d.released()
            await sleep(0.3)
            check("pictureDrive.drag.releaseStops", !wasClick && log.stops == 1 && !d.moving && log.unfollows == 1
                  && log.drives.last.map { $0.pan < 0 } == true)
            // A move still waiting for its interval when the button comes up is never sent.
            d.pressed(at: CGPoint(x: 100, y: 80))
            d.moved(to: CGPoint(x: 200, y: 80), size: size)
            d.moved(to: CGPoint(x: 0, y: 80), size: size)
            let before = log.drives.count
            d.released()
            await sleep(0.3)
            check("pictureDrive.drag.noLateMove", log.drives.count == before && log.drives.last.map { $0.pan == 1 } == true && log.stops == 2 && !d.moving)
        }

        // A throwaway window, far off screen, for the focus and pointer checks.
        let w = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }

        // Focus lost mid-drag (the card's window stops being key): the camera stops, the rest of the drag is ignored,
        // and the button coming up isn't a click. Another window of the app resigning key changes nothing.
        do {
            let (d, log) = made()
            let picture = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
            w.contentView?.addSubview(picture)
            defer { picture.removeFromSuperview() }
            d.pictureView = picture
            d.begin()
            d.pressed(at: CGPoint(x: 100, y: 80))
            d.moved(to: CGPoint(x: 160, y: 80), size: size)
            let other = NSWindow(contentRect: NSRect(x: -4000, y: -3000, width: 50, height: 50), styleMask: [.titled], backing: .buffered, defer: true)
            other.isReleasedWhenClosed = false
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: other)
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: nil)
            check("pictureDrive.otherWindowKeepsDrag", log.stops == 0 && d.dragging && d.moving)
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: w)
            let stopped = log.stops == 1 && !d.moving && d.cancelled
            d.moved(to: CGPoint(x: 200, y: 80), size: size)
            await sleep(0.3)
            check("pictureDrive.focusLossStops", stopped && log.drives.count == 1 && d.released() && log.stops == 1)
            // The card going away mid-drag stops it too.
            d.pressed(at: CGPoint(x: 100, y: 80))
            d.moved(to: CGPoint(x: 100, y: 20), size: size)
            d.end()
            check("pictureDrive.cardGoneStops", log.stops == 2 && !d.moving)
        }

        // The pointer leaving the window ends a drag (the view asks, on every move).
        func dragEvent(_ p: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: .leftMouseDragged, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        w.orderBack(nil)
        check("pictureDrive.leftWindow", CameraPictureDrive.pointerLeftWindow(dragEvent(NSPoint(x: 250, y: 50)))
              && !CameraPictureDrive.pointerLeftWindow(dragEvent(NSPoint(x: 50, y: 50)))
              && !CameraPictureDrive.pointerLeftWindow(NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: 250, y: 50), modifierFlags: [],
                    timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)))
        w.orderOut(nil)

        // Scroll and pinch: zooms while it goes on (up and apart are in), and stops a moment after the last of it.
        do {
            let (d, log) = made()
            check("pictureDrive.zoom.speeds", CameraPictureDrive.zoomSpeed(scrollY: 4, precise: true) > 0
                  && CameraPictureDrive.zoomSpeed(scrollY: -1, precise: false) == -0.7
                  && CameraPictureDrive.zoomSpeed(scrollY: 400, precise: true) == 1
                  && CameraPictureDrive.zoomSpeed(magnification: -0.02) < 0 && CameraPictureDrive.zoomSpeed(magnification: 0) == 0)
            let zoomed = d.scrolled(dy: 5, precise: true)
            check("pictureDrive.zoom.scrollIn", zoomed && log.zooms.count == 1 && log.zooms[0] > 0 && log.unfollows == 1)
            for _ in 0..<3 { d.scrolled(dy: 5, precise: true); await sleep(0.05) }
            check("pictureDrive.zoom.whileScrolling", log.stops == 0 && log.zooms.count == 1 && d.moving)
            await sleep(0.4)
            check("pictureDrive.zoom.stopsAfter", log.stops == 1 && !d.moving)
            d.scrolled(dy: -1, precise: false)
            await sleep(0.2)
            d.zoomEnded()
            check("pictureDrive.zoom.scrollOut", log.zooms.last == -0.7 && log.stops == 2)
            await sleep(0.2)
            d.magnified(0.03)
            await sleep(0.4)
            check("pictureDrive.zoom.pinch", log.zooms.last.map { $0 > 0 } == true && log.stops == 3 && !d.moving)
            // Zooming while dragging: the zoom's end stops only the zoom, the release stops the rest.
            d.pressed(at: CGPoint(x: 100, y: 80))
            d.moved(to: CGPoint(x: 160, y: 80), size: size)
            await sleep(0.2)
            d.scrolled(dy: 5, precise: true)
            d.zoomEnded()
            let zoomOnly = log.zooms.last == 0 && log.stops == 3
            d.released()
            check("pictureDrive.zoom.whileDragging", zoomOnly && log.stops == 4 && !d.moving)
        }

        // Which scrolls the picture takes. A trackpad gesture belongs to where it began: begun on the column, it keeps
        // scrolling the column over a picture and its momentum never zooms; begun on the picture, it zooms, its end
        // stops the zoom and its momentum is kept from the column. A wheel tick over the picture zooms, unless the
        // wheel was turning over the column a moment ago. A pinch over the picture zooms and its end stops it.
        do {
            typealias E = CameraPictureDrive.ScrollEvent
            let (d, log) = made()
            let t0 = Date()
            let columnBegan = !d.take(E(kind: .trackpad, phase: .begins, over: false, dy: 3, precise: true))
                && !d.take(E(kind: .trackpad, over: true, dy: 3, precise: true))
                && !d.take(E(kind: .momentum, over: true)) && !d.take(E(kind: .momentum, phase: .ends, over: true))
            check("pictureDrive.route.columnGestureScrollsColumn", columnBegan && log.zooms.isEmpty)
            let pictureBegan = d.take(E(kind: .trackpad, phase: .begins, over: true, dy: 4, precise: true))
            let zooming = log.zooms.count == 1 && log.zooms[0] > 0
            let stillMine = d.take(E(kind: .trackpad, over: false, dy: 4, precise: true))
            let ended = d.take(E(kind: .trackpad, phase: .ends, over: false))
            let momentumKept = d.take(E(kind: .momentum, over: false)) && d.take(E(kind: .momentum, phase: .ends, over: false))
            check("pictureDrive.route.pictureGestureZooms", pictureBegan && zooming && stillMine && ended && momentumKept
                  && log.stops == 1 && !d.moving)
            await sleep(0.2)
            let wheelAfterColumn = !d.take(E(kind: .wheel, over: false, dy: -1), now: t0.addingTimeInterval(1))
                && !d.take(E(kind: .wheel, over: true, dy: -1), now: t0.addingTimeInterval(1.2))
            let wheelLater = d.take(E(kind: .wheel, over: true, dy: -1), now: t0.addingTimeInterval(3))
            check("pictureDrive.route.wheel", wheelAfterColumn && wheelLater && log.zooms.last == -0.7)
            d.zoomEnded()
            await sleep(0.2)
            let pinchBegan = d.take(E(kind: .pinch, phase: .begins, over: true, magnification: 0.04))
            await sleep(0.05)
            let pinch = pinchBegan && d.take(E(kind: .pinch, over: false, magnification: 0.04)) && d.take(E(kind: .pinch, phase: .ends, over: false))
            check("pictureDrive.route.pinch", pinch && log.zooms.last.map { $0 > 0 } == true && !d.moving
                  && !d.take(E(kind: .pinch, over: false, magnification: 0.04)))
            allowed = false
            check("pictureDrive.route.refusedScrollsColumn", !d.take(E(kind: .trackpad, phase: .begins, over: true, dy: 4, precise: true))
                  && !d.take(E(kind: .wheel, over: true, dy: 1), now: t0.addingTimeInterval(10)))
            allowed = true
        }

        // Not allowed (locked, or the camera not answering): a drag is never a click but sends nothing; a scroll
        // doesn't zoom (the column scrolls instead); locked mid-drag stops the camera.
        do {
            let (d, log) = made()
            allowed = false
            d.pressed(at: CGPoint(x: 100, y: 80))
            let notClick = d.moved(to: CGPoint(x: 160, y: 80), size: size)
            let refusedScroll = !d.scrolled(dy: 5, precise: true)
            check("pictureDrive.refused.sendsNothing", notClick && d.released() && refusedScroll && log.all == 0 && log.unfollows == 0)
            allowed = true
            d.pressed(at: CGPoint(x: 100, y: 80))
            d.moved(to: CGPoint(x: 160, y: 80), size: size)
            allowed = false
            d.moved(to: CGPoint(x: 170, y: 80), size: size)
            check("pictureDrive.refused.midDragStops", log.stops == 1 && log.drives.count == 1 && d.cancelled && d.released())
            allowed = true
            // Held still while the tab is locked: the camera stops within the recheck, with no pointer move.
            d.pressed(at: CGPoint(x: 100, y: 80))
            d.moved(to: CGPoint(x: 160, y: 80), size: size)
            await sleep(0.2)
            let wentOut = log.drives.count == 2
            allowed = false
            await sleep(0.4)
            check("pictureDrive.refused.heldStillStops", wentOut && log.stops == 2 && d.cancelled && !d.moving && d.released())
            allowed = true
        }
    }
}
#endif
