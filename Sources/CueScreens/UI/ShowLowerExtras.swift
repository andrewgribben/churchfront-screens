import SwiftUI
import AppKit

// Show's lower panel's Bibles and YouTube tabs, beside Media and Audio. Both are the app's existing features in a
// tab: the Bible sheet's own view (BibleSheet, embedded) and the MeTube download behind Media's "Video from a
// link". Nothing here reads a Bible or downloads by itself.

/// The Bible sheet in the lower panel: pick versions (side by side too), type a reference, Return puts it on screen
/// in the scripture theme.
struct BiblePane: View {
    var body: some View {
        BibleSheet(embedded: true)
            .background(Signal.surface)
    }
}

/// The downloads started from the YouTube tab, kept while the app runs so switching tabs doesn't lose them.
@MainActor @Observable
final class YouTubeDownloads {
    static let shared = YouTubeDownloads()

    struct Job: Identifiable {
        let id = UUID()
        var asked: String
        var title: String?
        var status: String
        var fraction: Double?
        var done: [MediaRef] = []
        var failed: String?
        var finished: Bool { !done.isEmpty || failed != nil }
    }

    var jobs: [Job] = []

    /// Starts one download through MeTube: a link, or words for the first YouTube match. The files land in the
    /// media bin when MeTube finishes.
    func start(_ typed: String) {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        let job = Job(asked: typed, status: "Starting")
        jobs.insert(job, at: 0)
        let id = job.id
        Live.shared.log("MeTube: downloading \(typed)")
        Task { @MainActor in
            do {
                let refs = try await MeTube.fetch(typed, search: true) { p in
                    self.update(id) { j in j.title = p.title ?? j.title; j.status = p.status; j.fraction = p.fraction }
                }
                self.update(id) { j in j.done = refs; j.status = "In the media bin"; j.fraction = 1 }
                Live.shared.log("MeTube: added \(refs.map(\.name).joined(separator: ", "))")
            } catch {
                self.update(id) { j in j.failed = error.localizedDescription; j.status = "Not downloaded" }
                Live.shared.log("MeTube: \(error.localizedDescription)")
            }
        }
    }

    func clearFinished() { jobs.removeAll(where: \.finished) }

    private func update(_ id: UUID, _ change: (inout Job) -> Void) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { change(&jobs[i]) }
    }
}

/// Download a video through the church's MeTube server: paste a link, or type words for the first YouTube match,
/// and watch it come in. Finished videos are in the media bin, ready to play from here or from Media.
struct YouTubePane: View {
    @AppStorage(MeTube.addressKey) private var address = ""
    @State private var typed = ""
    var downloads = YouTubeDownloads.shared
    var live = Live.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if MeTube.parse(address) == nil {
                VStack(alignment: .leading, spacing: 8) {
                    Text("YouTube downloads go through your own MeTube server.").font(Signal.sans(13, .semibold))
                    Text("Add its address in Settings, General, MeTube. Only download videos you have the right to use.")
                        .font(Signal.bodySm).foregroundStyle(Signal.inkMuted)
                    Button("Open Settings") { UIState.shared.openSettings(.general) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                HStack(spacing: 8) {
                    TextField("Paste a video link, or type words to get the top YouTube match", text: $typed)
                        .textFieldStyle(.roundedBorder).font(Signal.sans(14))
                        .onSubmit { download() }
                    Button("Search on YouTube") { searchInBrowser() }
                        .help("Opens YouTube's search in your web browser, to find a video and copy its link")
                        .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty || MeTube.searchTerm(typed) == nil)
                    Button("Download") { download() }.buttonStyle(.signalPrimary)
                        .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Words download the first match. Only download videos the church has the right to use.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                if downloads.jobs.isEmpty {
                    Text("Downloads show here with their progress, and land in the media bin when they finish.")
                        .font(Signal.bodySm).foregroundStyle(Signal.inkSubtle)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    HStack {
                        Caps("Downloads", color: Signal.inkMuted)
                        Spacer()
                        if downloads.jobs.contains(where: \.finished) {
                            Button("Clear finished") { downloads.clearFinished() }.buttonStyle(.plain)
                                .font(Signal.sans(11)).foregroundStyle(Signal.accent)
                        }
                    }
                    ScrollView {
                        VStack(spacing: 6) { ForEach(downloads.jobs) { row($0) } }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Signal.surface)
    }

    private func row(_ j: YouTubeDownloads.Job) -> some View {
        HStack(spacing: 10) {
            Image(systemName: j.failed != nil ? "exclamationmark.triangle.fill" : (j.done.isEmpty ? "arrow.down.circle" : "checkmark.circle.fill"))
                .foregroundStyle(j.failed != nil ? Signal.warning : (j.done.isEmpty ? Signal.inkMuted : Signal.success))
            VStack(alignment: .leading, spacing: 3) {
                Text(j.done.first?.name ?? j.title ?? j.asked).font(Signal.sans(13, .semibold)).lineLimit(1)
                if let f = j.failed {
                    Text(f).font(Signal.sans(11)).foregroundStyle(Signal.warning).lineLimit(2)
                } else if j.done.isEmpty {
                    HStack(spacing: 8) {
                        if let x = j.fraction { ProgressView(value: x).frame(maxWidth: 220) } else { ProgressView().controlSize(.small) }
                        Text(j.status + (j.fraction.map { " \(Int($0 * 100))%" } ?? "")).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                    }
                } else {
                    Text(j.status).font(Signal.sans(11)).foregroundStyle(Signal.inkMuted)
                }
            }
            Spacer()
            if let m = j.done.first {
                Button("Play") { live.perform(.playMedia(m)) }
                    .help("Play it on the media layer now")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
    }

    private func download() {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        downloads.start(t)
        typed = ""
    }

    /// YouTube's own public search page in the operator's browser; the app itself never searches YouTube.
    private func searchInBrowser() {
        var c = URLComponents(string: "https://www.youtube.com/results")!
        c.queryItems = [URLQueryItem(name: "search_query", value: typed.trimmingCharacters(in: .whitespacesAndNewlines))]
        if let u = c.url { NSWorkspace.shared.open(u) }
    }
}
