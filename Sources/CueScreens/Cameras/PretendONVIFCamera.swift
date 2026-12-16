// Adapted from the FakeONVIF pretend camera in Churchfront Video (our own fork,
// /Volumes/External/Development/churchfront-video, branch onvif/all-together, Tests/CueATEMTests/ONVIFClientTests.swift),
// Apache-2.0 like this app. Changed here: it keeps its presets and focus mode as a camera would, checks the login's
// password digest, and can play the church cameras' quirks (forgetting a new preset, going silent).
#if DEBUG
import Foundation
import CryptoKit

/// A pretend ONVIF camera that lives inside the app, for the self-tests: links reach it through
/// `PretendONVIFCamera.configuration()` and nothing goes on the network. It answers with replies recorded from the
/// church's Tenveo cameras, keeps a preset list, and records every request so a test can count what was sent.
final class PretendONVIFCamera: URLProtocol {
    struct Request { let operation: String; let host: String; let body: String }

    static let lock = NSLock()
    /// The login it accepts.
    nonisolated(unsafe) static var login = ONVIFCredential(user: "operator", password: "pretend&<pw>")
    /// Its presets in the order it lists them: token and name.
    nonisolated(unsafe) static var presets: [(token: String, name: String)] = []
    nonisolated(unsafe) static var autoFocus = true
    /// Accepts a preset in a slot it didn't have, then doesn't list it (the Tenveo does this for some slots).
    nonisolated(unsafe) static var forgetsNewPresets = false
    /// Unplugged: every request fails.
    nonisolated(unsafe) static var silent = false
    /// Answers Stop with an error.
    nonisolated(unsafe) static var failsStop = false
    nonisolated(unsafe) static var requests: [Request] = []

    /// A fresh camera with the presets the church's Camera 2 had when measured (1 to 8 and 33).
    static func reset(presetTokens: [String] = ["2", "1", "4", "5", "3", "6", "8", "7", "33"]) {
        lock.lock(); defer { lock.unlock() }
        login = ONVIFCredential(user: "operator", password: "pretend&<pw>")
        presets = presetTokens.map { ($0, $0) }
        autoFocus = true; forgetsNewPresets = false; silent = false; failsStop = false
        requests = []
    }

    static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [PretendONVIFCamera.self]
        return c
    }

    /// The bodies of the requests for one operation ("ContinuousMove", "Stop", "SetPreset" ...).
    static func sent(_ operation: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return requests.filter { $0.operation == operation }.map(\.body)
    }

    static var requestCount: Int { lock.lock(); defer { lock.unlock() }; return requests.count }
    static var presetTokens: [String] { lock.lock(); defer { lock.unlock() }; return presets.map(\.token) }

    static func with<T>(_ change: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return change() }

    // MARK: URLProtocol

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let s = request.httpBodyStream {
            s.open()
            var buf = [UInt8](repeating: 0, count: 4096)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; body.append(buf, count: n) }
            s.close()
        }
        let text = String(decoding: body, as: UTF8.self)
        let op = Self.first(#"<s:Body><[a-z]+:([A-Za-z]+)"#, in: text) ?? ""
        Self.lock.lock()
        Self.requests.append(Request(operation: op, host: request.url?.host ?? "", body: text))
        let silent = Self.silent
        let reply = silent ? (0, "") : Self.answer(op, text)
        Self.lock.unlock()
        if silent {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let resp = HTTPURLResponse(url: request.url!, statusCode: reply.0, httpVersion: "HTTP/1.1",
                                   headerFields: ["Content-Type": "application/soap+xml; charset=utf-8"])!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    // MARK: Answers (called with the lock held)

    private static let open = ["GetSystemDateAndTime", "GetCapabilities"]

    private static func answer(_ op: String, _ text: String) -> (Int, String) {
        if !open.contains(op), !loginIsGood(text) { return (401, ONVIFFixtures.notAuthorized) }
        func ok(_ x: String) -> (Int, String) { (200, envelope(x)) }
        switch op {
        case "GetSystemDateAndTime": return (200, clock(Date()))
        case "GetCapabilities": return (200, ONVIFFixtures.capabilities)
        case "GetDeviceInformation": return (200, ONVIFFixtures.deviceInfo)
        case "GetProfiles": return (200, ONVIFFixtures.profiles)
        case "GetNodes": return (200, ONVIFFixtures.nodes)
        case "GetStatus": return (200, ONVIFFixtures.status)
        case "GetPresets":
            let list = presets.map { "<tptz:Preset token=\"\(ONVIFSOAP.escape($0.token))\"><tt:Name>\(ONVIFSOAP.escape($0.name))</tt:Name></tptz:Preset>" }
            return ok("<tptz:GetPresetsResponse>\(list.joined())</tptz:GetPresetsResponse>")
        case "SetPreset":
            let token = first("<tptz:PresetToken>([^<]*)</tptz:PresetToken>", in: text) ?? String((0...).first { n in !presets.contains { $0.token == "\(n)" } }!)
            let name = first("<tptz:PresetName>([^<]*)</tptz:PresetName>", in: text) ?? token
            if let i = presets.firstIndex(where: { $0.token == token }) { presets[i].name = name }
            else if !forgetsNewPresets { presets.append((token, name)) }
            return ok("<tptz:SetPresetResponse><tptz:PresetToken>\(ONVIFSOAP.escape(token))</tptz:PresetToken></tptz:SetPresetResponse>")
        case "RemovePreset":
            let token = first("<tptz:PresetToken>([^<]*)</tptz:PresetToken>", in: text) ?? ""
            presets.removeAll { $0.token == token }
            return ok("<tptz:RemovePresetResponse/>")
        case "GotoPreset":
            let token = first("<tptz:PresetToken>([^<]*)</tptz:PresetToken>", in: text) ?? ""
            guard presets.contains(where: { $0.token == token }) else { return (500, fault("ter:NoToken", "No such preset")) }
            return ok("<tptz:GotoPresetResponse/>")
        case "GotoHomePosition": return ok("<tptz:GotoHomePositionResponse/>")
        case "ContinuousMove": return ok("<tptz:ContinuousMoveResponse/>")
        case "Stop":
            if failsStop { return (500, "") }
            return ok(text.contains("<timg:Stop>") ? "<timg:StopResponse/>" : "<tptz:StopResponse/>")
        case "Move": return ok("<timg:MoveResponse/>")
        case "GetImagingSettings":
            return ok("<timg:GetImagingSettingsResponse><timg:ImagingSettings><tt:Focus><tt:AutoFocusMode>\(autoFocus ? "AUTO" : "MANUAL")</tt:AutoFocusMode></tt:Focus></timg:ImagingSettings></timg:GetImagingSettingsResponse>")
        case "SetImagingSettings":
            if let m = first("<tt:AutoFocusMode>([A-Z]+)</tt:AutoFocusMode>", in: text) { autoFocus = m == "AUTO" }
            return ok("<timg:SetImagingSettingsResponse/>")
        default: return (500, fault("ter:ActionNotSupported", "Not supported"))
        }
    }

    /// Checks the WS-Security digest against `login`, as a camera would.
    private static func loginIsGood(_ text: String) -> Bool {
        guard let user = first("<wsse:Username>([^<]*)</wsse:Username>", in: text),
              let digest = first("#PasswordDigest\">([^<]*)</wsse:Password>", in: text),
              let nonce = first("#Base64Binary\">([^<]*)</wsse:Nonce>", in: text).flatMap({ Data(base64Encoded: $0) }),
              let created = first("<wsu:Created>([^<]*)</wsu:Created>", in: text) else { return false }
        return user == ONVIFSOAP.escape(login.user)
            && digest == ONVIFSOAP.passwordDigest(nonce: nonce, created: created, password: login.password)
    }

    private static func first(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    static func envelope(_ body: String) -> String {
        #"<?xml version="1.0" encoding="UTF-8"?><s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:tptz="http://www.onvif.org/ver20/ptz/wsdl" xmlns:timg="http://www.onvif.org/ver20/imaging/wsdl" xmlns:tds="http://www.onvif.org/ver10/device/wsdl" xmlns:tt="http://www.onvif.org/ver10/schema"><s:Body>"# + body + "</s:Body></s:Envelope>"
    }

    private static func fault(_ subcode: String, _ reason: String) -> String {
        envelope("<s:Fault><s:Code><s:Value>s:Sender</s:Value><s:Subcode><s:Value>\(subcode)</s:Value></s:Subcode></s:Code><s:Reason><s:Text xml:lang=\"en\">\(reason)</s:Text></s:Reason></s:Fault>")
    }

    private static func clock(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        return envelope("<tds:GetSystemDateAndTimeResponse><tds:SystemDateAndTime><tt:DateTimeType>NTP</tt:DateTimeType><tt:UTCDateTime>"
            + "<tt:Time><tt:Hour>\(c.hour!)</tt:Hour><tt:Minute>\(c.minute!)</tt:Minute><tt:Second>\(c.second!)</tt:Second></tt:Time>"
            + "<tt:Date><tt:Year>\(c.year!)</tt:Year><tt:Month>\(c.month!)</tt:Month><tt:Day>\(c.day!)</tt:Day></tt:Date>"
            + "</tt:UTCDateTime></tds:SystemDateAndTime></tds:GetSystemDateAndTimeResponse>")
    }
}
#endif
