import Foundation

/// MeTube: a link goes to the church's own MeTube server (a self-hosted web video downloader), and the
/// finished file comes back into the library's Media folder.
///
/// Built from MeTube's public wiki (github.com/alexta69/metube/wiki/Sending-links-to-MeTube: a JSON POST to
/// add, the fields GET formats lists) and its open source (app/main.py) for the history list and the
/// download address. The church is responsible for having the right to use what it downloads.
@MainActor
enum MeTube {
    struct Problem: LocalizedError { var message: String; var errorDescription: String? { message } }

    /// Kept in this Mac's settings, not the library, so only the operator sets where links are sent.
    static let addressKey = "metubeAddress"

    static var base: URL? { parse(UserDefaults.standard.string(forKey: addressKey) ?? "") }

    /// The address as typed, as a URL; https when no scheme is given. Nil when it isn't a web address.
    static func parse(_ typed: String) -> URL? {
        var s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty, !s.contains("://") { s = "https://" + s }
        guard let u = URL(string: s.hasSuffix("/") ? s : s + "/"), ["http", "https"].contains(u.scheme), u.host != nil else { return nil }
        return u
    }

    private static func request(_ path: String, post: [String: Any]? = nil) async throws -> [String: Any] {
        guard let base, let url = URL(string: path, relativeTo: base) else {
            throw Problem(message: "MeTube isn't set up. Add its address in Settings, General, MeTube.")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 60        // add answers only after MeTube has looked the link up
        if let post {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: post)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Problem(message: "MeTube at \(base.absoluteString) answered \(code).")
        }
        return obj
    }

    /// The server's version, for the Test button.
    static func version() async throws -> String { try await request("version")["version"] as? String ?? "unknown" }

    /// Every download the server lists, with whether it has finished (it is in the done list).
    private static func history() async throws -> [(row: [String: Any], done: Bool)] {
        let h = try await request("history")
        return ["queue", "pending", "done"].flatMap { k in (h[k] as? [[String: Any]] ?? []).map { ($0, k == "done") } }
    }

    /// What fetch sends for words that aren't a link: yt-dlp's search address for the first YouTube match
    /// (MeTube hands whatever it is given to yt-dlp, which reads "ytsearch1:" as a search). Nil for a link.
    static func searchTerm(_ typed: String) -> String? {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.contains("://") || t.hasPrefix("www.") { return nil }
        return "ytsearch1:" + t
    }

    /// How far a download has got, for the lower panel's YouTube tab: the title once MeTube knows it, a status
    /// word and a share done (0...1) when MeTube reports one.
    struct Progress { var title: String?; var status: String; var fraction: Double? }

    /// Sends the link, waits for MeTube to finish, and brings the files into the library's Media folder and
    /// the media bin. A link to a playlist brings every video in it. With `search`, words that aren't a link
    /// get the first YouTube match. `progress` hears each poll.
    static func fetch(_ link: String, search: Bool = false, progress: ((Progress) -> Void)? = nil) async throws -> [MediaRef] {
        var link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if search, let term = searchTerm(link) { link = term }
        else {
            guard let u = URL(string: link), ["http", "https"].contains(u.scheme), u.host != nil else {
                throw Problem(message: "That isn't a web link: \(link)")
            }
        }
        progress?(Progress(title: nil, status: "Sending to MeTube", fraction: nil))
        // shortcut: this call's downloads are the ones that weren't listed before it, so someone else adding to
        // the same MeTube in the same second gets brought in too; match on an id if MeTube ever returns one from add.
        let before = Set(try await history().compactMap { $0.row["timestamp"] as? Int })
        // H.264 in an mp4 ("ios" in MeTube's format list) plays everywhere this app sends video.
        let reply = try await request("add", post: ["url": link, "download_type": "video", "format": "ios", "quality": "best"])
        if reply["status"] as? String == "error" { throw Problem(message: "MeTube: \(reply["msg"] as? String ?? "couldn't add the link.")") }

        var mine: [(row: [String: Any], done: Bool)] = []
        let deadline = Date().addingTimeInterval(540)      // under the connector's ten minute limit for one call
        repeat {
            mine = try await history().filter { r in (r.row["timestamp"] as? Int).map { !before.contains($0) } ?? false }
            if mine.isEmpty { throw Problem(message: "MeTube didn't start a download. \(reply["msg"] as? String ?? "")") }
            if let progress {
                let shares = mine.map { r in r.done ? 100 : (r.row["percent"] as? Double ?? 0) }
                let title = mine.compactMap { $0.row["title"] as? String }.first
                let word = mine.allSatisfy(\.done) ? "Bringing into the media bin" : (mine.first { !$0.done }?.row["status"] as? String).map { $0 == "pending" ? "Waiting" : "Downloading" } ?? "Downloading"
                progress(Progress(title: title, status: word, fraction: shares.reduce(0, +) / Double(shares.count) / 100))
            }
            if mine.allSatisfy(\.done) { break }
            guard Date() < deadline else { throw Problem(message: "MeTube is still downloading. Bring the file in from MeTube when it finishes.") }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        } while true

        let store = Store.shared
        var refs: [MediaRef] = [], problems: [String] = []
        for (row, _) in mine {
            let title = row["title"] as? String ?? link
            guard row["status"] as? String == "finished", let file = row["filename"] as? String, !file.isEmpty else {
                problems.append("\(title): \(row["msg"] as? String ?? row["error"] as? String ?? "failed")"); continue
            }
            // The name is the server's: only its last part is used, so it can't leave the Media folder.
            let to = store.mediaDir.appendingPathComponent(URL(fileURLWithPath: file).lastPathComponent)
            guard MediaRef.from(url: to) != nil else { problems.append("\(title): \(to.pathExtension) isn't a file this app plays"); continue }
            guard let enc = file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let from = URL(string: "download/" + enc, relativeTo: base) else { problems.append("\(title): bad file name"); continue }
            let (tmp, resp) = try await URLSession.shared.download(from: from)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                problems.append("\(title): MeTube answered \((resp as? HTTPURLResponse)?.statusCode ?? 0) for the file"); continue
            }
            try FileManager.default.createDirectory(at: store.mediaDir, withIntermediateDirectories: true)
            _ = try FileManager.default.replaceItemAt(to, withItemAt: tmp)
            guard let ref = MediaRef.from(url: to) else { continue }
            let kept = store.show.media.first { $0.path == ref.path } ?? ref
            if kept.id == ref.id { store.editShow { $0.media.append(ref) } }
            refs.append(kept)
        }
        if refs.isEmpty { throw Problem(message: problems.isEmpty ? "MeTube finished with no file." : problems.joined(separator: "\n")) }
        return refs
    }
}

/// MeTube for the assistant.
@MainActor
enum MeTubeTools {
    typealias Outcome = AssistantTools.Outcome

    nonisolated(unsafe) static let definitions: [[String: Any]] = [[
        "name": "metube",
        "description": """
            Downloads a video from a web link (YouTube, Vimeo and most video sites) through the church's MeTube server \
            and adds it to the media bin, and to a playlist when one is named. Waits for the download, up to nine \
            minutes. status says whether MeTube is set up; the operator sets its address in Settings, General, MeTube. \
            Only for videos the church has the right to use.
            """,
        "input_schema": ["type": "object", "properties": [
            "action": ["type": "string", "enum": ["download", "status"]],
            "url": ["type": "string", "description": "The video's link, for download"],
            "playlist": ["type": "string", "description": "Name or id of a playlist to add the video to the end of"],
        ], "required": ["action"]],
    ]]

    static func run(_ input: [String: Any]) async throws -> Outcome {
        guard input["action"] as? String == "download" else {
            guard MeTube.base != nil else { return Outcome(text: "MeTube isn't set up. The operator adds its address in Settings, General, MeTube.") }
            return Outcome(text: "MeTube is set up, version \(try await MeTube.version()).")
        }
        // Checked first, so a wrong playlist name doesn't cost a download.
        let playlist = try (input["playlist"] as? String).map { try AssistantTools.playlist($0) }
        let refs = try await MeTube.fetch(input["url"] as? String ?? "")
        if let playlist {
            // Into the service as one-slide presentations, like a drop: a slide can carry lighting cues.
            Store.shared.insertMediaSlides(refs, into: playlist.id, at: nil)
        }
        let names = refs.map(\.name).joined(separator: ", ")
        return Outcome(text: "Added \(names) to the media bin" + (playlist.map { " and to the playlist \($0.name)." } ?? "."), summary: "MeTube: \(names)")
    }
}
