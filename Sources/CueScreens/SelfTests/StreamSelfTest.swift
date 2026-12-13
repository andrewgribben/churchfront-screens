// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AVFoundation
import CoreVideo
import Foundation
import QuartzCore

/// The stream's own encoder (hardware H.264 and AAC into FLV, which ffmpeg only passes on), an old stream's
/// failure never stopping a newer one, and the destination going live uses. Part of the recording checks.
extension BugfixSelfTest {
    /// Keeps what the encoder writes, as ffmpeg's input would get it.
    final class MemoryOutput: StreamOutput, @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        var pretendBacklog = 0
        func send(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
        var backlog: Int { pretendBacklog }
        var bytes: Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    /// One FLV tag: its type (8 sound, 9 picture), time in ms and body.
    struct FLVTag { var type: UInt8; var ms: Int; var body: Data }

    static func flvTags(_ d: Data) -> [FLVTag]? {
        let b = [UInt8](d)
        guard b.count >= 13, b[0] == 0x46, b[1] == 0x4C, b[2] == 0x56 else { return nil }
        var i = 13, tags: [FLVTag] = []
        while i + 11 <= b.count {
            let size = Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            let ms = Int(b[i + 7]) << 24 | Int(b[i + 4]) << 16 | Int(b[i + 5]) << 8 | Int(b[i + 6])
            guard i + 11 + size + 4 <= b.count else { return nil }
            let prev = Int(b[i + 11 + size]) << 24 | Int(b[i + 12 + size]) << 16 | Int(b[i + 13 + size]) << 8 | Int(b[i + 14 + size])
            guard prev == size + 11 else { return nil }
            tags.append(FLVTag(type: b[i], ms: ms, body: Data(b[(i + 11)..<(i + 11 + size)])))
            i += 11 + size + 4
        }
        return i == b.count ? tags : nil
    }

    @MainActor static func streamEncoding(_ check: (String, Bool) -> Void) async {
        func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

        // FLV tag layout: type, size, time (low 24 bits then the high 8), stream 0, body, then the tag's size.
        let tag = [UInt8](FLV.tag(type: 9, ms: 0x01020304, body: Data([0xAA, 0xBB])))
        check("stream.flvTag", tag == [9, 0, 0, 2, 0x02, 0x03, 0x04, 0x01, 0, 0, 0, 0xAA, 0xBB, 0, 0, 0, 13])

        // Two seconds of changing 1080p frames at 30 a second, scaled to 720p, with a 1 kHz tone at 44.1 kHz.
        let out = MemoryOutput()
        guard let enc = try? StreamEncoder(settings: .init(fps: 30, kbps: 3000, width: 1280, height: 720), output: out, withSound: true) else {
            check("stream.encoderStarts", false); return
        }
        check("stream.hardware", enc.isHardware)
        let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        var phase = 0.0
        var firstFrame = 0.0, lastFrame = 0.0, soundUpTo = 0.0
        for n in 0..<60 {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
            guard let pb else { continue }
            CVPixelBufferLockBaseAddress(pb, [])
            memset(CVPixelBufferGetBaseAddress(pb), Int32(n * 4 % 256), CVPixelBufferGetDataSize(pb))
            CVPixelBufferUnlockBaseAddress(pb, [])
            if n == 0 { firstFrame = CACurrentMediaTime() }
            lastFrame = CACurrentMediaTime()
            enc.deliver(pb)
            // The sound since the last frame, as a device delivers it: as much as the time that passed.
            let now = CACurrentMediaTime()
            let frames = n == 0 ? 1470 : Int(((now - soundUpTo) * 44_100).rounded())
            var tone = [Float](repeating: 0, count: frames * 2)
            for i in 0..<frames {
                let v = Float(sin(phase) * 0.25); phase += 2 * .pi * 1000 / 44_100
                tone[i * 2] = v; tone[i * 2 + 1] = v
            }
            enc.sound(tone, rate: 44_100, at: now - Double(frames) / 44_100)
            soundUpTo = now
            await wait(1.0 / 30)
        }
        await wait(0.3)
        enc.finish()
        let tags = flvTags(out.bytes) ?? []
        let video = tags.filter { $0.type == 9 && $0.body[1] == 1 }, audio = tags.filter { $0.type == 8 && $0.body[1] == 1 }
        check("stream.flvParses", !tags.isEmpty)
        check("stream.configsFirst", tags.count > 2 && tags[0].type == 9 && tags[0].body[1] == 0 && tags[1].type == 8 && tags[1].body[1] == 0
              && tags[1].body.suffix(2) == AACEncoder.audioSpecificConfig)
        check("stream.opensOnKey", video.first?.body.first == 0x17)
        check("stream.everyFrame", video.count >= 55 && enc.framesDropped == 0)
        func increasing(_ t: [FLVTag]) -> Bool { zip(t, t.dropFirst()).allSatisfy { $0.ms < $1.ms } }
        check("stream.timesIncrease", increasing(video) && increasing(audio))
        // Sound for as long as the picture ran (48 kHz, 1024 frames a packet), ending with the picture; the last
        // frame stamped as long after the first as it was given.
        let ran = Int((lastFrame - firstFrame) * 1000)
        check("stream.soundLength", abs(audio.count - ran * 48 / 1024) < 15)
        check("stream.inSync", abs((audio.last?.ms ?? 0) - (video.last?.ms ?? 99_999)) < 150 && abs((video.last?.ms ?? 0) - ran) < 60)

        // ffmpeg reads it back as 720p H.264 with AAC sound, without an error.
        if let ff = Broadcast.ffmpeg {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-stream-\(UUID().uuidString).flv")
            try? out.bytes.write(to: file)
            let p = Process(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: ff)
            p.arguments = ["-hide_banner", "-v", "error", "-i", file.path, "-f", "null", "-"]
            p.standardError = err; p.standardOutput = FileHandle.nullDevice
            try? p.run(); p.waitUntilExit()
            let errors = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "?"
            check("stream.ffmpegDecodes", p.terminationStatus == 0 && errors.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            try? FileManager.default.removeItem(at: file)
        }

        // Without a sound input the stream still has a sound track (silence), alongside the picture.
        let quiet = MemoryOutput()
        if let e = try? StreamEncoder(settings: .init(), output: quiet, withSound: false) {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
            for _ in 0..<30 { if let pb { e.deliver(pb) }; await wait(1.0 / 30) }
            await wait(0.2)
            e.finish()
            let t = flvTags(quiet.bytes) ?? []
            check("stream.silentHasSound", t.filter { $0.type == 8 && $0.body[1] == 1 }.count >= 30)
        }

        // ffmpeg not keeping up: frames are dropped, not queued, and the picture picks up on a key frame.
        let slow = MemoryOutput()
        if let e = try? StreamEncoder(settings: .init(), output: slow, withSound: false) {
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
            for n in 0..<30 {
                slow.pretendBacklog = (10..<20).contains(n) ? 50_000_000 : 0
                if let pb { e.deliver(pb) }
                await wait(1.0 / 30)
            }
            await wait(0.2)
            e.finish()
            let pictures = (flvTags(slow.bytes) ?? []).filter { $0.type == 9 && $0.body[1] == 1 }
            // The first picture after the drops is a key frame.
            let keys = pictures.filter { $0.body.first == 0x17 }.count
            check("stream.dropsWhenBehind", e.framesDropped == 10 && pictures.count >= 17 && keys >= 2)
        }

        // A sound input that isn't connected is an error, not a silent stall.
        check("stream.missingInput", (try? AudioCapture(uid: "selftest:not-a-device").start()) == nil)

        // An old stream's failure arriving late (its ffmpeg ending after a new stream started) leaves the new one.
        let b = Broadcast.shared
        if Broadcast.ffmpeg != nil {
            let saved = (destination: b.destination, server: b.customServer, withStream: b.recordWithStream)
            b.destination = .custom
            b.customServer = "rtmp://127.0.0.1:9/selftest"
            b.recordWithStream = false
            try? b.startStreaming()
            let first = b.currentStreamGeneration
            b.stopStreaming()
            try? b.startStreaming()
            b.streamFailed("Connection refused", generation: first)
            check("stream.oldFailureIgnored", b.streaming && b.streamFailure == nil)
            b.streamFailed("Connection refused", generation: b.currentStreamGeneration)
            check("stream.ownFailureStops", !b.streaming && b.streamFailure != nil)
            b.clearStreamFailure()
            b.destination = saved.destination; b.customServer = saved.server; b.recordWithStream = saved.withStream
        }

        // The destination: before Broadcast mode's own list is saved, it follows the one picked (Custom RTMP with a
        // custom address); and picking one through the connector sets both, so going live sends where status says.
        if let d = UserDefaults(suiteName: "cuescreens.selftest.destinations") {
            d.removePersistentDomain(forName: "cuescreens.selftest.destinations")
            d.set("rtmp://127.0.0.1/x", forKey: "broadcastCustomServer")
            let followed = Broadcast.savedDestinations(d)
            d.set(["Facebook"], forKey: "broadcastDestinations")
            check("stream.destinationsFollow", followed == [.custom] && Broadcast.savedDestinations(d) == [.facebook])
            d.removePersistentDomain(forName: "cuescreens.selftest.destinations")
        }
        let saved = (destination: b.destination, destinations: b.destinations, server: b.customServer)
        b.customServer = "rtmp://127.0.0.1:19350/live"
        _ = try? BroadcastTools.run(["action": "status", "destination": "custom rtmp"])
        let text = (try? BroadcastTools.run(["action": "status"]))?.text ?? ""
        let status = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        check("stream.destinationSetsBoth", b.destination == .custom && b.destinations == [.custom]
              && status?["destination"] as? String == "Custom RTMP" && status?["stream_to"] as? [String] == ["rtmp://127.0.0.1:19350"])
        b.destination = saved.destination; b.destinations = saved.destinations; b.customServer = saved.server
    }
}
#endif
