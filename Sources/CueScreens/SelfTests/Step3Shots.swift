// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_STEP3SHOTSTEST=<dir> on a throwaway library: draws the operator window off screen on Edit's Messages
/// tab with the stage quick phrases picked, on Timers with a timer's Where it shows (after Make a countdown slide),
/// on the new countdown slide (with its Start timer when shown), on the timer again once a sermon slide names it
/// (themes, lower thirds and stage slide boxes listed), and Show's Stage card, and writes each as a PNG. Outputs are set to none; nothing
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
                // The countdown slide's Start timer when shown, in the slide inspector's Timing section.
                await shot("11-edit-countdown-start-option")
                // A sermon slide naming the timer, so the themes, lower thirds and stage slide boxes that draw it
                // are listed too.
                var sermon = Presentation(name: "Sermon countdown", kind: .message)
                sermon.groups = [SlideGroup(name: "Point", color: SlideGroup.defaultColor(for: "Point"), slides: [.text("Back in {timer:\(t.name)}")])]
                store.update(sermon)
                // A lower third a look shows the words in, and a stage layout with a current slide box.
                store.editShow { s in
                    if s.lowerThirds.isEmpty { s.lowerThirds.append(LowerThird(name: "Name bar")) }
                    if !s.looks.contains(where: { $0.screens.values.contains { $0.lowerThirdID != nil } }), let screen = s.screens.first {
                        var look = Look(name: "Stream words")
                        look.screens[screen.id] = ScreenLook(lowerThirdID: s.lowerThirds[0].id)
                        s.looks.append(look)
                    }
                    if !s.stageLayouts.contains(where: { $0.items.contains { $0.kind == .currentSlide } }) {
                        var confidence = StageLayout(name: "Confidence")
                        confidence.items = [StageItem(kind: .currentSlide, box: Box(x: 0, y: 0, w: 960, h: 540))]
                        s.stageLayouts.append(confidence)
                    }
                }
                ui.editTimer(t.id)
                await shot("12-edit-timer-where-it-shows-all")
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
