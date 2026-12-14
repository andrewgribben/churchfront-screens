import AppKit
import SwiftUI

/// Records the next key pressed as a command's new shortcut, for Settings, Shortcuts. While it records, the key
/// handler (KeyControl) and the menus leave the key alone; Escape stops without a change.
@MainActor
@Observable
final class ShortcutRecorder {
    static let shared = ShortcutRecorder()
    /// The command whose key is being recorded.
    private(set) var recording: KeyMap.Command?
    /// Why the last key pressed couldn't be used, and for which command.
    private(set) var warning: (command: KeyMap.Command, text: String)?
    @ObservationIgnored private var monitor: Any?

    func start(_ c: KeyMap.Command) {
        stop()
        warning = nil
        recording = c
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
        guard let c = recording else { return false }
        if e.keyCode == 53 { stop(); return true }                           // Escape: no change
        // A modifier on its own is still being held for the key that follows.
        guard let combo = KeyMap.Combo(event: e) else {
            warning = (c, "Use a letter, number or punctuation key, with Command or Control.")
            stop()
            return true
        }
        do {
            try KeyMap.setKey(combo, for: c)
            warning = nil
        } catch {
            warning = (c, (error as? AssistantTools.ToolError)?.message ?? "\(error)")
        }
        stop()
        return true
    }
}

/// Settings, Shortcuts: every menu command with its key. Click a key to record a new one; a key another command or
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
                    Text(custom.overrides.isEmpty ? "Every key is the default." : "\(custom.overrides.count) changed.")
                        .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted)
                    Spacer()
                    Button("Reset to ProPresenter defaults") { recorder.stop(); recorder.clearWarning(); custom.resetAll() }
                        .disabled(custom.overrides.isEmpty)
                        .help("Every command back on its default key: ProPresenter 7's where it has the same command")
                }
            }
            Section("Menu commands") {
                ForEach(rows, id: \.command) { s in row(s) }
            }
            Section("Keys that don't change") {
                Text("Right, down or space: next slide. Left or up: previous. Clear keys, as in ProPresenter 7: F1 all (the video input stays up), F2 slide, F3 media, F4 props, F5 audio, F6 messages, F7 announcements, F12 logo. Section keys, as in ProPresenter: A S D F G H Verse 1 to 6, C X Z Chorus 1 to 3, B N M Bridge 1 to 3, P Pre-Chorus, T Tag, I Intro, E Ending, O Outro. Command up and down change playlist item. In Show mode the number keys run macros. Command M minimizes. Help lists every key.")
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onDisappear { recorder.stop() }
    }

    private func row(_ s: KeyMap.Shortcut) -> some View {
        let recording = recorder.recording == s.command
        let warning = recorder.warning?.command == s.command ? recorder.warning?.text : nil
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
                Button { recording ? recorder.stop() : recorder.start(s.command) } label: {
                    Text(recording ? "Type a key…" : s.keys)
                        .font(Signal.mono(12))
                        .foregroundStyle(recording ? Signal.accent : Signal.ink)
                        .frame(minWidth: 170, alignment: .center)
                        .padding(.vertical, 4).padding(.horizontal, 8)
                        .background(RoundedRectangle(cornerRadius: Signal.rSM).fill(recording ? Signal.accentSoft : Signal.surfaceSunken))
                        .overlay(RoundedRectangle(cornerRadius: Signal.rSM).stroke(recording ? Signal.accent : Signal.line))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(recording ? "Type the new key with Command or Control; Escape stops" : "Click, then type a new key for \(s.menu)")
                .accessibilityLabel("\(s.menu) shortcut, \(s.keys)")
                Button { recorder.clearWarning(); custom.set(s.command, nil) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.borderless)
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
