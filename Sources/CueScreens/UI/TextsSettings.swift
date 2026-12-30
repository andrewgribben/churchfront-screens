import SwiftUI
import AppKit

/// Settings, Texts: Text Ask Claude. A switch (off until the operator turns it on), the Messages account people
/// text, what macOS has allowed, who may text, and what has been asked, each request with what it changed and an
/// Undo of its own. Everything here is the operator's: none of it is in the library, and no tool Claude has can
/// read or change it.
struct TextsSettings: View {
    var texts = TextAsk.shared
    var log = TextRequestLog.shared
    @State private var account = ""
    @State private var accountNote: String?
    @State private var name = ""
    @State private var handle = ""
    @State private var addNote: String?
    /// The request shown at the right.
    private var pick: UUID? {
        get { log.picked }
        nonmutating set { log.picked = newValue }
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PageHeader(eyebrow: "Settings", title: "Texts") {
                        HStack(spacing: 10) {
                            StatusChip(texts.status.words, tone(texts.status))
                                .help(help(texts.status))
                            Toggle("Text Ask Claude", isOn: Binding(get: { texts.settings.enabled }, set: { texts.setEnabled($0) }))
                                .toggleStyle(.switch).controlSize(.small)
                                .help("Approved people text this Mac's Messages account, and Claude prepares what they ask")
                        }
                    }
                    setup
                    people
                    activity
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            InspectorColumn(width: 340) { detail }
        }
        .onAppear { account = TextHandle.display(texts.settings.account); texts.refreshPermissions() }
        .onChange(of: texts.settings.account) { account = TextHandle.display(texts.settings.account) }
    }

    private func tone(_ s: TextAsk.Status) -> StatusChip.Tone {
        switch s {
        case .off: .off
        case .watching, .working: .good
        case .waiting, .noAccount, .noAccess, .noDatabase: .warn
        }
    }

    private func help(_ s: TextAsk.Status) -> String {
        switch s {
        case .off: "Texts aren't being read"
        case .noAccount: "Give the account people text"
        case .noDatabase: "The Messages database can't be read. The activity log says why."
        case .noAccess: "macOS hasn't given Screens Full Disk Access, so it can't read Messages"
        case .watching: "Reading new texts as they arrive"
        case .waiting: "Holding texts until the service is over or the sender has finished typing"
        case .working: "Claude is working on a text"
        }
    }

    // MARK: Account and permissions

    private var setup: some View {
        KitPanel(padded: false) {
            VStack(spacing: 0) {
                row("Account") {
                    HStack(spacing: 8) {
                        if let n = accountNote { Text(n).font(Signal.sans(11)).foregroundStyle(Signal.warning) }
                        TextField("", text: $account, prompt: Text("Apple ID email or number"))
                            .textFieldStyle(.roundedBorder).font(Signal.sans(12)).frame(width: 260)
                            .onSubmit { saveAccount() }
                            .accessibilityLabel("Account")
                        Button("Save") { saveAccount() }
                            .disabled((TextHandle.normalise(account) ?? "") == texts.settings.account && !account.isEmpty)
                            .fixedSize()
                    }
                }
                .help("The address on this Mac's Messages that people text. Texts sent to any other address are ignored.")
                Hairline()
                row("Reading Messages") {
                    HStack(spacing: 8) {
                        badge(texts.databaseAccess, allowed: "Allowed", denied: "Needs Full Disk Access", other: texts.databasePath.isEmpty ? "No database" : "Not checked")
                        if texts.databaseAccess == .denied {
                            Button("Open Privacy Settings") { open("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") }
                        }
                    }
                }
                .help("macOS keeps Messages behind Full Disk Access. Screens only reads it, and only new texts.")
                Hairline()
                row("Sending replies") {
                    HStack(spacing: 8) {
                        badge(texts.automation, allowed: texts.looksInstalled ? "Allowed" : "Test copy", denied: "Not allowed", other: "Not asked")
                        if texts.looksInstalled, texts.automation == .notAsked || texts.automation == .unknown {
                            Button("Ask macOS") { texts.askForAutomation() }.help("macOS asks whether Screens may control Messages. Messages has to be open.")
                        }
                        if texts.automation == .denied {
                            Button("Open Privacy Settings") { open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") }
                        }
                    }
                }
                .help(texts.looksInstalled ? "Replies go out through Messages, which macOS allows under Automation." : "A test copy never sends a real message: replies are only kept.")
                Hairline()
                row("Claude key") {
                    HStack(spacing: 8) {
                        Badge(text: texts.hasKey ? "Connected" : "No key", tone: texts.hasKey ? .success : .warning, dot: true)
                        if !texts.hasKey { OpenSettingsButton(title: "Connections", page: .connections) }
                    }
                }
                .help("Texts use the same Claude API key as Ask Claude, and the church instructions.")
            }
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 12) {
            Text(label).font(Signal.sans(13))
            Spacer(minLength: 12)
            content()
        }
        .padding(.horizontal, 14).frame(minHeight: 40)
        .contentShape(Rectangle())
    }

    private func badge(_ s: TextPermissions.State, allowed: String, denied: String, other: String) -> Badge {
        switch s {
        case .allowed: Badge(text: allowed, tone: .success, dot: true)
        case .denied: Badge(text: denied, tone: .warning, dot: true)
        case .notAsked, .unknown: Badge(text: other, tone: .neutral, dot: true)
        }
    }

    private func open(_ link: String) { if let u = URL(string: link) { NSWorkspace.shared.open(u) } }

    private func saveAccount() {
        accountNote = texts.setAccount(account)
        if accountNote == nil { account = TextHandle.display(texts.settings.account) }
    }

    // MARK: Approved people

    private var people: some View {
        let list = texts.settings.people
        return KitPanel(title: "Approved people", note: list.isEmpty ? nil : "\(list.count)", padded: false) {
            VStack(spacing: 0) {
                if list.isEmpty {
                    Text("Nobody yet").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 40)
                    Hairline()
                }
                ForEach(list) { p in
                    HStack(spacing: 12) {
                        Text(p.name).font(Signal.sans(13)).lineLimit(1)
                        Spacer(minLength: 12)
                        Text(TextHandle.display(p.handle)).font(Signal.mono(12)).foregroundStyle(Signal.inkMuted).lineLimit(1)
                        Button { texts.removePerson(p.id) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.signalQuiet).help("Remove \(p.name): their texts are blocked from now on")
                            .accessibilityLabel("Remove \(p.name)")
                    }
                    .padding(.horizontal, 14).frame(height: 40)
                    Hairline()
                }
                HStack(spacing: 8) {
                    TextField("", text: $name, prompt: Text("Name")).textFieldStyle(.roundedBorder).font(Signal.sans(12)).frame(width: 170)
                        .accessibilityLabel("Name")
                    TextField("", text: $handle, prompt: Text("Phone number or Apple ID email")).textFieldStyle(.roundedBorder).font(Signal.sans(12))
                        .onSubmit { add() }
                        .accessibilityLabel("Phone number or Apple ID email")
                    if let n = addNote { Text(n).font(Signal.sans(11)).foregroundStyle(Signal.warning).fixedSize() }
                    Button("Add") { add() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || handle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 14).frame(height: 46)
            }
        }
        .help("Only these people reach Claude. Anyone else is blocked and gets no reply.")
    }

    private func add() {
        addNote = texts.addPerson(name: name, handle: handle)
        if addNote == nil { name = ""; handle = "" }
    }

    // MARK: Activity

    private var activity: some View {
        let list = Array(log.requests.suffix(40).reversed())
        return KitPanel(title: "Activity", padded: false) {
            Button("Clear") { log.clear(); pick = nil }.buttonStyle(.signalLink).font(Signal.sans(11)).disabled(list.isEmpty)
                .help("Empty the list. Requests can't be undone from here afterwards.")
        } content: {
            VStack(spacing: 0) {
                if list.isEmpty {
                    Text("Nothing yet").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 40)
                }
                ForEach(list) { r in
                    Button { pick = r.id } label: {
                        HStack(spacing: 10) {
                            Text(Self.when(r.at)).font(Signal.mono(11)).foregroundStyle(Signal.inkSubtle).frame(width: 92, alignment: .leading)
                            Text(r.status == .blocked ? TextHandle.display(r.handle) : r.name).font(Signal.sans(13)).lineLimit(1)
                                .frame(width: 130, alignment: .leading)
                            Text(r.status == .blocked ? "" : AskClaude.short(r.asked.isEmpty ? "Pictures" : r.asked))
                                .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).lineLimit(1)
                            Spacer(minLength: 8)
                            Self.badge(r)
                        }
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(pick == r.id ? Signal.accentSoft : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(r.status == .blocked ? "Blocked" : r.name), \(Self.when(r.at))")
                    Hairline()
                }
            }
        }
    }

    static func when(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "d MMM HH:mm"
        return f.string(from: d)
    }

    static func badge(_ r: TextRequest) -> Badge {
        switch r.status {
        case .blocked: Badge(text: "Blocked", tone: .warning)
        case .waiting: Badge(text: "Waiting", tone: .neutral)
        case .working: Badge(text: "Working", tone: .accent)
        case .downloading: Badge(text: "Downloading", tone: .accent)
        case .done: Badge(text: r.changes.isEmpty && r.undoneAt == nil ? "Answered" : "Changed", tone: .success)
        case .asked: Badge(text: "Asked back", tone: .neutral)
        case .refused: Badge(text: "Refused", tone: .warning)
        case .failed: Badge(text: "Failed", tone: .danger)
        case .undone: Badge(text: "Undone", tone: .neutral)
        }
    }

    // MARK: One request

    @ViewBuilder private var detail: some View {
        if let r = pick.flatMap({ log.request($0) }) {
            InspectorTitle(eyebrow: Self.when(r.at), title: r.status == .blocked ? TextHandle.display(r.handle) : r.name)
            Self.badge(r).help(r.status == .blocked ? "Not on the approved list. Nothing was read or answered." : "")
            if r.status != .blocked {
                part("Asked", r.asked.isEmpty ? "Pictures only" : r.asked)
                if !r.reply.isEmpty { part("Replied", r.reply) }
                if let p = r.problem { part("Problem", p, tone: Signal.warning) }
                if !r.lines.isEmpty { part("Changed", r.lines.joined(separator: "\n")) }
                if !r.files.isEmpty { part("Files saved", r.files.map { ($0 as NSString).lastPathComponent }.joined(separator: "\n")) }
                if !r.undoNotes.isEmpty { part(r.undoneAt == nil ? "Left as it is" : "Undone", r.undoNotes.joined(separator: "\n")) }
                else if r.undoneAt != nil { part("Undone", Self.when(r.undoneAt!)) }
                if r.canUndo {
                    PillButton(title: "Undo this request", height: Signal.controlMD) { log.undo(r.id) }
                        .help("Takes out what this text added and puts back what it changed. Anything edited by hand since is left alone. Edit, Undo brings it back.")
                }
            }
        } else if !log.requests.isEmpty {
            Text("Select a request").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
        }
    }

    private func part(_ label: String, _ text: String, tone: Color = Signal.ink) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(label)
            Text(text).font(Signal.sans(12)).foregroundStyle(tone).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
