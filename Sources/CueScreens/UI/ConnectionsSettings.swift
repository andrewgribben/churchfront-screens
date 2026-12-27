import SwiftUI
import AppKit

/// Settings, Connections. Claude works in CueScreens from the Claude app through the connector, and from Edit's
/// Ask Claude panel with the church's Claude API key. Two optional keys: OpenAI for generated graphics, and Claude
/// for Ask Claude and for making slides from a song's audio.
struct ConnectionsSettings: View {
    @State private var connectorNote: String?
    @State private var claudeKey = Keychain.get(Keychain.anthropic) != nil
    @State private var advanced = false
    @State private var model = AssistantPrefs.claudeModel
    @State private var saved = false
    @State private var askModel = AssistantPrefs.askModel
    @State private var askSaved = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Connector") {
                    if Connector.claudeAppReady && Connector.claudeConnectorOutOfDate {
                        Badge(text: "Out of date", tone: .warning, dot: true)
                    } else {
                        Badge(text: Connector.claudeAppReady ? "Added" : "Not added", tone: Connector.claudeAppReady ? .success : .warning, dot: true)
                    }
                }
                HStack {
                    PillButton(title: Connector.claudeAppReady && Connector.claudeConnectorOutOfDate ? "Update in Claude" : "Add to Claude",
                               height: Signal.controlMD) { addToClaude() }
                    Button("Show the file") { revealConnector() }.buttonStyle(.signalLink)
                }
                if let n = connectorNote { Text(n).font(.caption).foregroundStyle(.secondary) }
                Text("Run \(AppIdentity.name) from the Claude app on your own Claude account. Claude opens an install window; choose Install. Then ask Claude things like \"build Sunday's service\" and it works in \(AppIdentity.name). When Claude wants to delete something, \(AppIdentity.name) asks you first.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Claude") }

            Section {
                OpenAIKeyCard()
            } header: { Text("Graphics, with an OpenAI API key") }

            Section {
                if claudeKey {
                    LabeledContent("Claude API key") { Badge(text: "Connected", tone: .success, dot: true) }
                    Button("Remove key") { Keychain.set(Keychain.anthropic, ""); claudeKey = false }
                } else {
                    ClaudeKeyCard { claudeKey = true }
                }
                Text("Optional. Ask Claude (Command K, in Edit and Show) uses it to make changes you type. When Churchfront Tracks plays a song \(AppIdentity.name) doesn't have, \(AppIdentity.name) can also write its slides from the song's audio. Both are billed to the church's Anthropic account.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Ask Claude and slides from audio") }

            Section {
                LabeledContent("Model") {
                    HStack {
                        TextField("", text: $askModel, prompt: Text(AssistantPrefs.askModelDefault)).frame(width: 200)
                        Button("Save") {
                            AssistantPrefs.askModel = askModel.trimmingCharacters(in: .whitespaces)
                            askModel = AssistantPrefs.askModel
                            askSaved = true
                        }
                        if askSaved { Text("Saved").foregroundStyle(.secondary) }
                    }
                }
                Text("Ask Claude works only in this library, with the same tools as the connector, and looks things up on the web when a request needs it. Changing what is on air, deleting, going live, streaming and sending to other devices ask you first; going live asks twice.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Ask Claude") }

            Section {
                ChurchInstructionsBox()
            }

            Section {
                DisclosureGroup("Advanced: Claude model", isExpanded: $advanced) {
                    TextField("Claude model, for slides from audio", text: $model)
                    HStack {
                        Button("Save") {
                            AssistantPrefs.claudeModel = model.trimmingCharacters(in: .whitespaces)
                            saved = true
                        }
                        if saved { Text("Saved").foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func addToClaude() {
        guard let file = Connector.connectorFile else { connectorNote = "The connector file is missing from this copy of the app."; return }
        guard let claude = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") else {
            connectorNote = "The Claude app isn't installed. Get it at claude.com/download, then try again."
            return
        }
        NSWorkspace.shared.open([file], withApplicationAt: claude, configuration: NSWorkspace.OpenConfiguration())
        connectorNote = "Claude is showing the install window. Choose Install."
    }

    private func revealConnector() {
        if let f = Connector.connectorFile { NSWorkspace.shared.activateFileViewerSelecting([f]) }
    }
}

/// The church's standing instructions for Claude (`ShowConfig.churchInstructions`): a box of plain text, saved in
/// the library with Save. Ask Claude and the connector add it to what Claude is told (ChurchInstructions).
struct ChurchInstructionsBox: View {
    @State private var text = Store.shared.show.churchInstructions
    @State private var saved = false
    private var stored: String { Store.shared.show.churchInstructions }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Church instructions")
            TextEditor(text: $text)
                .font(Signal.sans(12))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 180, maxHeight: 320)
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.lineStrong))
                .accessibilityLabel("Church instructions")
                .onChange(of: text) { _, _ in saved = false }
            HStack {
                Button("Save") {
                    let new = ChurchInstructions.clean(text)
                    if new != stored { Store.shared.editShow { $0.churchInstructions = new } }
                    text = new
                    saved = true
                }
                .disabled(ChurchInstructions.clean(text) == stored)
                if saved { Text("Saved").foregroundStyle(.secondary) }
            }
        }
        .help("Your church's rules for Claude. Ask Claude and the Claude app follow them on every request.")
        // A change made elsewhere (the connector, undo) shows here unless the box holds unsaved typing.
        .onChange(of: stored) { old, new in if ChurchInstructions.clean(text) == old { text = new } }
    }
}

/// A Claude API key, checked with Anthropic before it is saved (slides from audio).
struct ClaudeKeyCard: View {
    var onConnected: () -> Void = {}
    @State private var key = ""
    @State private var checking = false
    @State private var result: (ok: Bool, message: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Get a key at console.anthropic.com: add credit under Billing, then create a key under API keys.")
                .font(Signal.bodySm).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            SecureField("sk-ant-...", text: $key)
                .textFieldStyle(.plain).font(Signal.sans(12))
                .padding(.horizontal, 10).frame(height: Signal.controlMD)
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.lineStrong))
                .onSubmit { save() }
            HStack(spacing: 10) {
                // Reads the clipboard itself, so pasting works from a remote desktop too.
                PrimaryButton(title: "Paste key and connect", height: Signal.controlSM) {
                    let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    guard !clip.isEmpty else { result = (false, "The clipboard is empty. Copy the key first."); return }
                    key = clip
                    save()
                }
                .disabled(checking)
                PillButton(title: "Connect", height: Signal.controlSM) { save() }.disabled(checking || key.isEmpty)
                if checking { ProgressView().controlSize(.small) }
                Link("Get a key", destination: URL(string: "https://console.anthropic.com/settings/keys")!).font(Signal.bodySm)
            }
            if let r = result, !r.ok {
                Text(r.message).font(Signal.bodySm).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true)
            }
            Text("Kept in this Mac's keychain, never in your library or show files.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
    }

    private func save() {
        guard !key.isEmpty else { return }
        checking = true
        Task {
            result = await Connector.saveClaudeKey(key)
            checking = false
            if result?.ok == true { key = ""; onConnected() }
        }
    }
}
/// saved, with a Paste key button that reads the clipboard directly.
struct OpenAIKeyCard: View {
    @State private var connected = Keychain.get(Keychain.openAI) != nil
    @State private var key = ""
    @State private var checking = false
    @State private var result: (ok: Bool, message: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if connected {
                HStack(spacing: 10) {
                    Badge(text: "Connected", tone: .success, dot: true)
                    Spacer()
                    Button("Remove key") { Keychain.set(Keychain.openAI, ""); connected = false; result = nil }
                }
                ImageModelPicker()
            } else {
                Text("Claude builds the service; OpenAI draws the pictures (title art, backgrounds, announcement graphics). Get a key at platform.openai.com: add credit under Billing, then create a key under API keys. It's OpenAI's developer account, separate from ChatGPT.")
                    .font(Signal.bodySm).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                SecureField("sk-...", text: $key)
                    .textFieldStyle(.plain).font(Signal.sans(12))
                    .padding(.horizontal, 10).frame(height: Signal.controlMD)
                    .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(Signal.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(Signal.lineStrong))
                    .onSubmit { save() }
                HStack(spacing: 10) {
                    PrimaryButton(title: "Paste key and connect", height: Signal.controlSM) {
                        let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        guard !clip.isEmpty else { result = (false, "The clipboard is empty. Copy the key first."); return }
                        key = clip
                        save()
                    }
                    .disabled(checking)
                    PillButton(title: "Connect", height: Signal.controlSM) { save() }.disabled(checking || key.isEmpty)
                    if checking { ProgressView().controlSize(.small) }
                    Link("Get a key", destination: URL(string: "https://platform.openai.com/api-keys")!).font(Signal.bodySm)
                }
            }
            if let r = result, !r.ok {
                Text(r.message).font(Signal.bodySm).foregroundStyle(Signal.warning).fixedSize(horizontal: false, vertical: true)
            }
            Text("Kept in this Mac's keychain, never in your library or show files.").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Signal.surface))
        .overlay(RoundedRectangle(cornerRadius: Signal.rMD).stroke(Signal.line))
    }

    private func save() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        guard k.hasPrefix("sk-") else { result = (false, "That doesn't look like an OpenAI API key. They start with sk-."); return }
        checking = true
        Task {
            // The models list is free to ask for and proves the key works.
            var req = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
            req.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization")
            let status = (try? await URLSession.shared.data(for: req)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode } ?? 0
            checking = false
            switch status {
            case 200:
                Keychain.set(Keychain.openAI, k)
                key = ""; connected = true; result = (true, "")
            case 401: result = (false, "OpenAI didn't accept that key. Check it at platform.openai.com, API keys.")
            case 403: result = (false, "That key isn't allowed here. Check its project's permissions at platform.openai.com.")
            case 0: result = (false, "Couldn't reach OpenAI. Check the internet connection.")
            default: result = (false, "OpenAI answered \(status). Try again in a moment.")
            }
        }
    }
}


/// Which OpenAI image model draws the graphics, picked from the models this key can use (asked of
/// OpenAI when the page opens), so a new or renamed model shows up without an app update.
struct ImageModelPicker: View {
    @State private var models: [String] = []
    @State private var choice = AssistantPrefs.imageModel
    @State private var loading = false
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Picker("Image model", selection: $choice) {
                    ForEach(options, id: \.self) { Text(Self.describe($0)).tag($0) }
                }
                .onChange(of: choice) { _, v in AssistantPrefs.imageModel = v }
                if loading { ProgressView().controlSize(.small) }
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.signalQuiet).help("Ask OpenAI again which image models this key can use")
            }
            Text(note ?? "Each image is billed to this OpenAI account. Sunburst is OpenAI's higher quality model, Flare its faster one.")
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
        }
        .task { await load() }
    }

    /// The models found, with the one in use kept even if OpenAI didn't list it.
    private var options: [String] { models.contains(choice) ? models : [choice] + models }

    static func describe(_ id: String) -> String {
        if id.hasSuffix("-sunburst") { return id + "  (higher quality)" }
        if id.hasSuffix("-flare") { return id + "  (faster)" }
        return id
    }

    private func load() async {
        guard let key = Keychain.get(Keychain.openAI) else { return }
        loading = true
        defer { loading = false }
        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = o["data"] as? [[String: Any]] else {
            note = "Couldn't ask OpenAI for its image models just now. The one shown is what \(AppIdentity.name) uses."
            return
        }
        let ids = list.compactMap { $0["id"] as? String }.filter { $0.hasPrefix("gpt-image") || $0.hasPrefix("dall-e") }
        models = ids.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        note = models.isEmpty ? "This key doesn't list any image models. Check the project's model access at platform.openai.com." : nil
    }
}
