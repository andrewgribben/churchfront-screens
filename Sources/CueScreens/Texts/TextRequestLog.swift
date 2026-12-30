import Foundation
import Observation

/// One texted request, or one blocked message, in Text Ask Claude's log: who, when, what they asked, what Claude
/// answered and exactly what was added or changed, with each thing as it was before and after so the request can be
/// taken back by itself later. A blocked message records only who and when, never its words.
struct TextRequest: Codable, Identifiable, Equatable {
    enum Status: String, Codable {
        case blocked        // the sender isn't on the list
        case waiting        // held until the service is over
        case working
        case downloading    // a YouTube download is still running
        case done
        case asked          // Claude asked the sender a question
        case refused        // something asked for is outside what a text may do
        case failed
        case undone
    }

    /// One presentation or playlist the request added (no `before`) or changed, stored whole.
    struct Change: Codable, Equatable {
        enum Kind: String, Codable { case presentation, playlist }
        var kind: Kind
        var id: UUID
        var name: String
        var before: Data?
        var after: Data
    }

    var id = UUID()
    var at = Date()
    var name: String
    var handle: String
    var status: Status
    var asked = ""
    var reply = ""
    /// What changed, in plain lines, for the list and the reply.
    var lines: [String] = []
    var changes: [Change] = []
    /// Files the request saved in the library's Media folder. Undo leaves them on disk.
    var files: [String] = []
    /// A failure or refusal, in the operator's words.
    var problem: String?
    var undoneAt: Date?
    /// What undo couldn't put back cleanly, and what it left.
    var undoNotes: [String] = []

    var canUndo: Bool { !changes.isEmpty && undoneAt == nil && status != .working && status != .downloading }
}

/// Text Ask Claude's log, kept on this Mac only (TextFiles), newest last, and the take-back of one request.
@Observable @MainActor
final class TextRequestLog {
    static let shared = TextRequestLog()
    static let file = "requests.json"
    static let limit = 300

    private(set) var requests: [TextRequest] = []
    /// The request open in Settings.
    var picked: UUID?

    init(load: Bool = true) { if load { requests = TextFiles.load([TextRequest].self, Self.file) ?? [] } }

    func save() { TextFiles.save(requests, Self.file) }

    @discardableResult func add(_ r: TextRequest) -> UUID {
        requests.append(r)
        if requests.count > Self.limit { requests.removeFirst(requests.count - Self.limit) }
        save()
        return r.id
    }

    func update(_ id: UUID, _ body: (inout TextRequest) -> Void) {
        guard let i = requests.firstIndex(where: { $0.id == id }) else { return }
        body(&requests[i])
        save()
    }

    func request(_ id: UUID) -> TextRequest? { requests.first { $0.id == id } }

    func clear() { requests = []; save() }

    // MARK: What a call changed

    /// Two versions of a presentation hold the same thing (the time it was last saved aside).
    nonisolated static func same(_ a: Presentation, _ b: Presentation) -> Bool {
        var x = a
        x.modified = b.modified
        return x == b
    }

    /// Adds what changed between two moments to a request: each presentation and playlist added or changed, as it
    /// was and as it is. Called around each tool call, so the operator's own edits made meanwhile aren't taken for
    /// the request's.
    func absorb(_ id: UUID, before: Store.Snapshot, after: Store.Snapshot) {
        guard let i = requests.firstIndex(where: { $0.id == id }) else { return }
        var r = requests[i]
        let enc = JSONEncoder()
        func note(_ kind: TextRequest.Change.Kind, _ oid: UUID, _ name: String, _ old: Data?, _ new: Data) {
            if let k = r.changes.firstIndex(where: { $0.kind == kind && $0.id == oid }) {
                r.changes[k].after = new; r.changes[k].name = name
            } else {
                r.changes.append(.init(kind: kind, id: oid, name: name, before: old, after: new))
            }
        }
        let was = Dictionary(before.presentations.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        for p in after.presentations {
            let old = was[p.id]
            if let old, Self.same(old, p) { continue }
            guard let new = try? enc.encode(p) else { continue }
            note(.presentation, p.id, p.name, old.flatMap { try? enc.encode($0) }, new)
            r.lines.append(contentsOf: Self.describe(old, p))
        }
        for pl in after.show.playlists {
            let old = before.show.playlists.first { $0.id == pl.id }
            if old == pl { continue }
            guard let new = try? enc.encode(pl) else { continue }
            note(.playlist, pl.id, pl.name, old.flatMap { try? enc.encode($0) }, new)
            r.lines.append(contentsOf: Self.describe(old, pl, presentations: after.presentations))
        }
        // A thing changed and then changed back is no change.
        r.changes.removeAll { $0.before == $0.after }
        requests[i] = r
        save()
    }

    /// What changed in a presentation, slide by slide, in plain words.
    static func describe(_ old: Presentation?, _ new: Presentation) -> [String] {
        func words(_ s: Slide) -> String {
            let t = s.plainText.replacingOccurrences(of: "\n", with: " / ")
            if !t.isEmpty { return "\u{201C}\(t.count > 70 ? String(t.prefix(69)) + "\u{2026}" : t)\u{201D}" }
            if let m = s.media { return m.name }
            return s.label.isEmpty ? "a blank slide" : s.label
        }
        let slides = new.groups.flatMap(\.slides)
        guard let old else {
            let n = slides.count
            return ["Added \(new.name) (\(n) slide\(n == 1 ? "" : "s"))"] + slides.prefix(12).enumerated().map { "  \($0.offset + 1). \(words($0.element))" }
        }
        var out: [String] = []
        if old.name != new.name { out.append("Renamed \(old.name) to \(new.name)") }
        let before = old.groups.flatMap(\.slides)
        let had = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let ids = Set(slides.map(\.id))
        for (n, s) in slides.enumerated() {
            guard let o = had[s.id] else { out.append("\(new.name): added slide \(n + 1), \(words(s))"); continue }
            if o == s { continue }
            if o.plainText != s.plainText { out.append("\(new.name), slide \(n + 1): \(words(o)) became \(words(s))") }
            else if o.media != s.media { out.append("\(new.name), slide \(n + 1): background \(s.media?.name ?? "removed")") }
            else if o.enabled != s.enabled { out.append("\(new.name), slide \(n + 1): switched \(s.enabled ? "on" : "off")") }
            else { out.append("\(new.name), slide \(n + 1): changed") }
        }
        for s in before where !ids.contains(s.id) { out.append("\(new.name): removed the slide \(words(s))") }
        if out.isEmpty { out.append("Changed \(new.name)") }
        return Array(out.prefix(20))
    }

    static func itemName(_ it: PlaylistItem, _ presentations: [Presentation]) -> String {
        switch it.kind {
        case .header(let h): return "the header \(h)"
        case .placeholder(let n): return "the placeholder \(n)"
        case .presentation(let id): return it.label ?? presentations.first { $0.id == id }?.name ?? "a presentation"
        case .media(let m): return m.name
        }
    }

    /// What changed in a playlist, item by item.
    static func describe(_ old: Playlist?, _ new: Playlist, presentations: [Presentation]) -> [String] {
        guard let old else { return ["Added the service \(new.name) (\(new.items.count) item\(new.items.count == 1 ? "" : "s"))"] }
        var out: [String] = []
        if old.name != new.name { out.append("Renamed the service \(old.name) to \(new.name)") }
        let had = Set(old.items.map(\.id)), has = Set(new.items.map(\.id))
        for (n, it) in new.items.enumerated() where !had.contains(it.id) {
            let after = n > 0 ? ", after \(itemName(new.items[n - 1], presentations))" : ", at the top"
            out.append("\(new.name): added \(itemName(it, presentations)) at \(n + 1)\(after)")
        }
        for it in old.items where !has.contains(it.id) { out.append("\(new.name): took out \(itemName(it, presentations))") }
        if out.isEmpty, old.items.map(\.id) != new.items.map(\.id) { out.append("\(new.name): changed the order") }
        if out.isEmpty { out.append("Changed the service \(new.name)") }
        return out
    }

    // MARK: Taking one request back

    /// Takes back one request, whenever it was made: what it added comes out, and what it changed goes back to how
    /// it was, each only where it is still as the request left it. Anything edited since is left alone and named in
    /// the notes that come back; so is anything on screen now. Files it saved stay on disk. One undo step.
    @discardableResult func undo(_ id: UUID) -> [String] {
        guard let r = request(id), r.canUndo else { return [] }
        let store = Store.shared, dec = JSONDecoder()
        let air = AskLive.OnAir.now()
        let onScreen = Set([air.slide?.presentationID, air.announcement?.presentationID].compactMap { $0 })
        let snapshot = store.snapshot()
        var notes: [String] = []
        // What was put back (or needs no more doing) and what was left for another try.
        var settled = Set<UUID>()
        var left = false
        store.withoutUndo {
            // Playlists first: an added presentation's item comes out of the order before the presentation goes.
            for c in r.changes where c.kind == .playlist {
                guard let after = try? dec.decode(Playlist.self, from: c.after) else { continue }
                let before = c.before.flatMap { try? dec.decode(Playlist.self, from: $0) }
                guard let now = store.playlist(c.id) else { notes.append("\(c.name) has been deleted since."); settled.insert(c.id); continue }
                if air.item?.playlistID == c.id { notes.append("\(now.name) has an item on screen now, so it was left as it is. Undo again after the service."); left = true; continue }
                guard let before else {
                    if now == after { store.editShow { $0.playlists.removeAll { $0.id == c.id } } }
                    else { notes.append("The service \(now.name) was changed by hand since, so it was left in place.") }
                    settled.insert(c.id)
                    continue
                }
                settled.insert(c.id)
                if now == after { store.editShow { s in if let i = s.playlists.firstIndex(where: { $0.id == c.id }) { s.playlists[i] = before } }; continue }
                // Changed by hand since: only this request's own items are touched, and the rest of the order stays.
                var items = now.items
                let had = Set(before.items.map(\.id)), has = Set(after.items.map(\.id))
                for it in after.items where !had.contains(it.id) {
                    guard let k = items.firstIndex(where: { $0.id == it.id }) else { continue }
                    if items[k] == it { items.remove(at: k) }
                    else { notes.append("\(Self.itemName(it, store.presentations)) in \(now.name) was changed by hand since, so it was left.") }
                }
                for (n, it) in before.items.enumerated() where !has.contains(it.id) && !items.contains(where: { $0.id == it.id }) {
                    // Back after the item it used to follow, when that is still there; otherwise at the end.
                    let prev = before.items[..<n].last { p in items.contains { $0.id == p.id } }
                    if let prev, let k = items.firstIndex(where: { $0.id == prev.id }) { items.insert(it, at: k + 1) }
                    else if n == 0 { items.insert(it, at: 0) }
                    else { items.append(it); notes.append("\(Self.itemName(it, store.presentations)) went back at the end of \(now.name): the order has changed since.") }
                }
                var name = now.name
                if now.name == after.name { name = before.name }
                store.editShow { s in if let i = s.playlists.firstIndex(where: { $0.id == c.id }) { s.playlists[i].items = items; s.playlists[i].name = name } }
                if before.items.map(\.id).filter(has.contains) != after.items.map(\.id).filter(had.contains) {
                    notes.append("\(now.name) was changed by hand since, so its order was left as it is now.")
                }
            }
            for c in r.changes where c.kind == .presentation {
                guard let after = try? dec.decode(Presentation.self, from: c.after) else { continue }
                let before = c.before.flatMap { try? dec.decode(Presentation.self, from: $0) }
                guard let now = store.presentation(c.id) else {
                    if before != nil { notes.append("\(c.name) has been deleted since, so it wasn't put back.") }
                    settled.insert(c.id)
                    continue
                }
                if onScreen.contains(c.id) { notes.append("\(now.name) is on screen now, so it was left as it is. Undo again once it is off screen."); left = true; continue }
                guard Self.same(now, after) else {
                    notes.append("\(now.name) was edited by hand since, so it was left as it is now.")
                    settled.insert(c.id)
                    continue
                }
                if let before { store.update(before); settled.insert(c.id) }
                else {
                    let used = store.show.playlists.filter { pl in pl.items.contains { if case .presentation(c.id) = $0.kind { return true }; return false } }
                    if used.isEmpty { store.delete(c.id); settled.insert(c.id) }
                    else { notes.append("\(now.name) is still in \(used.map(\.name).joined(separator: ", ")), so it was kept."); left = true }
                }
            }
        }
        store.registerStep(snapshot, name: "Undid the text from \(r.name)")
        if !r.files.isEmpty {
            let n = r.files.count
            notes.append("\(n) file\(n == 1 ? "" : "s") it saved \(n == 1 ? "is" : "are") still in the library's Media folder.")
        }
        // Anything left because it is on screen can be undone later: only what was settled leaves the request.
        update(id) {
            $0.changes.removeAll { settled.contains($0.id) }
            $0.undoNotes = notes
            if !left || $0.changes.isEmpty { $0.undoneAt = Date(); $0.status = .undone; $0.changes = [] }
        }
        Live.shared.log("Texts: undid the request from \(r.name)" + (left ? " (some of it was left)" : ""))
        return notes
    }
}
