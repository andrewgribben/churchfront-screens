import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What a text brought with it. Pictures are saved into the library's own Media folder (Media/Texts/<date>) as files
/// every screen can show: an iPhone's HEIC, and anything else that isn't a PNG or GIF, becomes an upright JPEG.
/// Claude is shown each picture and each PDF; nothing else is opened.
@MainActor
enum TextAttachments {
    struct Prepared {
        /// Saved pictures, in the order they were sent.
        var pictures: [String] = []
        /// What Claude is shown: pictures (small copies) and PDFs.
        var blocks: [[String: Any]] = []
        /// What was left out and why, in a sentence each, for Claude to pass on.
        var notes: [String] = []
    }

    static let pictureTypes: Set<String> = ["heic", "heif", "jpg", "jpeg", "png", "gif", "tif", "tiff", "webp", "bmp"]
    static let mostPictures = 20
    static let largestPDF = 15_000_000
    /// Free space kept on the library's disk: nothing is saved below it.
    static let spaceForPictures: Int64 = 500_000_000
    static let spaceForVideos: Int64 = 5_000_000_000
    /// Self-tests: a disk with this much free.
    static var freeSpaceForTests: Int64?

    /// Bytes free on the disk that holds the library's Media folder.
    static func freeSpace() -> Int64 {
        if let pretend = freeSpaceForTests { return pretend }
        let dir = Store.shared.root
        let v = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return max(v?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(v?.volumeAvailableCapacity ?? 0))
    }

    static func prepare(_ attachments: [IncomingText.Attachment], at date: Date) -> Prepared {
        var out = Prepared()
        let fm = FileManager.default
        let day = DateFormatter(); day.dateFormat = "yyyy-MM-dd"
        let time = DateFormatter(); time.dateFormat = "HHmmss"
        let dir = Store.shared.mediaDir.appendingPathComponent("Texts").appendingPathComponent(day.string(from: date))
        var n = 0
        for a in attachments {
            let ext = (a.path as NSString).pathExtension.lowercased()
            guard a.arrived else { out.notes.append("\(a.name) hadn't arrived on the Mac, so it was left out."); continue }
            if pictureTypes.contains(ext) || a.mime.hasPrefix("image/") {
                guard out.pictures.count < mostPictures else { out.notes.append("Only the first \(mostPictures) pictures were taken."); continue }
                guard freeSpace() > spaceForPictures else { out.notes.append("The library's disk is nearly full, so \(a.name) wasn't saved."); continue }
                n += 1
                let base = MeTube.folderName(((a.name as NSString).deletingPathExtension)).replacingOccurrences(of: "YouTube Audio", with: "Picture")
                let keep = ["png", "gif"].contains(ext)
                let to = dir.appendingPathComponent("\(time.string(from: date)) \(n) \(base)").appendingPathExtension(keep ? ext : "jpg")
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let from = URL(fileURLWithPath: a.path)
                let saved: Bool = {
                    if keep { return (try? fm.copyItem(at: from, to: to)) != nil || fm.fileExists(atPath: to.path) }
                    return jpeg(from, longest: 3840, quality: 0.9).map { (try? $0.write(to: to, options: .atomic)) != nil } ?? false
                }()
                guard saved, readable(to) else {
                    try? fm.removeItem(at: to)
                    out.notes.append("\(a.name) couldn't be read as a picture, so it was left out.")
                    continue
                }
                out.pictures.append(to.path)
                if let small = jpeg(to, longest: 1568, quality: 0.8) {
                    out.blocks.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": small.base64EncodedString()]])
                }
            } else if ext == "pdf" || a.mime == "application/pdf" {
                guard let d = try? Data(contentsOf: URL(fileURLWithPath: a.path)), d.count <= largestPDF else {
                    out.notes.append("\(a.name) is too large a PDF to read, so it was left out."); continue
                }
                out.blocks.append(["type": "document", "title": a.name, "source": ["type": "base64", "media_type": "application/pdf", "data": d.base64EncodedString()]])
            } else {
                out.notes.append("\(a.name) isn't a picture or a PDF, so it was left out.")
            }
        }
        return out
    }

    /// The picture as an upright JPEG no longer than `longest` on its long side. Reads everything ImageIO reads,
    /// HEIC included, and turns the picture the way its orientation tag says.
    static func jpeg(_ url: URL, longest: Int, quality: Double) -> Data? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: longest]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// Whether the file decodes as a picture with a size: what "it will show" means.
    static func readable(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return false }
        return (p[kCGImagePropertyPixelWidth] as? Int ?? 0) > 0 && (p[kCGImagePropertyPixelHeight] as? Int ?? 0) > 0
    }
}

/// YouTube downloads a text asked for. The call that starts one answers at once; the download runs on (it can take
/// minutes), and only a file that arrived whole and plays goes into the service, at the place chosen when it was
/// asked for. The sender hears when it starts (from Claude) and when it is added or has failed (from here). Nothing
/// is added while a service is live.
@MainActor
enum TextDownloads {
    typealias Outcome = AssistantTools.Outcome
    /// More videos than this in a playlist and the sender is asked first.
    static let longPlaylist = 10

    /// MeTube, replaced in self-tests.
    static var fetch: @MainActor (_ link: String) async throws -> [YouTubeVideo] = { try await MeTube.fetch($0, wait: 3600) }
    static var browse: @MainActor (_ link: String) async throws -> (title: String, entries: [MeTube.AudioEntry])? = { try await MeTube.browse($0) }
    static var ready: @MainActor () -> Bool = { MeTube.base != nil }
    /// How often a finished download checks whether the service is over.
    static var liveCheck: Duration = .seconds(5)

    /// Downloads still running, by request.
    private(set) static var running: [UUID: Int] = [:]
    static var busy: Bool { !running.isEmpty }

    /// The metube tool's download, for a text. `context` is the request it belongs to.
    static func start(_ input: [String: Any], request: UUID, to person: TextPerson, chat: String, texts: TextAsk) async -> Outcome {
        func no(_ text: String) -> Outcome { Outcome(text: text, isError: true) }
        let store = Store.shared
        let url = (input["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let vid = MeTube.videoID(url), list = MeTube.playlistID(url)
        guard vid != nil || list != nil else { return no("Only YouTube links are downloaded. Tell the sender this link was left alone.") }
        let which = input["which"] as? String
        if vid != nil, list != nil, which != "video", which != "playlist" {
            return no("This link has both a video and a playlist. If the message makes clear which the sender means, call again with which: \"video\" or \"playlist\"; otherwise ask the sender which, and download nothing yet.")
        }
        guard ready() else { return no("MeTube isn't set up on this Mac, so videos can't be downloaded. Tell the sender the operator has to set it up (Settings, General, MeTube).") }
        guard TextAttachments.freeSpace() > TextAttachments.spaceForVideos else {
            return no("The library's disk has less than 5 GB free, so nothing was downloaded. Tell the sender.")
        }
        let playlist: Playlist
        do {
            if let named = input["playlist"] as? String, !named.trimmingCharacters(in: .whitespaces).isEmpty { playlist = try AssistantTools.playlist(named) }
            else if let next = TextAsk.nextService() { playlist = next }
            else { return no("There is no upcoming service to add it to. Ask the sender which service.") }
        } catch { return no(error.localizedDescription) }
        let place: ServiceMedia.Place, shape: ServiceMedia.Shape
        do {
            place = try ServiceMedia.place(in: playlist, after: input["after"] as? String, before: input["before"] as? String)
            shape = try ServiceMedia.shape(input)
        } catch { return no(error.localizedDescription) }
        // A prepared slide may run the church's own lights macros, nothing else.
        if let bad = shape.macros.compactMap({ id in store.show.macros.first { $0.id == id } }).first(where: { !TextScope.lightsMacro($0) }) {
            return no("A text can put only the church's Lights macros on a slide, not \(bad.name).")
        }

        var links: [(link: String, title: String?)] = [(MeTube.link(url, which: which), nil)]
        var listTitle: String?
        if list != nil, vid == nil || which == "playlist" {
            do {
                guard let found = try await browse("https://www.youtube.com/playlist?list=" + list!) else { return no("MeTube couldn't open that playlist. Tell the sender.") }
                listTitle = found.title
                var seen = Set<String>()
                links = found.entries.filter { seen.insert($0.videoID ?? $0.link).inserted }.map { ($0.link, $0.title) }
            } catch { return no("\(error.localizedDescription) Tell the sender.") }
            guard !links.isEmpty else { return no("That playlist has no videos. Tell the sender.") }
            if links.count > longPlaylist, input["all"] as? Bool != true {
                return no("The playlist \(listTitle ?? "") has \(links.count) videos, which is a lot. Download nothing yet: ask the sender whether they want all \(links.count). When they say yes, call again with all: true.")
            }
        }

        running[request, default: 0] += 1
        let whereText = ServiceMedia.whereWords(place, in: playlist)
        let count = links.count
        Task { @MainActor in
            await run(links, listTitle: listTitle, playlistID: playlist.id, place: place, shape: shape, request: request, person: person, chat: chat, texts: texts)
        }
        Live.shared.log("Texts: downloading \(count) video\(count == 1 ? "" : "s") for \(person.name)")
        let what = listTitle.map { "\(count) video\(count == 1 ? "" : "s") from the playlist \($0)" } ?? "the video"
        return Outcome(text: "Started downloading \(what). The app adds \(count == 1 ? "it" : "them, in order,") to \(playlist.name) \(whereText) once the download is complete, and texts the sender itself then (or says why it failed). Tell the sender now that it has started, how many videos there are, and where \(count == 1 ? "it" : "they") will go. Don't call this again for the same link.",
                       summary: "Started downloading \(what)")
    }

    private static func run(_ links: [(link: String, title: String?)], listTitle: String?, playlistID: UUID, place: ServiceMedia.Place,
                            shape: ServiceMedia.Shape, request: UUID, person: TextPerson, chat: String, texts: TextAsk) async {
        let store = Store.shared, log = texts.log
        var got: [YouTubeVideo] = [], failed: [(name: String, why: String)] = []
        for l in links {
            let name = l.title ?? "The video"
            guard TextAttachments.freeSpace() > TextAttachments.spaceForVideos / 2 else { failed.append((name, "the library's disk is nearly full")); continue }
            do {
                let videos = try await fetch(l.link)
                var whole = 0
                for v in videos {
                    // Only a file that is there, has something in it and reads as a video with a length goes in.
                    let size = (try? FileManager.default.attributesOfItem(atPath: v.media.path)[.size] as? Int) ?? 0
                    let length = size > 0 ? await ServiceMedia.length(of: v.media.url) : nil
                    if length != nil { got.append(v); whole += 1 } else { failed.append((v.title, "the file didn't arrive whole")) }
                }
                if videos.isEmpty { failed.append((name, "nothing came back")) }
            } catch {
                failed.append((name, Self.reason(error)))
            }
        }
        // A finished download waits for the service to end before it touches the order.
        while TextScope.serviceLive { try? await Task.sleep(for: liveCheck) }

        var text: String
        // One video: the reason in its own sentences. Several: each by name with the short reason.
        let failedList = failed.map { "\($0.name) (\(Self.brief($0.why)))" }.joined(separator: "; ")
        let failedText = failed.isEmpty ? "" : " Failed: " + failedList + "."
        if got.isEmpty {
            text = links.count == 1 && failed.count == 1
                ? "The download failed. \(Self.sentences(failed[0].why)) Nothing was added to the service."
                : "The download failed: \(failedList). Nothing was added to the service."
        } else if let pl = store.playlist(playlistID) {
            var at = place
            var moved = ""
            if place.index(in: pl) == nil { at = .end; moved = " (the item it was to follow has gone, so it is at the end)" }
            let before = store.snapshot()
            let made = await ServiceMedia.insert(got.map { ($0.media, $0.title) }, into: playlistID, at: at, shape: shape)
            let after = store.snapshot()
            store.registerStep(before, name: "Text from \(person.name): added \(made.count == 1 ? made[0].name : "\(made.count) videos")", who: .ai)
            log.absorb(request, before: before, after: after)
            log.update(request) { $0.files.append(contentsOf: got.map(\.media.path)) }
            let whereText = ServiceMedia.whereWords(at, in: pl)
            if links.count == 1, made.count == 1 {
                text = "\u{201C}\(made[0].name)\u{201D} has downloaded and is in \(pl.name) \(whereText)\(moved)."
            } else {
                text = "\(made.count) of \(links.count) videos\(listTitle.map { " from \($0)" } ?? "") are in \(pl.name) \(whereText)\(moved), in order.\(failedText)"
            }
        } else {
            text = "The video downloaded, but the service it was for has gone, so it wasn't added. It is in the YouTube tab."
        }
        running[request] = (running[request] ?? 1) - 1
        if running[request] ?? 0 <= 0 { running[request] = nil }
        let allFailed = got.isEmpty
        log.update(request) { r in
            if running[request] == nil { r.status = allFailed && r.changes.isEmpty ? .failed : .done }
            if allFailed { r.problem = text } else if !failed.isEmpty { r.problem = "Failed: " + failedList }
            r.reply += (r.reply.isEmpty ? "" : "\n") + text
        }
        Live.shared.log("Texts: \(text)")
        await texts.say(text, to: person, chat: chat, about: "(the download finished)")
    }

    /// A failure's own words on one line, for a text.
    static func reason(_ error: Error) -> String {
        error.localizedDescription.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// A reason as whole sentences for a text: it starts with a capital and ends with a full stop. A long one keeps
    /// the sentences that fit; a single sentence longer than a text should be is cut between words, never inside one.
    static func sentences(_ why: String, limit: Int = 280) -> String {
        var s = why.trimmingCharacters(in: .whitespacesAndNewlines)
        if let f = s.first, f.isLowercase { s = f.uppercased() + s.dropFirst() }
        if let l = s.last, !".!?\u{2026}".contains(l) { s += "." }
        guard s.count > limit else { return s }
        var kept = ""
        for part in s.components(separatedBy: ". ") {
            let next = kept.isEmpty ? part : kept + ". " + part
            if next.count + 1 > limit { break }
            kept = next
        }
        if !kept.isEmpty { return kept.hasSuffix(".") ? kept : kept + "." }
        var words = s.prefix(limit - 1).split(separator: " ", omittingEmptySubsequences: false)
        if words.count > 1 { words.removeLast() }
        return words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;:")) + "\u{2026}"
    }

    /// A reason's first sentence without its full stop, to sit in brackets after a video's name.
    static func brief(_ why: String) -> String {
        var s = sentences(why.components(separatedBy: ". ").first ?? why, limit: 160)
        if s.hasSuffix(".") { s.removeLast() }
        if let f = why.first, f.isLowercase, let g = s.first { s = g.lowercased() + s.dropFirst() }
        return s
    }

    /// The app stopped while a download was running: the sender is told, so nothing is left half promised.
    static func closeInterrupted(_ log: TextRequestLog) -> [TextRequest] {
        let lost = log.requests.filter { $0.status == .downloading || $0.status == .working }
        for r in lost {
            log.update(r.id) { $0.status = .failed; $0.problem = "Screens restarted before this finished." }
        }
        return lost
    }
}
