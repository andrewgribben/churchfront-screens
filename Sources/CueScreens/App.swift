import SwiftUI
import AppKit
import ScreensIdentity

typealias AppIdentity = ScreensIdentity.AppIdentity

/// One executable, three jobs: the app; `--screens-engine`, which draws the outputs;
/// and `--screens-guard`, which keeps the engine running. (`--connector-tools` only prints a list for the build.)
@main
enum Launch {
    static func main() {
        let args = CommandLine.arguments
        // Before any branch: the screens engine draws the slides in its own process and needs Figtree too.
        BundledFonts.register()
        if args.contains("--screens-guard") { runScreensGuard() }
        if args.contains("--screens-engine") { ScreensEngine.run() }
        // Tools/make_mcpb.sh: prints the connector manifest's tools list (JSON) and quits, before any window or library.
        if args.contains("--connector-tools") {
            let d = (try? JSONSerialization.data(withJSONObject: MCPBridge.manifestTools(), options: [.prettyPrinted, .sortedKeys])) ?? Data("[]".utf8)
            FileHandle.standardOutput.write(d + Data("\n".utf8))
            exit(0)
        }
        CueScreensApp.main()
    }
}

struct CueScreensApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    init() { Migration.runOnce() }

    var body: some Scene {
        Window(TestCopy.mainWindowTitle, id: "main") {
            MainView()
                .connectorConfirmations()   // claude asks before deleting
                .buttonStyle(.signalSecondary)   // one secondary button look in every window and sheet
                .preferredColorScheme(.dark)
                .frame(minWidth: MainView.minWidth, minHeight: 720)
        }
        .defaultSize(width: 1680, height: 930)
        .windowStyle(.hiddenTitleBar)
        .commands { CueScreensCommands(); EditCommands() }

        // Screen setup is a page of Settings (Settings, Screens): one home for the screens and their ports.

        // Edit mode's Design area, moved to a window of its own for a second display.
        Window(DesignWindow.title, id: "design") {
            DesignWindowView()
                .buttonStyle(.signalSecondary)
                .preferredColorScheme(.dark)
                .frame(minWidth: 980, minHeight: 620)
        }
        .defaultSize(width: 1320, height: 860)

        // Help > CueScreens Help (the item only said help isn't available).
        Window("\(AppIdentity.name) Help", id: "help") {
            HelpView().buttonStyle(.signalSecondary).preferredColorScheme(.dark)
        }
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .buttonStyle(.signalSecondary)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1320, idealWidth: 1480, minHeight: 640, idealHeight: 860)   // room for the sidebar (the service column's width), a page's rows and its inspector
        }
        .windowResizability(.contentMinSize)     // the stage editor and mappings want room
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ note: Notification) {
        // A write to a pipe or socket whose reader has gone (ffmpeg that failed) returns an error here instead of
        // ending the app, as the screens engine already does.
        signal(SIGPIPE, SIG_IGN)
        // A self-test run or test copy (any CUESCREENS_*TEST variable) stays out of the Dock, Command-Tab and the
        // operator's way: an accessory app that never brings itself forward (AppLaunch.activate).
        NSApp.setActivationPolicy(AppLaunch.isTestCopy(ProcessInfo.processInfo.environment) ? .accessory : .regular)
        MainActor.assumeIsolated {
            _ = Store.shared
            UIState.shared.restoreShowTab()          // Show's right-column tab as the operator left it
            ScreensEngineLink.shared.start()        // before the outputs: the engine draws them
            OutputWindows.shared.sync()
            AudioOutput.shared.start()              // the sound on the chosen output (Dante Virtual Soundcard)
            AppLaunch.startServices()
            KeyControl.shared.install()
            // Keys changed in Settings, Shortcuts are in the menu bar from the start, not only once a menu is opened.
            if !CustomKeys.shared.overrides.isEmpty {
                for delay in [0.5, 2.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { CustomKeys.refreshMenus() } }
                }
            }
            Watchdog.shared.start()
            GoLiveScheduler.shared.start()           // going live by the clock, from this library's own schedule
            CameraOnAir.startWatching()              // which camera is on air, fades included
            CameraLinks.shared.startWatching()       // one connection per camera while camera control is on
            CameraTracking.shared.attach()           // Stop all camera movement also ends Follow a person
            if !Store.readOnly { CameraPresetPictures.sweep(Store.shared.show) }   // preset pictures nothing refers to any more
            if !Store.readOnly {
                OutboundAudit.warm(Store.shared)     // so Claude's first change doesn't wait on reading the whole library
                TextAsk.launch()                     // Text Ask Claude, when the operator has switched it on
            }
            if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("CUESCREENS_") && $0.hasSuffix("TEST") }) {
                Backups.shared.start()               // slides and settings, daily
                let gone = MediaCheck.missing().count
                if gone > 0 { Live.shared.log("Media: \(gone) file\(gone == 1 ? " is" : "s are") missing. Settings, Library and Backups.") }
            }
            #if DEBUG
            // Development self-tests (Sources/CueScreens/SelfTests), each run only when its CUESCREENS_*TEST variable is set.
            ToolSelfTest.runIfAsked()
            EngineSelfTest.runIfAsked()
            ToolSelfTest.editorTestIfAsked()
            ToolSelfTest.viewTestIfAsked()
            ToolSelfTest.clipTestIfAsked()
            ToolSelfTest.cueStackTestIfAsked()
            FullScreenSelfTest.runIfAsked()
            ToolSelfTest.meterTestIfAsked()
            BugfixSelfTest.runIfAsked()
            BugfixSelfTest.recordingRunIfAsked()
            BugfixSelfTest.removedLiveRunIfAsked()
            BugfixSelfTest.cameraPicturesRunIfAsked()
            BugfixSelfTest.cameraPictureProbeRunIfAsked()
            BugfixSelfTest.bibleRunIfAsked()
            BugfixSelfTest.camerasRunIfAsked()
            BugfixSelfTest.videoInputsRunIfAsked()
            BugfixSelfTest.cameraTabRunIfAsked()
            BugfixSelfTest.cameraPresetsRunIfAsked()
            BugfixSelfTest.cameraCuesRunIfAsked()
            BugfixSelfTest.showCamerasRunIfAsked()
            BugfixSelfTest.cameraPracticeRunIfAsked()
            BugfixSelfTest.trackingRunIfAsked()
            BugfixSelfTest.trackingCPURunIfAsked()
            BugfixSelfTest.cameraPresetProbeRunIfAsked()
            BugfixSelfTest.cameraProbeRunIfAsked()
            BugfixSelfTest.lowerThirdBuildRunIfAsked()
            MacKeysSelfTest.runIfAsked()
            BuildsSelfTest.runIfAsked()
            LibrarySelfTest.runIfAsked()
            BundleSelfTest.runIfAsked()
            VisualShots.runIfAsked()
            AuditShots.runIfAsked()
            CameraSetupShots.runIfAsked()
            CamerasTabShots.runIfAsked()
            ShowCamerasShots.runIfAsked()
            CameraTrackingShots.runIfAsked()
            ShowCameraCardShots.runIfAsked()
            ShowCameraPointerDemo.runIfAsked()
            ShowCameraCrossedShots.runIfAsked()
            ShowCameraClickDemo.runIfAsked()
            EditTabsShots.runIfAsked()
            MessageStylesShots.runIfAsked()
            AskClaudeShots.runIfAsked()
            AskClaudeSelfTest.runIfAsked()
            TextAskSelfTest.runIfAsked()
            TextsShots.runIfAsked()
            Step3Shots.runIfAsked()
            Step4Shots.runIfAsked()
            DesignShots.runIfAsked()
            BibleShots.runIfAsked()
            #endif
        }
        // Test copies stay in the background, behind the operator's work.
        if !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("CUESCREENS_") && $0.hasSuffix("TEST") }) {
            NSApp.activate(ignoringOtherApps: true)
        }
        DispatchQueue.main.async { MainActor.assumeIsolated { WindowSize.fitOnFirstLaunch() } }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    /// Asked every time CueScreens quits, as CueStack does: Cancel is
    /// the default, so a stray Return keeps the screens up. It says what goes
    /// dark when something is showing. Test runs quit without asking.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let reply = shouldTerminate()
        // Cameras are left still before the app goes: their stops go out after any move still on its way, with a
        // short limit so a camera that doesn't answer never holds up quitting.
        guard reply == .terminateNow, MainActor.assumeIsolated({ CameraLinks.shared.hasLinks }) else { return reply }
        MainActor.assumeIsolated {
            CameraLinks.shared.shutDown { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    private func shouldTerminate() -> NSApplication.TerminateReply {
        if ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("CUESCREENS_") && $0.hasSuffix("TEST") }) {
            return .terminateNow
        }
        if ScreensEngineLink.relaunching { return .terminateNow }     // Relaunch: the screens hold
        return MainActor.assumeIsolated {
            let live = Live.shared
            var showing: [String] = []
            if live.slide != nil { showing.append("slides") }
            if live.announcement != nil { showing.append("announcements") }
            if live.videoInput != nil { showing.append("a video input") }
            if live.media != nil { showing.append("media") }
            if live.audio != nil { showing.append("music") }
            if !live.props.isEmpty { showing.append("props") }
            if live.message != nil { showing.append("a message") }
            let b = Broadcast.shared
            let broadcast = b.streaming && b.recording ? " The stream ends, and the recording stops and is saved."
                : b.streaming ? " The stream ends." : b.recording ? " The recording stops and is saved." : ""
            let a = NSAlert()
            a.messageText = "Quit \(AppIdentity.name)?"
            a.informativeText = (showing.isEmpty
                ? "Your library is saved."
                : "The screens are showing \(ListFormatter.localizedString(byJoining: showing)), and they'll go dark. Your library is saved.") + broadcast
            let cancel = a.addButton(withTitle: "Cancel")
            let quit = a.addButton(withTitle: "Quit")
            cancel.keyEquivalent = "\r"
            quit.keyEquivalent = ""
            // Quit is drawn as the destructive choice, never the blue default, so Return keeps the screens up
            // (Quit showed as the default).
            quit.hasDestructiveAction = true
            a.window.defaultButtonCell = cancel.cell as? NSButtonCell
            cancel.setAccessibilityLabel("Cancel")
            quit.setAccessibilityLabel("Quit \(AppIdentity.name)")
            NSApp.activate(ignoringOtherApps: true)
            return a.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
        }
    }

    func applicationWillTerminate(_ note: Notification) {
        MainActor.assumeIsolated { Broadcast.shared.finishForQuit() }   // a whole .mov, not one cut off
        Store.shared.saveNow()
        LibraryLock.release()                       // the next Mac opens it without a warning
        // Quit stops the screens engine too; Relaunch leaves it holding the screens.
        MainActor.assumeIsolated { ScreensEngineLink.shared.quitAll() }
        MainActor.assumeIsolated { DeckLinkOutputs.shared.closeAll(); LightsShareOutputs.shared.closeAll() }
        // The connector's bridge file goes with the app, so helpers never dial a dead port.
        MainActor.assumeIsolated { MCPBridge.shared.stop() }
    }
}

/// The first time the app opens, the operator window fills the usable area of
/// its screen (not macOS full screen, which would hide the menu bar and move
/// the app to its own Space). After that, macOS restores whatever size the
/// operator left it at.
@MainActor
enum WindowSize {
    static func fitOnFirstLaunch() {
        let key = "fittedToScreen"
        guard !UserDefaults.standard.bool(forKey: key) || ProcessInfo.processInfo.environment["CUESCREENS_FIT"] != nil,
              let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }),
              let screen = w.screen ?? NSScreen.main else { return }
        w.setFrame(screen.visibleFrame, display: true, animate: false)
        UserDefaults.standard.set(true, forKey: key)
    }
}

/// Keys the operator uses without reaching for the mouse. Ignored while a
/// text field has focus.
@MainActor
final class KeyControl {
    static let shared = KeyControl()
    private var monitor: Any?

    func install() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { KeyControl.shared.handle(event) ? nil : event }
        }
    }

    static let arrows: Set<UInt16> = [123, 124, 125, 126, 116, 121]               // arrows, page up, page down

    func handle(_ e: NSEvent) -> Bool {
        // While Settings, Shortcuts is recording a key, the key is the new shortcut, never a command.
        if ShortcutRecorder.shared.recording != nil { return false }
        // The clear keys work whatever has focus and whichever window is in front:
        // they are how an operator takes the screens down in a hurry.
        if !e.modifierFlags.contains(.command), let clear = Self.clearKeys[e.keyCode] {
            Live.shared.perform(clear, source: "key")
            return true
        }
        // Keys this app used before ProPresenter's layout (KeyMap.former) still do their command, unless typing.
        if !(e.window?.firstResponder is NSText), let c = KeyMap.formerCommand(e.charactersIgnoringModifiers, e.modifierFlags) {
            KeyMap.perform(c)
            return true
        }
        // While a presentation is open for editing, keys belong to the editor, never to live output.
        if !UIState.shared.showMode { return false }
        if e.modifierFlags.contains(.command) { return slideClipboard(e) }
        // In a text box: typing goes to the box. Only an empty box gives up
        // the arrow keys, so a cursor left in a search box doesn't stop them
        // moving the slides.
        if let t = e.window?.firstResponder as? NSTextView {
            guard Self.arrows.contains(e.keyCode), t.string.isEmpty else { return false }
        } else if let r = e.window?.firstResponder, r is NSText {
            return false
        }
        // Only the operator window drives slides, not Settings or a sheet.
        guard e.window?.title == TestCopy.mainWindowTitle || e.window?.identifier?.rawValue.hasPrefix("main") == true else { return false }
        let live = Live.shared
        if [51, 117].contains(e.keyCode), e.modifierFlags.intersection([.shift, .option, .control]).isEmpty {
            return slideCommand("delete", in: e.window)                                 // Delete, Forward Delete
        }
        switch e.keyCode {
        case 124, 125, 49, 121: next(); return true                                   // right, down, space, page down
        case 123, 126, 116: live.perform(.previous, source: "key"); return true      // left, up, page up
        default: break
        }
        // In Show mode a macro's own key runs it, and the number keys run the first ten by position (MacroKeys).
        if UIState.shared.showMode, e.modifierFlags.intersection([.shift, .option, .control]).isEmpty,
           let key = MacroKeys.key(of: e), let m = MacroKeys.macro(forKey: key, in: Store.shared.show.macros) {
            live.perform(.macro(m.id), source: "key")
            return true
        }
        // A letter jumps to its section, on ProPresenter's layout: A to H verses, C X Z choruses,
        // B N M bridges, P T I E O (see SectionHotkeys). Only an unmodified letter (Shift ignored, as caps).
        if e.modifierFlags.intersection([.option, .control]).isEmpty,
           let ch = e.charactersIgnoringModifiers?.lowercased(), ch.count == 1,
           let section = SectionHotkeys.keys[ch] {
            live.jumpToSection(section)
            return true
        }
        return false
    }

    /// Next, from the keyboard: the presentation that is open.
    /// When another one is live, Next starts the open one at
    /// its first slide instead of stepping the live one.
    private func next() {
        let live = Live.shared, ui = UIState.shared, store = Store.shared
        if let id = ui.presentationID, live.slide?.presentationID != id, live.slide != nil,
           let p = store.presentation(id), p.kind != .announcement,
           let first = p.ordered().first(where: { $0.slide.enabled })?.index {
            if let pl = ui.playlistID, let item = live.itemIndex(of: id, in: pl, near: ui.itemIndex) {
                live.perform(.triggerPlaylistItem(playlist: pl, item: item, slide: first), source: "key")
            } else {
                live.perform(.triggerSlide(presentation: id, index: first), source: "key")
            }
            return
        }
        live.perform(.next, source: "key")
    }

    /// Command-C, Command-X, Command-V and Command-D on the slide grid, outside the editor.
    /// Text boxes keep their own copy and paste: only when nothing is typing.
    private func slideClipboard(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods == .command, let key = e.charactersIgnoringModifiers?.lowercased(), ["c", "x", "v", "d"].contains(key) else { return false }
        if let r = e.window?.firstResponder, r is NSText { return false }
        return slideCommand(key, in: e.window)
    }

    /// A slide grid command, from a key or the Edit menu: "c" copy, "x" cut, "v" paste, "d" duplicate, "delete".
    /// False when the slide grid isn't what the operator is working in, so the command goes on to whatever is.
    func slideCommand(_ key: String, in window: NSWindow?) -> Bool {
        guard window?.title == TestCopy.mainWindowTitle || window?.identifier?.rawValue.hasPrefix("main") == true else { return false }
        let ui = UIState.shared
        guard ui.showMode, let pid = ui.presentationID, let p = Store.shared.presentation(pid) else { return false }
        // The selection only counts while it is still in the open presentation.
        let selected = ui.selectedSlideID.flatMap { SlideClipboard.locate($0, in: p) != nil ? $0 : nil }
        if key != "c", !ui.allows(.editSlides) { return true }   // swallowed, with the beep
        switch key {
        case "c":
            guard let id = selected else { return false }
            return SlideClipboard.copy([id], from: pid)
        case "x", "delete":
            // Edit > Undo puts it back, so Delete needs no question.
            guard let id = selected, let at = SlideClipboard.locate(id, in: p) else { return false }
            if key == "x" { guard SlideClipboard.copy([id], from: pid) else { return false } }
            SlideClipboard.delete(id, in: pid)
            let slides = Store.shared.presentation(pid)?.groups[safe: at.group]?.slides ?? []
            ui.selectedSlideID = slides[safe: min(at.slide, slides.count - 1)]?.id
            return true
        case "v":
            let ids = SlideClipboard.paste(into: pid, after: selected)
            if let last = ids.last { ui.selectedSlideID = last }
            return !ids.isEmpty
        default:
            guard let id = selected, let copy = SlideClipboard.duplicate(id, in: pid) else { return false }
            ui.selectedSlideID = copy
            return true
        }
    }

    /// One clear key: the key's name as printed on the keyboard, its key code, and what it clears.
    struct ClearKey {
        let key: String
        let code: UInt16
        let action: Action
        let title: String
        /// The title in the menu bar's title case: "Clear to Logo".
        var menuTitle: String {
            title.split(separator: " ").map { $0 == "to" ? String($0) : $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
    }

    /// The clear keys, on the layout ProPresenter 7 documents in its public "Keyboard Shortcuts in ProPresenter"
    /// article (support.renewedvision.com/hc/en-us/articles/360042123293), so a trained operator's hands already
    /// know them. None of them touches the video input layer: a camera stays up through Clear all.
    nonisolated static let clearKeyMap: [ClearKey] = [
        ClearKey(key: "F1", code: 122, action: .clearAll, title: "Clear all"),
        ClearKey(key: "F2", code: 120, action: .clear(.slide), title: "Clear slide"),
        ClearKey(key: "F3", code: 99, action: .clear(.media), title: "Clear media"),
        ClearKey(key: "F4", code: 118, action: .clear(.props), title: "Clear props"),
        ClearKey(key: "F5", code: 96, action: .stopAudio, title: "Clear audio"),
        ClearKey(key: "F6", code: 97, action: .clear(.messages), title: "Clear messages"),
        ClearKey(key: "F7", code: 98, action: .clear(.announcements), title: "Clear announcements"),
        ClearKey(key: "F12", code: 111, action: .clearToLogo, title: "Clear to logo"),
    ]

    /// The clear keys by key code, handled before anything else in `handle`.
    nonisolated static let clearKeys: [UInt16: Action] = Dictionary(uniqueKeysWithValues: clearKeyMap.map { ($0.code, $0.action) })

    /// The key that does this clear, for printing on its button: "F6".
    nonisolated static func key(for action: Action) -> String? { clearKeyMap.first { $0.action == action }?.key }
}

struct CueScreensCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        // Command-W closes the window in front, but never the operator window: closing it left volunteers with
        // only black output windows. Window > CueScreens still brings it back if it goes.
        CommandGroup(replacing: .saveItem) {
            Button("Close Window") {
                guard let w = NSApp.keyWindow else { return }
                if w.title == TestCopy.mainWindowTitle || w.identifier?.rawValue.hasPrefix("main") == true { NSSound.beep(); return }
                w.performClose(nil)
            }
            .keyboardShortcut("w")
            Divider()
            Button("Save") { Store.shared.saveNow() }       // the library saves itself; this saves now
                .keyboardShortcut("s")
        }
        CommandGroup(replacing: .help) {
            Button("\(AppIdentity.name) Help") { UIState.shared.helpTab = .keys; openWindow(id: "help") }
                .keyboardShortcut("?", modifiers: [.command])
            Button("Remote Commands") { UIState.shared.helpTab = .remote; openWindow(id: "help") }
        }
        CommandGroup(replacing: .appTermination) {
            Button("Relaunch \(AppIdentity.name)") { ScreensEngineLink.relaunch() }
                .keyboardShortcut("q", modifiers: [.command, .option])
            Button("Quit \(AppIdentity.name)") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        CommandGroup(replacing: .newItem) {
            // The keys are ProPresenter 7's where it has the same command (KeyMap).
            Button("New Presentation") { KeyMap.perform(.newPresentation) }
                .keyboardShortcut(.newPresentation)
            Button("New Slide") { KeyMap.perform(.newSlide) }
                .keyboardShortcut(.newSlide)
            Button("New Playlist") { KeyMap.perform(.newPlaylist) }
                .keyboardShortcut(.newPlaylist)
            Button("New Message") { NewItems.presentation(.message) }
            Button("New Announcement") { NewItems.presentation(.announcement) }
        }
        CommandGroup(after: .newItem) {
            Button("Search for a Song...") { KeyMap.perform(.searchSong) }
                .keyboardShortcut(.searchSong)
            Button("New Song from Lyrics...") { NewItems.pasteSong() }
            Button("Import...") { KeyMap.perform(.importFiles) }
                .keyboardShortcut(.importFiles)
            Button("Adjust Timing...") { UIState.shared.showTiming = true }
                .keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(UIState.shared.presentationID == nil)
            Button("Bible...") { KeyMap.perform(.bible) }
                .keyboardShortcut(.bible)
            Divider()
            // Edit and Show: in Show, a change to what is on air asks the operator first (AskLive).
            Button("Ask Claude...") { KeyMap.perform(.askClaude) }
                .keyboardShortcut(.askClaude)
                .disabled(UIState.shared.customizingShow)
        }
        CommandGroup(after: .sidebar) {
            ShowModeMenuItem()
            Button("Customize Show Mode...") { UIState.shared.customizeShowMode() }
            Divider()
            // The tools, on ProPresenter's View keys: the operator panel's tab in Show mode, Edit's tools otherwise.
            Button("Timers") { KeyMap.perform(.timers) }.keyboardShortcut(.timers)
            Button("Messages") { KeyMap.perform(.messages) }.keyboardShortcut(.messages)
            Button("Props") { KeyMap.perform(.props) }.keyboardShortcut(.props)
            Button("Stage") { KeyMap.perform(.stage) }.keyboardShortcut(.stage)
            Divider()
            Button(DesignWindow.title) { KeyMap.perform(.design) }
                .keyboardShortcut(.design)
            Button("Open Design in Separate Window") { KeyMap.perform(.designWindow) }
                .keyboardShortcut(.designWindow)
            Button(UIState.shared.monitorsOff ? "Show Program and Next" : "Hide Program and Next") { KeyMap.perform(.monitors) }
                .keyboardShortcut(.monitors)
            Button(UIState.shared.playlistBinOpen ? "Hide Playlists" : "Show Playlists") { KeyMap.perform(.playlists) }
                .keyboardShortcut(.playlists)
            Button(UIState.shared.serviceOff ? "Show Service" : "Hide Service") { KeyMap.perform(.service) }
                .keyboardShortcut(.service)
            Button("Media Browser") { KeyMap.perform(.mediaBrowser) }
                .keyboardShortcut(.mediaBrowser)
            Button("Audio Browser") { KeyMap.perform(.audioBrowser) }
                .keyboardShortcut(.audioBrowser)
            Divider()
        }
        CommandMenu("Screens") {
            Button("Show or Hide Screens") { KeyMap.perform(.outputs) }
                .keyboardShortcut(.outputs)
            Button("Configure Screens...") { KeyMap.perform(.screens) }
                .keyboardShortcut(.screens)
            Button("Edit Stage Layouts...") { KeyMap.perform(.stageLayouts) }
                .keyboardShortcut(.stageLayouts)
            Button("Reopen Output Windows") { OutputWindows.shared.sync(force: true) }
            Button("Identify Displays") { OutputWindows.shared.identify() }
        }
        CommandMenu("Live") {
            // The slide keys are the arrows, Space and Page Down; listed here so they can be found.
            Button("Next Slide (Right Arrow or Space)") { Live.shared.perform(.next, source: "menu") }
            Button("Previous Slide (Left Arrow)") { Live.shared.perform(.previous, source: "menu") }
            Divider()
            Button("Next Item") { Live.shared.perform(.nextItem) }.keyboardShortcut(.downArrow, modifiers: [.command])
            Button("Previous Item") { Live.shared.perform(.previousItem) }.keyboardShortcut(.upArrow, modifiers: [.command])
            Divider()
            Button("Show Live Presentation") { KeyMap.perform(.showLivePresentation) }.keyboardShortcut(.showLivePresentation)
            Button("Show Live Announcement") { KeyMap.perform(.showLiveAnnouncement) }.keyboardShortcut(.showLiveAnnouncement)
            Button("Reveal in Library") { KeyMap.perform(.revealInLibrary) }.keyboardShortcut(.revealInLibrary)
            Divider()
            Button("Clear All (F1)") { Live.shared.perform(.clearAll, source: "menu") }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])     // F1 too, from anywhere
            // The other clears, each named with its F-key (the menu can't take an F-key as its shortcut and
            // still let KeyControl handle it first, so the key is in the title).
            ForEach(KeyControl.clearKeyMap.dropFirst(), id: \.code) { k in
                Button("\(k.menuTitle) (\(k.key))") { Live.shared.perform(k.action, source: "menu") }
            }
        }
        CommandMenu("Cameras") { CamerasMenuItems() }
    }
}

/// Starts the control servers. Kept apart so the control layer can grow
/// without touching the app shell.
@MainActor
enum AppLaunch {
    static func startServices() {
        // Any test copy (CUESCREENS_ENGINETEST, CUESCREENS_GUITEST and every other CUESCREENS_*TEST) is a
        // second copy of the app beside the operator's own: no ports, no connector.
        guard !isTestCopy(ProcessInfo.processInfo.environment) else { return }
        ControlServicesHook.start()
        MCPBridge.shared.start()
    }

    /// Brings the app forward, except in a self-test run or test copy, which never takes the screen from the operator.
    static func activate() {
        guard !isTestCopy(ProcessInfo.processInfo.environment) else { return }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// True when the environment names any CUESCREENS_*TEST variable, or CUESCREENS_SNAPSHOT (the same rule as
    /// `TestCopy` uses for the keychain).
    nonisolated static func isTestCopy(_ env: [String: String]) -> Bool {
        env.keys.contains { ($0.hasPrefix("CUESCREENS_") && $0.hasSuffix("TEST")) || $0 == "CUESCREENS_SNAPSHOT" }
    }
}

/// View > Switch to Show Mode / Switch to Edit Mode, as in CueStack.
struct ShowModeMenuItem: View {
    var ui = UIState.shared
    var body: some View {
        // Show and Edit on ProPresenter's Control S and Control E (Control Command 1 and 2, the older keys, still
        // work: KeyMap.former); the Stream panel on Control Command 3. Command-M is the Mac's Minimize, as in every other app,
        // so the switch below has no key of its own.
        ForEach(UIState.Mode.visible) { m in
            switch m {
            case .operate: Button(m.rawValue) { KeyMap.perform(.showMode) }.keyboardShortcut(.showMode)
            case .program: Button(m.rawValue) { KeyMap.perform(.editMode) }.keyboardShortcut(.editMode)
            default:
                Button(m.rawValue) { ui.mode = m }
                    .keyboardShortcut(KeyEquivalent(Character(String(m.number))), modifiers: [.command, .control])
            }
        }
        // View > Stream, on Stream's old mode key, opens or closes its panel (as the GO LIVE button does), on every
        // Mac: with streaming off here the panel says how to turn it on.
        Button("Stream") { ui.toggleStreamPanel() }
            .keyboardShortcut("3", modifiers: [.command, .control])
        // Setup's pages are in Settings now; its key still takes the operator there.
        Button("Setup in Settings") { ui.openSetup(ui.engineerPage) }
            .keyboardShortcut("4", modifiers: [.command, .control])
        Button(ui.showMode ? "Switch to Edit" : "Switch to Show") {
            Live.shared.perform(.showMode(!ui.showMode), source: "menu")
        }
    }
}

/// The Cameras menu: the Cameras tab, and Stop All Camera Movement on Command-period, the Mac's own "stop" key.
/// While camera control is off it holds only the way to turn it on, and Command-period stays free for cancelling
/// elsewhere. Stop Following a Person is there while a camera follows someone; starting is Show's buttons only. (The
/// menu itself stays put: a whole menu that comes and goes
/// with a setting isn't redrawn reliably, its items are.)
struct CamerasMenuItems: View {
    var store = Store.shared
    var body: some View {
        if store.show.cameraSettings.enabled {
            Button("Cameras Tab") { KeyMap.openTool(.cameras) }
            Divider()
            Button(CameraStopAll.title) { CameraStopAll.fromMenu() }
                .keyboardShortcut(".", modifiers: .command)
            Button("Stop Following a Person") { CameraTracking.shared.stopAll(why: "the operator stopped it") }
        } else {
            Button("Turn On Camera Control…") { UIState.shared.openSettings(.cameras) }
        }
    }
}

/// Help > CueScreens Help: the keys an operator uses and where to ask.
struct HelpView: View {
    private var keys: [(String, String)] { Self.keyRows }
    /// Follows Settings, Shortcuts: a key changed there is the one listed here.
    @MainActor static var keyRows: [(String, String)] { [
        ("Right Arrow, Down Arrow, Space", "Next slide"),
        ("Left Arrow, Up Arrow", "Previous slide"),
        ("Command Down Arrow, Command Up Arrow", "Next or previous playlist item"),
    ] + SectionHotkeys.helpRows + KeyControl.clearKeyMap.map { k in
        (k.key, k.action == .clearToLogo ? "Clear to logo (choose the logo in Settings, General)"
            : k.action == .clearAll ? "Clear all (the video input, such as a camera, stays up)" : k.title)
    } + KeyMap.helpRows + CameraStopAll.helpRows + [
        ("Control Command 3", "Show or hide the Stream panel (the Go live button at the far right of the top bar does the same)"),
        ("Control Command 4", "Settings, on the setup page last used (screens, inputs, audio, MIDI, network)"),
        ("Command Z, Shift Command Z", "Undo and redo: in a text box, the slide editor, or the library (a deleted song, a playlist change)"),
        ("Command C, X, V, D", "Copy, cut, paste or duplicate the selected slide"),
        ("Delete", "Delete the selected slide (Command Z brings it back)"),
        ("Command F", "Search the library"),
        ("Double click the top bar", "Zoom the window, as System Settings, Desktop and Dock says"),
        ("Command M", "Minimize the window"),
        ("Older keys", "Still work: Control Command 1 and 2 (Show, Edit), Command I (Import), Shift Command B (Bible), Option Command 2 (Media Browser), unless a command now uses one"),
        ("Settings, Shortcuts", "Give any menu command a key of your own, or go back to ProPresenter's"),
        ("Command Comma", "Settings"),
    ] }
    /// Help's two pages: the keys an operator uses, and the commands a remote (Companion, a Stream Deck) sends.
    enum Tab: String, CaseIterable { case keys = "Keys", remote = "Remote commands" }
    @Bindable var ui = UIState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("\(AppIdentity.name) Help").font(Signal.sans(20, .bold))
                Spacer()
                Picker("", selection: $ui.helpTab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 12)
            Hairline()
            switch ui.helpTab {
            case .keys: keysPage
            case .remote: RemoteCommandsHelp()
            }
        }
        .frame(width: ui.helpTab == .keys ? 600 : 820)
        .frame(minHeight: 520, idealHeight: 720)
        .background(Signal.bg)
    }

    private var keysPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Ask Claude to do it for you: add \(AppIdentity.name) to the Claude app (Settings, Connections, Add to Claude), then ask it to build a Sunday, fix a slide or change a look.")
                    .font(Signal.sans(13)).fixedSize(horizontal: false, vertical: true)
                Text("Keys").font(Signal.sans(13, .semibold)).foregroundStyle(Signal.inkMuted)
                Text("The keys are ProPresenter 7's wherever \(AppIdentity.name) has the same command, so a trained operator's hands already know them.")
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                    ForEach(keys, id: \.0) { k in
                        GridRow {
                            Text(k.0).font(Signal.sans(12))
                            Text(k.1).font(Signal.sans(12))
                        }
                    }
                }
                Text("Closed an output window? Screens, Reopen Output Windows brings it back. Closed the operator window? Window, \(AppIdentity.name) brings it back.")
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkMuted).fixedSize(horizontal: false, vertical: true)
                Link("Churchfront support: churchfront.com", destination: URL(string: "https://churchfront.com")!)
                    .font(Signal.sans(13, .semibold))
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
