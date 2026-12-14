import AudioToolbox
import AVFoundation
import CoreAudio
import CoreMedia
import CoreVideo
import Foundation
import QuartzCore
import VideoToolbox

// MARK: - Sound from an input device

/// Sound from an input device through Core Audio's HAL input unit: every channel the device has, at its own rate,
/// read on the device's I/O thread and handed on as stereo (the chosen two channels) on a queue of its own, so
/// nothing slow (an encoder, a file) ever holds the device up and loses samples.
///
/// ffmpeg's avfoundation capture of an 18-channel USB mixer lost samples (8 s asked for gave 7.2 s, heard as
/// crackle) and stalled ffmpeg's picture with it; GStreamer's osxaudiosrc, which reads the same HAL output unit
/// this way (gstreamer/subprojects/gst-plugins-good/sys/osxaudio, LGPL: the approach only, no code), captured the
/// same device cleanly. Apple's Technical Note TN2091 describes using the HAL output unit for input.
final class HALAudioInput: @unchecked Sendable {
    /// Interleaved stereo float samples, how many frames, the device's sample rate, and the host time
    /// (mach_absolute_time units) of the first frame.
    typealias Handler = (_ stereo: [Float], _ frames: Int, _ rate: Double, _ hostTime: UInt64) -> Void

    private let deviceID: AudioDeviceID
    private let pick: AudioChannelPick
    private let handler: Handler
    private let queue = DispatchQueue(label: "cuescreens.audio.in", qos: .userInteractive)
    private var unit: AudioUnit?
    private var buffers: UnsafeMutableAudioBufferListPointer?
    private var maxFrames: UInt32 = 4096
    private(set) var channels = 0
    private(set) var sampleRate: Double = 48_000
    private let lock = NSLock()
    private var read: Int64 = 0
    private var failedReads = 0

    /// Frames read from the device so far, and reads the device refused (each a gap in the sound).
    var counts: (frames: Int64, failedReads: Int) { lock.lock(); defer { lock.unlock() }; return (read, failedReads) }

    init(deviceID: AudioDeviceID, pick: AudioChannelPick, handler: @escaping Handler) {
        self.deviceID = deviceID
        self.pick = pick
        self.handler = handler
    }

    deinit { stop() }

    struct Failure: LocalizedError { var errorDescription: String? }

    func start() throws {
        func ok(_ s: OSStatus, _ what: String) throws {
            if s != noErr { throw Failure(errorDescription: "The sound input couldn't open (\(what), \(s)).") }
        }
        var desc = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let comp = AudioComponentFindNext(nil, &desc) else { throw Failure(errorDescription: "This Mac has no HAL audio unit.") }
        var u: AudioUnit?
        try ok(AudioComponentInstanceNew(comp, &u), "unit")
        guard let u else { throw Failure(errorDescription: "The sound input couldn't open.") }
        unit = u
        var on: UInt32 = 1, off: UInt32 = 0
        let u32 = UInt32(MemoryLayout<UInt32>.size)
        // Input on (element 1), output off (element 0): the unit only reads.
        try ok(AudioUnitSetProperty(u, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, u32), "input on")
        try ok(AudioUnitSetProperty(u, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, u32), "output off")
        var dev = deviceID
        try ok(AudioUnitSetProperty(u, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &dev,
                                    UInt32(MemoryLayout<AudioDeviceID>.size)), "device")
        // The device's own format: every channel it has, at its rate (the unit can't change the rate on input).
        var hw = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try ok(AudioUnitGetProperty(u, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hw, &size), "format")
        guard hw.mChannelsPerFrame > 0, hw.mSampleRate > 0 else { throw Failure(errorDescription: "The sound input has no channels.") }
        channels = Int(hw.mChannelsPerFrame)
        sampleRate = hw.mSampleRate
        var client = AudioStreamBasicDescription(mSampleRate: hw.mSampleRate, mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                                                 mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
                                                 mChannelsPerFrame: hw.mChannelsPerFrame, mBitsPerChannel: 32, mReserved: 0)
        try ok(AudioUnitSetProperty(u, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &client, size), "client format")
        size = u32
        if AudioUnitGetProperty(u, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, &size) != noErr || maxFrames == 0 {
            maxFrames = 4096
        }
        let list = AudioBufferList.allocate(maximumBuffers: channels)
        for i in 0..<channels {
            list[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: maxFrames * 4, mData: malloc(Int(maxFrames) * 4))
        }
        buffers = list
        var cb = AURenderCallbackStruct(inputProc: { refCon, flags, time, _, frames, _ in
            Unmanaged<HALAudioInput>.fromOpaque(refCon).takeUnretainedValue().render(flags, time, frames)
        }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        try ok(AudioUnitSetProperty(u, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &cb,
                                    UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "callback")
        try ok(AudioUnitInitialize(u), "initialize")
        try ok(AudioOutputUnitStart(u), "start")
    }

    func stop() {
        guard let u = unit else { return }
        unit = nil
        AudioOutputUnitStop(u)
        AudioUnitUninitialize(u)
        AudioComponentInstanceDispose(u)
        if let list = buffers {
            for b in list { free(b.mData) }
            free(list.unsafeMutablePointer)
            buffers = nil
        }
    }

    /// On the device's I/O thread: read what came in, keep the chosen two channels, and hand them on.
    private func render(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _ time: UnsafePointer<AudioTimeStamp>,
                        _ frames: UInt32) -> OSStatus {
        guard let u = unit, let list = buffers, frames > 0, frames <= maxFrames else { return noErr }
        for i in 0..<list.count { list[i].mDataByteSize = frames * 4 }
        let s = AudioUnitRender(u, flags, time, 1, frames, list.unsafeMutablePointer)
        guard s == noErr else { lock.lock(); failedReads += 1; lock.unlock(); return s }
        let n = Int(frames), count = list.count
        var out = [Float](repeating: 0, count: n * 2)
        let p = pick
        for f in 0..<n {
            let (l, r) = p.mix { c in
                guard c >= 0, c < count, let d = list[c].mData else { return 0 }
                return d.assumingMemoryBound(to: Float.self)[f]
            }
            out[f * 2] = l; out[f * 2 + 1] = r
        }
        let host = time.pointee.mFlags.contains(.hostTimeValid) ? time.pointee.mHostTime : mach_absolute_time()
        lock.lock(); read += Int64(n); lock.unlock()
        let rate = sampleRate, handler = self.handler
        queue.async { handler(out, n, rate, host) }
        return noErr
    }
}

/// Host time (mach_absolute_time units) in seconds, on the clock CACurrentMediaTime reads.
@inline(__always) func hostSeconds(_ host: UInt64) -> Double {
    Double(AudioConvertHostTimeToNanos(host)) / 1_000_000_000
}

// MARK: - AAC

/// Interleaved stereo float at any rate into AAC-LC, 48 kHz stereo (Core Audio's AudioConverter, which also
/// changes the rate: a 44.1 kHz input comes out at 48 kHz).
final class AACEncoder {
    static let outputRate: Double = 48_000
    static let framesPerPacket = 1024
    /// The encoder's priming: its first output starts this many frames before the first input frame.
    private(set) var leadingFrames = 2112
    let inputRate: Double
    private var converter: AudioConverterRef?
    private var fifo: [Float] = []
    private var fifoRead = 0                       // samples of `fifo` already given the converter
    private var held: UnsafeMutablePointer<Float>
    private var heldCapacity = 0
    private var maxPacket = 1536
    private static let noMoreInput: OSStatus = 0x6D6F7265   // "more": the input ran out for now

    /// AudioSpecificConfig for AAC-LC, 48 kHz (index 3), 2 channels: FLV's AAC sequence header.
    static let audioSpecificConfig = Data([0x11, 0x90])

    init(inputRate: Double, kbps: Int = 160) throws {
        self.inputRate = inputRate
        var inF = AudioStreamBasicDescription(mSampleRate: inputRate, mFormatID: kAudioFormatLinearPCM,
                                              mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                              mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2,
                                              mBitsPerChannel: 32, mReserved: 0)
        var outF = AudioStreamBasicDescription(mSampleRate: Self.outputRate, mFormatID: kAudioFormatMPEG4AAC,
                                               mFormatFlags: UInt32(MPEG4ObjectID.AAC_LC.rawValue), mBytesPerPacket: 0,
                                               mFramesPerPacket: UInt32(Self.framesPerPacket), mBytesPerFrame: 0, mChannelsPerFrame: 2,
                                               mBitsPerChannel: 0, mReserved: 0)
        var c: AudioConverterRef?
        let s = AudioConverterNew(&inF, &outF, &c)
        guard s == noErr, let c else { throw Broadcast.Problem("The AAC encoder couldn't start (\(s)).") }
        converter = c
        var bitrate = UInt32(kbps * 1000)
        AudioConverterSetProperty(c, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &bitrate)
        var prime = AudioConverterPrimeInfo()
        var size = UInt32(MemoryLayout<AudioConverterPrimeInfo>.size)
        if AudioConverterGetProperty(c, kAudioConverterPrimeInfo, &size, &prime) == noErr, prime.leadingFrames > 0 {
            // In input frames when the rate changes; in output frames it scales with the rates.
            leadingFrames = Int(prime.leadingFrames)
        }
        var mp: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        if AudioConverterGetProperty(c, kAudioConverterPropertyMaximumOutputPacketSize, &size, &mp) == noErr, mp > 0 { maxPacket = Int(mp) }
        heldCapacity = 8192
        held = .allocate(capacity: heldCapacity * 2)
    }

    deinit {
        if let c = converter { AudioConverterDispose(c) }
        held.deallocate()
    }

    /// Adds interleaved stereo samples; returns the AAC packets that are now complete, in order.
    func encode(_ samples: [Float]) -> [Data] {
        if fifoRead > 0 { fifo.removeFirst(fifoRead); fifoRead = 0 }    // once a call, not once a packet
        fifo.append(contentsOf: samples)
        guard let c = converter else { return [] }
        var packets: [Data] = []
        var out = [UInt8](repeating: 0, count: maxPacket)
        while true {
            var n: UInt32 = 1
            var desc = AudioStreamPacketDescription()
            let status: OSStatus = out.withUnsafeMutableBytes { raw in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(raw.count),
                                                                                       mData: raw.baseAddress))
                let s = AudioConverterFillComplexBuffer(c, { _, ioPackets, ioData, _, refCon in
                    Unmanaged<AACEncoder>.fromOpaque(refCon!).takeUnretainedValue().supply(ioPackets, ioData)
                }, Unmanaged.passUnretained(self).toOpaque(), &n, &list, &desc)
                if n > 0 {
                    let bytes = Int(desc.mDataByteSize > 0 ? desc.mDataByteSize : list.mBuffers.mDataByteSize)
                    packets.append(Data(bytes: raw.baseAddress!, count: bytes))
                }
                return s
            }
            if n == 0 || status != noErr { break }
        }
        return packets
    }

    /// The converter asks for input: what's waiting, kept alive until it asks again.
    private func supply(_ ioPackets: UnsafeMutablePointer<UInt32>, _ ioData: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        let available = (fifo.count - fifoRead) / 2
        guard available > 0 else { ioPackets.pointee = 0; return Self.noMoreInput }
        let n = min(Int(ioPackets.pointee), available, heldCapacity)
        fifo.withUnsafeBufferPointer { src in held.update(from: src.baseAddress! + fifoRead, count: n * 2) }
        fifoRead += n * 2
        ioData.pointee.mNumberBuffers = 1
        ioData.pointee.mBuffers = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(n * 8), mData: held)
        ioPackets.pointee = UInt32(n)
        return noErr
    }
}

// MARK: - FLV

/// FLV tags for the stream (Adobe's FLV and F4V file format specification, version 10.1, annex E): H.264 in AVCC
/// form and AAC, each tag stamped in milliseconds from the stream's start.
enum FLV {
    static let header = Data([0x46, 0x4C, 0x56, 0x01, 0x05, 0x00, 0x00, 0x00, 0x09, 0x00, 0x00, 0x00, 0x00])

    static func tag(type: UInt8, ms: Int, body: Data) -> Data {
        var d = Data(capacity: body.count + 15)
        let size = body.count, t = UInt32(truncatingIfNeeded: max(0, ms))
        d.append(contentsOf: [type, UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF),
                              UInt8(t >> 16 & 0xFF), UInt8(t >> 8 & 0xFF), UInt8(t & 0xFF), UInt8(t >> 24 & 0xFF), 0, 0, 0])
        d.append(body)
        let prev = UInt32(size + 11)
        d.append(contentsOf: [UInt8(prev >> 24), UInt8(prev >> 16 & 0xFF), UInt8(prev >> 8 & 0xFF), UInt8(prev & 0xFF)])
        return d
    }

    /// AVC: frame type (1 key, 2 inter) and codec 7, then packet type (0 the decoder configuration, 1 pictures)
    /// and a composition time of 0 (no reordered frames).
    static func video(ms: Int, key: Bool, config: Bool, payload: Data) -> Data {
        var body = Data([key ? 0x17 : 0x27, config ? 0x00 : 0x01, 0, 0, 0])
        body.append(payload)
        return tag(type: 9, ms: ms, body: body)
    }

    /// AAC (format 10), 44 kHz flag, 16 bit, stereo, as FLV always marks AAC; then packet type (0 config, 1 raw).
    static func audio(ms: Int, config: Bool, payload: Data) -> Data {
        var body = Data([0xAF, config ? 0x00 : 0x01])
        body.append(payload)
        return tag(type: 8, ms: ms, body: body)
    }
}

// MARK: - The stream's encoder

/// Where the encoded stream goes (ffmpeg's input), and how much is still waiting to be written there.
protocol StreamOutput: AnyObject {
    func send(_ data: Data)
    var backlog: Int { get }
}

/// The stream's own encoder: each frame from the compositor into the Mac's hardware H.264 encoder (VideoToolbox),
/// the sound into AAC, both into FLV for ffmpeg to pass on to the server unchanged. Only compressed stream (a few
/// megabits a second) leaves the app: piping raw 1080p frames into ffmpeg (250 MB a second) got about 10 frames a
/// second through, and ffmpeg's own sound capture stalled it.
///
/// Picture and sound are timed by the host clock: stream time 0 is the first frame, each frame is stamped when
/// the compositor made it, and the sound by the device's own timestamps, so the two stay together. With no sound
/// input the encoder makes silence alongside the picture (the platforms want a sound track).
final class StreamEncoder: FrameSink, AudioSink, @unchecked Sendable {
    struct Settings: Equatable {
        var fps = 30
        var kbps = 6000
        var width = 1920
        var height = 1080
        var audioKbps = 160
    }
    let settings: Settings
    private weak var output: StreamOutput?
    /// Bytes waiting for ffmpeg beyond which frames are dropped (encoding none until it catches up, then a key frame).
    private let backlogLimit: Int
    private let silent: Bool

    private let lock = NSLock()                    // everything below, and the order tags go out in
    private var session: VTCompressionSession?
    private var scaler: VTPixelTransferSession?
    private var scalePool: CVPixelBufferPool?
    private var start: Double?                     // host seconds at stream time 0
    private var started = false                    // the FLV header and both configurations sent
    private var avcC: Data?
    private var lastVideoMs = -1
    private var lastAudioMs = -1
    private var forceKey = false
    private var aac: AACEncoder?
    private var audioAnchor: Double?               // stream seconds of the first sound frame given the encoder
    private var audioFed: Double = 0               // seconds of sound given the encoder since the anchor
    private var aacPackets = 0
    private var closed = false

    private(set) var framesIn = 0
    private(set) var framesEncoded = 0
    private(set) var framesDropped = 0
    private(set) var audioPackets = 0
    private(set) var audioResyncs = 0

    init(settings: Settings, output: StreamOutput, withSound: Bool) throws {
        self.settings = settings
        self.output = output
        silent = !withSound
        backlogLimit = max(1_500_000, settings.kbps * 1000 / 8 * 2)       // about two seconds of stream
        var s: VTCompressionSession?
        let spec: [String: Any] = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: true]
        let status = VTCompressionSessionCreate(allocator: nil, width: Int32(settings.width), height: Int32(settings.height),
                                                codecType: kCMVideoCodecType_H264, encoderSpecification: spec as CFDictionary,
                                                imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil,
                                                refcon: nil, compressionSessionOut: &s)
        guard status == noErr, let s else { throw Broadcast.Problem("The H.264 encoder couldn't start (\(status)).") }
        let bps = settings.kbps * 1000
        let props: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_AverageBitRate: bps,
            // No more than one and a half times the rate in any second, so the upload keeps up.
            kVTCompressionPropertyKey_DataRateLimits: [bps * 3 / 2 / 8, 1] as CFArray,
            kVTCompressionPropertyKey_ExpectedFrameRate: settings.fps,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: settings.fps * 2,
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 2,
        ]
        for (k, v) in props { VTSessionSetProperty(s, key: k, value: v as CFTypeRef) }
        VTCompressionSessionPrepareToEncodeFrames(s)
        var hw: CFTypeRef?
        VTSessionCopyProperty(s, key: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, allocator: nil, valueOut: &hw)
        isHardware = (hw as? Bool) ?? false
        session = s
        // With a sound input the AAC encoder is made with its first sound, at the input's rate.
        if silent { aac = try AACEncoder(inputRate: AACEncoder.outputRate, kbps: settings.audioKbps) }
    }

    deinit { finish() }

    /// Whether the encoder is in hardware (for the status). Asked once, at the start: asking VideoToolbox while
    /// holding `lock` would wait on an encoded frame's callback, which waits on `lock`.
    let isHardware: Bool

    /// Ends the encoding: frames already in the encoder go out first.
    func finish() {
        lock.lock()
        guard !closed else { lock.unlock(); return }
        closed = true
        let s = session
        lock.unlock()
        if let s {
            VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(s)
        }
        lock.lock(); session = nil; scaler.map { VTPixelTransferSessionInvalidate($0) }; scaler = nil; lock.unlock()
    }

    // MARK: Picture

    func deliver(_ buffer: CVPixelBuffer) {
        let now = CACurrentMediaTime()
        lock.lock()
        guard !closed, let session else { lock.unlock(); return }
        framesIn += 1
        if start == nil { start = now }
        let t = now - start!
        // ffmpeg (or the server behind it) isn't keeping up: drop this frame rather than queue it; the next one
        // sent is a key frame, so the picture picks up cleanly.
        if let o = output, o.backlog > backlogLimit { framesDropped += 1; forceKey = true; lock.unlock(); return }
        if silent { silence(until: t + 0.05) }
        else if t - (audioAnchor.map { $0 + audioFed } ?? 0) > 1 {
            // The input has sent nothing for a second (unplugged, or not allowed): silence, so the stream keeps a
            // sound track; the input's own sound takes over again when it comes back.
            silence(until: t - 0.5)
        }
        let key = forceKey
        forceKey = false
        let source = scaled(buffer) ?? buffer
        lock.unlock()
        let pts = CMTime(seconds: t, preferredTimescale: 90_000)
        let props: CFDictionary? = key ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        VTCompressionSessionEncodeFrame(session, imageBuffer: source, presentationTimeStamp: pts,
                                        duration: CMTime(value: 1, timescale: CMTimeScale(settings.fps)),
                                        frameProperties: props, infoFlagsOut: nil) { [weak self] status, flags, sample in
            guard let self, status == noErr, !flags.contains(.frameDropped), let sample else { return }
            self.encoded(sample)
        }
    }

    /// The frame at the stream's size (the compositor makes 1920 by 1080; 720p is scaled in the GPU). Under `lock`.
    private func scaled(_ buffer: CVPixelBuffer) -> CVPixelBuffer? {
        guard CVPixelBufferGetWidth(buffer) != settings.width || CVPixelBufferGetHeight(buffer) != settings.height else { return nil }
        if scaler == nil {
            var t: VTPixelTransferSession?
            VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &t)
            scaler = t
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                        kCVPixelBufferWidthKey as String: settings.width, kCVPixelBufferHeightKey as String: settings.height,
                                        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &scalePool)
        }
        guard let scaler, let scalePool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, scalePool, &out)
        guard let out, VTPixelTransferSessionTransferImage(scaler, from: buffer, to: out) == noErr else { return nil }
        return out
    }

    /// An encoded frame: its configuration first if it's new, then the frame.
    private func encoded(_ sample: CMSampleBuffer) {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let key = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return }
        let length = CMBlockBufferGetDataLength(block)
        var payload = Data(count: length)
        let copied = payload.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
        guard copied == noErr else { return }
        let config = CMSampleBufferGetFormatDescription(sample).flatMap(Self.avcC)
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        lock.lock(); defer { lock.unlock() }
        guard !closed || session != nil else { return }
        var ms = Int((pts.seconds * 1000).rounded())
        if ms <= lastVideoMs { ms = lastVideoMs + 1 }
        if !started {
            guard key, let config else { return }           // the stream opens on a key frame
            avcC = config
            send(FLV.header)
            send(FLV.video(ms: 0, key: true, config: true, payload: config))
            send(FLV.audio(ms: 0, config: true, payload: AACEncoder.audioSpecificConfig))
            started = true
        } else if key, let config, config != avcC {
            avcC = config
            send(FLV.video(ms: ms, key: true, config: true, payload: config))
        }
        lastVideoMs = ms
        framesEncoded += 1
        send(FLV.video(ms: ms, key: key, config: false, payload: payload))
    }

    static func avcC(_ format: CMFormatDescription) -> Data? {
        let atoms = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        return atoms?["avcC"] as? Data
    }

    private func send(_ d: Data) { output?.send(d) }

    // MARK: Sound

    /// Sound from the input: the encoder's stereo buffers (32 bit float, interleaved), stamped by the host clock.
    func deliver(audio sample: CMSampleBuffer) {
        guard !silent, let block = CMSampleBufferGetDataBuffer(sample),
              let fmt = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee,
              asbd.mChannelsPerFrame == 2, asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0, asbd.mBitsPerChannel == 32 else { return }
        let frames = CMSampleBufferGetNumSamples(sample)
        var samples = [Float](repeating: 0, count: frames * 2)
        guard samples.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }) == noErr
        else { return }
        sound(samples, rate: asbd.mSampleRate, at: CMSampleBufferGetPresentationTimeStamp(sample).seconds)
    }

    /// `at`: host seconds of the first frame.
    func sound(_ samples: [Float], rate: Double, at host: Double) {
        lock.lock(); defer { lock.unlock() }
        guard !closed, started, let start else { return }    // nothing before the first picture
        var samples = samples
        var t = host - start
        if aac == nil || aac?.inputRate != rate {
            guard let e = try? AACEncoder(inputRate: rate, kbps: settings.audioKbps) else { return }
            aac = e
            audioAnchor = nil
        }
        if let a = audioAnchor {
            // The device's clock and the host's drift apart slowly, and a gap in the input jumps: past 60 ms
            // the sound is put back where its timestamps say, so it stays with the picture.
            let drift = t - (a + audioFed)
            if abs(drift) > 0.06 { audioAnchor = a + drift; audioResyncs += 1 }
        } else {
            if t < 0 {
                let skip = min(samples.count / 2, Int((-t * rate).rounded()))
                samples.removeFirst(skip * 2)
                t += Double(skip) / rate
            }
            guard !samples.isEmpty else { return }
            audioAnchor = t
            audioFed = 0
            aacPackets = 0
        }
        encodeSound(samples, rate: rate)
    }

    /// Silence up to `t` seconds of stream time, for a stream without a sound input or one that went quiet. Under `lock`.
    private func silence(until t: Double) {
        guard started else { return }
        if aac == nil { aac = try? AACEncoder(inputRate: AACEncoder.outputRate, kbps: settings.audioKbps) }
        guard let aac else { return }
        if audioAnchor == nil { audioAnchor = max(0, t - 0.05); audioFed = 0; aacPackets = 0 }
        var need = Int(((t - audioAnchor! - audioFed) * aac.inputRate).rounded(.down))
        guard need > 0 else { return }
        if need > Int(aac.inputRate) {
            // More than a second behind (the encoder was held up): skip ahead rather than make it all at once.
            audioAnchor! += Double(need) / aac.inputRate - 0.1
            need = Int(aac.inputRate * 0.1)
        }
        encodeSound([Float](repeating: 0, count: need * 2), rate: aac.inputRate)
    }

    /// Under `lock`.
    private func encodeSound(_ samples: [Float], rate: Double) {
        guard let aac, let anchor = audioAnchor else { return }
        audioFed += Double(samples.count / 2) / rate
        // Packet n holds the sound from n × 1024 output frames, less the encoder's priming, after the anchor.
        let lead = Double(aac.leadingFrames) / rate
        for p in aac.encode(samples) {
            let t = anchor - lead + Double(aacPackets * AACEncoder.framesPerPacket) / AACEncoder.outputRate
            aacPackets += 1
            guard t >= 0 else { continue }                   // the priming, before the stream starts
            var ms = Int((t * 1000).rounded())
            if ms <= lastAudioMs { ms = lastAudioMs + 1 }
            lastAudioMs = ms
            audioPackets += 1
            send(FLV.audio(ms: ms, config: false, payload: p))
        }
    }
}
