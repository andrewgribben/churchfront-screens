import Foundation

/// MeTube: a link goes to the church's own MeTube server (a self-hosted web video downloader), and the
/// finished file comes back into the library's Media folder.
///
/// Built from MeTube's public wiki (github.com/alexta69/metube/wiki/Sending-links-to-MeTube: a JSON POST to
/// add, the fields GET formats lists) and its open source (app/main.py) for the history list and the
/// download address. The church is responsible for having the right to use what it downloads.
@MainActor
enum MeTube {
    struct Problem: LocalizedError {
        var message: String
        /// MeTube no longer has the file (it answered 404 for it), so the link can be downloaded again.
        var fileGone = false
        var errorDescription: String? { message }
    }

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

    /// MeTube's preset for downloading again what yt-dlp's download archive already lists: `{"download_archive": null}`
    /// in the server's YTDL_OPTIONS_PRESETS. Asked for by name; the app never sends raw yt-dlp options (MeTube's
    /// README warns that per-download overrides can run commands on the server).
    static let redownloadPreset = "redownload"

    static func request(_ path: String, post: [String: Any]? = nil) async throws -> [String: Any] {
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
            // A refused request says why in plain text ("400: ytdl_options_presets must only contain ..."); a web page doesn't.
            let said = String(decoding: data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Problem(message: "MeTube at \(base.absoluteString) answered \(code)" + (said.isEmpty || said.hasPrefix("<") ? "." : ": \(said)"))
        }
        return obj
    }

    /// The server's version, for the Test button.
    static func version() async throws -> String { try await request("version")["version"] as? String ?? "unknown" }

    /// Every download the server lists, with whether it has finished (it is in the done list).
    static func history() async throws -> [(row: [String: Any], done: Bool)] {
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

    /// The YouTube video id in a link (watch?v=, youtu.be/, /shorts/, /live/, /embed/), which is also the id
    /// MeTube lists the download under. Nil for anything else.
    static func videoID(_ link: String) -> String? {
        guard let u = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = u.host?.lowercased() else { return nil }
        func valid(_ s: String?) -> String? {
            guard let s, s.count == 11, s.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" }) else { return nil }
            return s
        }
        let parts = u.path.split(separator: "/").map(String.init)
        if host == "youtu.be" { return valid(parts.first) }
        let youtube = ["youtube.com", "youtube-nocookie.com"].contains { host == $0 || host.hasSuffix("." + $0) }
        guard youtube else { return nil }
        if parts.first == "watch" { return valid(u.queryItems?.first { $0.name == "v" }?.value) }
        if parts.count >= 2, ["shorts", "live", "embed", "v", "e"].contains(parts[0]) { return valid(parts[1]) }
        return nil
    }

    /// A YouTube link that has both a video and a playlist (watch?v=...&list=...), as the one meant: the video
    /// alone, or the playlist's own page. Any other link comes back as it is.
    static func link(_ typed: String, which: String?) -> String {
        let link = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let which, let vid = videoID(link), let list = playlistID(link) else { return link }
        return which == "playlist" ? "https://www.youtube.com/playlist?list=" + list : "https://www.youtube.com/watch?v=" + vid
    }

    /// Whether MeTube's answer to add says yt-dlp skipped the link because its download archive lists it.
    static func isArchived(_ message: String) -> Bool {
        message.localizedCaseInsensitiveContains("download archive") || message.localizedCaseInsensitiveContains("recorded in the archive")
    }

    /// How far a download has got, for the lower panel's YouTube tab: the title once MeTube knows it, a status
    /// word and a share done (0...1) when MeTube reports one.
    struct Progress { var title: String?; var status: String; var fraction: Double? }

    /// Gets a link's video into the YouTube tab and returns it. Finds it before downloading anything: a video
    /// already in the tab with its file comes straight back; one MeTube still lists as finished is brought in
    /// from there. Otherwise the link goes to MeTube, which downloads it; when yt-dlp's download archive says it
    /// was downloaded before (its file since removed), it is asked once more with the redownload preset. A link to
    /// a playlist brings every video in it. With `search`, words that aren't a link get the first YouTube match.
    /// `progress` hears each step. Waits up to `wait` seconds for the download (a connector call has ten minutes; a
    /// download started by a text has longer).
    static func fetch(_ typed: String, search: Bool = false, wait: TimeInterval = 540, progress: ((Progress) -> Void)? = nil) async throws -> [YouTubeVideo] {
        var link = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if search, let term = searchTerm(link) { link = term }
        else {
            guard let u = URL(string: link), ["http", "https"].contains(u.scheme), u.host != nil else {
                throw Problem(message: "That isn't a web link: \(link)")
            }
        }
        let vid = videoID(link)
        if let vid, let have = Store.shared.show.youtube.first(where: { $0.videoID == vid && $0.fileExists }) { return [have] }

        progress?(Progress(title: nil, status: "Sending to MeTube", fraction: nil))
        let listed = try await history()
        if let vid, let row = listed.first(where: { $0.done && $0.row["id"] as? String == vid && isVideoFile($0.row) }) {
            progress?(Progress(title: row.row["title"] as? String, status: "Bringing in", fraction: 1))
            // MeTube may still list a download whose file was deleted on the server; then it is downloaded again.
            // Any other failure (this Mac couldn't save the file) is reported, not answered with a fresh download.
            do { return [try await bringIn(row.row, link: link)] } catch let p as Problem where p.fileGone {}
        }
        // shortcut: this call's downloads are the ones that weren't listed before it, so someone else adding to
        // the same MeTube in the same second gets brought in too; match on an id if MeTube ever returns one from add.
        let before = Set(listed.compactMap { $0.row["timestamp"] as? Int })
        // H.264 in an mp4 ("ios" in MeTube's format list) plays everywhere this app sends video.
        var body: [String: Any] = ["url": link, "download_type": "video", "format": "ios", "quality": "best"]
        var reply = try await request("add", post: body)
        var retried = false
        if reply["status"] as? String == "error", isArchived(reply["msg"] as? String ?? "") {
            progress?(Progress(title: nil, status: "Downloading again", fraction: nil))
            body["ytdl_options_presets"] = [redownloadPreset]
            retried = true
            do { reply = try await request("add", post: body) } catch let p as Problem where p.message.contains("preset") {
                throw Problem(message: "MeTube needs a \"\(redownloadPreset)\" preset to download this again.")
            }
        }
        if reply["status"] as? String == "error" { throw Problem(message: "MeTube: \(said(reply) ?? "couldn't add the link.")") }

        var mine: [(row: [String: Any], done: Bool)] = []
        var followed = Followed()                          // this call's downloads, by the time MeTube gave them
        var emptyPolls = 0
        let deadline = Date().addingTimeInterval(wait)     // by default under the connector's ten minute limit for one call
        repeat {
            let now = try await history()
            mine = ours(now, before: before.subtracting(followed.titles.keys), videoID: vid)
            followed.note(mine.map(\.row), fallback: link)
            if mine.isEmpty && followed.titles.isEmpty {
                // Nothing of this call's is listed or being waited for. Downloads that stayed away were removed in MeTube.
                if !followed.removed.isEmpty { throw Problem(message: removedMessage(Array(followed.removed.values))) }
                // MeTube took the link but lists nothing new for it. A finished download of the same video that it
                // already had (listed under its old time) is brought in; otherwise a few polls go by before giving up.
                if let vid, let row = now.first(where: { $0.done && $0.row["id"] as? String == vid && isVideoFile($0.row) }) {
                    mine = [row]; break
                }
                emptyPolls += 1
                if emptyPolls >= 4 { throw Problem(message: notStarted(reply: reply, retried: retried)) }
            } else {
                emptyPolls = 0
                if let progress, !mine.isEmpty {
                    let shares = mine.map { r in r.done ? 100 : (r.row["percent"] as? Double ?? 0) }
                    let title = mine.compactMap { $0.row["title"] as? String }.first
                    let word = mine.allSatisfy(\.done) ? "Bringing in" : (mine.first { !$0.done }?.row["status"] as? String).map { $0 == "pending" ? "Waiting" : "Downloading" } ?? "Downloading"
                    progress(Progress(title: title, status: word, fraction: shares.reduce(0, +) / Double(shares.count) / 100))
                }
                // Finished only when every download seen is listed as done: one between lists is waited for.
                if !mine.isEmpty, !followed.between, mine.allSatisfy(\.done) { break }
            }
            guard Date() < deadline else { throw Problem(message: "MeTube is still downloading. Add the link again when it finishes.") }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        } while true

        var videos: [YouTubeVideo] = [], problems: [String] = []
        for (row, _) in mine {
            let title = row["title"] as? String ?? link
            guard row["status"] as? String == "finished" else {
                problems.append("\(title): \(row["msg"] as? String ?? row["error"] as? String ?? "failed")"); continue
            }
            do { videos.append(try await bringIn(row, link: link)) } catch { problems.append(error.localizedDescription) }
        }
        if !followed.removed.isEmpty { problems.append(removedMessage(Array(followed.removed.values))) }
        if videos.isEmpty { throw Problem(message: problems.isEmpty ? "MeTube finished with no file." : problems.joined(separator: "\n")) }
        return videos
    }

    /// How long a download may be missing from all of MeTube's lists before it counts as removed there.
    /// MeTube takes a finished (or failed) download out of its queue, saves the queue's state file to disk and only
    /// then puts it in its done list (app/ytdl.py, _post_download_cleanup: queue.delete, then done.put; each awaits
    /// an fsynced write, state_store.py), so a poll can land between the two and see it nowhere. Post-processing
    /// happens before that, while it is still in the queue. The gap is a disk write or two, which can take seconds
    /// on a server whose disk is busy with a large file just moved; half a minute covers that with room to spare.
    nonisolated static let goneAfter: TimeInterval = 30

    /// The downloads one call is following, across polls of MeTube's lists: which have been seen (by the time
    /// MeTube gave each), which are missing from every list right now and since when, and which stayed away
    /// longer than `goneAfter` and so were removed in MeTube.
    struct Followed {
        var titles: [Int: String] = [:]
        var missing: [Int: Date] = [:]
        var removed: [Int: String] = [:]
        /// Whether a download seen before is in none of the lists at the moment.
        var between: Bool { !missing.isEmpty }

        /// Takes in one poll's rows for this call. `ignoring` are downloads already dealt with.
        mutating func note(_ rows: [[String: Any]], fallback: String, ignoring: Set<Int> = [], at now: Date = Date()) {
            var listed = Set<Int>()
            for row in rows {
                guard let t = row["timestamp"] as? Int else { continue }
                listed.insert(t)
                titles[t] = row["title"] as? String ?? titles[t] ?? removed[t] ?? fallback
                missing[t] = nil; removed[t] = nil
            }
            for t in ignoring { titles[t] = nil; missing[t] = nil; removed[t] = nil }
            for (t, title) in titles where !listed.contains(t) {
                let since = missing[t] ?? now
                if now.timeIntervalSince(since) >= MeTube.goneAfter {
                    removed[t] = title; titles[t] = nil; missing[t] = nil
                } else {
                    missing[t] = since
                }
            }
        }
    }

    /// What is said of downloads that left MeTube's lists and didn't come back.
    static func removedMessage(_ titles: [String]) -> String {
        "MeTube stopped listing \(titles.sorted().joined(separator: ", ")) before it finished, so it was probably removed there. Send the link again to retry."
    }

    /// MeTube's message in an answer, when it gave one with words in it.
    static func said(_ reply: [String: Any]) -> String? {
        (reply["msg"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The history rows that belong to this call: those listed since it began (MeTube gives each download the
    /// time it was added), and a download of the same video still under way that someone else started
    /// (MeTube answers "Already in queue" and lists it under its own, older time).
    static func ours(_ listed: [(row: [String: Any], done: Bool)], before: Set<Int>, videoID: String?) -> [(row: [String: Any], done: Bool)] {
        listed.filter { r in
            if let t = r.row["timestamp"] as? Int, !before.contains(t) { return true }
            return !r.done && videoID != nil && r.row["id"] as? String == videoID
        }
    }

    /// Why nothing came back after MeTube took the link, in a full sentence: what MeTube said, or what was tried.
    static func notStarted(reply: [String: Any], retried: Bool) -> String {
        var text = "MeTube took the link but didn't start a download"
        if let msg = said(reply) { text += ". It said: \(msg)" }
        else if retried { text += ", even when asked again with the \"\(redownloadPreset)\" preset after its download archive turned the link down" }
        return text + (text.hasSuffix(".") ? "" : ".")
    }

    /// A finished history row whose file is a video this app plays (MeTube may also hold an audio download of
    /// the same video).
    private static func isVideoFile(_ row: [String: Any]) -> Bool {
        guard row["status"] as? String == "finished", let file = row["filename"] as? String, !file.isEmpty else { return false }
        return MediaRef.from(url: URL(fileURLWithPath: file))?.kind == .video
    }

    /// Copies a finished download's file from MeTube into Media/YouTube and records it in the YouTube tab.
    private static func bringIn(_ row: [String: Any], link: String) async throws -> YouTubeVideo {
        let title = row["title"] as? String ?? link
        guard let file = row["filename"] as? String, !file.isEmpty else { throw Problem(message: "\(title): MeTube finished with no file.") }
        let store = Store.shared
        // The name is the server's: only its last part is used, so it can't leave the YouTube folder.
        let to = store.youTubeDir.appendingPathComponent(URL(fileURLWithPath: file).lastPathComponent)
        guard var ref = MediaRef.from(url: to), ref.kind == .video else { throw Problem(message: "\(title): \(to.pathExtension) isn't a video this app plays") }
        guard let enc = file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let from = URL(string: "download/" + enc, relativeTo: base) else { throw Problem(message: "\(title): bad file name") }
        let (tmp, resp) = try await URLSession.shared.download(from: from)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            try? FileManager.default.removeItem(at: tmp)
            throw Problem(message: "\(title): MeTube answered \(code) for the file", fileGone: code == 404)
        }
        try FileManager.default.createDirectory(at: store.youTubeDir, withIntermediateDirectories: true)
        try place(tmp, at: to)
        ref.loop = false                        // plays once and holds its last frame
        let pageLink = (row["url"] as? String).flatMap { $0.contains("://") ? $0 : nil } ?? (link.contains("://") ? link : "")
        let v = record(YouTubeVideo(videoID: videoID(pageLink) ?? (row["id"] as? String) ?? "", title: title, link: pageLink, media: ref))
        await YouTubeThumbs.shared.load(v)
        return v
    }

    /// Puts a downloaded file at `to`, replacing one already there. URLSession leaves a download in the system's
    /// temporary folder, which is often on another disk than the library, and replaceItemAt can't cross disks (it
    /// fails with "couldn't be saved in the folder"). So the file is moved first, which copies across disks, into
    /// the destination's own folder under a hidden name, and replaced from there.
    static func place(_ tmp: URL, at to: URL) throws {
        let fm = FileManager.default
        let staged = to.deletingLastPathComponent().appendingPathComponent(".download-\(UUID().uuidString).\(to.pathExtension)")
        defer { try? fm.removeItem(at: tmp); try? fm.removeItem(at: staged) }
        try fm.moveItem(at: tmp, to: staged)
        if fm.fileExists(atPath: to.path) { _ = try fm.replaceItemAt(to, withItemAt: staged) } else { try fm.moveItem(at: staged, to: to) }
    }

    /// Adds a video to the YouTube tab, newest first, or refreshes the one with the same id or file (keeping
    /// its place on slides that already play it).
    @discardableResult static func record(_ v: YouTubeVideo) -> YouTubeVideo {
        let store = Store.shared
        if let i = store.show.youtube.firstIndex(where: { (!v.videoID.isEmpty && $0.videoID == v.videoID) || $0.media.path == v.media.path }) {
            var kept = store.show.youtube[i]
            kept.title = v.title; kept.media.path = v.media.path
            if kept.link.isEmpty { kept.link = v.link }
            if kept.videoID.isEmpty { kept.videoID = v.videoID }
            store.editShow { $0.youtube[i] = kept }
            return kept
        }
        store.editShow { $0.youtube.insert(v, at: 0) }
        return v
    }
}

extension Store {
    /// Where videos downloaded through MeTube are kept, with their thumbnails.
    var youTubeDir: URL { mediaDir.appendingPathComponent("YouTube") }
}

/// MeTube for the assistant.
@MainActor
enum MeTubeTools {
    typealias Outcome = AssistantTools.Outcome

    nonisolated(unsafe) static let definitions: [[String: Any]] = [[
        "name": "metube",
        "description": """
            Downloads a video from a web link (YouTube, Vimeo and most video sites) through the church's MeTube server \
            into Show's YouTube tab, and into a playlist as slides when one is named: at after or before (default \
            the end), with lead_in and closing for the slides a church runs around a video (see service_media), all \
            in this one call. A link that has both a video and a playlist is the one video unless which says \
            playlist; a playlist link brings every video in it, in order. A video already \
            downloaded is found, not downloaded again, and one whose file is gone is asked for again. Waits for the \
            download, up to nine minutes. list gives the tab's videos, numbered, with (file missing) where the file is \
            gone. With video (its number from list, title, YouTube id or link), as the tab's menu does: play puts it \
            on the media layer now (once, holding its last frame); add puts it into playlist (default the \
            current service) as slides, at after or before, with lead_in and closing; remove takes it out of the tab and moves its file to the Trash (the operator \
            is asked). status says whether MeTube is set up (the operator sets its address in Settings, General, \
            MeTube). With audio_only, download takes the sound only (m4a) of a video, or of every video in a YouTube \
            playlist link, into a music playlist in Show's Audio tab named after the YouTube playlist (shuffled, \
            looping, 3 second crossfade; files in Media/Music/<playlist title>), or "YouTube Audio" for a single \
            video, as the YouTube tab's Audio only tick box does. Downloading the same playlist again adds only new \
            videos; tracks that fail are listed without stopping the rest; anything still downloading after nine \
            minutes is picked up by asking again. Only for videos the church has the right to use.
            """,
        "input_schema": ["type": "object", "properties": [
            "action": ["type": "string", "enum": ["download", "list", "play", "add", "remove", "status"]],
            "url": ["type": "string", "description": "The video's link, for download"],
            "video": ["type": "string", "description": "For play, add and remove: its number in list, title, YouTube id or link"],
            "playlist": ["type": "string", "description": "Name or id of a playlist to add the video to the end of"],
            "audio_only": ["type": "boolean", "description": "For download: the sound only, into a music playlist (a YouTube playlist link brings all its videos)"],
            "which": ["type": "string", "enum": ["video", "playlist"], "description": "For download, when the link has both a video and a playlist: which one is meant"],
            "all": ["type": "boolean", "description": "For download of a long playlist: the person has said yes to every video"],
        ].merging(ServiceMedia.shapeProps) { a, _ in a }, "required": ["action"]],
    ]]

    static func run(_ input: [String: Any], confirm: (String) async -> Bool) async throws -> Outcome {
        let action = input["action"] as? String ?? "download"
        if action == "list" {
            let list = Store.shared.show.youtube
            if list.isEmpty { return Outcome(text: "No YouTube videos yet.") }
            return Outcome(text: list.enumerated().map { n, v in
                "\(n + 1). \(v.title)" + (v.videoID.isEmpty ? "" : " [\(v.videoID)]") + (v.fileExists ? "" : " (file missing)")
            }.joined(separator: "\n"))
        }
        if ["play", "add", "remove"].contains(action) {
            let v = try video(input["video"])
            switch action {
            case "play":
                guard v.fileExists else { throw AssistantTools.ToolError(message: "\(v.title)'s file is missing. Download it again (download with its link).") }
                YouTubeDownloads.shared.selected = v.id
                Live.shared.perform(.playMedia(v.media))
                return Outcome(text: "Playing \(v.title).", summary: "Played \(v.title)")
            case "add":
                guard v.fileExists else { throw AssistantTools.ToolError(message: "\(v.title)'s file is missing. Download it again (download with its link).") }
                let ref = input["playlist"] as? String
                guard let pl = try ref.map({ try AssistantTools.playlist($0) }) ?? Store.shared.currentPlaylist else {
                    throw AssistantTools.ToolError(message: "There is no current service. Give playlist.")
                }
                let at = try ServiceMedia.place(in: pl, after: input["after"] as? String, before: input["before"] as? String)
                let shape = try ServiceMedia.shape(input)
                await ServiceMedia.insert([(v.media, v.title)], into: pl.id, at: at, shape: shape)
                let place = ServiceMedia.whereWords(at, in: pl)
                return Outcome(text: "Added \(v.title) to \(pl.name) \(place).", summary: "Added \(v.title) to \(pl.name)")
            default:
                guard await confirm("Let Claude remove \(v.title) from the YouTube tab and move its file to the Trash?") else {
                    return Outcome(text: "The operator said no. Nothing was removed.", summary: "Kept \(v.title)")
                }
                remove(v)
                return Outcome(text: "Removed \(v.title).", summary: "Removed \(v.title) from YouTube")
            }
        }
        guard action == "download" else {
            guard MeTube.base != nil else { return Outcome(text: "MeTube isn't set up. The operator adds its address in Settings, General, MeTube.") }
            return Outcome(text: "MeTube is set up, version \(try await MeTube.version()).")
        }
        if input["audio_only"] as? Bool == true {
            if input["playlist"] != nil {
                throw AssistantTools.ToolError(message: "playlist is for videos. Audio goes into a music playlist named after the YouTube playlist (or YouTube Audio); leave playlist out.")
            }
            let out = try await MeTube.fetchAudio(input["url"] as? String ?? "")
            if out.added.isEmpty && out.already == 0 && out.stillDownloading == 0 && !out.problems.isEmpty {
                throw AssistantTools.ToolError(message: out.summary)
            }
            return Outcome(text: out.summary + (out.playlistID == nil ? "" : " It's in Show's Audio tab, music playlist \(out.playlistName)."),
                           summary: "MeTube audio: \(out.playlistName)")
        }
        // Checked first, so a wrong playlist name, place or macro doesn't cost a download.
        let playlist = try (input["playlist"] as? String).map { try AssistantTools.playlist($0) }
        let at = try playlist.map { try ServiceMedia.place(in: $0, after: input["after"] as? String, before: input["before"] as? String) }
        let shape = try ServiceMedia.shape(input)
        let had = Set(Store.shared.show.youtube.filter(\.fileExists).map(\.id))
        let videos = try await MeTube.fetch(MeTube.link(input["url"] as? String ?? "", which: input["which"] as? String))
        if let playlist, let at {
            // Into the service as slides, like a drop: a slide can carry lighting cues.
            await ServiceMedia.insert(videos.map { ($0.media, $0.title) }, into: playlist.id, at: at, shape: shape)
        }
        YouTubeDownloads.shared.selected = videos.first?.id
        let names = videos.map(\.title).joined(separator: ", ")
        let found = videos.allSatisfy { had.contains($0.id) }
        return Outcome(text: (found ? "Already downloaded: \(names), in the YouTube tab" : "Downloaded \(names) into the YouTube tab")
                       + (playlist.map { " and added it to the playlist \($0.name)." } ?? "."), summary: "MeTube: \(names)")
    }

    /// A video in the YouTube tab by its number in list (1 based), id, YouTube id, link or title (exact, then the only
    /// one containing it).
    static func video(_ v: Any?) throws -> YouTubeVideo {
        let list = Store.shared.show.youtube
        let s = ((v as? String) ?? (v as? Int).map(String.init) ?? "").trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { throw AssistantTools.ToolError(message: "Give video: its number in list, title, YouTube id or link.") }
        if let n = Int(s), let hit = list[safe: n - 1] { return hit }
        if let hit = list.first(where: { $0.id.uuidString.caseInsensitiveCompare(s) == .orderedSame || (!$0.videoID.isEmpty && $0.videoID == s)
            || $0.link == s || $0.title.caseInsensitiveCompare(s) == .orderedSame }) { return hit }
        if let id = MeTube.videoID(s), let hit = list.first(where: { $0.videoID == id }) { return hit }
        let some = list.filter { $0.title.localizedCaseInsensitiveContains(s) }
        if some.count == 1 { return some[0] }
        throw AssistantTools.ToolError(message: some.isEmpty ? "No video in the YouTube tab matches \(s)." : "\(some.count) videos match \(s); give its number from list.")
    }

    /// Out of the YouTube tab, its file to the Trash: the tab's Remove.
    static func remove(_ v: YouTubeVideo) {
        if v.fileExists { try? FileManager.default.trashItem(at: v.media.url, resultingItemURL: nil) }
        Store.shared.editShow { $0.youtube.removeAll { $0.id == v.id } }
        if YouTubeDownloads.shared.selected == v.id { YouTubeDownloads.shared.selected = nil }
    }
}
