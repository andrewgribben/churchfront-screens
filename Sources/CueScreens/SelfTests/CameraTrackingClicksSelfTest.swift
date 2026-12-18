// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import CoreGraphics
import Vision

/// Show > Cameras' clicks and toggles, part of the TRACKING suite: Close, Waist and Full are toggles (the lit one
/// stops following, another changes the shot); a click on a person while following switches to them and keeps the
/// shot; a click on empty picture, or on a camera that isn't following, does nothing; a click maps onto the picture
/// as Show turns it for a camera that hangs upside down; the card's follow words are short and clear by themselves.
extension BugfixSelfTest {
    /// Two people standing apart in a pretend camera's picture, a hair's noise on each picture so it never looks
    /// frozen. Places are 0 to 1 from the top left of the picture as shown.
    final class TwoPeople: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        static let left = CGPoint(x: 0.28, y: 0.3), right = CGPoint(x: 0.68, y: 0.32)

        static func person(_ eye: CGPoint, wobble: CGFloat = 0) -> TrackedPerson {
            let e = CGPoint(x: eye.x + wobble, y: eye.y)
            let core = CGRect(x: e.x - 0.06, y: e.y - 0.08, width: 0.12, height: 0.5)
            var p = TrackedPerson(box: core.insetBy(dx: -0.03, dy: 0), core: core, eye: e, scale: 0.18)
            p.hipsInShot = true
            return p
        }

        func people() -> [TrackedPerson] {
            lock.lock(); defer { lock.unlock() }
            n += 1
            let w = CGFloat(n % 3) * 0.0005
            return [Self.person(Self.left, wobble: w), Self.person(Self.right, wobble: w)]
        }
    }

    /// Run by `cameraTracking` once its pretend camera answers and nothing is following. `cam` has a picture.
    @MainActor static func trackingClicks(_ check: (String, Bool) -> Void, cam: Camera) async {
        let tracking = CameraTracking.shared
        func wait(_ s: Double, _ done: () -> Bool) async -> Bool { await presetWait(s, done) }
        let two = TwoPeople()
        CameraTracking.detectorForTests = { _ in two.people() }
        CameraTracking.onSendForTests = nil
        tracking.stopAll(why: "test")

        // A click while it isn't following anyone does nothing, and doesn't start it.
        _ = tracking.follow(cam.id, personAt: TwoPeople.right, by: .forTests)
        check("tracking.click.notFollowingNothing", !tracking.isFollowing(cam.id))

        // The toggles: a shot button starts following, another changes the shot, the lit one stops.
        check("tracking.toggle.starts", tracking.press(cam.id, size: .waist, by: .forTests) == nil && tracking.states[cam.id]?.size == .waist)
        let found = await wait(4) { tracking.states[cam.id]?.phase == .following }
        // First sight: nearer the middle of the two.
        let firstX = tracking.states[cam.id]?.outline?.midX ?? 0
        check("tracking.click.firstSightNearestMiddle", found && abs(firstX - TwoPeople.right.x) < 0.1)
        tracking.press(cam.id, size: .close, by: .forTests)
        check("tracking.toggle.shotChange", tracking.isFollowing(cam.id) && tracking.states[cam.id]?.size == .close)

        // A click on the other person switches to them and keeps the shot.
        check("tracking.click.onPerson", tracking.follow(cam.id, personAt: CGPoint(x: TwoPeople.left.x, y: 0.5), by: .forTests))
        let moved = await wait(2) { (tracking.states[cam.id]?.outline?.midX).map { abs($0 - TwoPeople.left.x) < 0.1 } == true }
        try? await Task.sleep(nanoseconds: 700_000_000)
        let stays = (tracking.states[cam.id]?.outline?.midX).map { abs($0 - TwoPeople.left.x) < 0.1 } == true
        check("tracking.click.switchesPerson", moved && stays && tracking.states[cam.id]?.size == .close
              && tracking.states[cam.id]?.phase == .following)
        check("tracking.click.logged", Live.shared.activity.suffix(5).contains { $0.contains("following the person clicked") })

        // The Show profile locking the tab: a click on a person does nothing, read at the click itself.
        Store.shared.editShow { $0.showProfile.set(.cameras, .locked) }
        let lockedClick = CameraPictureClickLayer.single(cam.id, at: CGPoint(x: TwoPeople.right.x, y: 0.5))
        try? await Task.sleep(nanoseconds: 400_000_000)
        check("tracking.click.lockedNothing", !lockedClick
              && (tracking.states[cam.id]?.outline?.midX).map { abs($0 - TwoPeople.left.x) < 0.1 } == true)
        Store.shared.editShow { $0.showProfile.set(.cameras, .open) }

        // A click on empty picture does nothing.
        check("tracking.click.emptyNothing", !tracking.follow(cam.id, personAt: CGPoint(x: 0.02, y: 0.95), by: .forTests)
              && (tracking.states[cam.id]?.outline?.midX).map { abs($0 - TwoPeople.left.x) < 0.1 } == true)

        // The lit shot pressed again stops following, and the card says nothing about it (the button going dark does).
        check("tracking.toggle.offStops", tracking.press(cam.id, size: .close, by: .forTests) == nil && !tracking.isFollowing(cam.id)
              && tracking.ended[cam.id]?.text == "the operator stopped it" && tracking.ended[cam.id]?.problem == false)
        check("tracking.words.operatorStopSilent", CameraFollowWords.state(cam, onAir: false) == nil)

        // Picking a person: the one under the point; between two overlapping, the nearer middle; nothing off them.
        let a = TwoPeople.person(CGPoint(x: 0.4, y: 0.3)), b = TwoPeople.person(CGPoint(x: 0.47, y: 0.3))
        check("tracking.click.pick", CameraTracking.person(at: CGPoint(x: 0.39, y: 0.5), in: [a, b])?.eye.x == 0.4
              && CameraTracking.person(at: CGPoint(x: 0.49, y: 0.5), in: [a, b])?.eye.x == 0.47
              && CameraTracking.person(at: CGPoint(x: 0.9, y: 0.9), in: [a, b]) == nil)

        // Upside down: Vision reads the picture turned half round, so what it finds is where it shows on Show's turned
        // picture. A mark in the camera's top left shows at the bottom right, and a click there finds it.
        if let img = markImage() {
            func found(_ upsideDown: Bool) -> CGRect? {
                let r = VNDetectRectanglesRequest()
                r.minimumSize = 0.1; r.maximumObservations = 1; r.minimumConfidence = 0.3; r.minimumAspectRatio = 0.2
                try? VNImageRequestHandler(cgImage: img, orientation: PeopleFinder.orientation(upsideDown: upsideDown)).perform([r])
                guard let b = r.results?.first?.boundingBox else { return nil }
                return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
            }
            let up = found(false), down = found(true)
            let unit = CameraPictureClicks.unit(CGPoint(x: 0.78 * 380, y: 0.72 * 214), in: CGSize(width: 380, height: 214))
            let person = down.map { TrackedPerson(box: $0, core: $0, eye: CGPoint(x: $0.midX, y: $0.minY), scale: 0.2) }
            check("tracking.click.upsideDownMaps", up.map { $0.midX < 0.5 && $0.midY < 0.5 } == true
                  && down.map { $0.midX > 0.5 && $0.midY > 0.5 } == true
                  && person.map { CameraTracking.person(at: unit, in: [$0]) != nil && CameraTracking.person(at: CGPoint(x: 0.22, y: 0.28), in: [$0]) == nil } == true)
        } else {
            check("tracking.click.upsideDownMaps", false)
        }

        // The card's words: short, with the full sentence for the tooltip, and a stop that clears by itself.
        check("tracking.words.short", CameraFollowWords.short("no one was found in its picture") == "No one found"
              && CameraFollowWords.short("its picture stopped changing while it moved") == "Picture stopped"
              && CameraFollowWords.short("Stop all camera movement") == "Stopped following")
        tracking.press(cam.id, size: .full, by: .forTests)
        _ = await wait(4) { tracking.states[cam.id]?.phase == .following }
        let following = CameraFollowWords.state(cam, onAir: true)
        check("tracking.words.following", following?.text == "Following" && following?.detail.contains("full length") == true
              && following?.detail.contains("On air") == true)
        CameraStopAll.run(source: "Show")
        let stopped = CameraFollowWords.state(cam, onAir: false)
        let wasShown = CameraFollowWords.shownFor
        CameraFollowWords.shownFor = 1
        let clears = CameraFollowWords.clears(cam)
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        check("tracking.words.stopClears", stopped?.text == "Stopped following" && stopped?.detail.contains("Stop all camera movement") == true
              && clears != nil && CameraFollowWords.state(cam, onAir: false) == nil && CameraFollowWords.clears(cam) == nil)
        CameraFollowWords.shownFor = wasShown

        // Dragging the picture, or scrolling it to zoom, ends Follow a person on that camera (a move by hand); a
        // click on it while following still picks a person, and doesn't stop following.
        func followAgain() async -> Bool {
            tracking.press(cam.id, size: .waist, by: .forTests)
            return await wait(4) { tracking.states[cam.id]?.phase == .following }
        }
        let picture = CameraPictureDrive(cameraID: cam.id) { true }
        let followingBeforeClick = await followAgain()
        picture.pressed(at: CGPoint(x: 100, y: 80))
        picture.moved(to: CGPoint(x: 102, y: 80), size: CGSize(width: 300, height: 169))
        let clickIsClick = !picture.released() && tracking.isFollowing(cam.id)
        check("tracking.picture.clickKeepsFollowing", followingBeforeClick && clickIsClick)
        picture.pressed(at: CGPoint(x: 100, y: 80))
        picture.moved(to: CGPoint(x: 160, y: 80), size: CGSize(width: 300, height: 169))
        let dragStopped = !tracking.isFollowing(cam.id) && tracking.ended[cam.id]?.text == "it was moved by hand"
        picture.released()
        check("tracking.picture.dragStopsFollowing", dragStopped)
        let followingBeforeZoom = await followAgain()
        picture.scrolled(dy: 5, precise: true)
        check("tracking.picture.zoomStopsFollowing", followingBeforeZoom && !tracking.isFollowing(cam.id))
        picture.letGo()
        CameraTracking.detectorForTests = nil
    }

    /// A white mark in the top left of a dark 320×180 picture, as a camera would send it.
    private static func markImage() -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        // CoreGraphics counts up from the bottom: this is 20 to 120 across and 20 to 80 down from the top.
        ctx.fill(CGRect(x: 20, y: 100, width: 100, height: 60))
        return ctx.makeImage()
    }
}
#endif
