// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_VISUALTEST=<dir> on a throwaway library: draws the app's main screens off screen and writes
/// each as a PNG, so a change to the visual system can be looked at without driving the window. Every
/// screen's output is set to none first. Show mode with a slide on air, the operator panel's tabs, Edit's
/// workspaces and Design area, outputs off, each Settings page and Stream. Quits when done.
@MainActor
enum VisualShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_VISUALTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, live = Live.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            // The previews as a fresh install shows them: every screen, the default height.
            UserDefaults.standard.removeObject(forKey: OutputPreviews.hiddenKey)
            ui.outputsHeight = UIState.outputsDefault

            /// The operator window as it is now, drawn into a PNG.
            func mainShot(_ name: String) async {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }), let v = w.contentView,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
            if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) { w.setContentSize(NSSize(width: 1560, height: 940)) }

            // Show mode, with the service's first song and its first slide on air, and the slide after it cued.
            ui.mode = .operate
            if let pl = store.show.playlists.first,
               let i = pl.items.firstIndex(where: { if case .presentation = $0.kind { return true }; return false }),
               case .presentation(let pid) = pl.items[i].kind {
                ui.playlistID = pl.id; ui.itemIndex = i; ui.presentationID = pid
                live.perform(.triggerPlaylistItem(playlist: pl.id, item: i, slide: 0))
            }
            for tab in UIState.ShowTab.visible {
                ui.showTab = tab
                await mainShot("01-show-\(tab.rawValue.lowercased())")
            }
            // The previews narrowed to one screen from the picker, then every screen again.
            let picked = UserDefaults.standard.string(forKey: OutputPreviews.hiddenKey)
            ui.showTab = .messages
            CommandParser.previews("only", store.show.screens.first(where: \.enabled)?.name ?? "")
            await mainShot("01-show-previews-one-screen")
            UserDefaults.standard.set(picked, forKey: OutputPreviews.hiddenKey)
            live.showScreens = false
            await mainShot("02-show-outputs-off")
            live.showScreens = true

            // Edit mode's workspaces.
            ui.mode = .program
            for tab in UIState.EditTab.allCases {
                ui.editTab = tab
                await mainShot("03-edit-\(tab.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))")
            }
            // Timers and messages are made and changed in the tools column; props run there and are drawn in Design.
            if let t = store.show.timers.first { ui.editTimer(t.id); await mainShot("03-edit-timer-editor") }
            if let m = store.show.messages.first { ui.editMessage(m.id); await mainShot("03-edit-message-editor") }
            ui.timerToEdit = nil; ui.messageToEdit = nil
            ui.tool = .props
            await mainShot("03-edit-props-tab")
            ui.tool = .timers
            // Every tab of the shared right column in Edit's Timers and messages, with editing.
            ui.editTab = .tools
            for t in UIState.ShowTab.allCases {
                ui.showTab = t
                await mainShot("03-edit-tab-\(t.rawValue.lowercased())")
            }
            ui.tool = .timers
            ui.editTab = .slides

            /// A window of the app's own, found by a test on it, drawn into a PNG.
            func windowShot(_ name: String, _ which: (NSWindow) -> Bool) async {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                // Visible or not: a test copy launched hidden still draws its windows off screen.
                guard let w = NSApp.windows.first(where: { which($0) }), let v = w.contentView?.superview ?? w.contentView,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
            let isSettings: (NSWindow) -> Bool = { $0.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true }

            // Settings, every page, in the Settings window.
            for (n, page) in SettingsView.Page.allCases.enumerated() {
                ui.openSettings(page)
                await windowShot(String(format: "04-settings-%02d-%@", n + 1, page.rawValue), isSettings)
            }
            NSApp.windows.first(where: isSettings)?.close()

            // The Design area in Edit, on each kind of thing it edits.
            ui.mode = .program; ui.editTab = .design
            for (name, pick) in [("looks", DesignWindow.Pick.look(nil)), ("themes", .themes(nil)), ("stage", .stage(nil)),
                                 ("lower-thirds", .lowerThird(nil)), ("props", .prop(nil)), ("canvases", .canvas(nil))] {
                DesignWindow.shared.pick = pick.resolved
                await mainShot("05-design-\(name)")
            }
            ui.editTab = .slides

            // Stream, both pages, in the operator window.
            ui.mode = .broadcast
            for page in UIState.BroadcastPage.allCases {
                ui.broadcastPage = page
                await mainShot("06-stream-\(page.rawValue.lowercased())")
            }
            // On a narrow window the Stream panel opens over the right column instead of beside it.
            if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) {
                ui.broadcastPage = .live
                w.setContentSize(NSSize(width: 1280, height: 860))
                await mainShot("07-stream-narrow-window")
                ui.streamPanel = false
                await mainShot("07-show-narrow-window")
                w.setContentSize(NSSize(width: 1560, height: 940))
            }
            ui.mode = .operate

            live.perform(.clearAll)
            try? "done".write(to: dir.appendingPathComponent("done.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }
}
#endif
