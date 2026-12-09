import Foundation

/// Song search for Claude: find a song's words on the web, then have the app build the song from them
/// (create_presentation with lyrics_match). The words themselves stay in the app: Claude sees each match's
/// first line and the sections the app would make, never the whole lyric, so it can't retype a song.
@MainActor
enum SongSearchTools {
    typealias Outcome = AssistantTools.Outcome

    nonisolated static let names = ["search_lyrics"]
    static func handles(_ name: String) -> Bool { names.contains(name) }

    nonisolated(unsafe) static let definitions: [[String: Any]] = [[
        "name": "search_lyrics", "eager_input_streaming": true,
        "description": """
            Find a song's words on the web (LRCLIB, a free open lyrics database) for the church to project under \
            its CCLI licence. Returns songs already in the library with that title first (reuse those instead of \
            making a copy), then web matches: each has a match id, title, artist, album, its first line and the \
            sections the app would make. Pick the match whose artist and first line fit the song the operator \
            means, then call create_presentation with lyrics_match set to its id; the app fetches the words and \
            lays them out. Nothing is changed by this tool.
            """,
        "input_schema": ["type": "object", "properties": [
            "title": ["type": "string", "description": "The song's title"],
            "artist": ["type": "string", "description": "Artist or writer, to narrow it down"],
        ], "required": ["title"]],
    ]]

    static func run(_ name: String, _ input: [String: Any]) async throws -> Outcome {
        let title = (input["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = (input["artist"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw AssistantTools.ToolError(message: "Give the song's title.") }
        let library = SongSearch.inLibrary(title).map { ["id": $0.id.uuidString, "name": $0.name] }
        let (matches, problems) = await SongSearch.search(title: title, artist: artist)
        let found: [[String: Any]] = matches.map { m in
            let shaped = SongShaper.shape(m.words ?? "")
            let p = SongShaper.song(shaped.text, name: m.title)
            var o: [String: Any] = ["match": m.id, "title": m.title, "artist": m.artist, "source": m.source,
                                    "first_line": SongShaper.tidy(p.groups.first?.slides.first?.plainText.components(separatedBy: "\n").first ?? ""),
                                    "sections": SongShaper.order(p)]
            if !m.album.isEmpty { o["album"] = m.album }
            return o
        }
        var out: [String: Any] = ["in_library": library, "matches": found]
        if !problems.isEmpty { out["problems"] = problems }
        let summary = library.isEmpty ? "Found \(found.count) for \(title)" : "\(title) is already in the library"
        return Outcome(text: AssistantTools.json(out), summary: summary)
    }

    /// create_presentation's lyrics and lyrics_match: the song built from pasted or found words. Nil when
    /// neither is given.
    static func song(_ input: [String: Any]) async throws -> Presentation? {
        let pasted = (input["lyrics"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let matchID = (input["lyrics_match"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard !pasted.isEmpty || !matchID.isEmpty else { return nil }
        let words = pasted.isEmpty ? try await SongSearch.words(for: matchID) : pasted
        let lines = input["lines_per_slide"] as? Int ?? 0
        let shaped = SongShaper.shape(words, maxLines: lines)
        let match = matchID.isEmpty ? nil : SongSearch.match(matchID)
        let given = (input["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        var ccli = shaped.ccli
        if ccli.author.isEmpty { ccli.author = match?.artist ?? "" }
        return SongShaper.song(shaped.text, name: given.isEmpty ? (shaped.title.isEmpty ? match?.title ?? "" : shaped.title) : given, ccli: ccli)
    }
}
