// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import CoreVideo
import Foundation

/// The stream's life, part of the bugfix suite: ending the stream ends ffmpeg, an old stream's failure never stops
/// a newer one, a server that stops taking the stream fails it, and the destination going live uses. Every stream
/// here goes to a file or a closed port on this Mac, never a real service.
extension BugfixSelfTest {
    @MainActor static func streamLifecycle(_ check: (String, Bool) -> Void) async {
        func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        func until(_ seconds: Double, _ ok: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 10) { if ok() { return true }; await wait(0.1) }
            return ok()
        }
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, nil, &pb)

        // Ending the stream ends ffmpeg: its input closes and, with the sound input ending with the picture, it
        // finishes by itself well before it would be told to stop.
        if let ff = Broadcast.ffmpeg, let pb {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-stream-\(UUID().uuidString).ts")
            if let s = try? Streamer(ffmpeg: ff, targets: [file.path], withSound: false, onFail: { _ in }) {
                for _ in 0..<15 { s.deliver(pb); await wait(1.0 / 30) }
                let t0 = Date()
                s.stop()
                let ended = await until(Streamer.killAfter + 2) { !s.isRunning }
                check("stream.stopEndsFFmpeg", ended)
                check("stream.stopFinishesCleanly", ended && Date().timeIntervalSince(t0) < Streamer.finishGrace)
            } else {
                check("stream.stopEndsFFmpeg", false)
            }
            try? FileManager.default.removeItem(at: file)
        } else {
            check("stream.ffmpegForChecks", false)
        }

        // A server that stops taking the stream: a stand-in ffmpeg that never reads its input. The stream fails
        // with a reason once nothing has moved for the limit (short here), and stop() still ends the stand-in.
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-stalled-\(UUID().uuidString).sh")
        try? "#!/bin/sh\nexec /bin/sleep 30\n".write(to: script, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        final class Box: @unchecked Sendable { var message: String? }
        let box = Box()
        if let pb, let s = try? Streamer(ffmpeg: script.path, targets: [FileManager.default.temporaryDirectory.appendingPathComponent("unused.ts").path],
                                         withSound: false, stallLimit: 1.5, onFail: { m in box.message = m }) {
            // More than the pipe holds, sent straight to ffmpeg's input (encoded black frames are too small to fill it).
            s.send(Data(count: 1_000_000))
            let failed = await until(6) { box.message != nil }
            check("stream.stalledFails", failed && box.message?.contains("stopped taking the stream") == true)
            s.stop()
            check("stream.stalledStillEnds", await until(Streamer.killAfter + 2) { !s.isRunning })
        } else {
            check("stream.stalledFails", false)
        }
        try? FileManager.default.removeItem(at: script)

        // An old stream's failure arriving late (its ffmpeg ending after a new stream started) leaves the new one.
        let b = Broadcast.shared, store = Store.shared
        let saved = (destination: b.destination, destinations: b.destinations, server: b.customServer, screen: b.screenID,
                     audio: b.audioDeviceID, enabled: b.enabled, withStream: b.recordWithStream)
        let screen = ScreenConfig(name: "Stream lifecycle test")
        store.editShow { $0.screens.append(screen) }
        b.screenID = screen.id
        b.audioDeviceID = nil
        b.enabled = false
        b.recordWithStream = false
        if Broadcast.ffmpeg != nil {
            b.destination = .custom
            b.customServer = "rtmp://127.0.0.1:9/selftest"
            try? b.startStreaming()
            let first = b.currentStreamGeneration
            b.stopStreaming()
            try? b.startStreaming()
            b.streamFailed("Connection refused", generation: first)
            check("stream.oldFailureIgnored", b.streaming && b.streamFailure == nil)
            b.streamFailed("Connection refused", generation: b.currentStreamGeneration)
            check("stream.ownFailureStops", !b.streaming && b.streamFailure?.hasPrefix("The stream server refused the connection.") == true)
            b.clearStreamFailure()
        }

        // The destination: before Broadcast mode's own list is saved, it follows the one picked (Custom RTMP with a
        // custom address); and picking one through the connector sets both, so going live sends where status says.
        if let d = UserDefaults(suiteName: "cuescreens.selftest.destinations") {
            d.removePersistentDomain(forName: "cuescreens.selftest.destinations")
            let none = Broadcast.savedDestination(d)
            d.set("rtmp://127.0.0.1/x", forKey: "broadcastCustomServer")
            let followed = Broadcast.savedDestinations(d)
            d.set(["Facebook"], forKey: "broadcastDestinations")
            check("stream.destinationsFollow", none == .youtube && followed == [.custom] && Broadcast.savedDestinations(d) == [.facebook])
            d.removePersistentDomain(forName: "cuescreens.selftest.destinations")
        }
        b.destination = .youtube
        b.destinations = [.youtube]
        let text = (try? BroadcastTools.run(["action": "status", "destination": "custom rtmp"]))?.text ?? ""
        let status = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        check("stream.destinationSetsBoth", b.destination == .custom && b.destinations == [.custom] && status?["destination"] as? String == "Custom RTMP")
        check("stream.destinationUnknown", (try? BroadcastTools.run(["action": "status", "destination": "Nowhere"])) == nil)

        b.destination = saved.destination; b.destinations = saved.destinations; b.customServer = saved.server
        b.screenID = saved.screen; b.audioDeviceID = saved.audio; b.enabled = saved.enabled
        b.recordWithStream = saved.withStream
        store.editShow { $0.screens.removeAll { $0.id == screen.id } }
    }
}
#endif
