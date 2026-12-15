// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_BIBLESHOTSTEST=<dir> on a throwaway library: imports ProPresenter's Bibles on this Mac into that
/// library (reading ProPresenter's files in place), then draws Import from ProPresenter before and after, Bible >
/// Versions, Show's Bibles panel with a verse from The Message, The Passion Translation and the Ukrainian Bible,
/// all three side by side, a book TPT doesn't have, and a Ukrainian slide full screen and as a lower third, each as
/// a PNG. Every screen's output is set to none first; nothing goes live. The pictures hold licensed text: keep
/// them out of the repository.
@MainActor
enum BibleShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_BIBLESHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, lib = BibleLibrary.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            func step(_ s: String) {
                let f = dir.appendingPathComponent("steps.txt")
                let line = "\(Date()) \(s)\n"
                if let h = try? FileHandle(forWritingTo: f) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
                else { try? line.write(to: f, atomically: true, encoding: .utf8) }
            }
            @MainActor func write(_ v: NSView, _ name: String) {
                step(name)
                guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
            /// A view drawn over the main window's content (hidden with the app), captured, then taken away.
            @MainActor func offscreen<V: View>(_ view: V, _ size: NSSize, _ name: String) async {
                step("overlay \(name)")
                guard let main = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }), let content = main.contentView else { step("no main window"); return }
                let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height, alignment: .topLeading).background(Signal.surface))
                host.sizingOptions = []
                host.frame = NSRect(x: 0, y: content.bounds.height - size.height, width: size.width, height: size.height)
                content.addSubview(host)
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                write(host, name)
                host.removeFromSuperview()
            }
            @MainActor func shot(_ name: String) async {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }), let v = w.contentView else { return }
                write(v, name)
            }

            step("scan")
            let found = await lib.scanProPresenter()
            step("import")
            let (done, bad) = await lib.importProPresenter(found.filter { !lib.status($0).builtIn })
            try? ("imported: \(done.map(\.abbreviation))\nnot imported: \(bad)\n").write(to: dir.appendingPathComponent("import-log.txt"), atomically: true, encoding: .utf8)

            // Show's lower panel on Bibles, a new panel per reading.
            if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) { w.setContentSize(NSSize(width: 1560, height: 980)) }
            ui.mode = .operate
            // The lower panel is hidden by the standard Show profile; opened here so the pictures show it.
            store.editShow { $0.showProfile.set(.bottomDock, .open) }
            ui.browserOff = false
            ui.dockHeight = 520
            let readings: [(String, [String], String)] = [
                ("04-bibles-panel-message", ["MSG"], "John 3:16"),
                ("05-bibles-panel-tpt", ["TPT"], "Psalm 23:1-2"),
                ("06-bibles-panel-ukrainian", ["UKR"], "John 3:16"),
                ("07-bibles-panel-side-by-side", ["MSG", "TPT", "UKR"], "John 3:16"),
                ("08-bibles-panel-tpt-missing-book", ["TPT"], "Genesis 1:1"),
            ]
            for (name, versions, ref) in readings {
                lib.lastUsed = versions
                BibleSheet.startReference = ref
                ui.bottom = .media
                try? await Task.sleep(nanoseconds: 500_000_000)
                ui.bottom = .bibles
                await shot(name)
            }

            // A Ukrainian verse as slides: full screen in the scripture theme, and as a lower third.
            step("slides")
            if let ukr = lib.bible("UKR"), let p = try? ukr.passages("John 3:16") {
                let slide = Bible.presentation(p, versions: [ukr]).groups.first?.slides.first ?? Slide()
                let theme = store.theme(for: Presentation(name: "", kind: .scripture))
                let lower = Theme(name: "Lower third", textBox: Box(x: 160, y: 780, w: 1600, h: 240))
                let scale = 0.5
                func canvas(_ s: Slide, _ t: Theme) -> some View {
                    ZStack { Color.black; SlideCanvas(slide: s, theme: t).scaleEffect(scale, anchor: .topLeading) }
                        .frame(width: canvasSize.width * scale, height: canvasSize.height * scale, alignment: .topLeading).clipped()
                }
                let size = NSSize(width: canvasSize.width * scale, height: canvasSize.height * scale)
                await offscreen(canvas(slide, theme), size, "09-ukrainian-slide")
                await offscreen(canvas(slide.restyled(for: lower), lower), size, "10-ukrainian-lower-third")
            }
            BibleSheet.startReference = nil
            // The import list with the earlier versions marked imported, and Bible > Versions.
            await offscreen(ProPresenterBiblesSheet(), NSSize(width: 560, height: 520), "01-import-from-propresenter")
            await offscreen(BibleVersionsSheet(), NSSize(width: 560, height: 800), "02-bible-versions")
            exit(0)
        }
    }
}
#endif
