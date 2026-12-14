// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

/// The Presentation API's reads and actions a controller such as Bitfocus Companion makes at connect and from its
/// buttons, part of the bugfix suite.
extension BugfixSelfTest {
    /// What Companion's ProPresenter API module reads and follows.
    static let companionEndpoints = [
        "status/slide", "timers", "timers/current", "presentation/slide_index", "announcement/slide_index",
        "playlist/active", "playlist/focused", "presentation/focused", "presentation/active", "look/current",
        "looks", "macros", "props", "stage/layout_map", "stage/layouts", "stage/message", "messages",
        "status/audience_screens", "status/stage_screens", "status/layers", "timer/video_countdown",
        "transport/presentation/current", "transport/announcement/current", "transport/audio/current",
        "transport/audio/time", "timer/system_time", "capture/status",
    ]

    @MainActor static func presentationAPIReads(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        let keepShow = store.show
        live.perform(.clearAll, source: "test")
        live.perform(.hideStageMessage, source: "test")

        let song = Presentation(name: "API Test Song", kind: .song, groups: [SlideGroup(name: "Verse", color: .white, slides: [.text("one"), .text("two")])])
        store.update(song)
        let timer = TimerDef(name: "API Countdown", kind: .countdown, duration: 65)
        let prop = Prop(name: "API Prop")
        let message = MessageDef(name: "API Message", template: "{Name} to the front desk")
        store.editShow { s in s.timers.append(timer); s.props.append(prop); s.messages.append(message) }

        func get(_ path: String, method: String = "GET", body: String = "") -> HTTPResponse {
            PresentationAPI.serve(HTTPRequest(method: method, path: path, query: [:], headers: [:], body: Data(body.utf8)))
        }
        func json(_ r: HTTPResponse) -> Any? { try? JSONSerialization.jsonObject(with: r.body, options: [.fragmentsAllowed]) }

        // Every endpoint Companion streams has a value, and its GET answers 200 with the same JSON.
        let missing = companionEndpoints.filter { PresentationAPI.statusValue($0) == nil }
        check("papi.allCompanionEndpoints", missing.isEmpty)
        check("papi.getsMatch", companionEndpoints.allSatisfy { e in
            let r = get("/v1/\(e)")
            return r.status == 200 && (e == "timer/system_time" || r.body == HTTPResponse.json(PresentationAPI.statusValue(e) ?? NSNull()).body)
        })
        // Reads Companion makes once it connects: all answer, so it shows no warning.
        check("papi.connectReads", ["/v1/clear/groups", "/v1/groups", "/v1/video_inputs", "/v1/messages", "/v1/timers", "/version"].allSatisfy { get($0).status == 200 })
        check("papi.unknownIsNil", PresentationAPI.statusValue("no/such/thing") == nil)

        // Shapes the module reads.
        check("papi.systemTime", (PresentationAPI.statusValue("timer/system_time") as? Int).map { abs($0 - Int(Date().timeIntervalSince1970)) < 5 } == true)
        check("papi.bareValues", String(decoding: get("/v1/stage/message").body, as: UTF8.self) == "\"\""
              && String(decoding: get("/v1/status/audience_screens").body, as: UTF8.self).hasPrefix("true") == live.showScreens)
        let layers = json(get("/v1/status/layers")) as? [String: Bool]
        check("papi.layers", Set(layers?.keys.map { $0 } ?? []) == ["video_input", "media", "slide", "announcements", "props", "messages", "audio"])
        check("papi.nothingLive", (json(get("/v1/presentation/slide_index")) as? [String: Any])?["presentation_index"] is NSNull)
        check("papi.timerClock", PresentationAPI.clock(65) == "00:01:05" && PresentationAPI.clock(-12) == "-00:00:12" && PresentationAPI.clock(3725) == "01:02:05")
        let current = (json(get("/v1/timers/current")) as? [[String: Any]])?.first { (($0["id"] as? [String: Any])?["uuid"] as? String) == timer.id.uuidString }
        check("papi.timersCurrent", current?["time"] as? String == "00:01:05" && current?["state"] as? String == "stopped")

        _ = get("/v1/presentation/\(song.id.uuidString)/1/trigger")
        let index = (json(get("/v1/presentation/slide_index")) as? [String: Any])?["presentation_index"] as? [String: Any]
        check("papi.slideIndex", index?["index"] as? Int == 1 && (index?["presentation_id"] as? [String: Any])?["uuid"] as? String == song.id.uuidString)
        let active = (json(get("/v1/presentation/active")) as? [String: Any])?["presentation"] as? [String: Any]
        let slides = ((active?["groups"] as? [[String: Any]])?.first?["slides"] as? [[String: Any]]) ?? []
        check("papi.activeHasSlideIDs", slides.count == 2 && slides.allSatisfy { ($0["uuid"] as? String)?.isEmpty == false })
        check("papi.focusedIsIdent", (json(get("/v1/presentation/focused")) as? [String: Any])?["uuid"] as? String == song.id.uuidString)
        check("papi.activeNext", get("/v1/presentation/active/next/trigger").status == 204 && live.slide?.index == 1
              && get("/v1/presentation/active/previous/trigger").status == 204 && live.slide?.index == 0)

        // Actions Companion's buttons send.
        check("papi.propTrigger", get("/v1/prop/\(prop.id.uuidString)/trigger").status == 204 && live.props.contains(prop.id)
              && get("/v1/prop/\(prop.id.uuidString)/trigger").status == 204 && live.props.contains(prop.id))
        check("papi.propClear", get("/v1/prop/\(prop.id.uuidString)/clear").status == 204 && !live.props.contains(prop.id))
        check("papi.messageTrigger", get("/v1/message/\(message.id.uuidString)/trigger", method: "POST",
                                           body: #"[{"name":"Name","text":{"text":"Sam"}}]"#).status == 204
              && live.message?.text == "Sam to the front desk")
        check("papi.messageClear", get("/v1/message/\(message.id.uuidString)/clear").status == 204 && live.message == nil)
        check("papi.stageMessage", get("/v1/stage/message", method: "PUT", body: #""Wrap up""#).status == 204 && live.stageMessage == "Wrap up"
              && json(get("/v1/stage/message")) as? String == "Wrap up")
        check("papi.stageMessageHide", get("/v1/stage/message", method: "DELETE").status == 204 && live.stageMessage == nil)
        check("papi.timerStart", get("/v1/timer/\(timer.id.uuidString)/start").status == 204 && live.timers[timer.id]?.running == true)
        check("papi.timerStop", get("/v1/timer/API Countdown/stop").status == 204 && live.timers[timer.id]?.running == false)
        check("papi.unsupported404", get("/v1/find_my_mouse").status == 404 && get("/v1/capture/start").status == 404)


        live.perform(.clearAll, source: "test")
        live.perform(.hideStageMessage, source: "test")
        store.delete(song.id)
        store.editShow { s in s.timers = keepShow.timers; s.props = keepShow.props; s.messages = keepShow.messages }
    }

}
#endif
