// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit

/// CUESCREENS_TEXTSSHOTSTEST=<folder>: Settings, Texts in each state it can be in, drawn from the real window with
/// made-up people and requests. Nothing is read from Messages and nothing is sent.
@MainActor
enum TextsShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_TEXTSSHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, texts = TextAsk.shared, log = TextRequestLog.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            let isSettings: (NSWindow) -> Bool = { $0.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true }
            func shot(_ name: String) async {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let w = NSApp.windows.first(where: isSettings), let v = w.contentView?.superview ?? w.contentView,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
            log.clear()
            var s = TextSettings()
            texts.seed(settings: s, status: .off, database: .unknown, automation: .notAsked)
            ui.openSettings(.texts)
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if let w = NSApp.windows.first(where: isSettings) { w.setContentSize(NSSize(width: 1320, height: 980)) }
            texts.shownAsInstalled = true
            texts.seed(settings: s, status: .off, database: .denied, automation: .notAsked)
            await shot("01-off")

            s.enabled = true
            s.account = "screens@example.org"
            texts.seed(settings: s, status: .noAccess, database: .denied, automation: .denied)
            await shot("02-permission-missing")

            texts.seed(settings: s, status: .watching, database: .allowed, automation: .allowed, hasKey: false)
            await shot("03-on-empty-list-no-key")

            texts.seed(settings: s, status: .watching, database: .allowed, automation: .allowed)
            await shot("04-on-empty-list")

            s.people = [TextPerson(name: "Anna Example", handle: "+447700900101"), TextPerson(name: "Ben Example", handle: "+447700900102"),
                        TextPerson(name: "Office", handle: "office@example.org")]
            texts.seed(settings: s, status: .watching, database: .allowed, automation: .allowed)
            await shot("05-on-with-people")

            let now = Date()
            let changed = log.add(TextRequest(at: now.addingTimeInterval(-5400), name: "Anna Example", handle: "+447700900101", status: .done,
                                              asked: "Please add a notice for the Harvest Supper, Saturday 6pm in the hall",
                                              reply: "I've added a Harvest Supper slide to Notices: Saturday 6pm, in the hall.",
                                              lines: ["Changed Notices: added slide 4 \u{201C}Harvest Supper\u{201D}"],
                                              changes: [.init(kind: .presentation, id: UUID(), name: "Notices", before: Data(), after: Data())]))
            log.add(TextRequest(at: now.addingTimeInterval(-4000), name: "Ben Example", handle: "+447700900102", status: .asked,
                                asked: "Can you add the youth weekend to the notices", reply: "Which dates is the youth weekend?"))
            let blocked = log.add(TextRequest(at: now.addingTimeInterval(-3000), name: "", handle: "+447700900199", status: .blocked))
            let refused = log.add(TextRequest(at: now.addingTimeInterval(-2400), name: "Ben Example", handle: "+447700900102", status: .refused,
                                              asked: "Start the stream and put the notices on screen",
                                              reply: "I can't do that by text: starting the stream and putting slides on screen are for the operator at the Mac.",
                                              problem: "Refused: go live"))
            let failed = log.add(TextRequest(at: now.addingTimeInterval(-1500), name: "Anna Example", handle: "+447700900101", status: .failed,
                                             asked: "Add this for Sunday https://youtu.be/exampleClip1",
                                             reply: "The download failed: Video unavailable. Nothing was added to Sunday Service.",
                                             problem: "Video unavailable."))
            let video = log.add(TextRequest(at: now.addingTimeInterval(-600), name: "Office", handle: "office@example.org", status: .downloading,
                                            asked: "And this one before the message please https://youtu.be/exampleClip2",
                                            reply: "The download has started. It will go into Sunday Service before Message."))
            log.add(TextRequest(at: now.addingTimeInterval(-60), name: "Anna Example", handle: "+447700900101", status: .waiting,
                                asked: "Change the supper to 6.30pm"))
            texts.seed(settings: s, status: .waiting, database: .allowed, automation: .allowed)
            log.picked = nil
            await shot("06-activity")
            log.picked = blocked
            await shot("07-blocked-entry")
            log.picked = failed
            await shot("08-failed-request")
            log.picked = refused
            await shot("09-refused-request")
            log.picked = changed
            await shot("10-changed-request")
            log.update(changed) { $0.status = .undone; $0.undoneAt = now; $0.undoNotes = ["Notices was left as it is: it has been edited by hand since."] }
            await shot("11-undo-not-clean")
            log.picked = video
            await shot("12-downloading")

            NSApp.windows.first(where: isSettings)?.close()
            texts.shownAsInstalled = false
            log.clear()
            texts.seed(settings: TextSettings(), status: .off, database: .unknown, automation: .notAsked)
            try? "done".write(to: dir.appendingPathComponent("done.txt"), atomically: true, encoding: .utf8)
            exit(0)
        }
    }
}
#endif
