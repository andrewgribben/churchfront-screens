import Foundation

/// MeTube's audio only download: a YouTube playlist (or one video) becomes a music playlist in the Audio browser,
/// its files in Media/Music/<playlist title>/.
///
/// Built from MeTube's open source (github.com/alexta69/metube, app/main.py and app/format_catalog.py): add takes
/// `download_type` "audio" with a `format` from its audio list (m4a, mp3, opus, wav, flac) and `quality` "best";
/// browse (a POST with the link) flat-probes a playlist and answers its title and entries (url, title) without
/// queueing anything. m4a is asked for because it is YouTube's own AAC audio, kept as it is, and plays here;
/// Opus doesn't.
@MainActor
extension MeTube {
    /// The music playlist a single video's audio goes into.
    static let singleAudioPlaylist = "YouTube Audio"
    /// The audio format asked of MeTube.
    static let audioFormat = "m4a"

    /// One video of what was asked for: its link, YouTube id and title when known.
    struct AudioEntry: Equatable { var link: String; var videoID: String?; var title: String? }

    /// What an audio only download did, for the panel and the connector.
    struct AudioOutcome {
        var playlistName: String
        var playlistID: UUID?
        var added: [String] = []          // titles of tracks newly in the playlist
        var already = 0                   // videos the playlist already had
        var problems: [String] = []       // one line per track that failed
        var stillDownloading = 0          // still downloading when the wait ran out

        /// A plain sentence or two for the operator.
        var summary: String {
            var parts: [String] = []
            if !added.isEmpty { parts.append("Added \(added.count) track\(added.count == 1 ? "" : "s") to \(playlistName).") }
            if already > 0 { parts.append("\(already) already in \(playlistName).") }
            if stillDownloading > 0 { parts.append("\(stillDownloading) still downloading; add the link again when MeTube finishes.") }
            if !problems.isEmpty { parts.append("\(problems.count) failed: " + problems.joined(separator: "; ") + (problems.last?.hasSuffix(".") == true ? "" : ".")) }
            return parts.isEmpty ? "Nothing to add." : parts.joined(separator: " ")
        }
    }

    /// The YouTube playlist id in a link (its list= on a YouTube page), which is also what keeps re-runs together.
    /// Nil for anything else, and for YouTube's generated mixes (RD...), which are different on every visit.
    static func playlistID(_ link: String) -> String? {
        guard let u = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), let host = u.host?.lowercased(),
              ["youtube.com", "youtu.be", "youtube-nocookie.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }),
              let list = u.queryItems?.first(where: { $0.name == "list" })?.value, !list.isEmpty, !list.hasPrefix("RD") else { return nil }
        return list
    }

    /// A playlist title as a folder name: no slashes or colons (Finder shows ":" as "/"), no leading dot, at most
    /// 100 characters. Empty becomes the single video playlist's name.
    static func folderName(_ title: String) -> String {
        var s = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .components(separatedBy: .controlCharacters).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix(".") { s.removeFirst() }
        s = String(s.prefix(100)).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? singleAudioPlaylist : s
    }

    /// Store.mediaDir/Music/<folder>.
    static func musicDir(_ playlistName: String) -> URL {
        Store.shared.mediaDir.appendingPathComponent("Music").appendingPathComponent(folderName(playlistName))
    }

    /// The music playlist a download goes into: the one already made from this YouTube playlist, else one with the
    /// same name. Nil when there is none yet.
    static func audioPlaylist(named name: String, list: String?) -> AudioPlaylist? {
        let all = Store.shared.show.audioPlaylists
        if let list, let hit = all.first(where: { $0.youtubeList == list }) { return hit }
        return all.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// The entries still to bring in: those the playlist doesn't already have (its record of YouTube ids, with the
    /// track still in it and its file on disk), each video once.
    static func newEntries(_ entries: [AudioEntry], in playlist: AudioPlaylist?) -> (new: [AudioEntry], already: Int) {
        var seen = Set<String>(), out: [AudioEntry] = [], already = 0
        for e in entries {
            if let id = e.videoID {
                guard seen.insert(id).inserted else { continue }
                if let pl = playlist, let path = pl.youtubeTracks[id], pl.tracks.contains(where: { $0.path == path }),
                   FileManager.default.fileExists(atPath: path) { already += 1; continue }
            }
            out.append(e)
        }
        return (out, already)
    }

    /// Adds a downloaded track to the music playlist (making it, shuffled and looping with a 3 second crossfade,
    /// like the starter music playlists), once, and records its YouTube id. Returns the playlist's id.
    @discardableResult
    static func addTrack(_ ref: MediaRef, videoID: String?, toPlaylist name: String, list: String?) -> UUID {
        let store = Store.shared
        var id = audioPlaylist(named: name, list: list)?.id
        store.editShow { s in
            var i = id.flatMap { pid in s.audioPlaylists.firstIndex { $0.id == pid } }
            if i == nil {
                var pl = AudioPlaylist(name: name)
                pl.shuffle = true; pl.loop = true; pl.crossfade = 3
                s.audioPlaylists.append(pl)
                i = s.audioPlaylists.count - 1
                id = pl.id
            }
            guard let i else { return }
            if s.audioPlaylists[i].youtubeList == nil { s.audioPlaylists[i].youtubeList = list }
            if !s.audioPlaylists[i].tracks.contains(where: { $0.path == ref.path }) {
                var t = ref; t.loop = false
                s.audioPlaylists[i].tracks.append(t)
            }
            if let videoID, !videoID.isEmpty { s.audioPlaylists[i].youtubeTracks[videoID] = ref.path }
        }
        return id!
    }

    /// Where a track is saved: its video's title as the file name (the Audio tab lists tracks by file name), made safe
    /// as a folder name is, so it can't leave the playlist's folder. Another video's file already there with the same
    /// title keeps its name, and this one gets its YouTube id added.
    static func trackFile(title: String, ext: String, videoID: String?, in dir: URL, playlist: AudioPlaylist?) -> URL {
        let plain = dir.appendingPathComponent(folderName(title)).appendingPathExtension(ext)
        let mine = videoID.flatMap { playlist?.youtubeTracks[$0] }
        guard FileManager.default.fileExists(atPath: plain.path), mine != plain.path, let videoID else { return plain }
        return dir.appendingPathComponent(folderName(title) + " [\(videoID)]").appendingPathExtension(ext)
    }

    /// A finished audio download whose file this app plays.
    static func isAudioFile(_ row: [String: Any]) -> Bool {
        guard row["status"] as? String == "finished", let file = row["filename"] as? String, !file.isEmpty else { return false }
        return MediaRef.from(url: URL(fileURLWithPath: file))?.kind == .audio
    }

    /// What browse says a link is: a playlist's title and entries, or nil for a single video (or a MeTube without
    /// browse, which then gets the link as it is).
    static func browse(_ link: String) async throws -> (title: String, entries: [AudioEntry])? {
        // MeTube lists a playlist with the server's yt-dlp options, so a download archive there hides every video it has
        // downloaded before (a playlist already brought in lists as empty). Asked with the redownload preset, which
        // turns the archive off, so every video is listed and this app decides what is new; without it on a MeTube
        // that has no such preset.
        var reply: [String: Any]
        var withPreset = true
        do {
            reply = try await request("browse", post: ["url": link, "ytdl_options_presets": [redownloadPreset]])
        } catch let p as Problem where p.message.contains("answered 404") || p.message.contains("answered 405") {
            return nil
        } catch let p as Problem where p.message.contains("preset") {
            withPreset = false
            reply = try await request("browse", post: ["url": link])
        }
        guard reply["status"] as? String == "ok" else {
            // Not a playlist after all (a video link with a list= MeTube can't open): treated as the one video.
            if videoID(link) != nil { return nil }
            let why = said(reply).map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 } ?? "no reason given"
            throw Problem(message: "MeTube couldn't list the playlist's videos (it said: \(why))."
                          + (withPreset ? "" : " If MeTube has downloaded them all before, it needs a \"\(redownloadPreset)\" preset to list them again."))
        }
        let entries = (reply["entries"] as? [[String: Any]] ?? []).compactMap { e -> AudioEntry? in
            guard let u = e["url"] as? String, !u.isEmpty else { return nil }
            return AudioEntry(link: u, videoID: videoID(u), title: e["title"] as? String)
        }
        if entries.isEmpty { throw Problem(message: "MeTube found no videos in that playlist.") }
        return ((reply["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? singleAudioPlaylist, entries)
    }

    /// Gets a playlist's (or one video's) audio through MeTube into a music playlist named after it (a single video
    /// goes into "YouTube Audio"). Videos already in that playlist are skipped; one MeTube already has as audio is
    /// brought in without downloading again. Each track is added as it finishes, and a track that fails is reported
    /// without stopping the rest. Waits up to `wait` seconds; anything still downloading then is counted, and adding
    /// the link again picks it up. Throws only when nothing could start (not a link, MeTube not set up, a playlist it
    /// can't open).
    static func fetchAudio(_ typed: String, search: Bool = false, wait: TimeInterval = 540,
                           progress: ((Progress) -> Void)? = nil) async throws -> AudioOutcome {
        var link = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if search, let term = searchTerm(link) { link = term }
        else {
            guard let u = URL(string: link), ["http", "https"].contains(u.scheme), u.host != nil else {
                throw Problem(message: "That isn't a web link: \(link)")
            }
        }
        guard base != nil else { throw Problem(message: "MeTube isn't set up. Add its address in Settings, General, MeTube.") }
        progress?(Progress(title: nil, status: "Asking MeTube", fraction: nil))

        let list = playlistID(link)
        var name = singleAudioPlaylist, entries = [AudioEntry(link: link, videoID: videoID(link), title: nil)]
        // A video played from a playlist (watch?v=...&list=...) brings the playlist: MeTube is asked about the
        // playlist's own page, since it reads a watch page as the one video.
        let listPage = list.map { "https://www.youtube.com/playlist?list=" + $0 } ?? link
        if list != nil || link.contains("/playlist"), let found = try await browse(listPage) {
            name = found.title; entries = found.entries
        }
        let usedList = name == singleAudioPlaylist ? nil : list
        // A playlist made from this YouTube playlist before keeps its name (the operator may have renamed it).
        if let had = audioPlaylist(named: name, list: usedList) { name = had.name }
        var out = AudioOutcome(playlistName: name, playlistID: audioPlaylist(named: name, list: usedList)?.id)
        let (todo, already) = newEntries(entries, in: audioPlaylist(named: name, list: usedList))
        out.already = already
        if todo.isEmpty { return out }
        let total = todo.count
        func say(_ status: String, _ fraction: Double?) {
            progress?(Progress(title: name == singleAudioPlaylist ? todo.first?.title : name, status: status, fraction: fraction))
        }
        func label(_ e: AudioEntry, _ row: [String: Any]? = nil) -> String { row?["title"] as? String ?? e.title ?? e.link }

        // Brings one finished row's file in and adds it to the playlist.
        func take(_ row: [String: Any], _ e: AudioEntry) async throws {
            let title = label(e, row)
            guard let file = row["filename"] as? String, !file.isEmpty else { throw Problem(message: "\(title): MeTube finished with no file.") }
            let dir = musicDir(name)
            let rowID = (row["id"] as? String).flatMap { videoID("https://youtu.be/" + $0) }
            let to = trackFile(title: title, ext: URL(fileURLWithPath: file).pathExtension, videoID: e.videoID ?? rowID, in: dir,
                               playlist: audioPlaylist(named: name, list: usedList))
            guard let ref = MediaRef.from(url: to), ref.kind == .audio else {
                throw Problem(message: "\(title): .\(to.pathExtension) isn't audio this app plays.")
            }
            guard let enc = file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let from = URL(string: "download/" + enc, relativeTo: base) else { throw Problem(message: "\(title): bad file name.") }
            let (tmp, resp) = try await URLSession.shared.download(from: from)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                try? FileManager.default.removeItem(at: tmp)
                throw Problem(message: "\(title): MeTube answered \(code) for the file.", fileGone: code == 404)
            }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try place(tmp, at: to)
            out.playlistID = addTrack(ref, videoID: e.videoID ?? rowID, toPlaylist: name, list: usedList)
            out.added.append(title)
        }

        // Already downloaded as audio on the server (a re-run after the wait ran out, or the same video earlier):
        // brought in from there. A file MeTube no longer has is downloaded again.
        let listed = try await history()
        var toAdd: [AudioEntry] = []
        for (n, e) in todo.enumerated() {
            if let id = e.videoID, let row = listed.last(where: { $0.done && $0.row["id"] as? String == id && isAudioFile($0.row) })?.row {
                say("Bringing in \(n + 1) of \(total)", Double(n) / Double(total))
                do { try await take(row, e); continue } catch let p as Problem where p.fileGone {} catch {
                    out.problems.append(error.localizedDescription); continue
                }
            }
            toAdd.append(e)
        }

        // Sent one at a time, so each video's answer is its own and one refusal doesn't stop the rest.
        let before = Set(listed.compactMap { $0.row["timestamp"] as? Int })
        var waiting: [AudioEntry] = [], replies: [String: String] = [:]
        for (n, e) in toAdd.enumerated() {
            say("Sending \(n + 1) of \(toAdd.count) to MeTube", nil)
            var body: [String: Any] = ["url": e.link, "download_type": "audio", "format": audioFormat, "quality": "best"]
            do {
                var reply = try await request("add", post: body)
                if reply["status"] as? String == "error", isArchived(reply["msg"] as? String ?? "") {
                    body["ytdl_options_presets"] = [redownloadPreset]
                    do { reply = try await request("add", post: body) } catch let p as Problem where p.message.contains("preset") {
                        throw Problem(message: "\(label(e)): MeTube needs a \"\(redownloadPreset)\" preset to download this again.")
                    }
                }
                if reply["status"] as? String == "error" { throw Problem(message: "\(label(e)): \(said(reply) ?? "MeTube couldn't add it.")") }
                replies[e.link] = said(reply)
                waiting.append(e)
            } catch {
                out.problems.append(error.localizedDescription)
            }
        }

        // Watches MeTube's list until every sent video has finished or failed. A video is matched by its YouTube id
        // (new since this call began, or still downloading under an older time); a link without one by being an
        // audio download listed since this call began. A download that is in none of MeTube's lists for a moment
        // (between its queue and its done list, see `goneAfter`) is waited for, not taken as gone.
        var handled = Set<Int>(), quiet = [String: Int](), seenUnknown = false, followed = [String: Followed]()
        let deadline = Date().addingTimeInterval(wait)
        while !waiting.isEmpty {
            let now = try await history()
            var shares: [Double] = []
            for e in waiting {
                let rows = now.filter { r in
                    guard r.row["download_type"] as? String ?? "audio" == "audio" else { return false }
                    let t = r.row["timestamp"] as? Int ?? 0
                    if handled.contains(t) { return false }
                    if let id = e.videoID { return r.row["id"] as? String == id && (!before.contains(t) || !r.done) }
                    return !before.contains(t)
                }
                followed[e.link, default: Followed()].note(rows.map(\.row), fallback: label(e), ignoring: handled)
                let follow = followed[e.link]!
                if rows.isEmpty {
                    if follow.between { continue }
                    if !follow.removed.isEmpty {
                        out.problems.append(removedMessage(Array(follow.removed.values)))
                        waiting.removeAll { $0 == e }
                        continue
                    }
                    quiet[e.link, default: 0] += 1
                    if e.videoID == nil && seenUnknown || quiet[e.link]! >= 4 {
                        out.problems.append("\(label(e)): MeTube took it but didn't start a download" + (replies[e.link].map { " (it said: \($0))" } ?? "") + ".")
                        waiting.removeAll { $0 == e }
                    }
                    continue
                }
                if e.videoID == nil { seenUnknown = true }
                quiet[e.link] = 0
                let unfinished = rows.filter { !$0.done }
                if !unfinished.isEmpty || follow.between {
                    shares += unfinished.map { ($0.row["percent"] as? Double ?? 0) / 100 }
                    continue
                }
                if !follow.removed.isEmpty { out.problems.append(removedMessage(Array(follow.removed.values))) }
                for (row, _) in rows {
                    if let t = row["timestamp"] as? Int { handled.insert(t) }
                    if row["status"] as? String == "finished" {
                        do { try await take(row, e) } catch { out.problems.append(error.localizedDescription) }
                    } else {
                        out.problems.append("\(label(e, row)): \(row["msg"] as? String ?? row["error"] as? String ?? "failed")")
                    }
                }
                waiting.removeAll { $0 == e }
            }
            let finished = total - waiting.count
            say(waiting.isEmpty ? "Done" : "Downloading \(finished + 1) of \(total)",
                (Double(finished) + shares.reduce(0, +)) / Double(total))
            if waiting.isEmpty { break }
            guard Date() < deadline else { out.stillDownloading = waiting.count; break }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
        return out
    }
}
