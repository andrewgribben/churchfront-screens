// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI
import CoreVideo

extension BugfixSelfTest {
    /// Only these checks: CUESCREENS_CAMERAPICTURESTEST=<report.json> (Tools/dev/run_selftests.sh CAMERAPICTURES).
    /// BUGFIX runs the quick ones (`cameraPictureParts`); this suite adds the pretend camera's live streams.
    @MainActor static func cameraPicturesRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_CAMERAPICTURESTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            cameraPictureParts(check)
            await cameraPictureStreams(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    /// Watches one camera's picture for a few seconds and reports what came: CUESCREENS_CAMERAPICTUREPROBETEST=<report.json>
    /// with CUESCREENS_CAMERAPICTUREPROBE_URL=<rtsp address> (and CUESCREENS_ALLOW_REAL_CAMERAS=1 for a real camera). Optional
    /// CUESCREENS_CAMERAPICTUREPROBE_USER and _PASSWORD for a camera that wants a login. Only reads the stream: it never
    /// sends the camera anything but RTSP requests for its picture. Saves the last picture next to the report.
    @MainActor static func cameraPictureProbeRunIfAsked() {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["CUESCREENS_CAMERAPICTUREPROBETEST"], let url = env["CUESCREENS_CAMERAPICTUREPROBE_URL"] else { return }
        let login = env["CUESCREENS_CAMERAPICTUREPROBE_USER"].map { RTSPLogin(user: $0, password: env["CUESCREENS_CAMERAPICTUREPROBE_PASSWORD"] ?? "") }
        Task { @MainActor in
            let hub = RTSPFeedHub.shared, started = Date()
            hub.retain(url, login: { login })
            let feed = hub.feed(url)
            var firstPicture: Double?
            var states: [String] = []
            for _ in 0..<120 {
                if states.last != feed.status.text { states.append(feed.status.text) }
                if firstPicture == nil, feed.live { firstPicture = Date().timeIntervalSince(started) }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            var r: [String: Any] = ["url": url, "states": states, "status": feed.status.text, "decoder": feed.detail,
                                    "decodeMs": feed.decodeStats.ms, "pictures": feed.decodeStats.frames]
            if let firstPicture { r["secondsToFirstPicture"] = firstPicture }
            if let img = feed.liveImage, let d = NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [:]) {
                let jpg = URL(fileURLWithPath: out).deletingPathExtension().appendingPathExtension("jpg")
                try? d.write(to: jpg)
                r["picture"] = jpg.path
            }
            hub.release(url)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            r["live"] = firstPicture != nil
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    /// The RTSP reader's parts on their own, with no network: the camera's description (SDP), addresses, replies
    /// and logins, RTP unpacking for H.264 and H.265, the picture's address, and the test-copy address guard.
    /// Ported from the Churchfront Video fork's Tests/CueVideoTests/RTSPTests.swift (onvif/all-together).
    @MainActor static func cameraPictureParts(_ check: (String, Bool) -> Void) {
        // A PTZOptics camera's sub stream description, as such a camera sends it.
        let sdp = "v=0\r\no=CameraStreaming 3132335948 1236907222000 IN IP4 192.168.2.154\r\ns=10\r\nc=IN IP4 0.0.0.0\r\nt=0 0\r\na=control:*\r\n"
            + "m=video 0 RTP/AVP 96\r\na=control:trackID=0\r\na=rtpmap:96 H264/90000\r\n"
            + "a=fmtp:96 packetization-mode=1;profile-level-id=64001E;sprop-parameter-sets=Z2QAHq2EAQwgCGEAQwgCGEAQwgCEO1BQF/yzcBAQECA=,aO48sA==\r\n"
            + "a=framesize:96 640-360\r\nm=audio 0 RTP/AVP 104\r\na=control:trackID=1\r\na=rtpmap:104 MPEG4-GENERIC/48000/2\r\n"
        let t = SDPVideoTrack.parse(sdp, base: "rtsp://192.168.2.154:554/2")
        check("cameraPictures.sdp.h264", t?.codec == .h264 && t?.payloadType == 96 && t?.control == "rtsp://192.168.2.154:554/2/trackID=0"
              && t?.parameterSets.count == 2 && t?.parameterSets.first?.first.map { $0 & 0x1f } == 7)
        let hevc = SDPVideoTrack.parse("m=video 0 RTP/AVP 98\na=rtpmap:98 H265/90000\na=control:rtsp://cam/stream/video\na=fmtp:98 sprop-vps=QAEMAf//;sprop-sps=QgEB;sprop-pps=RAHA\n",
                                       base: "rtsp://cam/stream")
        check("cameraPictures.sdp.h265", hevc?.codec == .h265 && hevc?.payloadType == 98 && hevc?.control == "rtsp://cam/stream/video" && hevc?.parameterSets.count == 3)
        check("cameraPictures.sdp.controlURLs", SDPVideoTrack.resolve("*", base: "rtsp://a/1") == "rtsp://a/1"
              && SDPVideoTrack.resolve("track1", base: "rtsp://a/1/") == "rtsp://a/1/track1"
              && SDPVideoTrack.parse("m=audio 0 RTP/AVP 0\n", base: "rtsp://a") == nil)

        let target = RTSPTarget("rtsp://admin:p%40ss@192.168.2.153/live?ch=1")
        check("cameraPictures.target", target?.host == "192.168.2.153" && target?.port == 554 && target?.uri == "rtsp://192.168.2.153:554/live?ch=1"
              && RTSPTarget("http://192.168.2.154/1") == nil && RTSPTarget("rtsp://") == nil)

        let reply = RTSPReply("RTSP/1.0 401 Unauthorized\r\nCSeq: 2\r\nWWW-Authenticate: Digest realm=\"cam\", nonce=\"abc\"\r\nWWW-Authenticate: Basic realm=\"cam\"\r\nContent-Length: 12")
        var auth = RTSPAuth(reply.header("www-authenticate"), user: "u", password: "p")
        let header = RTSPTarget("rtsp://cam/1").flatMap { auth?.header(method: "DESCRIBE", uri: $0.uri, target: $0) } ?? ""
        check("cameraPictures.digest", reply.code == 401 && reply.contentLength == 12 && auth?.digest == true
              && header.hasPrefix("Digest username=\"u\", realm=\"cam\", nonce=\"abc\", uri=\"rtsp://cam:554/1\", response=\""))
        // RFC 2617 Digest with qop=auth: the client nonce, a count that goes up, and the camera's opaque sent back.
        var qop = RTSPAuth("Digest realm=\"cam\", nonce=\"abc\", qop=\"auth,auth-int\", opaque=\"xyz\"", user: "u", password: "p")
        let t1 = RTSPTarget("rtsp://cam/1")!
        let q1 = qop?.header(method: "DESCRIBE", uri: t1.uri, target: t1) ?? "", q2 = qop?.header(method: "SETUP", uri: t1.uri, target: t1) ?? ""
        check("cameraPictures.digest.qopAuth", qop?.qopAuth == true && q1.contains("qop=auth, nc=00000001, cnonce=\"") && q2.contains("nc=00000002")
              && q1.hasSuffix("opaque=\"xyz\"") && !header.contains("qop="))
        // A port outside 1 to 65535 isn't an address (it used to stop the app), and the stream says so.
        check("cameraPictures.target.badPort", RTSPTarget("rtsp://192.168.1.20:554444/live/av1") == nil && RTSPTarget("rtsp://h:99999/x") == nil
              && RTSPTarget("rtsp://h:0/x") == nil && RTSPTarget("rtsp://h:65535/x")?.port == 65535)
        check("cameraPictures.replyBodyLimit", RTSPReply("RTSP/1.0 200 OK\r\nContent-Length: 99999999").contentLength == 99_999_999 && RTSPReply.maxBody > 4 << 10)

        func packet(_ seq: UInt16, _ ts: UInt32, _ marker: Bool, _ payload: [UInt8], type: UInt8 = 96) -> [UInt8] {
            var p: [UInt8] = [0x80, (marker ? 0x80 : 0) | type, UInt8(seq >> 8), UInt8(seq & 0xff)]
            p += [UInt8(ts >> 24), UInt8((ts >> 16) & 0xff), UInt8((ts >> 8) & 0xff), UInt8(ts & 0xff), 0, 0, 0, 1]
            return p + payload
        }
        func run(_ d: RTPDepacketizer, _ packets: [[UInt8]]) -> [AccessUnit] {
            var out: [AccessUnit] = []
            for p in packets { p.withUnsafeBufferPointer { d.push($0) { out.append($0) } } }
            return out
        }
        let units = run(RTPDepacketizer(codec: .h264, payloadType: 96), [
            packet(1, 100, false, [24, 0, 2, 0x67, 0xAA, 0, 2, 0x68, 0xBB]),   // STAP-A: SPS and PPS
            packet(2, 100, false, [0x7C, 0x85, 1, 2]),                          // an IDR slice in three FU-A pieces
            packet(3, 100, false, [0x7C, 0x05, 3, 4]),
            packet(4, 100, true, [0x7C, 0x45, 5]),
            packet(5, 3100, true, [0x41, 9, 9]),
        ])
        check("cameraPictures.rtp.h264", units.map(\.nals) == [[[0x67, 0xAA], [0x68, 0xBB], [0x65, 1, 2, 3, 4, 5]], [[0x41, 9, 9]]] && units.map(\.timestamp) == [100, 3100])
        let lost = run(RTPDepacketizer(codec: .h264, payloadType: 96), [
            packet(10, 100, false, [0x7C, 0x85, 1]), packet(12, 100, true, [0x7C, 0x45, 3]), packet(13, 3100, true, [0x41, 7]),
        ])
        check("cameraPictures.rtp.lostPacketDropsOnlyThatPicture", lost.map(\.nals) == [[[0x41, 7]]])
        let noMarker = run(RTPDepacketizer(codec: .h264, payloadType: 96), [packet(1, 100, false, [0x41, 1]), packet(2, 200, false, [0x41, 2])])
        check("cameraPictures.rtp.newTimestampEndsPicture", noMarker.map(\.nals) == [[[0x41, 1]]])
        let h265 = run(RTPDepacketizer(codec: .h265, payloadType: 96), [
            packet(1, 1, false, [49 << 1, 1, 0x80 | 19, 0xA]), packet(2, 1, true, [49 << 1, 1, 0x40 | 19, 0xB]),
        ])
        check("cameraPictures.rtp.h265", h265.map(\.nals) == [[[19 << 1, 1, 0xA, 0xB]]])
        let big = run(RTPDepacketizer(codec: .h264, payloadType: 96, maxPictureBytes: 8), [
            packet(1, 100, false, [0x7C, 0x85, 1, 2, 3]), packet(2, 100, false, [0x7C, 0x05, 4, 5, 6]),
            packet(3, 100, true, [0x7C, 0x45, 7]), packet(4, 3100, true, [0x41, 9]),
        ])
        check("cameraPictures.rtp.oversizedDropped", big.map(\.nals) == [[[0x41, 9]]])
        check("cameraPictures.rtp.otherTypesIgnored", run(RTPDepacketizer(codec: .h264, payloadType: 96), [packet(1, 1, true, [0x41, 1], type: 104), [0x80, 0x60]]).isEmpty)

        check("cameraPictures.statusText", RTSPStatus.live(width: 1280, height: 720, fps: 15).text == "Live, 1280×720 · 15 fps"
              && RTSPStatus.live(width: 640, height: 360, fps: 0).liveText == "640×360"
              && RTSPStatus.offline("No video for 5 seconds").text == "Offline: No video for 5 seconds")

        // The small stream on the camera's host, unless another address was typed; a login never stays in it.
        check("cameraPictures.address.default", CameraPictureAddress.url(host: "192.168.68.20") == "rtsp://192.168.68.20:554/live/av1"
              && CameraPictureAddress.url(host: " ") == nil && CameraPictureAddress.url(host: "fe80::1") == "rtsp://[fe80::1]:554/live/av1")
        check("cameraPictures.address.typed", CameraPictureAddress.url(host: "192.168.68.20", typed: " rtsp://192.168.68.20:554/live/av0 ") == "rtsp://192.168.68.20:554/live/av0"
              && CameraPictureAddress.url(host: "cam", typed: "rtsp://admin:secret@cam:554/live/av1") == "rtsp://cam:554/live/av1")

        // A test copy opens only this Mac's addresses unless the real-camera switch is set; the installed app opens any.
        check("cameraPictures.guard.testCopy", !CameraAddressGuard.allows(host: "192.168.68.20", testCopy: true, environment: [:])
              && CameraAddressGuard.allows(host: "127.0.0.1", testCopy: true, environment: [:])
              && CameraAddressGuard.allows(host: "192.168.68.20", testCopy: true, environment: [CameraAddressGuard.allowRealCamerasKey: "1"])
              && CameraAddressGuard.allows(host: "192.168.68.20", testCopy: false, environment: [:]))
    }

    /// The whole path against the pretend camera on this Mac: connect, log in, decode on the Mac's video decoder,
    /// the picture's colour, a colour change arriving, a dropped connection coming back on its own, a stopped
    /// picture reported, sharing one connection between two views, TEARDOWN when the last view closes, a missing
    /// or wrong login, H.265, and a real camera's address refused in a test copy before anything is sent.
    @MainActor static func cameraPictureStreams(_ check: (String, Bool) -> Void) async {
        func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func waitFor(_ seconds: Double, _ ok: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 10) { if ok() { return true }; await pause(0.1) }
            return ok()
        }
        /// The middle pixel of the newest picture, as (r, g, b).
        func middle(_ f: RTSPFeed) -> (Int, Int, Int)? {
            guard let (pb, _) = f.latest(after: .max) else { return nil }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
            guard CVPixelBufferGetPixelFormatType(pb) == kCVPixelFormatType_32BGRA,
                  let base = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) else { return nil }
            let p = base + (CVPixelBufferGetHeight(pb) / 2) * CVPixelBufferGetBytesPerRow(pb) + (CVPixelBufferGetWidth(pb) / 2) * 4
            return (Int(p[2]), Int(p[1]), Int(p[0]))
        }
        func near(_ c: (Int, Int, Int)?, _ r: Int, _ g: Int, _ b: Int) -> Bool {
            guard let c else { return false }
            return abs(c.0 - r) < 40 && abs(c.1 - g) < 40 && abs(c.2 - b) < 40
        }
        let hub = RTSPFeedHub.shared
        let login = RTSPLogin(user: "admin", password: "pretend-only")

        // 1. H.264 with a Digest login, 640×360 at 15 a second, as a Tenveo small stream comes.
        let cam = PretendRTSPCamera(codec: .h264, login: login)
        guard await cam.start() else { check("cameraPictures.pretend.started", false); return }
        check("cameraPictures.pretend.started", cam.url.hasPrefix("rtsp://127.0.0.1:") && cam.url.hasSuffix("/live/av1"))
        var asked = 0
        hub.retain(cam.url, login: { asked += 1; return login })
        let feed = hub.feed(cam.url)
        let live = await waitFor(6) { feed.live }
        check("cameraPictures.h264.live", live && feed.size == CGSize(width: 640, height: 360))
        check("cameraPictures.h264.loggedIn", cam.requests.contains("DESCRIBE 401") && cam.requests.contains("PLAY") && asked == 1)
        check("cameraPictures.h264.red", await waitFor(2) { near(middle(feed), 220, 30, 30) })
        cam.setColor(r: 30, g: 40, b: 220)
        check("cameraPictures.h264.colourChangeArrives", await waitFor(2) { near(middle(feed), 30, 40, 220) })
        await pause(2.2)
        if case .live(_, _, let fps) = feed.status { check("cameraPictures.h264.frameRate", (10...20).contains(fps)) } else { check("cameraPictures.h264.frameRate", false) }
        check("cameraPictures.h264.decoderNamed", feed.detail.hasPrefix("H.264"))
        check("cameraPictures.hub.status", hub.status(cam.url)?.isLive == true && hub.status("rtsp://127.0.0.1:1/none") == nil)

        // A second view of the same camera shares the one connection; closing one leaves the other running.
        hub.retain(cam.url)
        await pause(0.5)
        check("cameraPictures.shared.oneConnection", cam.connections == 1 && hub.users(cam.url) == 2)
        hub.release(cam.url)
        await pause(0.5)
        check("cameraPictures.shared.otherKeepsRunning", cam.playing == 1 && feed.live)

        // A dropped connection (a camera reboot): says Offline, then comes back on its own within a few seconds.
        cam.dropEveryone()
        let offline = await waitFor(3) { if case .offline = feed.status { return true }; return false }
        check("cameraPictures.drop.saysOffline", offline)
        check("cameraPictures.drop.reconnects", await waitFor(8) { feed.live && cam.playing == 1 })
        check("cameraPictures.drop.loginReadOnce", asked == 1)

        // Pictures stop but the connection stays: after 5 seconds it is reported, and it reconnects once they return.
        cam.setSending(false)
        let stalled = await waitFor(8) { if case .offline(let why) = feed.status { return why == "No video for 5 seconds" }; return false }
        check("cameraPictures.stall.reported", stalled)
        cam.setSending(true)
        check("cameraPictures.stall.recovers", await waitFor(10) { feed.live })

        // The last view closes: the camera is told (TEARDOWN) and the connection ends.
        hub.release(cam.url)
        check("cameraPictures.release.teardown", await waitFor(3) { cam.requests.last == "TEARDOWN" || cam.connections == 0 }
              && cam.requests.contains("TEARDOWN"))
        check("cameraPictures.release.closed", await waitFor(3) { cam.connections == 0 } && hub.users(cam.url) == 0 && hub.status(cam.url) == nil)

        // No login, or the wrong one: said plainly.
        let noLoginURL = cam.url
        hub.retain(noLoginURL, login: { nil })
        let noLogin = await waitFor(4) { if case .offline(let why) = hub.feed(noLoginURL).status { return why.contains("username and password") }; return false }
        check("cameraPictures.login.missingSaid", noLogin)
        hub.release(noLoginURL)
        await pause(0.3)
        hub.retain(noLoginURL, login: { RTSPLogin(user: "admin", password: "wrong") })
        let wrong = await waitFor(4) { if case .offline(let why) = hub.feed(noLoginURL).status { return why.contains("refused the username or password") }; return false }
        check("cameraPictures.login.wrongSaid", wrong)
        hub.release(noLoginURL)
        cam.stop()

        // 2. H.265, no login.
        let cam265 = PretendRTSPCamera(codec: .h265, width: 1280, height: 720)
        if await cam265.start() {
            hub.retain(cam265.url)
            let f = hub.feed(cam265.url)
            check("cameraPictures.h265.live", await waitFor(6) { f.live } && f.size == CGSize(width: 1280, height: 720) && f.detail.hasPrefix("H.265"))
            check("cameraPictures.h265.red", await waitFor(2) { near(middle(f), 220, 30, 30) })
            hub.release(cam265.url)
            await pause(0.5)
            cam265.stop()
        } else {
            // Only a Mac with no H.265 encoder ends up here; the reader's H.265 parts are checked above.
            check("cameraPictures.h265.noEncoderOnThisMac", true)
        }

        // 3. A real camera's address in a test copy: refused before any connection, with the reason.
        if TestCopy.isTestCopy, ProcessInfo.processInfo.environment[CameraAddressGuard.allowRealCamerasKey] != "1" {
            let real = "rtsp://192.168.68.20:554/live/av1"
            hub.retain(real)
            let refused = await waitFor(2) { if case .offline(let why) = hub.feed(real).status { return why.contains("test copy") }; return false }
            check("cameraPictures.testCopy.realCameraRefused", refused)
            hub.release(real)
        }

        // A port too big to exist: Offline with a plain reason, and the app keeps running.
        let badPort = "rtsp://127.0.0.1:99999/live/av1"
        hub.retain(badPort)
        let badSaid = await waitFor(2) { if case .offline(let why) = hub.feed(badPort).status { return why.contains("isn't an RTSP address") }; return false }
        check("cameraPictures.badPort.offline", badSaid)
        hub.release(badPort)

        // A camera that asks for Digest with qop=auth (RFC 2617) accepts the login.
        let camQop = PretendRTSPCamera(codec: .h264, login: login, qop: true)
        if await camQop.start() {
            hub.retain(camQop.url, login: { login })
            check("cameraPictures.login.qopAuth", await waitFor(6) { hub.feed(camQop.url).live } && camQop.requests.contains("DESCRIBE 401"))
            hub.release(camQop.url)
            await pause(0.5)
            camQop.stop()
        } else {
            check("cameraPictures.login.qopAuth", false)
        }

        // 4. The picture view: opens the stream when shown and closes it when gone.
        let cam2 = PretendRTSPCamera(codec: .h264)
        if await cam2.start() {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 270), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: CameraPictureView(url: cam2.url, name: "Camera 1").frame(width: 480, height: 270))
            window.orderBack(nil)
            let shown = await waitFor(6) { hub.feed(cam2.url).live }
            check("cameraPictures.view.opensStream", shown && hub.users(cam2.url) == 1)
            window.contentView = nil
            window.close()
            check("cameraPictures.view.closesStream", await waitFor(3) { hub.users(cam2.url) == 0 && cam2.connections == 0 })

            // The same view given another address while shown: the old stream closes and the new one opens.
            let cam3 = PretendRTSPCamera(codec: .h264)
            if await cam3.start() {
                let model = CameraPictureTestAddress(cam2.url)
                window.contentView = NSHostingView(rootView: CameraPictureTestHost(model: model).frame(width: 480, height: 270))
                window.orderBack(nil)
                let first = await waitFor(6) { hub.feed(cam2.url).live && hub.users(cam2.url) == 1 }
                model.url = cam3.url
                let moved = await waitFor(6) { hub.feed(cam3.url).live && hub.users(cam3.url) == 1 && hub.users(cam2.url) == 0 }
                let oldClosed = await waitFor(3) { cam2.connections == 0 }
                check("cameraPictures.view.addressChange", first && moved && oldClosed)
                window.contentView = nil
                window.close()
                check("cameraPictures.view.addressChangeCloses", await waitFor(3) { hub.users(cam3.url) == 0 && cam3.connections == 0 })
                cam3.stop()
            } else {
                check("cameraPictures.view.addressChange", false)
            }
            cam2.stop()
        } else {
            check("cameraPictures.view.opensStream", false)
        }
    }
}

/// A Cameras tab stand-in whose camera address can change while its picture is shown.
@MainActor final class CameraPictureTestAddress: ObservableObject {
    @Published var url: String
    init(_ url: String) { self.url = url }
}

struct CameraPictureTestHost: View {
    @ObservedObject var model: CameraPictureTestAddress
    var body: some View { CameraPictureView(url: model.url, name: "Camera 1") }
}
#endif
