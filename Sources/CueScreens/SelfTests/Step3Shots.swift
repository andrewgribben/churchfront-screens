// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_STEP3SHOTSTEST=<dir> on a throwaway library: draws the operator window off screen on Edit's Messages
/// tab with the stage quick phrases picked, on Timers with a timer's Where it shows (after Make a countdown slide),
/// on the new countdown slide, and Show's Stage card, and writes each as a PNG. Outputs are set to none; nothing
/// goes live.
@MainActor
enum Step3Shots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_STEP3SHOTSTEST"] else { return }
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
            ui.editStagePhrases()
            await shot("07-edit-quick-phrases")
            if let t = store.show.timers.first {
                let made = TimerPlaces.makeCountdownSlide(t)
                ui.editTimer(t.id)
                await shot("08-edit-timer-where-it-shows")
                ui.editTab = .slides
                ui.presentationID = made.presentation; ui.selectedSlideID = made.slide
                await shot("09-edit-countdown-slide")
            }
            // The throwaway library's messages fill the column, so drop them to bring the Stage card into view.
            store.editShow { $0.messages = [] }
            ui.mode = .operate
            ui.showTab = .messages
            await shot("10-show-stage-card")
            exit(0)
        }
    }
}
#endif
