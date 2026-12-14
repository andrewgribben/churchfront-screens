// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import Network

/// The Presentation API's status stream (POST /v1/status/updates), part of the bugfix suite.
extension BugfixSelfTest {
    @MainActor static func presentationStream(_ check: (String, Bool) -> Void) async {
        let live = Live.shared
        live.perform(.hideStageMessage, source: "test")
        check("stream.getsMatchStream", companionEndpoints.allSatisfy { e in
            e == "timer/system_time" || HTTPResponse.json(PresentationAPI.statusValue(e) ?? NSNull()).body == PresentationStatusStream.encode(PresentationAPI.statusValue(e))
        })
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
        live.perform(.hideStageMessage, source: "test")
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
