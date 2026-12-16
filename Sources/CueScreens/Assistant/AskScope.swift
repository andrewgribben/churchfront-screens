import Foundation

/// What Ask Claude (the Edit toolbar's prompt) may use: the connector's own tools, minus the ones that read files
/// from outside the library, plus Anthropic's web search and web fetch for outside information. Enforced in code
/// twice: Claude is only offered these tools, and every call it makes is checked again here before it runs
/// (a batch call by call), so a tool name or a path it was not offered is turned down, never run.
@MainActor
enum AskScope {
    /// Connector tools left out: each reads files from this Mac outside the library (a document, another
    /// library, ProPresenter's workspace, a chord chart searched for in ProPresenter's libraries).
    nonisolated static let blocked: Set<String> = ["read_document", "import_library", "import_propresenter", "attach_chord_chart"]

    /// The bible tool's actions that read ProPresenter's Bibles on this Mac; looking up and making slides stay.
    nonisolated static let blockedBibleActions: Set<String> = ["propresenter", "import", "install"]

    /// The connector's tools: the ones it lists, plus the setup tools it runs through batch.
    static var connectorNames: Set<String> {
        Set(AssistantTools.definitions.compactMap { $0["name"] as? String })
    }

    /// Every tool Ask Claude may call.
    static var allowed: Set<String> { connectorNames.subtracting(blocked) }

    /// Anthropic's server tools, run on Anthropic's side: this Mac fetches nothing for them. Web fetch opens only
    /// addresses already in the conversation (typed by the operator or found by the search).
    nonisolated static let webTools: [[String: Any]] = [
        ["type": "web_search_20260318", "name": "web_search", "max_uses": 5],
        ["type": "web_fetch_20260318", "name": "web_fetch", "max_uses": 5, "max_content_tokens": 20000],
    ]
    nonisolated static let webToolNames: Set<String> = ["web_search", "web_fetch"]

    /// The tools sent with each request: the connector's list (as the connector shows it, setup tools reached
    /// through batch) without the blocked ones, then the web tools.
    static func definitions() -> [[String: Any]] {
        let listed = AssistantTools.listed.filter { allowed.contains($0["name"] as? String ?? "") }
        return listed + webTools
    }

    /// Nil when the call may run; otherwise why not, as the tool result Claude gets back.
    static func refusal(_ name: String, _ input: [String: Any], library: URL? = nil, mediaBin: Set<String>? = nil) -> String? {
        guard allowed.contains(name) else {
            return "Ask Claude can't use \(name). It works only with \(AppIdentity.name)'s own tools and the web."
        }
        if name == "bible", blockedBibleActions.contains((input["action"] as? String ?? "").lowercased()) {
            return "Ask Claude can't read ProPresenter's Bibles on this Mac. Use the Bibles already in this library, or ask the operator to import one in the Bible window."
        }
        if name == "batch" {
            for call in input["calls"] as? [[String: Any]] ?? [] {
                let tool = call["tool"] as? String ?? ""
                if tool == "batch" { return "A batch can't hold a batch." }
                if let why = refusal(tool, call["input"] as? [String: Any] ?? [:], library: library, mediaBin: mediaBin) { return why }
            }
            return nil
        }
        let root = (library ?? Store.shared.root).standardizedFileURL.path
        let bin = mediaBin ?? Set(Store.shared.show.media.map(\.path))
        for path in filePaths(in: input) where !inside(path, root: root, bin: bin) {
            return "Ask Claude can only use files in this library and its media bin, not \(path)."
        }
        return nil
    }

    /// Every string in a tool input that names a file on this Mac: an absolute or home path, or a file URL.
    nonisolated static func filePaths(in value: Any) -> [String] {
        if let s = value as? String {
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("/") || t.hasPrefix("~") || t.lowercased().hasPrefix("file:") ? [t] : []
        }
        if let d = value as? [String: Any] { return d.values.flatMap { filePaths(in: $0) } }
        if let a = value as? [Any] { return a.flatMap { filePaths(in: $0) } }
        return []
    }

    /// A path inside the library folder, or one the media bin already holds.
    nonisolated static func inside(_ path: String, root: String, bin: Set<String>) -> Bool {
        var p = path
        if p.lowercased().hasPrefix("file:"), let u = URL(string: p) { p = u.path }
        p = (p as NSString).expandingTildeInPath
        let std = URL(fileURLWithPath: p).standardizedFileURL.path
        if bin.contains(path) || bin.contains(std) { return true }
        let r = root.hasSuffix("/") ? root : root + "/"
        return std == root || std.hasPrefix(r)
    }

    /// Whether a question from the confirm gate (AssistantTools.run and the tools it calls) would put the church on
    /// air: starting the stream, a scheduled go-live, or letting remotes start the stream. Ask Claude asks these
    /// twice (AskClaude.answer).
    nonisolated static func goesOnAir(_ question: String) -> Bool {
        let q = question.lowercased()
        return q.contains("start streaming") || q.contains("schedule the stream to go live") || q.contains("start the live stream")
            || q.contains("go live")
    }
}
