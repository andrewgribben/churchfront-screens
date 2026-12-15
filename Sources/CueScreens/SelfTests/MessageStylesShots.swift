// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_MSGSTYLESHOTSTEST=<dir> on a throwaway library: draws the operator window off screen on Design's
/// Message styles (with the messages that use the style) and on Edit's Messages tab with a message's Look picked,
/// and writes each as a PNG. Every screen's output is set to none first; nothing goes live.
@MainActor
enum MessageStylesShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_MSGSTYLESHOTSTEST"] else { return }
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
            ui.mode = .program
            DesignWindow.open(.messageStyle(nil))
            await shot("05-design-message-style")
            if let m = store.show.messages.first { ui.editMessage(m.id) }
            await shot("06-edit-message-look")
            ui.editTab = .slides
            exit(0)
        }
    }
}
#endif
