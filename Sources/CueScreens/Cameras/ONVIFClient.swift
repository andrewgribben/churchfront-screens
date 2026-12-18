// Copied from Churchfront Video (our own fork, /Volumes/External/Development/churchfront-video, branch
// onvif/all-together, Sources/CueATEM/ONVIF/ONVIFClient.swift), Apache-2.0 like this app. Written there from the public ONVIF
// specifications (onvif.org) and the church's cameras' own answers.
// Changed here: the login is a plain value (Screens keeps it), and every request first asks CameraAddressGuard.

import Foundation

/// A camera's ONVIF login, as Screens hands it to the link. Where it is kept is not this file's business.
struct ONVIFCredential: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let user: String
    let password: String
    /// Printing, logging or dumping a login shows the user name only.
    var description: String { "ONVIFCredential(user: \(user), password: hidden)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["user": user, "password": "hidden"]) }
}

// MARK: - What a camera tells us

struct ONVIFDeviceInfo: Equatable, Sendable {
    var manufacturer = "", model = "", firmware = "", serial = ""
}

struct ONVIFProfile: Equatable, Sendable {
    var token: String
    var name: String
    /// The PTZ configuration in this profile, if it has one. Only profiles with one can move the camera.
    var ptzConfiguration: String?
    var videoSource: String?
}

struct ONVIFPreset: Equatable, Sendable {
    var token: String
    var name: String
}

struct ONVIFNode: Equatable, Sendable {
    var token: String
    var maxPresets: Int
    var homeSupported: Bool
    var continuous: Bool
    var absolute: Bool
    var relative: Bool
}

struct ONVIFStatus: Equatable, Sendable {
    /// True while moving, false when idle, nil when the camera didn't say.
    var panTiltMoving: Bool?
    var zoomMoving: Bool?
    init(panTiltMoving: Bool?, zoomMoving: Bool?) { self.panTiltMoving = panTiltMoving; self.zoomMoving = zoomMoving }
}

enum ONVIFError: Error, Equatable, CustomStringConvertible {
    /// No login saved, or the camera turned it down.
    case notAuthorized
    case fault(ONVIFSOAP.Fault)
    case http(Int)
    case network(String)
    case badReply(String)
    case noService(String)
    /// A preset save would have written over a preset that's already on the camera.
    case presetTaken(String)
    /// A test copy turned down a camera that isn't on this Mac; nothing was sent.
    case notThisMac(String)

    var description: String {
        switch self {
        case .notAuthorized: return "The camera turned down the login. Check the ONVIF user name and password."
        case .fault(let f): return "The camera said: \(f)"
        case .http(let c): return "The camera answered HTTP \(c)."
        case .network(let m): return "Couldn't reach the camera: \(m)"
        case .badReply(let m): return "The camera's reply didn't make sense (\(m))."
        case .noService(let s): return "The camera has no ONVIF \(s) service."
        case .presetTaken(let t): return "Camera preset \(t) is already in use, so it wasn't written over."
        case .notThisMac(let h): return CameraAddressGuard.refusal(host: h)
        }
    }
}

// MARK: - Client

/// Talks ONVIF to one camera: finds its services, logs in with WS-Security (or HTTP Digest),
/// and sends the few PTZ, media and imaging requests Screens uses. It never changes the
/// camera's settings beyond moving it, focusing it and presets the caller asks for.
actor ONVIFClient {
    enum Service: String { case device, media, ptz, imaging }

    nonisolated let host: String
    nonisolated let port: UInt16
    private(set) var credential: ONVIFCredential?
    private let session: URLSession
    private let timeout: TimeInterval
    /// Service addresses the camera gave, always on `host` (see `rebase`).
    private(set) var services: [Service: URL] = [:]
    /// The camera's clock minus this Mac's, when its UTC clock is set wrong. WS-Security
    /// stamps are sent in real UTC first; this is tried once when the camera turns that down.
    private var cameraClockOffset: TimeInterval?
    private var useCameraClock = false

    /// `timeout` is how long a request may wait for the camera between pieces of its reply; `replyLimit` is how
    /// long a whole reply may take, so a device that keeps sending can't hold a request open.
    init(host: String, port: UInt16, credential: ONVIFCredential?, configuration: URLSessionConfiguration? = nil,
         timeout: TimeInterval = 3, replyLimit: TimeInterval = 10) {
        self.host = host
        self.port = port
        self.credential = credential
        self.timeout = timeout
        let cfg = configuration ?? .ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = replyLimit
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.httpMaximumConnectionsPerHost = 2
        session = URLSession(configuration: cfg, delegate: CameraSessionDelegate(host: host, credential: credential), delegateQueue: nil)
        services[.device] = URL(string: "http://\(Self.hostForURL(host)):\(port)/onvif/device_service")
    }

    deinit { session.invalidateAndCancel() }

    nonisolated static func hostForURL(_ h: String) -> String { h.contains(":") && !h.hasPrefix("[") ? "[\(h)]" : h }

    // MARK: Device

    /// Reads the camera's clock and service addresses (neither needs a login), then who made it
    /// (which does), proving the login works.
    @discardableResult
    func connect() async throws -> ONVIFDeviceInfo {
        try? await readClock()
        let caps = try await call(.device, "<tds:GetCapabilities><tds:Category>All</tds:Category></tds:GetCapabilities>", auth: false)
        for (name, svc) in [("Media", Service.media), ("PTZ", .ptz), ("Imaging", .imaging), ("Device", .device)] {
            if let x = caps.descendants(name).first?["XAddr"]?.value, let u = rebase(x) { services[svc] = u }
        }
        let info = try await call(.device, "<tds:GetDeviceInformation/>")
        return ONVIFDeviceInfo(manufacturer: info["Manufacturer"]?.value ?? "", model: info["Model"]?.value ?? "",
                               firmware: info["FirmwareVersion"]?.value ?? "", serial: info["SerialNumber"]?.value ?? "")
    }

    /// Keeps a service address's port and path but always on the camera's own address, so a
    /// reply can never send the login (or anything else) to another machine.
    nonisolated func rebase(_ xaddr: String) -> URL? {
        let first = xaddr.split(separator: " ").first.map(String.init) ?? xaddr
        guard var c = URLComponents(string: first), c.scheme == "http" || c.scheme == "https" else { return nil }
        c.host = host
        if c.port == nil { c.port = c.scheme == "https" ? 443 : 80 }
        c.query = nil
        c.fragment = nil
        return c.url
    }

    private func readClock() async throws {
        let r = try await call(.device, "<tds:GetSystemDateAndTime/>", auth: false)
        guard let utc = r.descendants("UTCDateTime").first,
              let y = Int(utc.path("Date", "Year")?.value ?? ""), let mo = Int(utc.path("Date", "Month")?.value ?? ""),
              let d = Int(utc.path("Date", "Day")?.value ?? ""), let h = Int(utc.path("Time", "Hour")?.value ?? ""),
              let mi = Int(utc.path("Time", "Minute")?.value ?? ""), let s = Int(utc.path("Time", "Second")?.value ?? "") else { return }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        guard let t = cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s)) else { return }
        let off = t.timeIntervalSinceNow
        cameraClockOffset = abs(off) > 5 ? off : nil
    }

    // MARK: Media

    func profiles() async throws -> [ONVIFProfile] {
        let r = try await call(.media, "<trt:GetProfiles/>")
        return r.all("Profiles").prefix(32).compactMap { p in
            guard let token = p.attributes["token"], !token.isEmpty else { return nil }
            return ONVIFProfile(token: token, name: p["Name"]?.value ?? token,
                                ptzConfiguration: p["PTZConfiguration"]?.attributes["token"],
                                videoSource: p["VideoSourceConfiguration"]?["SourceToken"]?.value)
        }
    }

    // MARK: PTZ

    func nodes() async throws -> [ONVIFNode] {
        let r = try await call(.ptz, "<tptz:GetNodes/>")
        return r.all("PTZNode").prefix(8).map { n in
            let spaces = n["SupportedPTZSpaces"]
            return ONVIFNode(token: n.attributes["token"] ?? "",
                             maxPresets: Int(n["MaximumNumberOfPresets"]?.value ?? "") ?? 0,
                             homeSupported: n["HomeSupported"]?.value == "true",
                             continuous: spaces?["ContinuousPanTiltVelocitySpace"] != nil,
                             absolute: spaces?["AbsolutePanTiltPositionSpace"] != nil,
                             relative: spaces?["RelativePanTiltTranslationSpace"] != nil)
        }
    }

    func presets(profile: String) async throws -> [ONVIFPreset] {
        let r = try await call(.ptz, "<tptz:GetPresets><tptz:ProfileToken>\(ONVIFSOAP.escape(profile))</tptz:ProfileToken></tptz:GetPresets>")
        return r.all("Preset").prefix(1024).compactMap { p in
            guard let token = p.attributes["token"], !token.isEmpty, token.count <= 64 else { return nil }
            return ONVIFPreset(token: token, name: String((p["Name"]?.value ?? token).prefix(64)))
        }
    }

    /// Whether the camera is moving. Some cameras (the Tenveo PTZCamera, for one) send an empty
    /// GetStatusResponse before the real one, so the last status in the reply is used.
    func status(profile: String) async throws -> ONVIFStatus {
        let body = try await callBody(.ptz, "<tptz:GetStatus><tptz:ProfileToken>\(ONVIFSOAP.escape(profile))</tptz:ProfileToken></tptz:GetStatus>")
        guard let s = body.descendants("PTZStatus").last else { throw ONVIFError.badReply("no PTZStatus") }
        func moving(_ e: ONVIFElement?) -> Bool? { e.map { $0.value.uppercased() == "MOVING" } }
        return ONVIFStatus(panTiltMoving: moving(s.path("MoveStatus", "PanTilt")), zoomMoving: moving(s.path("MoveStatus", "Zoom")))
    }

    /// Moves at a speed, each from -1 to 1, until `Stop` or until `timeout` runs out (a dead
    /// man's switch: a camera that stops hearing from us stops by itself).
    func continuousMove(profile: String, pan: Double, tilt: Double, zoom: Double, timeout: TimeInterval = 2) async throws {
        _ = try await call(.ptz, Self.continuousMoveBody(profile: profile, pan: pan, tilt: tilt, zoom: zoom, timeout: timeout))
    }

    /// The ContinuousMove request. Pan and tilt go with the zoom whenever either is moving, so a camera never takes
    /// a left-out pan axis as "keep going". A zoom on its own goes without them: the church's Tenveo cameras do
    /// nothing with a zoom that comes with a PanTilt of 0, 0 (they take the request as a pan and tilt stop), so
    /// the zoom buttons, keys and Claude's camera_move zoom never moved them.
    static func continuousMoveBody(profile: String, pan: Double, tilt: Double, zoom: Double, timeout: TimeInterval) -> String {
        func clean(_ x: Double) -> Double { min(1, max(-1, x.isFinite ? x : 0)) }
        func v(_ x: Double) -> String { String(format: "%.3f", clean(x)) }
        let zoomOnly = v(pan) == v(0) && v(tilt) == v(0) && v(zoom) != v(0)
        let velocity = (zoomOnly ? "" : "<tt:PanTilt x=\"\(v(pan))\" y=\"\(v(tilt))\"/>") + "<tt:Zoom x=\"\(v(zoom))\"/>"
        let t = String(format: "PT%.1fS", max(0.5, min(30, timeout)))
        return "<tptz:ContinuousMove><tptz:ProfileToken>\(ONVIFSOAP.escape(profile))</tptz:ProfileToken>"
            + "<tptz:Velocity>\(velocity)</tptz:Velocity><tptz:Timeout>\(t)</tptz:Timeout></tptz:ContinuousMove>"
    }

    /// Stops pan, tilt and zoom. Two requests: a Stop of both, then a Stop of the zoom alone, because the
    /// church's Tenveo cameras take a Stop of both as a pan and tilt stop and let a zoom run on to the end of its
    /// range (their move timeout doesn't end a zoom either); a Stop of the zoom alone stops it. Both are sent even
    /// when the first fails, and it throws if either did.
    func stop(profile: String) async throws {
        var failure: Error?
        do { try await stop(profile: profile, panTilt: true, zoom: true) } catch { failure = error }
        do { try await stop(profile: profile, panTilt: false, zoom: true) } catch { failure = failure ?? error }
        if let failure { throw failure }
    }

    func stop(profile: String, panTilt: Bool, zoom: Bool) async throws {
        _ = try await call(.ptz, Self.stopBody(profile: profile, panTilt: panTilt, zoom: zoom))
    }

    static func stopBody(profile: String, panTilt: Bool, zoom: Bool) -> String {
        "<tptz:Stop><tptz:ProfileToken>\(ONVIFSOAP.escape(profile))</tptz:ProfileToken>"
            + "<tptz:PanTilt>\(panTilt)</tptz:PanTilt><tptz:Zoom>\(zoom)</tptz:Zoom></tptz:Stop>"
    }

    func gotoPreset(profile: String, token: String) async throws {
        _ = try await call(.ptz, "<tptz:GotoPreset><tptz:ProfileToken>\(ONVIFSOAP.escape(profile))</tptz:ProfileToken>"
            + "<tptz:PresetToken>\(ONVIFSOAP.escape(token))</tptz:PresetToken></tptz:GotoPreset>")
    }

    func gotoHome(profile: String) async throws {
        _ = try await call(.ptz, "<tptz:GotoHomePosition><tptz:ProfileToken>\(ONVIFSOAP.escape(profile))</tptz:ProfileToken></tptz:GotoHomePosition>")
    }

    /// Saves where the camera is as preset `token`. Refuses (`presetTaken`) if the camera
    /// already has a preset with that token, unless `replacing` is set: presets other people
    /// made are never written over by accident.
    @discardableResult
    func setPreset(profile: String, token: String, name: String, replacing: Bool = false) async throws -> String {
        if !replacing, try await presets(profile: profile).contains(where: { $0.token == token }) {
            throw ONVIFError.presetTaken(token)
        }
        let r = try await call(.ptz, "<tptz:SetPreset><tptz:ProfileToken>\(ONVIFSOAP.escape(profile))</tptz:ProfileToken>"
            + "<tptz:PresetName>\(ONVIFSOAP.escape(name))</tptz:PresetName><tptz:PresetToken>\(ONVIFSOAP.escape(token))</tptz:PresetToken></tptz:SetPreset>")
        return r["PresetToken"]?.value ?? token
    }

    func removePreset(profile: String, token: String) async throws {
        _ = try await call(.ptz, "<tptz:RemovePreset><tptz:ProfileToken>\(ONVIFSOAP.escape(profile))</tptz:ProfileToken>"
            + "<tptz:PresetToken>\(ONVIFSOAP.escape(token))</tptz:PresetToken></tptz:RemovePreset>")
    }

    // MARK: Imaging (focus)

    /// Pulls focus at a speed (negative is near). Cameras give their own range; the Tenveo's is -7…7.
    func focusMove(videoSource: String, speed: Double) async throws {
        _ = try await call(.imaging, "<timg:Move><timg:VideoSourceToken>\(ONVIFSOAP.escape(videoSource))</timg:VideoSourceToken>"
            + "<timg:Focus><tt:Continuous><tt:Speed>\(String(format: "%.2f", speed))</tt:Speed></tt:Continuous></timg:Focus></timg:Move>")
    }

    func focusStop(videoSource: String) async throws {
        _ = try await call(.imaging, "<timg:Stop><timg:VideoSourceToken>\(ONVIFSOAP.escape(videoSource))</timg:VideoSourceToken></timg:Stop>")
    }

    /// Whether autofocus is on, if the camera says.
    func autoFocusIsOn(videoSource: String) async throws -> Bool? {
        let r = try await call(.imaging, "<timg:GetImagingSettings><timg:VideoSourceToken>\(ONVIFSOAP.escape(videoSource))</timg:VideoSourceToken></timg:GetImagingSettings>")
        return r.descendants("AutoFocusMode").first.map { $0.value.uppercased() == "AUTO" }
    }

    /// Turns autofocus on or off. Not kept over a restart of the camera (ForcePersistence false).
    func setAutoFocus(videoSource: String, on: Bool) async throws {
        _ = try await call(.imaging, "<timg:SetImagingSettings><timg:VideoSourceToken>\(ONVIFSOAP.escape(videoSource))</timg:VideoSourceToken>"
            + "<timg:ImagingSettings><tt:Focus><tt:AutoFocusMode>\(on ? "AUTO" : "MANUAL")</tt:AutoFocusMode></tt:Focus></timg:ImagingSettings>"
            + "<timg:ForcePersistence>false</timg:ForcePersistence></timg:SetImagingSettings>")
    }

    // MARK: Sending

    /// Sends one request and gives back the first element in the reply's body.
    @discardableResult
    func call(_ service: Service, _ body: String, auth: Bool = true) async throws -> ONVIFElement {
        let b = try await callBody(service, body, auth: auth)
        guard let first = b.children.first else { throw ONVIFError.badReply("empty body") }
        return first
    }

    /// Sends one request and gives back the reply's whole body. A login the camera turns down
    /// is tried once more with the camera's own clock, for cameras whose UTC clock is wrong.
    func callBody(_ service: Service, _ body: String, auth: Bool = true) async throws -> ONVIFElement {
        guard let url = services[service] ?? (service == .device ? nil : services[.device]) else { throw ONVIFError.noService(service.rawValue) }
        do {
            return try await send(url, body, auth: auth)
        } catch ONVIFError.notAuthorized where auth && !useCameraClock && cameraClockOffset != nil {
            useCameraClock = true
            do { return try await send(url, body, auth: auth) } catch { useCameraClock = false; throw error }
        }
    }

    private func send(_ url: URL, _ body: String, auth: Bool) async throws -> ONVIFElement {
        // Every request asks, so nothing reaches a real camera from a test copy, whatever the caller does.
        guard CameraAddressGuard.allows(host: url.host ?? host) else { throw ONVIFError.notThisMac(host) }
        var security: String?
        if auth {
            guard let c = credential else { throw ONVIFError.notAuthorized }
            let now = Date().addingTimeInterval(useCameraClock ? (cameraClockOffset ?? 0) : 0)
            security = ONVIFSOAP.usernameToken(user: c.user, password: c.password, created: now)
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/soap+xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(ONVIFSOAP.envelope(body: body, security: security).utf8)

        // The reply is read as it arrives and given up as soon as it is bigger than any ONVIF reply, so a broken or
        // hostile device can't fill this Mac's memory.
        var data = Data()
        let response: URLResponse
        do {
            let (bytes, r) = try await session.bytes(for: req)
            response = r
            if r.expectedContentLength > Int64(ONVIFXML.maxBytes) { bytes.task.cancel(); throw ONVIFError.badReply("too big") }
            for try await b in bytes {
                data.append(b)
                if data.count > ONVIFXML.maxBytes { bytes.task.cancel(); throw ONVIFError.badReply("too big") }
            }
        } catch let e as ONVIFError {
            throw e
        } catch {
            throw ONVIFError.network((error as? URLError)?.localizedDescription ?? "\(error)")
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Some cameras answer HTTP 400 or 500 with a SOAP fault, others with nothing at all.
        let root = data.isEmpty ? nil : try? ONVIFXML.parse(data)
        if let root, let b = ONVIFSOAP.body(root) {
            if let f = ONVIFSOAP.fault(b) { throw f.notAuthorized || code == 401 ? ONVIFError.notAuthorized : ONVIFError.fault(f) }
            if (200..<300).contains(code) { return b }
        }
        if code == 401 || code == 403 { throw ONVIFError.notAuthorized }
        if !(200..<300).contains(code) { throw ONVIFError.http(code) }
        throw ONVIFError.badReply(root == nil ? "not XML" : "not a SOAP envelope")
    }
}

/// The session's rules for every request to a camera:
/// - Redirects are never followed. A redirect would re-send the request (and its login header) to an address the
///   camera chose, past `rebase` and past `CameraAddressGuard`.
/// - An HTTP login challenge is answered with Digest only, and only from the camera's own address. Basic would
///   send the password in the clear over HTTP, so it's turned down (the camera then offers Digest, or WS-Security
///   does).
final class CameraSessionDelegate: NSObject, URLSessionTaskDelegate {
    let host: String
    let credential: URLCredential?
    init(host: String, credential c: ONVIFCredential?) {
        self.host = NetAccess.normal(host)
        credential = c.map { URLCredential(user: $0.user, password: $0.password, persistence: .forSession) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodHTTPDigest:
            if let credential, NetAccess.normal(space.host) == host, challenge.previousFailureCount == 0 {
                completionHandler(.useCredential, credential)
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)   // no login, another host, or a wrong login: stop
            }
        case NSURLAuthenticationMethodHTTPBasic:
            completionHandler(.rejectProtectionSpace, nil)
        default:
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
