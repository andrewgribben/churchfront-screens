import AppKit
import SwiftUI

/// Records the next key pressed as a command's new shortcut, for Settings, Shortcuts. While it records, the key
/// handler (KeyControl) and the menus leave the key alone; Escape stops without a change.
@MainActor
@Observable
final class ShortcutRecorder {
    static let shared = ShortcutRecorder()
    /// What a key is being recorded for: a menu command, a song section, or a macro (Edit, Macros).
    enum Target: Hashable {
        case command(KeyMap.Command)
        case section(SectionHotkeys.Section)
        case macro(UUID)
    }
    /// What is being recorded.
    private(set) var recording: Target?
    /// Why the last key pressed couldn't be used, and for what.
    private(set) var warning: (target: Target, text: String)?
    @ObservationIgnored private var monitor: Any?

    func start(_ c: KeyMap.Command) { start(.command(c)) }

    func start(_ t: Target) {
        stop()
        warning = nil
        recording = t
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            MainActor.assumeIsolated { ShortcutRecorder.shared.take(e) ? nil : e }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
    }

    func clearWarning() { warning = nil }

    /// Takes one key press while recording. True when the press was used (saved, refused with a warning, or Escape).
    @discardableResult
    func take(_ e: NSEvent) -> Bool {
        guard let t = recording else { return false }
        if e.keyCode == 53 { stop(); return true }                           // Escape: no change
        do {
            switch t {
            case .command(let c):
                guard let combo = KeyMap.Combo(event: e) else {
                    throw AssistantTools.ToolError(message: "Use a letter, number or punctuation key, with Command or Control.")
                }
                try KeyMap.setKey(combo, for: c)
            case .section(let s):
                // The key as typed without Shift, as the section keys ignore it.
                guard let ch = e.characters(byApplyingModifiers: [])?.lowercased(), ch.count == 1, let k = ch.first else {
                    throw AssistantTools.ToolError(message: "Use a letter or punctuation key.")
                }
                try SectionHotkeys.setKey(k, flags: e.modifierFlags, for: s)
            case .macro(let id):
                let store = Store.shared
                let k = try MacroKeys.recorded(e, for: id, in: store.show.macros)
                store.editShow { s in if let i = s.macros.firstIndex(where: { $0.id == id }) { s.macros[i].key = k } }
            }
            warning = nil
        } catch {
            warning = (t, (error as? AssistantTools.ToolError)?.message ?? "\(error)")
        }
        stop()
        return true
    }
}

/// Settings, Shortcuts: every menu command with its key, then the song sections' single keys. Click a key to record a new one; a key another command or
/// the Mac already uses is refused with the reason. Each changed key can go back to its default, and Reset to
/// ProPresenter defaults puts every one back. Kept per Mac.
struct ShortcutsSettings: View {
    var custom = CustomKeys.shared
    var recorder = ShortcutRecorder.shared

    var body: some View {
        let rows = KeyMap.shortcuts
        Form {
            Section {
                Text("Wherever \(AppIdentity.name) has the same command, a new Mac starts with ProPresenter 7's key, so a trained operator's hands already know it. Click a key to type a new one with Command or Control (Escape stops). Changes are kept on this Mac.")
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(custom.changedCount == 0 ? "Every key is the default." : "\(custom.changedCount) changed.")
                        .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                    Spacer()
                    Button("Reset to ProPresenter defaults") { recorder.stop(); recorder.clearWarning(); custom.resetAll() }
                        .disabled(custom.changedCount == 0)
                        .help("Every command back on its default key: ProPresenter 7's where it has the same command")
                }
            }
            Section("Menu commands") {
                ForEach(rows, id: \.command) { s in row(s) }
            }
            Section {
                ForEach(SectionHotkeys.defaults, id: \.section) { d in sectionRow(d.section, default: d.key) }
            } header: {
                Text("Song sections")
            } footer: {
                Text("One key on its own jumps to that section of the live song: the next time it starts after the slide on air, else its first. A plain Verse, Chorus or Bridge is number 1. The keys work outside text boxes and the slide editor, as ProPresenter's group keys do; numbers are left to Show mode's macros.")
                    .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
            Section("Keys that don't change") {
                Text("Right, down or space: next slide. Left or up: previous. Clear keys, as in ProPresenter 7: F1 all (the video input stays up), F2 slide, F3 media, F4 props, F5 audio, F6 messages, F7 announcements, F12 logo. Command up and down change playlist item. In Show mode the number keys and each macro's own key run macros. Command M minimizes. Help lists every key.")
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onDisappear { recorder.stop() }
    }

    /// A song section's row: its key, recorded and reset like a command's.
    private func sectionRow(_ s: SectionHotkeys.Section, default def: Character) -> some View {
        let target = ShortcutRecorder.Target.section(s)
        let recording = recorder.recording == target
        let warning = recorder.warning?.target == target ? recorder.warning?.text : nil
        let key = SectionHotkeys.key(for: s)
        let changed = key != def
        let defKey = String(def).uppercased()
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(s.title).font(Signal.sans(13))
                Spacer(minLength: 8)
                Text(changed ? "was \(defKey), ProPresenter's" : "ProPresenter").font(Signal.sans(changed ? 11 : 10)).foregroundStyle(Signal.inkSubtle)
                keyButton(recording ? "Type a key…" : String(key).uppercased(), recording: recording,
                          help: recording ? "Type the new key, on its own; Escape stops" : "Click, then type a new key for \(s.title)",
                          label: "\(s.title) key, \(String(key).uppercased())") { recording ? recorder.stop() : recorder.start(target) }
                Button { recorder.clearWarning(); custom.setSection(s, nil) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.signalQuiet)
                    .disabled(!changed)
                    .opacity(changed ? 1 : 0.3)
                    .help("Back to \(defKey)")
                    .accessibilityLabel("Reset \(s.title) to \(defKey)")
            }
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(Signal.sans(11)).foregroundStyle(Signal.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func keyButton(_ text: String, recording: Bool, help: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(Signal.sans(12, .medium))
                .foregroundStyle(recording ? Signal.accent : Signal.ink)
                .frame(minWidth: 170, alignment: .center)
                .padding(.vertical, 4).padding(.horizontal, 8)
                .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(recording ? Signal.accentSoft : Signal.surfaceSunken))
                .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(recording ? Signal.accent : Signal.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(label)
    }

    private func row(_ s: KeyMap.Shortcut) -> some View {
        let target = ShortcutRecorder.Target.command(s.command)
        let recording = recorder.recording == target
        let warning = recorder.warning?.target == target ? recorder.warning?.text : nil
        let def = KeyMap.defaultShortcut(s.command)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.menu).font(Signal.sans(13))
                    Text(s.does).font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle).lineLimit(1)
                }
                Spacer(minLength: 8)
                if s.isCustom {
                    Text("was \(def.keys)\(def.proPresenter ? ", ProPresenter's" : "")").font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
                } else if s.proPresenter {
                    Text("ProPresenter").font(Signal.sans(10)).foregroundStyle(Signal.inkSubtle)
                }
                keyButton(recording ? "Type a key…" : s.keys, recording: recording,
                          help: recording ? "Type the new key with Command or Control; Escape stops" : "Click, then type a new key for \(s.menu)",
                          label: "\(s.menu) shortcut, \(s.keys)") { recording ? recorder.stop() : recorder.start(s.command) }
                Button { recorder.clearWarning(); custom.set(s.command, nil) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.signalQuiet)
                    .disabled(!s.isCustom)
                    .opacity(s.isCustom ? 1 : 0.3)
                    .help("Back to \(def.keys)")
                    .accessibilityLabel("Reset \(s.menu) to \(def.keys)")
            }
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(Signal.sans(11)).foregroundStyle(Signal.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
