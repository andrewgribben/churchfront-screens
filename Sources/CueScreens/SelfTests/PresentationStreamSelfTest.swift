// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import Network

/// The Presentation API's status stream (POST /v1/status/updates) and the reads a controller such as Bitfocus
/// Companion makes at connect, part of the bugfix suite.
extension BugfixSelfTest {
    /// What Companion's ProPresenter API module asks the stream for.
    static let companionEndpoints = [
        "status/slide", "timers", "timers/current", "presentation/slide_index", "announcement/slide_index",
        "playlist/active", "playlist/focused", "presentation/focused", "presentation/active", "look/current",
        "looks", "macros", "props", "stage/layout_map", "stage/layouts", "stage/message", "messages",
        "status/audience_screens", "status/stage_screens", "status/layers", "timer/video_countdown",
        "transport/presentation/current", "transport/announcement/current", "transport/audio/current",
        "transport/audio/time", "timer/system_time", "capture/status",
    ]

    @MainActor static func presentationStream(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        let keepShow = store.show
        live.perform(.clearAll, source: "test")
        live.perform(.hideStageMessage, source: "test")

        let song = Presentation(name: "Stream Test Song", kind: .song, groups: [SlideGroup(name: "Verse", color: .white, slides: [.text("one"), .text("two")])])
        store.update(song)
        let timer = TimerDef(name: "Stream Countdown", kind: .countdown, duration: 65)
        let prop = Prop(name: "Stream Prop")
        let message = MessageDef(name: "Stream Message", template: "{Name} to the front desk")
        store.editShow { s in s.timers.append(timer); s.props.append(prop); s.messages.append(message) }

        func get(_ path: String, method: String = "GET", body: String = "") -> HTTPResponse {
            PresentationAPI.serve(HTTPRequest(method: method, path: path, query: [:], headers: [:], body: Data(body.utf8)))
        }
        func json(_ r: HTTPResponse) -> Any? { try? JSONSerialization.jsonObject(with: r.body, options: [.fragmentsAllowed]) }

        // Every endpoint Companion streams has a value, and its GET answers 200 with the same JSON.
        let missing = companionEndpoints.filter { PresentationAPI.statusValue($0) == nil }
        check("stream.allCompanionEndpoints", missing.isEmpty)
        check("stream.getsMatch", companionEndpoints.allSatisfy { e in
            let r = get("/v1/\(e)")
            return r.status == 200 && (e == "timer/system_time" || r.body == PresentationStatusStream.encode(PresentationAPI.statusValue(e)))
        })
        // Reads Companion makes once it connects: all answer, so it shows no warning.
        check("stream.connectReads", ["/v1/clear/groups", "/v1/groups", "/v1/video_inputs", "/v1/messages", "/v1/timers", "/version"].allSatisfy { get($0).status == 200 })
        check("stream.unknownIsNil", PresentationAPI.statusValue("no/such/thing") == nil)

        // Shapes the module reads.
        check("stream.systemTime", (PresentationAPI.statusValue("timer/system_time") as? Int).map { abs($0 - Int(Date().timeIntervalSince1970)) < 5 } == true)
        check("stream.bareValues", String(decoding: get("/v1/stage/message").body, as: UTF8.self) == "\"\""
              && String(decoding: get("/v1/status/audience_screens").body, as: UTF8.self).hasPrefix("true") == live.showScreens)
        let layers = json(get("/v1/status/layers")) as? [String: Bool]
        check("stream.layers", Set(layers?.keys.map { $0 } ?? []) == ["video_input", "media", "slide", "announcements", "props", "messages", "audio"])
        check("stream.nothingLive", (json(get("/v1/presentation/slide_index")) as? [String: Any])?["presentation_index"] is NSNull)
        check("stream.timerClock", PresentationAPI.clock(65) == "00:01:05" && PresentationAPI.clock(-12) == "-00:00:12" && PresentationAPI.clock(3725) == "01:02:05")
        let current = (json(get("/v1/timers/current")) as? [[String: Any]])?.first { (($0["id"] as? [String: Any])?["uuid"] as? String) == timer.id.uuidString }
        check("stream.timersCurrent", current?["time"] as? String == "00:01:05" && current?["state"] as? String == "stopped")

        _ = get("/v1/presentation/\(song.id.uuidString)/1/trigger")
        let index = (json(get("/v1/presentation/slide_index")) as? [String: Any])?["presentation_index"] as? [String: Any]
        check("stream.slideIndex", index?["index"] as? Int == 1 && (index?["presentation_id"] as? [String: Any])?["uuid"] as? String == song.id.uuidString)
        let active = (json(get("/v1/presentation/active")) as? [String: Any])?["presentation"] as? [String: Any]
        let slides = ((active?["groups"] as? [[String: Any]])?.first?["slides"] as? [[String: Any]]) ?? []
        check("stream.activeHasSlideIDs", slides.count == 2 && slides.allSatisfy { ($0["uuid"] as? String)?.isEmpty == false })
        check("stream.focusedIsIdent", (json(get("/v1/presentation/focused")) as? [String: Any])?["uuid"] as? String == song.id.uuidString)
        check("stream.activeNext", get("/v1/presentation/active/next/trigger").status == 204 && live.slide?.index == 1
              && get("/v1/presentation/active/previous/trigger").status == 204 && live.slide?.index == 0)

        // Actions Companion's buttons send.
        check("stream.propTrigger", get("/v1/prop/\(prop.id.uuidString)/trigger").status == 204 && live.props.contains(prop.id)
              && get("/v1/prop/\(prop.id.uuidString)/trigger").status == 204 && live.props.contains(prop.id))
        check("stream.propClear", get("/v1/prop/\(prop.id.uuidString)/clear").status == 204 && !live.props.contains(prop.id))
        check("stream.messageTrigger", get("/v1/message/\(message.id.uuidString)/trigger", method: "POST",
                                           body: #"[{"name":"Name","text":{"text":"Sam"}}]"#).status == 204
              && live.message?.text == "Sam to the front desk")
        check("stream.messageClear", get("/v1/message/\(message.id.uuidString)/clear").status == 204 && live.message == nil)
        check("stream.stageMessage", get("/v1/stage/message", method: "PUT", body: #""Wrap up""#).status == 204 && live.stageMessage == "Wrap up"
              && json(get("/v1/stage/message")) as? String == "Wrap up")
        check("stream.stageMessageHide", get("/v1/stage/message", method: "DELETE").status == 204 && live.stageMessage == nil)
        check("stream.timerStart", get("/v1/timer/\(timer.id.uuidString)/start").status == 204 && live.timers[timer.id]?.running == true)
        check("stream.timerStop", get("/v1/timer/Stream Countdown/stop").status == 204 && live.timers[timer.id]?.running == false)
        check("stream.unsupported404", get("/v1/find_my_mouse").status == 404 && get("/v1/capture/settings").status == 404)

        // The stream itself: framing, everything asked for at once, then only changes.
        check("stream.parseEndpoints", PresentationAPI.streamEndpoints(Data(#"["status/slide","timers","timers"]"#.utf8)) == ["status/slide", "timers"]
              && PresentationAPI.streamEndpoints(Data(#"{"a":1}"#.utf8)) == nil && PresentationAPI.streamEndpoints(Data("[1]".utf8)) == nil)
        let chunk = PresentationStatusStream.chunk(url: "stage/message", data: Data(#""Hi""#.utf8))
        let parsed = parseChunks(chunk)
        check("stream.chunkFraming", parsed.count == 1 && parsed.first?["url"] as? String == "stage/message" && parsed.first?["data"] as? String == "Hi")

        let hub = PresentationStatusStream.shared
        let box = Received()
        let id = ObjectIdentifier(box)
        hub.add(id, endpoints: companionEndpoints + ["not/an/endpoint"], send: { d in box.append(d) }, close: {})
        try? await Task.sleep(nanoseconds: 100_000_000)
        let first = parseChunks(box.take())
        check("stream.initialValues", Set(first.compactMap { $0["url"] as? String }) == Set(companionEndpoints))
        hub.tick()
        let quiet = parseChunks(box.take()).compactMap { $0["url"] as? String }.filter { $0 != "timer/system_time" }
        check("stream.onlyChanges", quiet.isEmpty)
        live.perform(.stageMessage("Two minutes"), source: "test")
        hub.tick()
        let change = parseChunks(box.take())
        check("stream.sendsChange", change.contains { $0["url"] as? String == "stage/message" && $0["data"] as? String == "Two minutes" }
              && !change.contains { $0["url"] as? String == "macros" })
        hub.remove(id)
        check("stream.removed", hub.count == 0)
        live.perform(.hideStageMessage, source: "test")

        await streamOverSocket(check)

        live.perform(.clearAll, source: "test")
        live.perform(.hideStageMessage, source: "test")
        store.delete(song.id)
        store.editShow { s in s.timers = keepShow.timers; s.props = keepShow.props; s.messages = keepShow.messages }
    }

    /// A real connection: the stream stays open past the usual one-request close and sends chunked updates,
    /// and the server forgets it as soon as the client goes.
    @MainActor private static func streamOverSocket(_ check: (String, Bool) -> Void) async {
        let server = HTTPServer(name: "Stream Test")
        server.compatAPI = true
        let port = 50_900 + Int.random(in: 0..<90)
        server.start(port: port, udp: false)
        defer { server.stop() }
        try? await Task.sleep(nanoseconds: 300_000_000)

        let got = Received()
        let c = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp)
        let q = DispatchQueue(label: "stream-test")
        c.start(queue: q)
        let body = #"["stage/message","timer/system_time","not/real"]"#
        let req = "POST /v1/status/updates HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        c.send(content: Data(req.utf8), completion: .contentProcessed { _ in })
        @Sendable func read() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { d, _, done, err in
                if let d { got.append(d) }
                if !done && err == nil { read() }
            }
        }
        read()
        try? await Task.sleep(nanoseconds: 800_000_000)
        Live.shared.perform(.stageMessage("Socket test"), source: "test")
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let text = String(decoding: got.peek(), as: UTF8.self)
        check("stream.socketChunked", text.hasPrefix("HTTP/1.1 200") && text.lowercased().contains("transfer-encoding: chunked") && !text.lowercased().contains("connection: close"))
        let bodyStart = got.peek().range(of: Data("\r\n\r\n".utf8)).map { got.peek()[$0.upperBound...] } ?? Data()
        let updates = parseChunks(Data(bodyStart))
        check("stream.socketUpdates", updates.contains { $0["url"] as? String == "stage/message" && $0["data"] as? String == "" }
              && updates.contains { $0["url"] as? String == "stage/message" && $0["data"] as? String == "Socket test" }
              && updates.filter { $0["url"] as? String == "timer/system_time" }.count >= 1
              && !updates.contains { $0["url"] as? String == "not/real" })
        check("stream.socketOpen", server.streamCount == 1 && PresentationStatusStream.shared.count == 1)
        c.cancel()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        check("stream.socketCleanedUp", server.streamCount == 0 && PresentationStatusStream.shared.count == 0)

        // A body that isn't a list of endpoints gets an error, not a stream.
        let bad = Received()
        let c2 = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp)
        c2.start(queue: q)
        let badReq = "POST /v1/status/updates HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: 2\r\n\r\n{}"
        c2.send(content: Data(badReq.utf8), completion: .contentProcessed { _ in })
        c2.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { d, _, _, _ in if let d { bad.append(d) } }
        try? await Task.sleep(nanoseconds: 600_000_000)
        check("stream.badBody400", String(decoding: bad.peek(), as: UTF8.self).hasPrefix("HTTP/1.1 400"))
        c2.cancel()
        Live.shared.perform(.hideStageMessage, source: "test")
    }

    /// Decodes a chunked body the way the client does: undo the HTTP chunks, split on the blank line, parse each.
    static func parseChunks(_ data: Data) -> [[String: Any]] {
        var body = Data(), rest = data[...]
        let crlf = Data("\r\n".utf8)
        while let r = rest.range(of: crlf), let size = Int(String(decoding: rest[rest.startIndex..<r.lowerBound], as: UTF8.self), radix: 16) {
            let start = r.upperBound
            guard size > 0, rest.endIndex - start >= size else { break }
            body += rest[start..<(start + size)]
            rest = rest[min(rest.endIndex, start + size + 2)...]
        }
        return String(decoding: body, as: UTF8.self).components(separatedBy: "\r\n\r\n").compactMap {
            $0.isEmpty ? nil : (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }

    /// Bytes collected from a send closure or a socket, from any thread.
    final class Received: @unchecked Sendable {
        private var data = Data()
        private let lock = NSLock()
        func append(_ d: Data) { lock.lock(); data += d; lock.unlock() }
        func take() -> Data { lock.lock(); defer { data = Data(); lock.unlock() }; return data }
        func peek() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    }
}
#endif
