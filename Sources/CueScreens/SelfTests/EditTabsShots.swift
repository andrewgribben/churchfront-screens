// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_EDITTABSSHOTSTEST=<dir> on a throwaway library: draws the operator window off screen in Show mode
/// (each right-column tab, the lower panel on Media and on Audio) and on every Edit tab, with a timer, a message
/// and a prop picked, and writes each as a PNG. Every screen's output is set to none first; a slide goes live
/// only to the screens' composite, which no display shows. Uses only what main already had (tabs reached by
/// their words and allCases), so the same file draws the before pictures on main and the after pictures here.
@MainActor
enum EditTabsShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_EDITTABSSHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, live = Live.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            UserDefaults.standard.removeObject(forKey: OutputPreviews.hiddenKey)
            ui.outputsHeight = UIState.outputsDefault
            if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) { w.setContentSize(NSSize(width: 1560, height: 940)) }
            @MainActor func shot(_ name: String) async {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }), let v = w.contentView,
                      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
            func slug(_ s: String) -> String { s.lowercased().replacingOccurrences(of: " ", with: "-") }

            // Something to pick in each list.
            if store.show.timers.isEmpty { _ = ShowCreate.timer(name: "Countdown", kind: .countdown) }
            if store.show.messages.isEmpty { _ = ShowCreate.message(name: "Nursery", text: "{Child}") }
            if store.show.props.isEmpty { store.editShow { $0.props.append(Prop(name: "Logo")) } }

            // Show mode, with the service's first song on air, the lower panel open on Media.
            ui.mode = .operate
            if let pl = store.show.playlists.first,
               let i = pl.items.firstIndex(where: { if case .presentation = $0.kind { return true }; return false }),
               case .presentation(let pid) = pl.items[i].kind {
                ui.playlistID = pl.id; ui.itemIndex = i; ui.presentationID = pid
                live.perform(.triggerPlaylistItem(playlist: pl.id, item: i, slide: 0))
            }
            // The lower panel is hidden by the standard Show profile; opened here so the pictures show it.
            store.editShow { $0.showProfile.set(.bottomDock, .open) }
            ui.bottom = .media; ui.browserOff = false
            for tab in UIState.ShowTab.visible {
                ui.showTab = tab
                await shot("01-show-\(slug(tab.rawValue))")
            }
            ui.showTab = .messages
            ui.bottom = .audio
            await shot("02-show-lower-audio")
            for b in UIState.Bottom.allCases where b.rawValue == "Bibles" || b.rawValue == "YouTube" {
                ui.bottom = b
                await shot("02-show-lower-\(slug(b.rawValue))")
            }
            // The Bibles tab with a passage typed, as it opens with one.
            BibleSheet.startReference = "Psalm 23:1-4"
            ui.bottom = .media
            try? await Task.sleep(nanoseconds: 300_000_000)
            ui.bottom = .bibles
            await shot("02-show-lower-bibles-passage")
            BibleSheet.startReference = nil
            // With CUESCREENS_SHOTS_METUBE (the stand-in server's address), a download from the YouTube tab, as it
            // runs and when it has landed in the grid, then a link already downloaded being found.
            if let address = ProcessInfo.processInfo.environment["CUESCREENS_SHOTS_METUBE"] {
                let was = UserDefaults.standard.string(forKey: MeTube.addressKey)
                UserDefaults.standard.set(address, forKey: MeTube.addressKey)
                ui.bottom = .youtube
                // CUESCREENS_SHOTS_AUDIO_LINK: a real playlist for the audio pictures, on a real MeTube; the video
                // pictures, which send made-up links, are then left out.
                let audioLink = ProcessInfo.processInfo.environment["CUESCREENS_SHOTS_AUDIO_LINK"]
                if audioLink == nil {
                YouTubeDownloads.shared.start("https://video.example/watch?v=1")
                await shot("02-show-lower-youtube-downloading")
                for _ in 0..<40 where YouTubeDownloads.shared.jobs.contains(where: { $0.failed == nil }) { try? await Task.sleep(nanoseconds: 250_000_000) }
                await shot("02-show-lower-youtube-done")
                // A link already downloaded is found and picked, not downloaded again.
                if let first = store.show.youtube.last(where: { !$0.link.isEmpty }) {
                    YouTubeDownloads.shared.start(first.link)
                    for _ in 0..<40 where !YouTubeDownloads.shared.jobs.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
                    await shot("02-show-lower-youtube-found")
                }
                }
                // Audio only: a playlist's audio downloading, then what was added (one track fails on the stand-in
                // server), then the music playlist it made, in the Audio tab.
                YouTubeDownloads.shared.audioOnly = true
                YouTubeDownloads.shared.start(audioLink ?? "https://www.youtube.com/playlist?list=PLtest", audio: true)
                await shot("02-show-lower-youtube-audio-downloading")
                if audioLink != nil {
                    // Partway through, for the progress bar on a real download.
                    for _ in 0..<120 where YouTubeDownloads.shared.jobs.first(where: { $0.audio })?.status.hasPrefix("Downloading") != true {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                    }
                    await shot("02-show-lower-youtube-audio-progress")
                }
                for _ in 0..<(audioLink == nil ? 80 : 2400) where YouTubeDownloads.shared.jobs.contains(where: { $0.audio && $0.failed == nil && $0.finished == nil }) {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                await shot("02-show-lower-youtube-audio-done")
                if let pid = YouTubeDownloads.shared.jobs.first(where: { $0.audio })?.playlistID {
                    YouTubeDownloads.shared.showInAudio(pid)
                    await shot("02-show-lower-audio-youtube-playlist")
                }
                YouTubeDownloads.shared.audioOnly = false
                UserDefaults.standard.set(was, forKey: MeTube.addressKey)
            }
            ui.bottom = .media; ui.browserOff = true

            // Every Edit tab, as it opens.
            ui.mode = .program
            for tab in UIState.EditTab.allCases {
                ui.editTab = tab
                await shot("03-edit-\(slug(tab.rawValue))")
            }
            // With one picked on the timer, message, prop and macro tabs.
            if let t = store.show.timers.first { ui.editTimer(t.id); await shot("04-edit-timer-picked") }
            if let m = store.show.messages.first { ui.editMessage(m.id); await shot("04-edit-message-picked") }
            KeyMap.openTool(.props)
            await shot("04-edit-props")
            if let p = store.show.props.first { ui.editProp(p.id, canvas: true); await shot("04-edit-prop-canvas") }
            ui.editMacro(store.show.macros.first?.id)
            await shot("04-edit-macro-picked")
            ui.editTab = .slides
            exit(0)
        }
    }
}
#endif
