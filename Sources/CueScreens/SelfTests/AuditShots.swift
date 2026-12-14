// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_AUDITSHOTSTEST=<dir> on a throwaway library: draws the operator window off screen in the states the
/// redesign audit looked at (Show mode's Record gate open, locked and hidden with the Stream panel asked for,
/// customizing Show mode, Edit with an AI change logged, the macro editor) and writes each as a PNG. Every screen's
/// output is set to none first; nothing goes live. Uses only what main already had, so the same file draws the
/// before pictures on main and the after pictures here. Quits when done.
@MainActor
enum AuditShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_AUDITSHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) { w.setContentSize(NSSize(width: 1560, height: 940)) }
            @MainActor func shot(_ name: String) async {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }), let v = w.contentView,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }

            // Show mode's Record gate, with the Stream panel asked for each time.
            ui.mode = .operate
            ui.streamPanel = false
            store.editShow { $0.showProfile = ShowProfile() }
            await shot("01-show-standard")
            ui.streamPanel = true
            await shot("02-show-record-standard-panel")
            store.editShow { $0.showProfile.set(.record, .locked) }
            ui.streamPanel = true
            await shot("03-show-record-locked-panel")
            store.editShow { $0.showProfile.set(.record, .hidden) }
            ui.streamPanel = true
            await shot("04-show-record-hidden-panel")
            ui.streamPanel = false
            store.editShow { $0.showProfile = ShowProfile() }
            ui.customizingShow = true
            await shot("05-customize-show")
            ui.customizingShow = false

            // Edit, after one change through the connector.
            ui.mode = .program
            ui.editTab = .slides
            let old = store.snapshot()
            if let id = store.show.macros.first?.id {
                store.editShow { s in if let i = s.macros.firstIndex(where: { $0.id == id }) { s.macros[i].name += " " } }
                store.registerConnectorUndo(old, name: "Renamed a macro (test)")
            }
            await shot("06-edit-ai-change-count")
            ui.editTab = .macros
            if let id = store.show.macros.first?.id { UIState.shared.macroToEdit = id }
            await shot("07-edit-macros")

            try? "done".write(to: dir.appendingPathComponent("done.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }
}
#endif
