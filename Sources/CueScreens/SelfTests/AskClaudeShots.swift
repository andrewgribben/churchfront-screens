// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_ASKCLAUDESHOTSTEST=<dir> on a throwaway library: opens Edit with the first presentation, opens the
/// Ask Claude panel in each of its states (sample states, no request is sent) and writes the window with the panel
/// over it as a PNG, then the same in Show with the live-change question. Every screen's output is set to none first;
/// nothing goes live (the on-air questions are asked and answered no).
@MainActor
enum AskClaudeShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_ASKCLAUDESHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, ask = AskClaude.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            let noticeSeen = UserDefaults.standard.bool(forKey: ClearKeysNotice.seenKey)
            UserDefaults.standard.set(true, forKey: ClearKeysNotice.seenKey)
            ui.mode = .program
            ui.editTab = .slides
            if let p = store.presentations.first(where: { $0.name.contains("Countdown") }) ?? store.presentations.first { ui.presentationID = p.id }
            if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) { w.setContentSize(NSSize(width: 1560, height: 940)) }

            let request = "Make the countdown background Christmas-Scene1, and add a slide after it with the Christmas Day service details"
            typealias S = AskClaude.Step
            ask.isOpen = false
            await shot(dir, "01-closed")
            ask.seedForShots(phase: .idle); ask.draft = request; ask.isOpen = true
            await shot(dir, "02-typing")
            ask.draft = ""
            ask.seedForShots(phase: .working, request: request, steps: [
                S(text: "Looked at what is open", state: .done), S(text: "Searched the library", state: .done),
                S(text: "Setting the background\u{2026}", state: .doing)])
            await shot(dir, "03-working")
            ask.seedForShots(phase: .working, request: "Start the stream now", steps: [S(text: "Looked at what is open", state: .done)])
            let q = Task { await ask.confirm("Let Claude start streaming this screen?") }
            await shot(dir, "04-golive-first")
            ask.answer(true)
            try? await Task.sleep(for: .milliseconds(1300))
            await shot(dir, "05-golive-second")
            ask.answer(false)
            _ = await q.value
            ask.seedForShots(phase: .done, request: request,
                             steps: [], reply: "Done. The countdown now sits on Christmas-Scene1, and slide 2 has the Christmas Day details: 10:30am, all-age service.",
                             changes: [AskClaude.Change(text: "Set the background on Carol Service Countdown, slide 1", presentationID: ui.presentationID),
                                       AskClaude.Change(text: "Added slide 2: Christmas Day, 10:30am", presentationID: ui.presentationID)])
            await shot(dir, "06-done")
            ask.seedForShots(phase: .failed, request: request, error: "Claude is overloaded right now. Try again in a moment.")
            await shot(dir, "07-error")
            ask.seedForShots(phase: .noKey)
            await shot(dir, "08-no-key")
            // Show: the same button at the same place, its panel, and the live-change question. What is on air is
            // given to the check directly (AskLive.OnAir), so nothing is put on the screens.
            ask.seedForShots(phase: .idle); ask.isOpen = false
            ui.mode = .operate
            await shot(dir, "09-show-closed")
            ask.draft = "Fix the typo on the second line of this slide"; ask.isOpen = true
            await shot(dir, "10-show-typing")
            ask.draft = ""
            if let p = store.presentation(ui.presentationID) ?? store.presentations.first,
               let live = AskLive.check("edit_slides", ["presentation": p.id.uuidString, "edits": []],
                                        AskLive.OnAir(slide: Live.Cue(presentationID: p.id, index: 0))) {
                ask.seedForShots(phase: .working, request: "Fix the typo on the second line of this slide",
                                 steps: [S(text: "Looked at what is open", state: .done), S(text: "Read \(p.name)", state: .done)])
                let lq = Task { await ask.confirmLive(live) }
                await shot(dir, "11-show-live-confirm")
                ask.answer(false)
                _ = await lq.value
                ask.seedForShots(phase: .done, request: "Fix the typo on the second line of this slide",
                                 steps: [S(text: live.skipped, state: .refused)],
                                 reply: "I left \(p.name) as it is, since it is on air. Ask again once it is off screen.")
                await shot(dir, "12-show-declined")
            }
            ui.mode = .program
            ask.seedForShots(phase: .idle); ask.isOpen = false
            UserDefaults.standard.set(noticeSeen, forKey: ClearKeysNotice.seenKey)
            exit(0)
        }
    }

    /// The main window, with the popover's content (its own window) drawn over it where it sits on screen. The
    /// popover's frame and arrow come from the system and don't show in a cached picture.
    static func shot(_ dir: URL, _ name: String) async {
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        guard let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }), let v = w.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        let image = NSImage(size: v.bounds.size)
        image.lockFocus()
        rep.draw(in: NSRect(origin: .zero, size: v.bounds.size))
        for pw in NSApp.windows where pw.isVisible && String(describing: type(of: pw)).contains("Popover") {
            guard let pv = pw.contentView,
                  let prep = pv.bitmapImageRepForCachingDisplay(in: pv.bounds) else { continue }
            pv.cacheDisplay(in: pv.bounds, to: prep)
            let origin = NSPoint(x: pw.frame.minX - w.frame.minX, y: pw.frame.minY - w.frame.minY)
            prep.draw(in: NSRect(origin: origin, size: pv.bounds.size))
        }
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let full = NSBitmapImageRep(data: tiff) else { return }
        try? full.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
    }
}
#endif
