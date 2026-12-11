import Foundation

/// The Presentation API's status streams (POST /v1/status/updates): each open stream asked for a list of
/// endpoints, gets each one's current value at once, then again whenever it changes.
///
/// The framing follows ProPresenter's published API documentation and what controllers built for it read
/// (Bitfocus Companion's ProPresenter API module and its "renewedvision-propresenter" client, MIT licensed,
/// github.com/bitfocus/companion-module-renewedvision-propresenter-api): a chunked HTTP response that stays open,
/// each update a JSON object {"url": "<endpoint as asked>", "data": <the GET's JSON>} followed by "\r\n\r\n".
/// The client splits on that blank line, so an update never contains one (JSON from JSONSerialization has no raw
/// line breaks). An endpoint this app doesn't answer is left out and the rest of the stream carries on.
///
/// Values are read a few times a second and only changes go out; timer/system_time changes every second, which
/// also shows the controller the stream is alive and finds a client that went away (its send fails).
@MainActor
final class PresentationStatusStream {
    static let shared = PresentationStatusStream()

    /// Sends bytes on the stream's connection; the server closes it (and calls `remove`) if a send fails.
    typealias Sender = @Sendable (Data) -> Void

    private struct Subscriber {
        var endpoints: [String]
        var last: [String: Data] = [:]
        var send: Sender
    }

    static let maxStreams = 16
    private var subscribers: [ObjectIdentifier: Subscriber] = [:]
    private var order: [ObjectIdentifier] = []
    private var timer: Timer?
    /// Asks each stream's connection to close; set by the server for the oldest stream when there are too many.
    var closer: [ObjectIdentifier: @Sendable () -> Void] = [:]

    var count: Int { subscribers.count }

    /// Starts a stream: every asked endpoint's value now, then changes.
    func add(_ id: ObjectIdentifier, endpoints: [String], send: @escaping Sender, close: @escaping @Sendable () -> Void) {
        subscribers[id] = Subscriber(endpoints: endpoints, send: send)
        closer[id] = close
        order.append(id)
        while order.count > Self.maxStreams, let oldest = order.first {
            closer[oldest]?()
            remove(oldest)
        }
        var cache: [String: Data?] = [:]
        push(id, cache: &cache)
        if timer == nil {
            let t = Timer(timeInterval: 0.25, repeats: true) { _ in
                MainActor.assumeIsolated { PresentationStatusStream.shared.tick() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    func remove(_ id: ObjectIdentifier) {
        subscribers[id] = nil
        closer[id] = nil
        order.removeAll { $0 == id }
        if subscribers.isEmpty { timer?.invalidate(); timer = nil }
    }

    func tick() {
        var cache: [String: Data?] = [:]          // each endpoint read once a tick, however many streams ask for it
        for id in Array(subscribers.keys) { push(id, cache: &cache) }
    }

    private func push(_ id: ObjectIdentifier, cache: inout [String: Data?]) {
        guard var sub = subscribers[id] else { return }
        var out = Data()
        for e in sub.endpoints {
            let value: Data?
            if let c = cache[e] { value = c } else { value = Self.encode(PresentationAPI.statusValue(e)); cache[e] = value }
            guard let value, sub.last[e] != value else { continue }
            sub.last[e] = value
            out += Self.chunk(url: e, data: value)
        }
        subscribers[id] = sub
        if !out.isEmpty { sub.send(out) }
    }

    static func encode(_ v: Any?) -> Data? {
        guard let v else { return nil }
        return try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes])
    }

    /// One update as an HTTP chunk: its size in hex, the JSON and its "\r\n\r\n" delimiter, then the chunk's end.
    static func chunk(url: String, data: Data) -> Data {
        let urlJSON = (try? JSONSerialization.data(withJSONObject: url, options: [.fragmentsAllowed, .withoutEscapingSlashes])) ?? Data("\"\"".utf8)
        let body = Data("{\"url\":".utf8) + urlJSON + Data(",\"data\":".utf8) + data + Data("}\r\n\r\n".utf8)
        return Data((String(body.count, radix: 16) + "\r\n").utf8) + body + Data("\r\n".utf8)
    }

    /// The response head that opens a stream.
    nonisolated static let head = Data(("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nTransfer-Encoding: chunked\r\n"
        + "Cache-Control: no-store\r\nConnection: keep-alive\r\n\r\n").utf8)
}
