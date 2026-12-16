// A pretend camera's picture stream, for self-tests and test copies: compiled into debug builds only.
#if DEBUG
import Foundation
import Network
import CoreMedia
import CoreVideo
import VideoToolbox
import CryptoKit

/// An RTSP server on this Mac (127.0.0.1 only) that sends a plain coloured picture, encoded on the
/// Mac's own video encoder as H.264 or H.265, the way a Tenveo camera sends its small stream:
/// RTP over the RTSP connection (interleaved), parameter sets in the SDP and before every
/// keyframe, one keyframe a second. Built from the public RTSP (RFC 2326), RTP (RFC 3550) and
/// RTP payload (RFC 6184, RFC 7798) specifications.
///
/// What the tests can do with it: change the colour, ask for a Digest login, drop every
/// connection (a camera reboot or a pulled cable), and read what it was asked (requests, logins,
/// TEARDOWN) to check the client's side.
final class PretendRTSPCamera: @unchecked Sendable {
    let codec: VideoCodec
    let width: Int
    let height: Int
    let fps: Int
    let path: String
    /// A login the camera asks for with Digest, or nil for none.
    let login: RTSPLogin?
    /// Offer Digest with qop "auth" (RFC 2617), as many cameras do, and accept only that form.
    let qop: Bool
    private(set) var port: UInt16 = 0

    /// rtsp://127.0.0.1:<port>/live/av1
    var url: String { "rtsp://127.0.0.1:\(port)\(path)" }

    private let queue = DispatchQueue(label: "cuescreens.pretend-rtsp")
    private var listener: NWListener?
    private var clients: [ObjectIdentifier: Client] = [:]
    private var timer: DispatchSourceTimer?
    private var encoder: VTCompressionSession?
    private var frameCount: Int64 = 0
    private var parameterSets: [[UInt8]] = []
    private var color: (r: UInt8, g: UInt8, b: UInt8) = (220, 30, 30)
    private var sending = true
    private var log: [String] = []
    private var lastNC = 0
    private let realm = "Pretend camera"
    private let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

    init(codec: VideoCodec = .h264, width: Int = 640, height: Int = 360, fps: Int = 15, path: String = CameraPictureAddress.defaultPath, login: RTSPLogin? = nil, qop: Bool = false) {
        self.qop = qop
        self.codec = codec
        self.width = width
        self.height = height
        self.fps = fps
        self.path = path
        self.login = login
    }

    /// Opens the port and starts encoding. False when the encoder for this codec isn't on this Mac
    /// or the port couldn't be opened.
    func start() async -> Bool {
        guard makeEncoder() else { return false }
        // Encode one keyframe first, so the SDP carries the parameter sets.
        let firstReady = await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
            queue.async { self.encodeNext(force: true) { k.resume(returning: !self.parameterSets.isEmpty) } }
        }
        guard firstReady else { return false }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        params.acceptLocalOnly = true
        guard let l = try? NWListener(using: params) else { return false }
        listener = l
        let ready = await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
            var done = false
            l.stateUpdateHandler = { state in
                guard !done else { return }
                switch state {
                case .ready: done = true; k.resume(returning: true)
                case .failed, .cancelled: done = true; k.resume(returning: false)
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.start(queue: queue)
        }
        guard ready, let p = l.port?.rawValue else { return false }
        port = p
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1.0 / Double(fps), repeating: 1.0 / Double(fps))
        t.setEventHandler { [weak self] in self?.encodeNext(force: false, then: nil) }
        t.resume()
        timer = t
        return true
    }

    func stop() {
        queue.sync {
            timer?.cancel(); timer = nil
            listener?.cancel(); listener = nil
            for c in clients.values { c.conn.cancel() }
            clients.removeAll()
            if let encoder { VTCompressionSessionInvalidate(encoder) }
            encoder = nil
        }
    }

    /// The colour of the picture from the next frame on.
    func setColor(r: UInt8, g: UInt8, b: UInt8) { queue.async { self.color = (r, g, b) } }

    /// Stops or starts sending pictures to everyone playing, keeping the connections open.
    func setSending(_ on: Bool) { queue.async { self.sending = on } }

    /// Drops every connection at once, as a camera reboot or a pulled cable does.
    func dropEveryone() {
        queue.sync {
            for c in clients.values { c.conn.cancel() }
            clients.removeAll()
        }
    }

    /// What the camera was asked, in order: "OPTIONS", "DESCRIBE 401", "PLAY", "TEARDOWN", "CONNECT", ...
    var requests: [String] { queue.sync { log } }
    /// How many connections are open now.
    var connections: Int { queue.sync { clients.count } }
    /// How many connections are playing now.
    var playing: Int { queue.sync { clients.values.filter(\.playing).count } }

    // MARK: Connections (on `queue`)

    private final class Client {
        let conn: NWConnection
        var inbox = [UInt8]()
        var playing = false
        var seq: UInt16 = UInt16.random(in: 0...UInt16.max)
        init(_ c: NWConnection) { conn = c }
    }

    private func accept(_ c: NWConnection) {
        let client = Client(c)
        let key = ObjectIdentifier(client)
        clients[key] = client
        log.append("CONNECT")
        c.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.clients[key] = nil
            default: break
            }
        }
        c.start(queue: queue)
        receive(client, key)
    }

    private func receive(_ client: Client, _ key: ObjectIdentifier) {
        client.conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, done, error in
            guard let self, self.clients[key] != nil else { return }
            if let data { client.inbox.append(contentsOf: data); self.handleRequests(client, key) }
            if done || error != nil { client.conn.cancel(); self.clients[key] = nil; return }
            self.receive(client, key)
        }
    }

    private func handleRequests(_ client: Client, _ key: ObjectIdentifier) {
        let end: [UInt8] = [13, 10, 13, 10]
        while let r = client.inbox.indices.dropLast(3).first(where: { Array(client.inbox[$0..<($0 + 4)]) == end }) {
            let head = String(decoding: client.inbox[..<r], as: UTF8.self)
            client.inbox.removeFirst(r + 4)
            answer(head, client, key)
        }
    }

    private func answer(_ head: String, _ client: Client, _ key: ObjectIdentifier) {
        let lines = head.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ").map(String.init) ?? []
        guard first.count >= 2 else { return }
        let method = first[0], uri = first[1]
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let cseq = headers["cseq"] ?? "0"
        func reply(_ status: String, _ extra: String = "", body: String = "") {
            var m = "RTSP/1.0 \(status)\r\nCSeq: \(cseq)\r\n" + extra
            if !body.isEmpty { m += "Content-Length: \(body.utf8.count)\r\n" }
            m += "\r\n" + body
            client.conn.send(content: Data(m.utf8), completion: .idempotent)
        }
        if method != "OPTIONS", method != "TEARDOWN", let login, !authorized(headers["authorization"], method: method, uri: uri, login: login) {
            log.append("\(method) 401")
            reply("401 Unauthorized", "WWW-Authenticate: Digest realm=\"\(realm)\", nonce=\"\(nonce)\"" + (qop ? ", qop=\"auth,auth-int\", opaque=\"5ec0\"" : "") + "\r\n")
            return
        }
        log.append(method)
        let base = "rtsp://127.0.0.1:\(port)\(path)"
        switch method {
        case "OPTIONS":
            reply("200 OK", "Public: OPTIONS, DESCRIBE, SETUP, PLAY, TEARDOWN, GET_PARAMETER\r\n")
        case "DESCRIBE":
            guard uri.hasSuffix(path) else { reply("404 Not Found"); return }
            reply("200 OK", "Content-Base: \(base)/\r\nContent-Type: application/sdp\r\n", body: sdp())
        case "SETUP":
            reply("200 OK", "Session: 5EC0D1;timeout=60\r\nTransport: RTP/AVP/TCP;unicast;interleaved=0-1\r\n")
        case "PLAY":
            reply("200 OK", "Session: 5EC0D1\r\nRange: npt=0.000-\r\n")
            client.playing = true
            forceKeyframe = true
        case "TEARDOWN":
            reply("200 OK", "Session: 5EC0D1\r\n")
            client.playing = false
        default:
            reply("200 OK", "Session: 5EC0D1\r\n")
        }
    }

    private func authorized(_ header: String?, method: String, uri: String, login: RTSPLogin) -> Bool {
        guard let header, header.lowercased().hasPrefix("digest") else { return false }
        func field(_ name: String) -> String? {
            guard let r = header.range(of: "\(name)=\"") else { return nil }
            let rest = header[r.upperBound...]
            return rest.firstIndex(of: "\"").map { String(rest[..<$0]) }
        }
        func md5(_ s: String) -> String { Insecure.MD5.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }
        guard field("username") == login.user, field("nonce") == nonce, let u = field("uri"), let resp = field("response") else { return false }
        let ha1 = md5("\(login.user):\(realm):\(login.password)"), ha2 = md5("\(method):\(u)")
        guard qop else { return resp == md5("\(ha1):\(nonce):\(ha2)") }
        // qop=auth, nc and opaque come unquoted or quoted; the count must go up with each request.
        func bare(_ name: String) -> String? {
            guard let r = header.range(of: "\(name)=") else { return nil }
            return header[r.upperBound...].prefix { $0 != "," }.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        }
        guard bare("qop") == "auth", let nc = bare("nc"), let n = Int(nc, radix: 16), n > lastNC, let cnonce = field("cnonce"),
              field("opaque") == "5ec0" else { return false }
        lastNC = n
        return resp == md5("\(ha1):\(nonce):\(nc):\(cnonce):auth:\(ha2)")
    }

    private func sdp() -> String {
        var fmtp: String
        if codec == .h264 {
            let sets = parameterSets.map { Data($0).base64EncodedString() }.joined(separator: ",")
            fmtp = "a=rtpmap:96 H264/90000\r\na=fmtp:96 packetization-mode=1;sprop-parameter-sets=\(sets)\r\n"
        } else {
            func set(_ t: Int) -> String { parameterSets.first { Int(($0.first ?? 0) >> 1) & 0x3f == t }.map { Data($0).base64EncodedString() } ?? "" }
            fmtp = "a=rtpmap:96 H265/90000\r\na=fmtp:96 sprop-vps=\(set(32));sprop-sps=\(set(33));sprop-pps=\(set(34))\r\n"
        }
        return "v=0\r\no=- 1 1 IN IP4 127.0.0.1\r\ns=Pretend camera\r\nc=IN IP4 0.0.0.0\r\nt=0 0\r\na=control:*\r\n"
            + "m=video 0 RTP/AVP 96\r\na=control:trackID=0\r\n" + fmtp
            + "m=audio 0 RTP/AVP 97\r\na=control:trackID=1\r\na=rtpmap:97 PCMA/8000\r\n"
    }

    // MARK: Pictures (on `queue`)

    private var forceKeyframe = false

    private func makeEncoder() -> Bool {
        var s: VTCompressionSession?
        let type = codec == .h264 ? kCMVideoCodecType_H264 : kCMVideoCodecType_HEVC
        guard VTCompressionSessionCreate(allocator: kCFAllocatorDefault, width: Int32(width), height: Int32(height), codecType: type,
                                         encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                         outputCallback: nil, refcon: nil, compressionSessionOut: &s) == noErr, let s else { return false }
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: fps as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: fps as CFNumber)
        VTCompressionSessionPrepareToEncodeFrames(s)
        encoder = s
        return true
    }

    private func picture() -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let row = CVPixelBufferGetBytesPerRow(pb)
        // The colour, with a white bar moving across the top eighth, so every picture differs.
        let bar = Int(frameCount % Int64(max(1, fps))) * width / max(1, fps)
        for y in 0..<height {
            let p = base + y * row
            for x in 0..<width {
                let white = y < height / 8 && x >= bar && x < bar + width / 16
                p[x * 4] = white ? 255 : color.b
                p[x * 4 + 1] = white ? 255 : color.g
                p[x * 4 + 2] = white ? 255 : color.r
                p[x * 4 + 3] = 255
            }
        }
        return pb
    }

    private func encodeNext(force: Bool, then: (() -> Void)?) {
        guard let encoder, let pb = picture() else { then?(); return }
        let key = force || forceKeyframe
        forceKeyframe = false
        let n = frameCount
        frameCount += 1
        let pts = CMTime(value: n, timescale: CMTimeScale(fps))
        let props: CFDictionary? = key ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        VTCompressionSessionEncodeFrame(encoder, imageBuffer: pb, presentationTimeStamp: pts, duration: .invalid,
                                        frameProperties: props, infoFlagsOut: nil) { [weak self] status, _, sample in
            guard let self else { return }
            self.queue.async {
                if status == noErr, let sample { self.sent(sample, timestamp: UInt32(truncatingIfNeeded: n * Int64(90_000 / self.fps))) }
                then?()
            }
        }
    }

    private func sent(_ sample: CMSampleBuffer, timestamp: UInt32) {
        guard let fmt = CMSampleBufferGetFormatDescription(sample), let block = CMSampleBufferGetDataBuffer(sample) else { return }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let key = !((attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
        if key { parameterSets = sets(fmt) }
        var length = 0
        var pointer: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == noErr,
              let pointer else { return }
        // AVCC: each NAL unit with a 4-byte length in front.
        var nals: [[UInt8]] = key ? parameterSets : []
        let bytes = UnsafeRawPointer(pointer).assumingMemoryBound(to: UInt8.self)
        var i = 0
        while i + 4 <= length {
            let n = Int(bytes[i]) << 24 | Int(bytes[i + 1]) << 16 | Int(bytes[i + 2]) << 8 | Int(bytes[i + 3])
            i += 4
            guard n > 0, i + n <= length else { break }
            nals.append(Array(UnsafeBufferPointer(start: bytes + i, count: n)))
            i += n
        }
        guard sending else { return }
        for c in clients.values where c.playing { send(nals, timestamp: timestamp, to: c) }
    }

    private func sets(_ fmt: CMFormatDescription) -> [[UInt8]] {
        var out: [[UInt8]] = []
        var count = 0
        if codec == .h264 {
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                                                               parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
        } else {
            CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                                                               parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
        }
        for i in 0..<count {
            var p: UnsafePointer<UInt8>?
            var size = 0
            let ok = codec == .h264
                ? CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &size,
                                                                     parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                : CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fmt, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &size,
                                                                     parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            if ok == noErr, let p { out.append(Array(UnsafeBufferPointer(start: p, count: size))) }
        }
        // H.265: only the VPS, SPS and PPS (types 32 to 34).
        return codec == .h264 ? out : out.filter { (32...34).contains(Int(($0.first ?? 0) >> 1) & 0x3f) }
    }

    /// One picture as RTP packets: small NAL units whole, big ones in fragments, the marker on the last.
    private func send(_ nals: [[UInt8]], timestamp: UInt32, to c: Client) {
        let mtu = 1400
        var payloads: [[UInt8]] = []
        for nal in nals where !nal.isEmpty {
            if nal.count <= mtu { payloads.append(nal); continue }
            let header: [UInt8], body: ArraySlice<UInt8>, type: UInt8
            if codec == .h264 {
                header = [(nal[0] & 0xe0) | 28]; type = nal[0] & 0x1f; body = nal[1...]
            } else {
                header = [(nal[0] & 0x81) | (49 << 1), nal[1]]; type = (nal[0] >> 1) & 0x3f; body = nal[2...]
            }
            var at = body.startIndex
            while at < body.endIndex {
                let end = min(at + mtu, body.endIndex)
                var fu: UInt8 = type
                if at == body.startIndex { fu |= 0x80 }
                if end == body.endIndex { fu |= 0x40 }
                payloads.append(header + [fu] + body[at..<end])
                at = end
            }
        }
        var out = Data()
        for (i, p) in payloads.enumerated() {
            let marker: UInt8 = i == payloads.count - 1 ? 0x80 : 0
            c.seq &+= 1
            var rtp: [UInt8] = [0x80, marker | 96, UInt8(c.seq >> 8), UInt8(c.seq & 0xff)]
            rtp += [UInt8(timestamp >> 24), UInt8((timestamp >> 16) & 0xff), UInt8((timestamp >> 8) & 0xff), UInt8(timestamp & 0xff)]
            rtp += [0x5E, 0xC0, 0xD1, 0x00]
            rtp += p
            out.append(contentsOf: [0x24, 0, UInt8(rtp.count >> 8), UInt8(rtp.count & 0xff)])
            out.append(contentsOf: rtp)
        }
        c.conn.send(content: out, completion: .idempotent)
    }
}
#endif
