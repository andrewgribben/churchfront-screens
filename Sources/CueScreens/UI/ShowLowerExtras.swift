import SwiftUI
import AppKit

// Show's lower panel's Bibles and YouTube tabs, beside Media and Audio. Bibles is the Bible sheet's own view
// (BibleSheet, embedded). YouTube is where videos downloaded through MeTube live: a grid of them with their
// thumbnails, and one field that both searches them and downloads a new link or the top match for some words.

/// The Bible sheet in the lower panel: pick versions (side by side too), type a reference, Return puts it on screen
/// in the scripture theme.
struct BiblePane: View {
    var body: some View {
        BibleSheet(embedded: true)
            .background(Signal.surface)
    }
}

/// The downloads started from the YouTube tab, kept while the app runs so switching tabs doesn't lose them. A
/// finished one leaves the list: its video is in the grid, picked.
@MainActor @Observable
final class YouTubeDownloads {
    static let shared = YouTubeDownloads()

    struct Job: Identifiable {
        let id = UUID()
        var asked: String
        var videoID: String?
        var title: String?
        var status: String
        var fraction: Double?
        var failed: String?
    }

    var jobs: [Job] = []
    /// The video picked in the grid: the one just downloaded or found, or the last one clicked.
    var selected: UUID?

    /// Gets a link's video, or the top YouTube match for some words, through MeTube. A video already downloaded
    /// is picked instead of downloaded again.
    func start(_ typed: String) {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        let vid = MeTube.videoID(typed)
        if let vid, jobs.contains(where: { $0.videoID == vid && $0.failed == nil }) { return }
        jobs.removeAll { $0.failed != nil && ($0.asked == typed || (vid != nil && $0.videoID == vid)) }
        let job = Job(asked: typed, videoID: vid, status: "Starting")
        jobs.insert(job, at: 0)
        let id = job.id
        Task { @MainActor in
            do {
                let had = Set(Store.shared.show.youtube.filter(\.fileExists).map(\.id))
                let videos = try await MeTube.fetch(typed, search: true) { p in
                    self.update(id) { j in j.title = p.title ?? j.title; j.status = p.status; j.fraction = p.fraction }
                }
                self.jobs.removeAll { $0.id == id }
                self.selected = videos.first?.id
                let names = videos.map(\.title).joined(separator: ", ")
                Live.shared.log(videos.allSatisfy { had.contains($0.id) } ? "YouTube: already downloaded \(names)" : "YouTube: downloaded \(names)")
            } catch {
                self.update(id) { j in j.failed = error.localizedDescription }
                Live.shared.log("YouTube: \(error.localizedDescription)")
            }
        }
    }

    func dismiss(_ id: UUID) { jobs.removeAll { $0.id == id } }

    private func update(_ id: UUID, _ change: (inout Job) -> Void) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { change(&jobs[i]) }
    }
}

/// YouTube's own still for a video (i.ytimg.com/vi/<id>/mqdefault.jpg, the 320x180 "medium" thumbnail the YouTube
/// Data API lists for every video), kept in Media/YouTube/Thumbnails so the grid shows it offline.
@MainActor @Observable
final class YouTubeThumbs {
    static let shared = YouTubeThumbs()
    private var images: [String: NSImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    private static func file(_ id: String) -> URL { Store.shared.youTubeDir.appendingPathComponent("Thumbnails/\(id).jpg") }

    /// The still for a YouTube link's video; nil until it has loaded, and for other sites.
    func image(id: String, link: String) -> NSImage? {
        guard !id.isEmpty, MeTube.videoID(link) == id else { return nil }
        if let i = images[id] { return i }
        if asked.insert(id).inserted { Task { await self.load(id: id, link: link) } }
        return nil
    }

    func load(_ v: YouTubeVideo) async { await load(id: v.videoID, link: v.link) }

    func load(id: String, link: String) async {
        guard !id.isEmpty, MeTube.videoID(link) == id, images[id] == nil else { return }
        let file = Self.file(id)
        if !FileManager.default.fileExists(atPath: file.path), let url = URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") {
            guard let (data, resp) = try? await URLSession.shared.data(from: url),
                  (resp as? HTTPURLResponse)?.statusCode == 200, NSImage(data: data) != nil else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file)
        }
        if let i = NSImage(contentsOf: file) { images[id] = i }
    }
}

/// The YouTube videos this library has downloaded, as a grid: click plays one on the media layer (once, holding
/// its last frame), drag puts it on a slide. The field at the top narrows the grid as you type; a link, or
/// words with no match here, download with Return.
struct YouTubePane: View {
    enum Scope: String, CaseIterable { case all = "All", service = "This service" }
    enum Order: String, CaseIterable { case newest = "Newest", title = "Title" }

    @AppStorage(MeTube.addressKey) private var address = ""
    @AppStorage("youtubeTileWidth") private var tileWidth = 180.0
    @AppStorage("youtubeOrder") private var order: Order = .newest
    @State private var scope: Scope = .all
    @State private var typed = ""
    @State private var viewOptions = false
    @State private var removing: YouTubeVideo?
    @State private var hovered: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var downloads = YouTubeDownloads.shared
    var thumbs = YouTubeThumbs.shared
    var store = Store.shared
    var live = Live.shared
    var library = MediaLibrary.shared

    #if DEBUG
    init(typedForTest: String = "") { _typed = State(initialValue: typedForTest) }
    #else
    init() {}
    #endif

    private var metubeReady: Bool { MeTube.parse(address) != nil }
    private var text: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isLink: Bool { !text.isEmpty && MeTube.searchTerm(text) == nil }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Hairline()
            content
        }
        .background(Signal.surface)
        .alert("Remove \u{201C}\(removing?.title ?? "")\u{201D}?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Cancel", role: .cancel) { removing = nil }
            Button("Move to Trash", role: .destructive) { if let v = removing { remove(v) }; removing = nil }
        } message: {
            Text("Slides that play it will have nothing to play.")
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Signal.inkSubtle)
                TextField("Search, or paste a YouTube link", text: $typed)
                    .textFieldStyle(.plain).font(Signal.sans(13))
                    .onSubmit { submit() }
                    .onExitCommand { typed = "" }
                    .accessibilityLabel("Search downloads or add a video")
                if !typed.isEmpty {
                    Button { typed = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Signal.inkSubtle) }
                        .buttonStyle(.plain).help("Clear")
                }
            }
            .padding(.horizontal, 9).frame(height: 28).frame(maxWidth: 460)
            .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
            .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.line))
            if !text.isEmpty {
                Button(isLink ? "Download" : "Download top match") { download() }
                    .buttonStyle(.signalPrimary).disabled(!metubeReady)
                    .help(metubeReady ? (isLink ? "Download this link" : "Download YouTube's first result for these words") : "Set up MeTube in Settings first")
            }
            Spacer(minLength: 8)
            if !metubeReady {
                Button("Set up MeTube…") { UIState.shared.openSettings(.general) }.buttonStyle(.plain)
                    .font(Signal.sans(12)).foregroundStyle(Signal.accent)
            }
            Text(countText).font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).monospacedDigit()
            Button { viewOptions.toggle() } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 12))
                    .foregroundStyle(scope == .all ? Signal.inkMuted : Signal.accent)
            }
            .buttonStyle(.plain).help("Filter, sort and thumbnail size").accessibilityLabel("View options")
            .popover(isPresented: $viewOptions, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Show", selection: $scope) { ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented)
                    Picker("Sort", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented)
                    HStack { Text("Size"); Slider(value: $tileWidth, in: 130...260) }
                }
                .font(Signal.sans(12)).padding(12).frame(width: 260)
            }
        }
        .padding(.horizontal, 12).frame(height: 40)
        .background(Signal.surfaceHeader)
    }

    private var countText: String {
        let all = store.show.youtube.count, shown = videos.count
        if all == 0 { return "" }
        return shown == all ? "\(all) video\(all == 1 ? "" : "s")" : "\(shown) of \(all)"
    }

    // MARK: The grid

    /// The videos the field, the filter and the sort leave. A pasted link narrows to that video.
    var videos: [YouTubeVideo] {
        var list = store.show.youtube
        if scope == .service { let paths = servicePaths; list = list.filter { paths.contains($0.media.path) } }
        if !text.isEmpty {
            if let vid = MeTube.videoID(text) { list = list.filter { $0.videoID == vid } }
            else if isLink { list = list.filter { $0.link == text } }
            else {
                let words = text.split(separator: " ").map(String.init)
                list = list.filter { v in words.allSatisfy { v.title.localizedCaseInsensitiveContains($0) } }
            }
        }
        if order == .title { list.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
        else { list.sort { $0.added > $1.added } }
        return list
    }

    /// Files played by the current service's slides.
    private var servicePaths: Set<String> {
        guard let pl = store.currentPlaylist else { return [] }
        var out = Set<String>()
        for item in pl.items {
            guard case .presentation(let id) = item.kind, let p = store.presentation(id) else { continue }
            for g in p.groups { for s in g.slides { if let m = s.media { out.insert(m.path) } } }
        }
        return out
    }

    @ViewBuilder private var content: some View {
        let list = videos, jobs = downloads.jobs
        if list.isEmpty && jobs.isEmpty {
            VStack(spacing: 10) {
                Text(emptyText).font(Signal.sans(13)).foregroundStyle(Signal.inkSubtle)
                if !text.isEmpty && !isLink {
                    Button("Search YouTube in the browser") { searchInBrowser() }.buttonStyle(.plain)
                        .font(Signal.sans(12)).foregroundStyle(Signal.accent)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                        ForEach(jobs) { jobTile($0) }
                        ForEach(list) { tile($0).id($0.id) }
                    }
                    .padding(12)
                }
                .onChange(of: downloads.selected) { _, id in
                    if let id { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) } }
                }
            }
        }
    }

    private var emptyText: String {
        if !text.isEmpty {
            if MeTube.videoID(text) != nil || isLink { return "Not downloaded yet. Press Return to download it." }
            return "No downloads match \u{201C}\(text)\u{201D}. Press Return to download the top match."
        }
        if scope == .service { return "No YouTube videos in this service" }
        return "No YouTube videos yet. Paste a link above."
    }

    private func isLive(_ v: YouTubeVideo) -> Bool { live.media?.path == v.media.path }

    private func picture(_ v: YouTubeVideo) -> NSImage? { thumbs.image(id: v.videoID, link: v.link) ?? library.thumb(v.media) }

    private func tile(_ v: YouTubeVideo) -> some View {
        let onAir = isLive(v), picked = downloads.selected == v.id, missing = !v.fileExists
        return VStack(alignment: .leading, spacing: 6) {
            Color.black.aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let img = picture(v) {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "play.rectangle").font(.system(size: 22)).foregroundStyle(Signal.inkSubtle)
                    }
                }
                .clipped()
            .opacity(missing ? 0.4 : 1)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            // Red only for on air; the picked video takes the accent.
            .overlay(RoundedRectangle(cornerRadius: 5)
                .stroke(onAir ? Signal.program : (picked ? Signal.accent : (hovered == v.id ? Signal.inkSubtle : Signal.line)),
                        lineWidth: onAir ? 3 : (picked ? 2 : 1)).padding(-1))
            .overlay(alignment: .bottomTrailing) {
                Group {
                    if missing { Text("File missing") } else if let d = library.duration(v.media) { Text(MediaLibrary.time(d)) }
                }
                .font(Signal.mono(10)).foregroundStyle(.white)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.6))).padding(4)
            }
            Text(v.title).font(Signal.sans(12, picked || onAir ? .semibold : .regular))
                .foregroundStyle(picked || onAir ? Signal.ink : Signal.inkMuted)
                .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? v.id : (hovered == v.id ? nil : hovered) }
        .onTapGesture {
            downloads.selected = v.id
            if missing { downloads.start(v.link) } else { live.perform(.playMedia(v.media)) }
        }
        .slideCommand(SlideCommand(title: v.title, media: v.media))
        .contextMenu { menu(v) }
        .help(missing ? "\(v.title)\nThe file is gone. Click to download it again." : v.title)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(v.title + (onAir ? ", on air" : "") + (missing ? ", file missing" : ""))
        .accessibilityAddTraits(.isButton)
    }

    private func jobTile(_ j: YouTubeDownloads.Job) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.black.aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let vid = j.videoID, let img = thumbs.image(id: vid, link: j.asked) {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fill).opacity(0.5)
                    }
                    if j.failed != nil {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 20)).foregroundStyle(Signal.warning)
                    }
                }
                .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Signal.line).padding(-1))
            .overlay(alignment: .bottom) {
                if j.failed == nil {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(j.status + (j.fraction.map { " \(Int($0 * 100))%" } ?? "")).font(Signal.sans(11)).foregroundStyle(.white)
                        if let x = j.fraction { ProgressView(value: x).controlSize(.small) } else { ProgressView().progressViewStyle(.linear).controlSize(.small) }
                    }
                    .padding(8)
                }
            }
            .overlay(alignment: .topTrailing) {
                if j.failed != nil {
                    Button { downloads.dismiss(j.id) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.8)) }
                        .buttonStyle(.plain).padding(6).help("Dismiss")
                }
            }
            Text(j.failed ?? j.title ?? j.asked).font(Signal.sans(12)).foregroundStyle(j.failed != nil ? Signal.warning : Signal.inkMuted)
                .lineLimit(2, reservesSpace: true).frame(maxWidth: .infinity, alignment: .leading)
                .help(j.failed ?? j.asked)
        }
    }

    @ViewBuilder private func menu(_ v: YouTubeVideo) -> some View {
        if v.fileExists {
            Button("Play") { downloads.selected = v.id; live.perform(.playMedia(v.media)) }
            if let pl = store.currentPlaylist {
                Button("Add to \(pl.name)") { store.insertMediaSlides([v.media], into: pl.id, at: nil, addToBin: false) }
            }
        } else if !v.link.isEmpty {
            Button("Download again") { downloads.selected = v.id; downloads.start(v.link) }
        }
        Divider()
        if let u = URL(string: v.link), !v.link.isEmpty { Button("Open on the web") { NSWorkspace.shared.open(u) } }
        if v.fileExists { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([v.media.url]) } }
        Divider()
        Button("Remove…", role: .destructive) { removing = v }
    }

    // MARK: Adding and removing

    /// Return: a link always goes to MeTube (it is found if already here); words only when nothing here matches.
    private func submit() {
        guard !text.isEmpty, metubeReady else { return }
        if isLink || videos.isEmpty { download() }
    }

    private func download() {
        guard !text.isEmpty else { return }
        downloads.start(text)
        typed = ""
    }

    private func remove(_ v: YouTubeVideo) {
        if v.fileExists { try? FileManager.default.trashItem(at: v.media.url, resultingItemURL: nil) }
        store.editShow { $0.youtube.removeAll { $0.id == v.id } }
        if downloads.selected == v.id { downloads.selected = nil }
    }

    /// YouTube's own public search page in the operator's browser; the app itself never searches YouTube.
    private func searchInBrowser() {
        var c = URLComponents(string: "https://www.youtube.com/results")!
        c.queryItems = [URLQueryItem(name: "search_query", value: text)]
        if let u = c.url { NSWorkspace.shared.open(u) }
    }
}
