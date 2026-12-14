// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AVFoundation
import CoreVideo
import Foundation
import QuartzCore

/// The stream's own encoder (hardware H.264 and AAC into FLV, which ffmpeg only passes on) and the sound input's
/// channel choice, part of the bugfix suite. Nothing here streams: the encoder writes into memory, and ffmpeg reads
/// a local file back.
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

        // ffmpeg only relays what the app encoded.
        check("stream.argsCopy", Streamer.arguments(targets: ["rtmp://127.0.0.1/x"]).suffix(6) == ["-map", "0", "-c", "copy", "-f", "flv", "rtmp://127.0.0.1/x"].suffix(6))
    }

    /// The record and stream sound takes the chosen channels of the input (13 and 14 of an 18-channel USB mixer).
    static func audioChannels(_ check: (String, Bool) -> Void) {
        check("channels.parse", AudioChannelPick.parse("13-14") == AudioChannelPick(mode: .pair, left: 13, right: 14)
              && AudioChannelPick.parse("1,4") == AudioChannelPick(mode: .pair, left: 1, right: 4)
              && AudioChannelPick.parse("mono 3") == AudioChannelPick(mode: .mono, left: 3, right: 0)
              && AudioChannelPick.parse("mono 3,4") == AudioChannelPick(mode: .mono, left: 3, right: 4)
              && AudioChannelPick.parse("channels 13 and 14") == AudioChannelPick(mode: .pair, left: 13, right: 14)
              && AudioChannelPick.parse("loud") == nil)
        let xr = AudioChannelPick(mode: .pair, left: 13, right: 14)
        check("channels.fitted", xr.fitted(to: 18) == xr && xr.fitted(to: 2) == AudioChannelPick(mode: .pair, left: 2, right: 2)
              && AudioChannelPick().fitted(to: 1) == AudioChannelPick(mode: .pair, left: 1, right: 1))
        // The stream's sound is the app's own capture (the same chosen channels as the recording): ffmpeg only
        // passes the app's FLV on, never capturing or filtering sound itself.
        let args = Streamer.arguments(targets: ["rtmp://example.invalid/live/key"])
        check("channels.streamArgs", args.contains("copy") && args.contains("pipe:0") && !args.contains("avfoundation") && !args.contains("-af")
              && !args.contains("rawvideo") && !args.contains("+nobuffer"))
        // 18 channels in, each channel's samples at (channel number) / 100: the recording gets 13 and 14.
        func sample(channels: Int, frames: Int, int16: Bool) -> CMSampleBuffer? {
            let bytesPer = int16 ? 2 : 4
            var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
                                                   mFormatFlags: (int16 ? kAudioFormatFlagIsSignedInteger : kAudioFormatFlagIsFloat) | kAudioFormatFlagIsPacked,
                                                   mBytesPerPacket: UInt32(channels * bytesPer), mFramesPerPacket: 1, mBytesPerFrame: UInt32(channels * bytesPer),
                                                   mChannelsPerFrame: UInt32(channels), mBitsPerChannel: UInt32(bytesPer * 8), mReserved: 0)
            var fmt: CMAudioFormatDescription?
            CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
            var data = Data()
            for _ in 0..<frames {
                for c in 0..<channels {
                    let v = Float(c + 1) / 100
                    if int16 { withUnsafeBytes(of: Int16(v * 32768)) { data.append(contentsOf: $0) } }
                    else { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
                }
            }
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil, customBlockSource: nil,
                                               offsetToData: 0, dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
            guard let block, let fmt else { return nil }
            _ = data.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count) }
            var sb: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: fmt, sampleCount: frames,
                                                                 presentationTimeStamp: CMTime(value: 7, timescale: 1), packetDescriptions: nil, sampleBufferOut: &sb)
            return sb
        }
        func stereo(_ sb: CMSampleBuffer?) -> [Float]? {
            guard let sb, let block = CMSampleBufferGetDataBuffer(sb),
                  let fmt = CMSampleBufferGetFormatDescription(sb), CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee.mChannelsPerFrame == 2 else { return nil }
            var out = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            _ = out.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            return out
        }
        let close = { (a: Float, b: Float) in abs(a - b) < 0.001 }
        let in18 = sample(channels: 18, frames: 64, int16: false)
        let pair = stereo(xr.stereo(from: in18!))
        check("channels.pair", pair?.count == 128 && close(pair![0], 0.13) && close(pair![1], 0.14) && close(pair![126], 0.13) && close(pair![127], 0.14))
        check("channels.timing", xr.stereo(from: in18!).map { CMSampleBufferGetPresentationTimeStamp($0) == CMTime(value: 7, timescale: 1) && CMSampleBufferGetNumSamples($0) == 64 } == true)
        let mono = stereo(AudioChannelPick(mode: .mono, left: 3, right: 4).stereo(from: in18!))
        check("channels.mono", mono.map { close($0[0], 0.035) && close($0[1], 0.035) } == true)
        let int16 = stereo(AudioChannelPick(mode: .pair, left: 1, right: 4).stereo(from: sample(channels: 6, frames: 16, int16: true)!))
        check("channels.int16", int16.map { close($0[0], 0.01) && close($0[1], 0.04) } == true)
        // Saved with the device.
        let b = Broadcast.shared
        let before = b.channelPicks
        b.channelPicks["test:mixer"] = xr
        let saved = UserDefaults.standard.data(forKey: "recordAudioChannels").flatMap { try? JSONDecoder().decode([String: AudioChannelPick].self, from: $0) }
        check("channels.savedWithDevice", saved?["test:mixer"] == xr)
        b.channelPicks = before
    }
}
#endif
