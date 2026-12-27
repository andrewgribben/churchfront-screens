import Foundation
import Network

/// The private line between the Claude connector (the `cuescreens-mcp` helper,
/// started by the Claude app) and this app. It listens on 127.0.0.1 only, on
/// a port the system picks, and answers only callers holding the token in
/// ~/Library/Application Support/CueScreens/bridge.json (owner only).
///
/// One JSON object per line each way:
///   {"token": "...", "op": "list"}                         -> {"tools": [...], "instructions": "..."}
///   {"token": "...", "op": "call", "name": "...", "input": {...}} -> {"text": "...", "isError": false}
@MainActor
final class MCPBridge {
    static let shared = MCPBridge()

    private var listener: NWListener?
    private let token = MCPBridge.randomToken()
    private(set) var port: UInt16 = 0

    /// CUESCREENS_BRIDGE_FILE=<path> puts it somewhere else, so a test copy can serve a connector started with
    /// the same variable while the operator's app keeps the usual one.
    static var testFile: String? {
        let v = ProcessInfo.processInfo.environment["CUESCREENS_BRIDGE_FILE"]?.trimmingCharacters(in: .whitespaces) ?? ""
        return v.isEmpty ? nil : v
    }

    static var infoFile: URL {
        if let f = testFile { return URL(fileURLWithPath: f) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CueScreens/bridge.json")
    }

    /// A test copy (any CUESCREENS_*TEST run, `swift run`, a copy built with its own bundle id) is a second copy of
    /// the app: writing the usual bridge file would take the connector, and every script reading it, away from the
    /// app the operator is running, and removing it on quit would leave none. It serves only with a file of its own.
    static func mayServe(testFile: String?, testCopy: Bool) -> Bool { testFile != nil || !testCopy }

    func start() {
        guard listener == nil else { return }
        guard Self.mayServe(testFile: Self.testFile, testCopy: TestCopy.isTestCopy) else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        params.acceptLocalOnly = true
        guard let l = try? NWListener(using: params) else { Live.shared.log("Claude connector: could not open its local port"); return }
        l.stateUpdateHandler = { state in
            Task { @MainActor in
                if case .ready = state, let p = l.port?.rawValue {
                    MCPBridge.shared.port = p
                    MCPBridge.shared.writeInfo()
                }
            }
        }
        l.newConnectionHandler = { c in
            Task { @MainActor in MCPBridge.shared.accept(c) }
        }
        l.start(queue: .main)
        listener = l
    }

    func stop() {
        guard listener != nil else { return }      // a test copy never wrote the file: leave the running app's alone
        listener?.cancel()
        listener = nil
        // Only this copy's file: a newer copy may already have written its own.
        if let data = try? Data(contentsOf: Self.infoFile),
           let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           info["pid"] as? Int == Int(ProcessInfo.processInfo.processIdentifier) {
            try? FileManager.default.removeItem(at: Self.infoFile)
        }
    }

    private func writeInfo() {
        let dir = Self.infoFile.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let info = ["port": Int(port), "token": token, "pid": Int(ProcessInfo.processInfo.processIdentifier)] as [String: Any]
        guard let data = try? JSONSerialization.data(withJSONObject: info) else { return }
        // Created owner only, then written, so the token is never readable by others.
        FileManager.default.createFile(atPath: Self.infoFile.path, contents: nil, attributes: [.posixPermissions: 0o600])
        try? data.write(to: Self.infoFile)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.infoFile.path)
    }

    // MARK: Connections

    private func accept(_ c: NWConnection) {
        c.start(queue: .main)
        receive(c, buffer: Data())
    }

    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, done, error in
            Task { @MainActor in
                var buf = buffer
                if let data { buf.append(data) }
                while let nl = buf.firstIndex(of: 0x0A) {
                    let line = buf[buf.startIndex..<nl]
                    buf = Data(buf[buf.index(after: nl)...])
                    await self.handle(Data(line), on: c)
                }
                // A request can carry a whole manuscript, so the limit is generous; it only stops a line that never ends.
                if buf.count > 64 << 20 { c.cancel(); return }
                if done || error != nil { c.cancel() } else { self.receive(c, buffer: buf) }
            }
        }
    }

    private func handle(_ line: Data, on c: NWConnection) async {
        var reply: [String: Any]
        if let req = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
           let t = req["token"] as? String, t == token {
            switch req["op"] as? String {
            case "list":
                reply = ["tools": Self.mcpTools(), "instructions": Connector.instructionsNow]
            case "call":
                let name = req["name"] as? String ?? ""
                let input = req["input"] as? [String: Any] ?? [:]
                if name != "get_show" { Live.shared.log("Claude: \(name)") }   // reads would bury what happened
                let outcome = await AssistantTools.run(name, input) { q in await Connector.shared.confirm(q) }
                if let s = outcome.summary { Live.shared.log("Claude app: \(s)") }
                reply = ["text": outcome.text, "isError": outcome.isError]
                if let jpeg = outcome.image { reply["image"] = jpeg.base64EncodedString() }
            default:
                reply = ["error": "unknown op"]
            }
        } else {
            reply = ["error": "not authorized"]
        }
        var out = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data("{}".utf8)
        out.append(0x0A)
        c.send(content: out, completion: .contentProcessed { _ in })
    }

    /// The assistant's tools in MCP's shape.
    nonisolated static func mcpTools() -> [[String: Any]] {
        AssistantTools.listed.map { d in
            ["name": d["name"] ?? "", "description": d["description"] ?? "", "inputSchema": d["input_schema"] ?? ["type": "object"]]
        }
    }

    /// The tools list for the connector's manifest.json: every tool the bridge serves, by name, with the first
    /// sentence of its description. Claude shows this list when installing the connector; the relay itself gets the
    /// real tools from the app at run time. Tools/make_mcpb.sh writes it from `CueScreens --connector-tools`, so the
    /// bundled manifest can't drift from what the app serves.
    nonisolated static func manifestTools() -> [[String: String]] {
        mcpTools().map { t in
            let full = (t["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var short = full
            if let r = full.range(of: ". ") { short = String(full[..<r.lowerBound]) }
            // The install window lists every tool; a long first sentence keeps only its lead-in.
            for mark in [": ", "; "] where short.count > 120 {
                if let r = short.range(of: mark), short.distance(from: short.startIndex, to: r.lowerBound) >= 30 {
                    short = String(short[..<r.lowerBound])
                }
            }
            if short.count > 160, let space = short.prefix(150).lastIndex(of: " ") { short = String(short[..<space]) + "…" }
            if short.hasSuffix(".") { short.removeLast() }
            return ["name": t["name"] as? String ?? "", "description": short]
        }
    }

    private static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
