import Foundation

/// The commands a remote can send, for Help, Remote Commands and the connector's "remote" setting: the app's own
/// text commands (TCP, UDP, HTTP, OSC and RossTalk all take them) and the Presentation API requests it answers.
/// Each text command's examples are run through `CommandParser` by the self-tests against a show with the names
/// used here, so the page never lists a word the app doesn't take. The words match the labels on the buttons
/// (Props, Macros, Looks, Stage message, Clear audio); the older words stay as aliases, so buttons made before
/// keep working.
enum RemoteCommands {
    struct Entry: Hashable {
        /// The command as an operator types it, with <placeholders>.
        var command: String
        var does: String
        /// Lines that work, the first in the button's own words, the rest older or shorter ways to say it.
        var examples: [String]
        /// The key or button it matches in the operator window, if any.
        var key: String? = nil
    }
    struct Section: Hashable {
        var title: String
        var entries: [Entry]
    }

    /// The names the examples use: those a new library starts with, so the examples work as printed there too,
    /// and the self-tests make a show they work against.
    enum Sample {
        static let macro = "Walk-in", prop = "Corner Bug", look = "Service", message = "Parent Page"
        static let messageField = "Child", timer = "Service Countdown", stageLayout = "Band", stageScreen = "Stage"
        static let playlist = "Sunday", presentation = "Welcome", section = "Chorus"
        static let camera = "Camera 1"
    }

    static let text: [Section] = [
        Section(title: "Slides", entries: [
            Entry(command: "next", does: "Next slide", examples: ["next", "next slide"], key: "Right Arrow, Space"),
            Entry(command: "previous", does: "Previous slide", examples: ["previous", "prev", "back"], key: "Left Arrow"),
            Entry(command: "next item", does: "Next item in the playlist", examples: ["next item", "next song"], key: "Command Down Arrow"),
            Entry(command: "previous item", does: "Previous item in the playlist", examples: ["previous item", "prev item"], key: "Command Up Arrow"),
            Entry(command: "slide <n>", does: "Slide n of the live presentation", examples: ["slide 1"]),
            Entry(command: "section <name>", does: "The next section with that name (Verse 2, Chorus)",
                  examples: ["section \(Sample.section)", "group \(Sample.section)", "go to \(Sample.section)"]),
            Entry(command: "item <n> [slide <m>]", does: "An item of the open playlist", examples: ["item 1", "item 1 slide 1"]),
            Entry(command: "playlist <name> item <n>", does: "An item of a named playlist", examples: ["playlist \(Sample.playlist) item 1"]),
            Entry(command: "presentation <name> [<n>]", does: "A presentation from the library", examples: ["presentation \(Sample.presentation)", "song \(Sample.presentation)"]),
        ]),
        Section(title: "Clear", entries: [
            Entry(command: "clear all", does: "Clear everything but the video input", examples: ["clear all", "clear"], key: "F1"),
            Entry(command: "clear slide", does: "Clear the words", examples: ["clear slide"], key: "F2"),
            Entry(command: "clear media", does: "Clear the media layer", examples: ["clear media"], key: "F3"),
            Entry(command: "clear props", does: "Take every prop down", examples: ["clear props", "clear overlays"], key: "F4"),
            Entry(command: "clear audio", does: "Fade out the music", examples: ["clear audio", "stop music"], key: "F5"),
            Entry(command: "clear messages", does: "Take the message down", examples: ["clear messages", "hide message"], key: "F6"),
            Entry(command: "clear announcements", does: "Clear the announcements layer", examples: ["clear announcements"], key: "F7"),
            Entry(command: "clear to logo", does: "Clear to the logo", examples: ["clear to logo", "logo"], key: "F12"),
            Entry(command: "clear input", does: "Clear the video input (a camera)", examples: ["clear input", "clear camera"]),
        ]),
        Section(title: "Looks, props, macros and messages", entries: [
            Entry(command: "look <name>", does: "Switch to a look", examples: ["look \(Sample.look)", "looks \(Sample.look)", "mode \(Sample.look)"]),
            Entry(command: "props <name>", does: "Show a prop, or take it down if it's up", examples: ["props \(Sample.prop)", "prop \(Sample.prop)", "overlay \(Sample.prop)"]),
            Entry(command: "macro <name>", does: "Run a macro", examples: ["macro \(Sample.macro)", "macros \(Sample.macro)"]),
            Entry(command: "message <name> <field>=<text>", does: "Show a message with its blanks filled in",
                  examples: ["message \(Sample.message) \(Sample.messageField)=427", "message \(Sample.message) 427"]),
            Entry(command: "stage message <text>", does: "Send words to the stage screens", examples: ["stage message Two minutes", "stage Two minutes"]),
            Entry(command: "hide stage", does: "Take the stage message down", examples: ["hide stage", "clear stage"]),
            Entry(command: "stage layout <name> [on <screen>]", does: "A layout on the stage screens",
                  examples: ["stage layout \(Sample.stageLayout)", "stage layout \(Sample.stageLayout) on \(Sample.stageScreen)"]),
        ]),
        Section(title: "Timers and media", entries: [
            Entry(command: "timer start|stop|reset|restart <name>", does: "Run a timer",
                  examples: ["timer start \(Sample.timer)", "timer reset \(Sample.timer)", "timers start \(Sample.timer)"]),
            Entry(command: "pause | play", does: "Pause or play the media", examples: ["pause", "play"]),
            Entry(command: "music next | music stop", does: "Skip or stop the music", examples: ["music next", "music stop"]),
        ]),
        Section(title: "Cameras", entries: [
            Entry(command: "preset <name|number> on <camera> [then switch [after <seconds>]]",
                  does: "Move a PTZ camera to a preset (even when it is on air); then switch waits its travel time and puts it on air",
                  examples: ["preset 2 on \(Sample.camera)", "preset 2 on \(Sample.camera) then switch", "preset 2 on \(Sample.camera) then switch after 3"]),
            Entry(command: "ptz stop [<camera>]", does: "Stop one PTZ camera moving, or every one", examples: ["ptz stop", "ptz stop \(Sample.camera)"]),
        ]),
        Section(title: "Recording and stream", entries: [
            Entry(command: "record on|off|toggle", does: "Record to disk", examples: ["record toggle", "start recording", "stop recording"]),
            Entry(command: "go live", does: "Start the stream (only with Let remotes go live on)", examples: ["go live", "stream start"]),
            Entry(command: "end stream", does: "End the stream", examples: ["end stream", "stream stop"]),
        ]),
        Section(title: "Operator window", entries: [
            Entry(command: "show [messages|timers|stage|props|macros|sync]", does: "Show mode, on that operator tab", examples: ["show props", "show macros"], key: "Control S"),
            Entry(command: "edit [slides|design|macros|timers|messages|props]", does: "Edit mode, on that tab", examples: ["edit macros", "edit slides"], key: "Control E"),
            Entry(command: "previews all | only <screen> | add <screen> | remove <screen>", does: "Which screens the Outputs previews show, in Show and Edit", examples: ["previews only Front Screens", "previews all"]),
            Entry(command: "previews bigger | smaller | reset | <points>", does: "How tall the Outputs previews are", examples: ["previews bigger", "previews 320"]),
            Entry(command: "edit transitions", does: "Edit mode, on Design's Transitions page", examples: ["edit transitions"]),
            Entry(command: "edit [timers|messages|props] [<name>]", does: "Edit mode on the Timers, Messages or Props tab, where they are made and changed, on that one", examples: ["edit timers", "edit props"]),
            Entry(command: "edit tabs <names> | edit reset tabs", does: "The order of Edit's tabs, kept between launches; keys follow a tab's name", examples: ["edit tabs slides, messages, timers", "edit reset tabs"]),
            Entry(command: "show tabs <names> | show reset tabs", does: "The order of Show's operator tabs, kept between launches", examples: ["show tabs timers, messages", "show reset tabs"]),
            Entry(command: "open live [announcement]", does: "Open the live presentation (or announcement) in the slide grid", examples: ["open live", "open live announcement"], key: "Command L"),
            Entry(command: "reveal in library", does: "Show the open presentation in the Library", examples: ["reveal in library", "reveal"], key: "Option Command L"),
            Entry(command: "stream [live|setup|close]", does: "Open the Stream panel on that page, or close it (the stream carries on)", examples: ["stream setup", "stream close"], key: "Control Command 3"),
            Entry(command: "view monitors|service|playlists|media|audio|bibles|youtube|panel|mixer [on|off|toggle]", does: "Show or hide that part of the operator window, as the View menu and the top bar's buttons do (no state flips it). panel is Show's lower panel on its last tab; media, audio, bibles and youtube open it on theirs",
                  examples: ["view monitors on", "view mixer off", "view media browser off", "view bibles on", "view panel toggle"], key: "Option Command P (monitors)"),
            Entry(command: "view panel tabs <names in order> | view panel reset tabs", does: "Set the order of Show's lower panel tabs (media, audio, bibles, youtube), kept between launches",
                  examples: ["view panel tabs bibles, media", "view panel reset tabs"]),
            Entry(command: "view design <section> [open|fold|toggle]", does: "Open or fold a section of the Design sidebar (looks, themes, stage layouts, lower thirds, message styles, canvases, show, brand), as its header does; kept between launches",
                  examples: ["view design themes open", "view design lower thirds fold"]),
            Entry(command: "customize show [done]", does: "View, Customize Show Mode: click parts to open, lock or hide them in Show mode; done finishes", examples: ["customize show done"]),
            Entry(command: "screens identify | screens reopen", does: "Screens, Identify Displays (each display's number for three seconds) or Reopen Output Windows",
                  examples: ["screens reopen", "reopen output windows"]),
            Entry(command: "key <command>", does: "Any command in Settings, Shortcuts, by its name or menu title, as its key does", examples: ["key monitors", "key show live presentation"]),
            Entry(command: "settings [page]", does: "Open Settings (screens, ports, audio, midi, network…)", examples: ["settings network", "setup network"]),
            Entry(command: "help remote commands", does: "Open this page", examples: ["help remote commands"]),
        ]),
    ]

    /// The Presentation API requests this app answers, on its own port (ProPresenter's published API shapes; see
    /// PresentationAPI.swift). Companion's ProPresenter module sends these. <id> takes a name as well as an id.
    struct Endpoint: Hashable { var method: String; var path: String; var does: String }
    static let presentationAPI: [Endpoint] = [
        Endpoint(method: "GET", path: "/v1/trigger/next", does: "Next slide"),
        Endpoint(method: "GET", path: "/v1/trigger/previous", does: "Previous slide"),
        Endpoint(method: "GET", path: "/v1/presentation/active/<index>/trigger", does: "A slide of the live presentation (0 based)"),
        Endpoint(method: "GET", path: "/v1/presentation/<id>/trigger", does: "A presentation's first slide"),
        Endpoint(method: "GET", path: "/v1/presentation/active/group/<name>/trigger", does: "A section of the live presentation"),
        Endpoint(method: "GET", path: "/v1/presentation/focused/next/trigger", does: "Next slide of the focused presentation"),
        Endpoint(method: "GET", path: "/v1/playlist/<id>/<index>/trigger", does: "An item of a playlist"),
        Endpoint(method: "GET", path: "/v1/playlist/<id>/focus", does: "Focus a playlist"),
        Endpoint(method: "GET", path: "/v1/clear/layer/<layer>", does: "Clear slide, media, video_input, audio, props, messages or announcements"),
        Endpoint(method: "GET", path: "/v1/clear/group/<id>/trigger", does: "Clear all"),
        Endpoint(method: "GET", path: "/v1/macro/<id>/trigger", does: "Run a macro"),
        Endpoint(method: "GET", path: "/v1/look/<id>/trigger", does: "Switch to a look"),
        Endpoint(method: "GET", path: "/v1/prop/<id>/trigger", does: "Show a prop (/clear takes it down)"),
        Endpoint(method: "POST", path: "/v1/message/<id>/trigger", does: "Show a message, its blanks in the body"),
        Endpoint(method: "GET", path: "/v1/message/<id>/clear", does: "Take a message down"),
        Endpoint(method: "PUT", path: "/v1/stage/message", does: "Stage message (DELETE takes it down)"),
        Endpoint(method: "GET", path: "/v1/stage/screen/<screen>/layout/<layout>", does: "A stage screen's layout"),
        Endpoint(method: "GET", path: "/v1/timer/<id>/start", does: "Start a timer (also stop, reset)"),
        Endpoint(method: "GET", path: "/v1/timers/reset", does: "Every timer (also start, stop)"),
        Endpoint(method: "PUT", path: "/v1/status/audience_screens", does: "Outputs on or off (true or false)"),
        Endpoint(method: "GET", path: "/v1/transport/presentation/pause", does: "Pause or play the media (/play)"),
        Endpoint(method: "GET", path: "/v1/capture/start", does: "Start recording (/stop); never the stream"),
        Endpoint(method: "POST", path: "/v1/status/updates", does: "Live feedback, kept open (slide, timers, looks…)"),
    ]

    /// How each way in is reached, with this library's ports.
    static func connections(_ c: ControlSettings) -> [(name: String, on: Bool, how: String)] {
        [
            ("Companion, ProPresenter module", c.proPresenterAPIEnabled, "Host: this Mac's address. Port: \(c.proPresenterAPIPort)."),
            ("TCP text (Companion Generic TCP)", c.tcpEnabled, "Port \(c.tcpPort). One command a line; answers OK or ERR."),
            ("OSC", c.oscEnabled, "Port \(c.oscPort). Address /next, /look/Service, /macro/Walk-in."),
            ("HTTP", c.httpEnabled, "Port \(c.httpPort). GET /api/command?c=next (the remote password, if set)."),
            ("UDP text", c.udpEnabled, "Port \(c.udpPort). One command a line."),
            ("RossTalk", c.rossTalkEnabled, "Port \(c.rossTalkPort). GPI and CC triggers, or text commands."),
        ]
    }

    /// The reference and the remotes' state as JSON, for the connector.
    @MainActor static func json() -> [String: Any] {
        let c = Store.shared.show.control, services = ControlServices.shared
        let state: String
        switch services.remoteState() { case .off: state = "off"; case .waiting: state = "waiting"; case .connected: state = "connected" }
        return [
            "state": state,
            "allowRemoteGoLive": c.allowRemoteGoLive,
            "connected": services.peers.mapValues { $0 },
            "lastCommands": services.recent.filter { ControlServices.remoteSources.contains($0.source) }.suffix(10).map {
                ["source": $0.source, "text": $0.text, "ok": $0.ok, "result": $0.result, "at": ISO8601DateFormatter().string(from: $0.at)] as [String: Any]
            },
            "ways": connections(c).map { ["name": $0.name, "on": $0.on, "how": $0.how] as [String: Any] },
            "textCommands": text.map { s in ["section": s.title, "commands": s.entries.map { e in
                ["command": e.command, "does": e.does, "examples": e.examples, "key": e.key ?? ""] as [String: Any] }] as [String: Any] },
            "presentationAPI": presentationAPI.map { ["method": $0.method, "path": $0.path, "does": $0.does] },
        ]
    }
}
