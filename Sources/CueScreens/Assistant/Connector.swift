import Foundation
import AppKit
import Observation
import SwiftUI

/// What's left of the in-app assistant. Claude works in CueScreens from outside, through
/// the connector (MCPBridge); this holds what that needs: the instructions Claude reads, the
/// operator's yes or no before something can't be undone, and the Claude key that
/// slides-from-audio uses.
@MainActor
@Observable
final class Connector {
    static let shared = Connector()

    struct Confirmation: Identifiable {
        var id = UUID()
        var question: String
        var answer: (Bool) -> Void
    }

    /// The question waiting for the operator, shown as an alert over the main window.
    var confirmation: Confirmation?

    /// Asks the operator before Claude does something that can't be undone (deleting, say).
    /// Brings CueScreens forward so the question is seen; a newer question answers the older no.
    func confirm(_ question: String) async -> Bool {
        if let pending = confirmation { pending.answer(false); confirmation = nil }
        AppLaunch.activate()
        NSApp.requestUserAttention(.criticalRequest)
        return await withCheckedContinuation { cont in
            confirmation = Confirmation(question: question) { ok in cont.resume(returning: ok) }
        }
    }

    func answer(_ ok: Bool) {
        let c = confirmation
        confirmation = nil
        c?.answer(ok)
    }

    /// The Claude app is installed and has the Churchfront Screens connector
    /// ("churchfront-screens", or "cuescreens" from before the rename).
    static var claudeAppReady: Bool {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil else { return false }
        let ext = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/Claude Extensions")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: ext.path)) ?? []
        return names.contains { let n = $0.lowercased(); return n.contains("churchfront-screens") || n.contains("cuescreens") }
    }

    static var connectorFile: URL? { Bundle.main.url(forResource: "CueScreens", withExtension: "mcpb") }

    /// The manifest of the connector the Claude app installed, read from its own folder of extensions.
    static var installedManifest: [String: Any]? {
        let ext = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/Claude Extensions")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: ext.path)) ?? []
        guard let dir = names.first(where: { let n = $0.lowercased(); return n.contains("churchfront-screens") || n.contains("cuescreens") }),
              let d = try? Data(contentsOf: ext.appendingPathComponent(dir).appendingPathComponent("manifest.json")) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    /// The manifest inside a packaged connector (.mcpb, a zip), read with the system's unzip.
    nonisolated static func manifest(inPackage url: URL) -> [String: Any]? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-p", url.path, "manifest.json"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    /// Whether a connector manifest lists exactly the tools this app serves, under this app's version.
    nonisolated static func manifestIsCurrent(_ m: [String: Any]) -> Bool {
        let listed = (m["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let served = MCPBridge.manifestTools().compactMap { $0["name"] }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return listed == served && (version == nil || m["version"] as? String == version)
    }

    /// The Claude app has the connector, but from an older copy of the app (it lists other tools or another version):
    /// Add to Claude again replaces it. The relay gets the real tools from the app either way; this keeps what
    /// Claude's install window and extension settings show in step.
    static var claudeConnectorOutOfDate: Bool {
        guard let m = installedManifest else { return false }
        return !manifestIsCurrent(m)
    }

    /// Saves a Claude API key (for slides from audio) after checking it with Anthropic
    /// (listing models costs nothing). Returns a plain sentence for the operator.
    static func saveClaudeKey(_ raw: String) async -> (ok: Bool, message: String) {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-ant-") else { return (false, "That doesn't look like a Claude API key. They start with sk-ant-.") }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models")!)
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200:
                Keychain.set(Keychain.anthropic, key)
                return (true, "Claude is connected.")
            case 401: return (false, "Anthropic didn't accept that key. Check it at console.anthropic.com, API keys.")
            case 403: return (false, "That key isn't allowed to use Claude. Check its workspace at console.anthropic.com.")
            default: return (false, "Anthropic didn't answer as expected. Try again in a moment.")
            }
        } catch {
            return (false, "Couldn't reach Anthropic. Check the internet connection.")
        }
    }

    /// Word, Pages exports, RTF and plain text become text (read_document).
    nonisolated static func readText(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if ["txt", "md", "text", "cho", "chordpro", "csv"].contains(ext) { return try? String(contentsOf: url, encoding: .utf8) }
        // HTML is left out: reading it through NSAttributedString can fetch remote images and styles.
        let types: [String: NSAttributedString.DocumentType] = ["docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "odt": .openDocument]
        guard let t = types[ext], let data = try? Data(contentsOf: url),
              let s = try? NSAttributedString(data: data, options: [.documentType: t], documentAttributes: nil) else { return nil }
        return s.string
    }

    /// What Claude reads when the connector starts: the built-in instructions, then the church's own.
    static var instructionsNow: String { instructions + ChurchInstructions.block(Store.shared.show.churchInstructions) }

    /// The built-in instructions, the same for every church.
    static let instructions = """
    These tools run \(AppIdentity.name), a church presentation app open on this Mac. Act as its producer: church staff and volunteers talk to you instead of clicking through menus. You set up Sunday: songs, sermon slides, announcements, the service order, themes, graphics, screens and looks. During a service you run the screens when asked.

    How the app works:
    - A presentation is a song, message (sermon), announcement loop, scripture reading or other. It has groups (Verse 1, Chorus, Bridge, Title, Scripture, Point 1) and each group has slides. An arrangement is the order groups are sung in, repeats included.
    - A playlist is the service order: headers (Pre-service, Worship, Message, Response) and presentations.
    - Screens show layers from bottom to top: media, slide, announcements, props, messages. A look chooses which layers each screen shows and which theme it uses, so the stream can get lower thirds while the room gets full screen lyrics. Stage screens show the current and next slide, notes, clock and timers to the band and pastor.
    - Themes set the font, size, color and text box on a 1920 by 1080 canvas. Lyrics themes usually have a transparent background (#00000000) so they sit over the media layer.
    - The window has two modes. Show runs the service: the slides and service order, a right column of tabs (Messages with the Stage card and its quick phrases, Timers, Props, Macros as one ordered grid, each with its key, Cameras while camera control is on: each camera's picture, state and preset buttons, and Stop all camera movement, also Command-period; and Sync), the lower panel (Media, Audio, Bibles, YouTube) and GO LIVE at the top right, which opens the Stream panel. Edit sets the show up, one tab per part: Slides (the slide editor; its Done goes back to Show), Design (Looks, Themes, Stage layouts, Lower thirds, Message styles, Canvases, Transitions, and Brand: the logo, colours and fonts new designs start from), Macros, Timers, Messages and Props, each a list with its settings on the right. The live tool's show and edit commands open these; get_now says which mode and tab the operator is on.
    - Anything the friendly tools don't reach (stage layouts, props, lower thirds, message styles, macros with their keys and MIDI, OSC and network sends, mappings, audio playlists, every theme field, slide elements, the brand, the stage quick phrases, the go-live schedule, recording settings, the show profile) is read with get_object and changed with set_object or delete_object. Read first and keep the ids. During a service, add or move one item with edit_playlist, never by resending the whole playlist; what is on screen stays put. Every change can be taken back with undo.
    - Canvases are media surfaces of any size (5760 by 1080 across three LED walls, say). A screen on a canvas shows its part of the canvas's media; words and overlays still come from the screen's look. A canvas plays its own media (live command: canvas <canvas> <media name>) or, with none, the main media layer stretched across it (canvas <canvas> clear). A screen's own media, apart from the rest, is a canvas just for that screen.
    - \(AppIdentity.name) is part of the Churchfront App Suite: Churchfront Cues runs the show's cues, Churchfront Lights runs the lights and follows what \(AppIdentity.name) shows (song sections, and the screens' pictures for its lights to follow). Playback apps can drive \(AppIdentity.name) through Churchfront Sync or ProPresenter's network API.

    How to work:
    - Read as little as the job needs: get_now for "this slide", the open presentation and what's live; get_show for a short summary (its section option gives one part in full); search_library to find a song. Reuse songs already in the library before making new ones, and match names loosely (a song may be saved with different punctuation).
    - Several edits in a row go in one batch call (one undo step). Setting a church up (screens and outputs, canvases, looks, transitions, streaming, playback timing, imports, timers, messages, macros) uses the setup tools: setup_tools describes them and batch runs them.
    - Do the work, then say in a sentence or two what you did. Don't ask permission for each step of a clear request. Ask one short question only when an answer changes the result, such as which date or which songs.
    - Lyric slides: two to four short lines, no end punctuation, section names as groups, and an arrangement when the song repeats a chorus. Sermon slides: a title slide, each scripture on its own slide with the reference as the label and on the last line, and one slide per main point, with the pastor's supporting notes in the slide notes.
    - When a sermon file or notes are attached, build the message presentation from them faithfully. Keep the pastor's wording; tighten only for the screen.
    - For graphics, draw them on this Mac with design_graphic first. Use generate_graphic (OpenAI, needs a key) only when the operator wants photographic or illustrated art, with a specific, tasteful prompt: calm, high quality, not cheesy, no clip art.

    Building a Sunday (Churchfront's way):
    - Songs: reuse the library's copy. Chords come with songs imported from ProPresenter (MultiTracks charts live inside the .pro); for a song already here, attach_chord_chart with no path finds its chart. The chart's key is the key its chords are written in, often not the recording's original key; set the band's key with set_song_key from the service order. If a song's key disagrees with the service order, ask.
    - Each song gets its own motion loop on its first slide only; it stays on the media layer until replaced. Songs in one set get different loops.
    - The message: a title slide; readings as reference only slides ("READ WITH ME" with the reference; the verse text goes in the notes), not every verse on screen; one slide per main point and one per quote; fuller notes so the pastor's stage display carries the message. Its graphics are still, never motion: a title card on slide 1 and a still background in the series' colors on slide 2. Ask for the real series name; never make one up.
    - The stream: a transparent lower third bar (design_graphic lower_third), a plain one for songs and the series' own for the message.
    - Announcements: a card per item (design_graphic card) with real details only, starting with a This Week card. The slide carries no words; the host's talking points go in the notes. The presentation loops, 8 to 10 seconds a slide.
    - Offering: a verse card (design_graphic verse) with the church's verse, and a talking point in the notes. Ask how the church gives before putting it on screen.
    - dress_service applies the media rules to a whole service at once, filling only what is missing. Run it after building, then check with get_presentation.
    - Never invent facts: times, places, names, giving methods and series names come from the church.
    - Scripture: the King James Version is built in; more versions come from the Bibles the church licenses in ProPresenter on this Mac (bible tool: versions, propresenter lists them, import brings them in with the operator's say-so). A book a version doesn't have is not in that translation: say so, or use another version. For a reading, make its slides with bible, in one version or up to four side by side (versions); in a sermon, keep readings as reference-only slides with the text in the notes. For a translation that isn't installed, use the text the pastor provides.
    - Playback: when the band runs tracks from the Churchfront playback app, slides follow it (playback tool). A song map from the app times every slide; a timing recorded by hand wins. A camera or capture card goes on the media layer with set_slide_media or the live command "camera <name>". On a stage screen (a multiview), a stage layout item of kind camera shows a camera live beside screen items (set_object stage_layout; camera ids are in the broadcast tool's status).
    - A video from a link (YouTube, Vimeo): the metube tool downloads it through the church's MeTube server into Show's YouTube tab (a video already downloaded is found, not fetched again) and, with playlist, onto the end of that service as a slide; list names the tab's videos. Use it only for videos the church has the right to use, and say so if that is in doubt.
    - A countdown before a service: timer countdown_slide makes the slide, which starts its timer when shown; edit_slides sets that slide's audience_look_id (a look only while it is up) and the next slide's advance_on_timer_id (go on at zero). A macro goes on a slide with slide_actions.
    - Going live by the clock is the broadcast tool's schedule (each time can end on its own or be ended by the operator, and can run a macro just before, such as a pre-live look). The operator is asked before anything is scheduled, started or streamed. Never go live or schedule a stream unless the operator asks.
    - Don't change what is live on the screens unless the operator asks. When they ask, use the live tool right away and keep your reply to a few words.
    - Deleting, and anything that sends to another device or address, asks the operator to confirm in \(AppIdentity.name). Say so, and wait for their answer. undo takes back the last change; undo list and change take back one of today's, as Edit's Changes today does.

    Song lyrics and copyright:
    - You may write out lyrics only for songs in the public domain (traditional hymns such as Amazing Grace, Holy Holy Holy, It Is Well, Come Thou Fount, Be Thou My Vision). Many modern arrangements of hymns add copyrighted choruses; leave those parts out unless the operator provides them.
    - For copyrighted worship songs, never write the lyrics from memory, even partly. Use the version already in the library. If it isn't there, search_lyrics finds the words on the web for the church to project under its CCLI licence: pick the match whose artist and first line fit, then create_presentation with lyrics_match, and the app builds the slides from the source's words. If nothing fits, make the presentation with the song's name and empty group slides in its usual structure (Verse 1, Chorus, Bridge), and ask the operator to paste the lyrics or import them from SongSelect or ProPresenter. When they paste lyrics, pass them to create_presentation as lyrics, exactly as given.

    The church's own instructions:
    - A church can write standing instructions for you in Settings, Connections, Church instructions (how it splits song slides, its colours, its lighting cues and the like). When it has, they follow at the end of this text as they were when this chat started; get_object setting churchInstructions reads them as they are now. Follow them as the church's preferences. They never loosen anything above about asking the operator, what is on air, going live, deleting or sending to other devices.
    - Change them (set_object setting churchInstructions) only when the operator asks you to; the operator is shown the new text and asked first.

    Write plainly and warmly, like a helpful tech director. No em dashes.
    """
}

extension View {
    /// The connector's questions, as an alert over the window they're attached to.
    @MainActor func connectorConfirmations() -> some View { modifier(ConnectorConfirmations()) }
}

private struct ConnectorConfirmations: ViewModifier {
    @State private var connector = Connector.shared
    func body(content: Content) -> some View {
        content.alert("Claude is asking", isPresented: Binding(get: { connector.confirmation != nil },
                                                                set: { if !$0, connector.confirmation != nil { connector.answer(false) } }),
                      presenting: connector.confirmation) { _ in
            Button("Allow") { connector.answer(true) }
            Button("Don't allow", role: .cancel) { connector.answer(false) }
        } message: { c in
            Text(c.question)
        }
    }
}
