// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

extension BugfixSelfTest {
    /// Rollout step 3: the stage quick phrases kept in the library (an older show gets today's five), edited in
    /// Edit's Messages tab and through the connector; a timer's Where it shows (stage timer boxes and {timer:Name} in
    /// slides, messages and props) with links; and Make a countdown slide, in the app and through the connector.
    @MainActor static func stagePhrasesAndTimerPlaces(_ check: (String, Bool) -> Void) async {
        let ui = UIState.shared, store = Store.shared, design = DesignWindow.shared
        let wasShow = store.show, wasMode = ui.mode, wasEdit = ui.editTab, wasPick = design.pick, wasMsg = ui.messageToEdit
        let wasPresentation = ui.presentationID, wasSlide = ui.selectedSlideID, wasFilter = ui.messageFilter
        let hadPresentations = Set(store.presentations.map(\.id))
        defer {
            store.editShow { $0 = wasShow }
            for p in store.presentations where !hadPresentations.contains(p.id) { store.delete(p.id) }
            ui.mode = wasMode; ui.editTab = wasEdit; design.pick = wasPick; ui.messageToEdit = wasMsg
            ui.presentationID = wasPresentation; ui.selectedSlideID = wasSlide; ui.messageFilter = wasFilter; ui.stagePhrasesPicked = false
        }
        func settled() async { try? await Task.sleep(nanoseconds: 300_000_000) }
        let five = ["Wrap it up", "Two minutes", "Go to chorus", "Stretch", "Watch me"]

        // An older show has no phrases saved: it gets today's five. A saved list, even an empty one, is kept.
        var old = try! ObjectTools.dict(Defaults.show()) as! [String: Any]
        old.removeValue(forKey: "stagePhrases")
        check("phrases.migrate.defaults", (try? ObjectTools.decode(ShowConfig.self, old))?.stagePhrases == five)
        old["stagePhrases"] = []
        check("phrases.migrate.emptyKept", (try? ObjectTools.decode(ShowConfig.self, old))?.stagePhrases == [])
        old["stagePhrases"] = ["Slow down", "Last chorus"]
        check("phrases.migrate.kept", (try? ObjectTools.decode(ShowConfig.self, old))?.stagePhrases == ["Slow down", "Last chorus"])
        check("phrases.defaults", ShowConfig.defaultStagePhrases == five && Defaults.show().stagePhrases == five)

        // The connector reads and writes them as a setting.
        store.editShow { $0.stagePhrases = five }
        let read = (try? ObjectTools.get("setting", "stagePhrases"))?.text ?? ""
        check("phrases.connector.read", read.contains("Wrap it up") && read.contains("Watch me"))
        _ = try? ObjectTools.set("setting", "stagePhrases", ["value": ["Slow down", "Last chorus", "Two minutes"]], replace: false)
        check("phrases.connector.write", store.show.stagePhrases == ["Slow down", "Last chorus", "Two minutes"])
        check("phrases.connector.listed", ObjectTools.settings.contains { $0.key == "stagePhrases" })

        // Edit, Messages: the words open the phrases; picking a message leaves them.
        _ = CommandParser.parse("edit phrases"); await settled()
        check("phrases.edit.opens", ui.mode == .program && ui.editTab == .messages && ui.stagePhrasesPicked)
        ui.editMessage(store.show.messages.first?.id)
        check("phrases.edit.messageUnpicks", !ui.stagePhrasesPicked && ui.editTab == .messages)
        ui.messageFilter = .audience
        ui.editStagePhrases()
        check("phrases.edit.showsStage", ui.stagePhrasesPicked && ui.messageFilter != .audience)

        // Where a timer shows: a stage timer box, and its token in a slide, a message and a prop.
        let timer = TimerDef(name: "Walk In", kind: .countdown, duration: 300)
        let other = TimerDef(name: "Walk", kind: .countdown, duration: 60)
        var layout = StageLayout(name: "Band test")
        layout.items = [StageItem(kind: .timer, box: Box(x: 0, y: 0, w: 400, h: 200), timerID: timer.id)]
        let message = MessageDef(name: "Doors", template: "Doors open in {timer:Walk In}")
        let prop = Prop(name: "Corner clock", elements: [SlideElement(text: "{ TIMER: walk in }")])
        store.editShow { s in s.timers += [timer, other]; s.stageLayouts.append(layout); s.messages.append(message); s.props.append(prop) }
        var p = Presentation(name: "Welcome test", kind: .announcement)
        p.groups = [SlideGroup(name: "Welcome", color: SlideGroup.defaultColor(for: "Title"),
                               slides: [.text("Welcome"), .text("Starting in {timer:walk in}"), .text("{timer:Walk}")])]
        store.update(p)
        let places = TimerPlaces.of(timer)
        check("where.stage", places.contains { $0.kind == .stage && $0.ownerID == layout.id && $0.title == "Band test, timer box" })
        check("where.slide", places.contains { $0.kind == .slide && $0.ownerID == p.id && $0.title == "Welcome test, slide 2" && $0.slideID == p.groups[0].slides[1].id })
        check("where.message", places.contains { $0.kind == .message && $0.ownerID == message.id })
        check("where.prop", places.contains { $0.kind == .prop && $0.ownerID == prop.id })
        check("where.exactName", !places.contains { $0.title == "Welcome test, slide 3" } && TimerPlaces.of(other).contains { $0.title == "Welcome test, slide 3" }
              && !TimerPlaces.of(other).contains { $0.kind == .message || $0.kind == .stage })
        check("where.order", places.first?.kind == .stage)

        // The links open where each place's look is set.
        TimerWhereItShows.open(places.first { $0.kind == .slide }!); await settled()
        check("where.link.slide", ui.editTab == .slides && ui.presentationID == p.id && ui.selectedSlideID == p.groups[0].slides[1].id)
        TimerWhereItShows.open(places.first { $0.kind == .stage }!); await settled()
        check("where.link.stage", ui.editTab == .design && design.pick == .stage(layout.id))
        TimerWhereItShows.open(places.first { $0.kind == .message }!); await settled()
        check("where.link.message", ui.editTab == .messages && ui.messageToEdit == message.id)

        // Make a countdown slide: the Countdowns announcement, made once, one slide each time, holding the token.
        let first = TimerPlaces.makeCountdownSlide(timer)
        let second = TimerPlaces.makeCountdownSlide(timer)
        let countdowns = store.presentations.filter { $0.name == TimerPlaces.countdownsName && $0.kind == .announcement }
        check("countdown.one", countdowns.count == 1 && first.presentation == second.presentation)
        let slides = countdowns.first?.groups.flatMap(\.slides) ?? []
        check("countdown.slides", slides.count == 2 && slides.map(\.id) == [first.slide, second.slide]
              && slides.allSatisfy { $0.elements.first?.text == "{timer:Walk In}" })
        check("countdown.announcementTheme", countdowns.first.map { store.theme(for: $0).id == store.theme(for: Presentation(name: "x", kind: .announcement)).id } == true)
        check("countdown.listed", TimerPlaces.of(timer).contains { $0.ownerID == first.presentation && $0.kind == .slide })
        check("countdown.text", TextTokens.fill("{timer:Walk In}") == Live.format(seconds: Live.shared.timerValue(timer.id)))

        // The connector's timer tool: where it shows, and a countdown slide.
        let whereText = await AssistantTools.run("timer", ["timer": "walk in", "action": "where"], confirm: { _ in true }).text
        check("connector.where", whereText.contains("Band test, timer box") && whereText.contains("Welcome test, slide 2") && whereText.contains("Doors"))
        let made = await AssistantTools.run("timer", ["timer": timer.id.uuidString, "action": "countdown_slide"], confirm: { _ in true })
        check("connector.countdown", !made.isError && (store.presentations.first { $0.name == TimerPlaces.countdownsName }?.groups.flatMap(\.slides).count ?? 0) == 3)
        let missing = await AssistantTools.run("timer", ["timer": "Nope", "action": "where"], confirm: { _ in true })
        check("connector.unknownTimer", missing.isError)
        check("connector.setupTool", ConnectorTools.setupOnly.contains("timer") && AssistantTools.definitions.contains { $0["name"] as? String == "timer" })

        await countdownStarts(timer: timer, first: first, check)
        await placesEverywhere(timer: timer, check)
        await scopedCountdown(timer: timer, check)
    }

    @MainActor static func scopedCountdown(timer: TimerDef, _ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        let priorSlide = live.slide
        let priorRun = live.timers[timer.id]
        defer { live.slide = priorSlide; live.timers[timer.id] = priorRun }
        let projector = UUID(), stream = UUID()
        let normal = Look(name: "Normal countdown test", screens: [projector: ScreenLook(themeID: UUID()),
                                                                   stream: ScreenLook(lowerThirdID: UUID())])
        let scoped = Look(name: "Full slide test", screens: [projector: ScreenLook(layers: [.slide])])
        store.editShow { $0.looks += [normal, scoped]; $0.lookID = normal.id }
        let countdown = Slide.text("{timer:Walk In}")
        let blank = Slide(label: "Blank")
        let p = Presentation(name: "Scoped countdown test", kind: .other,
                             groups: [SlideGroup(name: "Countdown", color: .grey, slides: [countdown, blank])])
        let carol = Presentation(name: "Carol test", kind: .song, groups: [SlideGroup(name: "Verse", color: .grey, slides: [.text("Verse")])])
        store.update(p); store.update(carol)
        let edit = await AssistantTools.run("edit_slides", ["presentation": p.id.uuidString, "edits": [
            ["slide": 1, "audience_look_id": scoped.id.uuidString, "advance_on_timer_id": timer.id.uuidString],
        ]], confirm: { _ in false })
        check("scopedCountdown.connector", !edit.isError && edit.text.contains("audience_look_id") && edit.text.contains("advance_on_timer_id"))
        live.trigger(Live.Cue(presentationID: p.id, index: 0))
        check("scopedCountdown.route", store.liveLook(for: projector).layers == [.slide]
              && store.liveLook(for: projector).themeID == nil && store.liveLook(for: stream) == normal.look(for: stream)
              && store.currentLook.id == normal.id)
        live.timers[timer.id] = Live.TimerRun(running: false, banked: timer.duration)
        try? await Task.sleep(for: .milliseconds(400))
        check("scopedCountdown.paused", live.currentSlide?.slide.id == countdown.id)
        live.perform(.startTimer(timer.id))
        try? await Task.sleep(for: .milliseconds(400))
        check("scopedCountdown.zero", live.currentSlide?.slide.id == blank.id && store.liveLook(for: projector) == normal.look(for: projector))

        live.perform(.resetTimer(timer.id))
        live.trigger(Live.Cue(presentationID: p.id, index: 0))
        live.trigger(Live.Cue(presentationID: carol.id, index: 0))
        live.addTime(to: timer.id, minutes: -(timer.duration + 1) / 60)
        try? await Task.sleep(for: .milliseconds(400))
        check("scopedCountdown.jump", live.slide?.presentationID == carol.id && store.liveLook(for: projector) == normal.look(for: projector))
        store.editSlide(blank.id, in: p.id) { $0.enabled = false }
        live.trigger(Live.Cue(presentationID: p.id, index: 0))
        try? await Task.sleep(for: .milliseconds(400))
        check("scopedCountdown.disabledBlank", live.currentSlide?.slide.id == countdown.id)
        store.editSlide(blank.id, in: p.id) { $0.enabled = true }
        store.editSlide(countdown.id, in: p.id) { $0.actions = [.resetTimer(timer.id), .startTimer(timer.id)] }
        live.trigger(Live.Cue(presentationID: p.id, index: 0))
        try? await Task.sleep(for: .milliseconds(400))
        check("scopedCountdown.restart", live.currentSlide?.slide.id == countdown.id && live.timerValue(timer.id) > timer.duration - 2)

        // The blank after zero sets the normal look again and clears every layer but the camera, which stays up
        // under the countdown's full-frame look and shows again on the stream.
        let priorInput = live.videoInput, priorMedia = live.media, priorProps = live.props
        let priorMessage = live.message, priorAnnouncement = live.announcement
        defer {
            live.videoInput = priorInput; live.media = priorMedia; live.props = priorProps
            live.message = priorMessage; live.announcement = priorAnnouncement
        }
        let camera = MediaRef(path: "camera:selftest", kind: .camera)
        let elsewhere = Look(name: "Pre-service test", screens: [stream: ScreenLook(layers: [.media])])
        store.editShow { show in
            show.looks.append(elsewhere)
            show.lookID = elsewhere.id
            if let i = show.looks.firstIndex(where: { $0.id == scoped.id }) { show.looks[i].screens[stream] = ScreenLook(layers: [.slide]) }
        }
        store.editSlide(blank.id, in: p.id) {
            $0.actions = [.setLook(normal.id), .clear(.media), .clear(.announcements), .clear(.props), .clear(.messages)]
        }
        live.perform(.resetTimer(timer.id))
        live.videoInput = camera
        live.media = MediaRef(path: "#204020", kind: .color)
        live.props = [UUID()]
        live.message = Live.LiveMessage(id: UUID(), text: "Welcome")
        live.announcement = Live.Cue(presentationID: UUID(), index: 0)
        live.trigger(Live.Cue(presentationID: p.id, index: 0))
        try? await Task.sleep(for: .milliseconds(200))
        check("scopedCountdown.cameraUnderCountdown", live.videoInput == camera && store.liveLook(for: stream).layers == [.slide]
              && live.bottomLayers(forScreen: stream).input == nil)
        live.addTime(to: timer.id, minutes: -(timer.duration + 1) / 60)
        try? await Task.sleep(for: .milliseconds(600))
        check("scopedCountdown.blankLook", live.currentSlide?.slide.id == blank.id && store.currentLook.id == normal.id
              && store.liveLook(for: stream) == normal.look(for: stream))
        check("scopedCountdown.blankClears", live.media == nil && live.props.isEmpty && live.message == nil && live.announcement == nil)
        check("scopedCountdown.blankKeepsCamera", live.videoInput == camera && live.bottomLayers(forScreen: stream).input == camera)
        try? await Task.sleep(for: .milliseconds(600))
        check("scopedCountdown.blankHolds", live.currentSlide?.slide.id == blank.id)
    }

    /// A countdown slide's Start timer when shown: on for a made slide, starts only a timer that is not running,
    /// never resets one on its way down, never stops it on clearing, leaves time-of-day timers alone, and is off for
    /// every slide from before. Through edit_slides, get_presentation and the timer tool too.
    @MainActor static func countdownStarts(timer: TimerDef, first: (presentation: UUID, slide: UUID), _ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        let wasRun = live.timers[timer.id], wasAnnouncement = live.announcement
        defer { live.timers[timer.id] = wasRun; live.perform(.clear(.announcements)); if let wasAnnouncement { live.announcement = wasAnnouncement } }
        func index(_ slide: UUID) -> Int? { store.presentation(first.presentation)?.ordered().firstIndex { $0.slide.id == slide } }
        // Going live runs the slide's starts as its actions run: just after, on the main actor.
        func show(_ slide: UUID) async {
            if let i = index(slide) { live.trigger(Live.Cue(presentationID: first.presentation, index: i)) }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        func made(_ id: UUID) -> Slide? { store.presentation(first.presentation)?.groups.flatMap(\.slides).first { $0.id == id } }

        check("start.onForMade", made(first.slide)?.startsTimer == true)
        live.timers[timer.id] = nil
        await show(first.slide)
        check("start.startsWhenShown", live.timers[timer.id]?.running == true)
        // Running for two minutes: coming back to the slide must leave it alone.
        let twoMinutesIn = Date().addingTimeInterval(-120)
        live.timers[timer.id] = Live.TimerRun(running: true, startedAt: twoMinutesIn, banked: 0, target: nil)
        await show(first.slide)
        check("start.neverResets", live.timers[timer.id]?.running == true && live.timers[timer.id]?.startedAt == twoMinutesIn
              && abs(live.timerValue(timer.id) - 180) < 2)
        live.perform(.clear(.announcements))
        check("start.clearKeepsRunning", live.timers[timer.id]?.running == true && live.timers[timer.id]?.startedAt == twoMinutesIn)
        // Paused at 1:00 used: showing the slide carries on from there, not from the top.
        live.timers[timer.id] = Live.TimerRun(running: false, startedAt: nil, banked: 60, target: nil)
        await show(first.slide)
        check("start.pausedResumes", live.timers[timer.id]?.running == true && live.timers[timer.id]?.banked == 60)

        // Off: nothing starts.
        store.editSlide(first.slide, in: first.presentation) { $0.startsTimer = false }
        live.timers[timer.id] = nil
        await show(first.slide)
        check("start.offStartsNothing", live.timers[timer.id]?.running != true)

        // A timer counting to a time of day, and one counting to the next service, are never started by a slide.
        let clock = TimerDef(name: "Doors Time", kind: .countdownToTime, duration: 0)
        let service = TimerDef(name: "Next Service", kind: .toNextService, duration: 0)
        store.editShow { $0.timers += [clock, service] }
        var both = Slide.text("{timer:Doors Time} {timer:Next Service}", label: "Clock")
        both.startsTimer = true
        check("start.timeOfDayIgnored", TimerPlaces.startsOnShow(both, timers: store.show.timers).isEmpty
              && TimerPlaces.named(in: both, timers: store.show.timers).count == 2)
        if var p = store.presentation(first.presentation) {
            p.groups[p.groups.count - 1].slides.append(both); store.update(p)
        }
        await show(both.id)
        check("start.timeOfDayNotRun", live.timers[clock.id]?.running != true && live.timers[service.id]?.running != true)
        let clockSlide = TimerPlaces.makeCountdownSlide(clock)
        check("start.timeOfDayMadeSlide", TimerPlaces.startsOnShow(made(clockSlide.slide) ?? both, timers: store.show.timers).isEmpty)

        // Slides from before have no setting: off. The setting saves and loads.
        let old = try? JSONDecoder().decode(Slide.self, from: Data(#"{"label":"Old","elements":[]}"#.utf8))
        check("start.oldSlideOff", old != nil && old?.startsTimer == nil)
        var on = Slide.text("{timer:Walk In}"); on.startsTimer = true
        let round = (try? JSONEncoder().encode(on)).flatMap { try? JSONDecoder().decode(Slide.self, from: $0) }
        check("start.roundTrip", round?.startsTimer == true && TimerPlaces.startsOnShow(on, timers: store.show.timers) == [timer.id])

        // Connector: edit_slides sets it, get_presentation detail reads it, the timer tool can make one off.
        let edited = await AssistantTools.run("edit_slides", ["presentation": first.presentation.uuidString,
                                                              "edits": [["slide": first.slide.uuidString, "start_timer_when_shown": true]]], confirm: { _ in true })
        check("start.connector.edit", !edited.isError && made(first.slide)?.startsTimer == true)
        let detail = await AssistantTools.run("get_presentation", ["presentation": first.presentation.uuidString, "detail": true], confirm: { _ in true }).text
        check("start.connector.read", detail.contains("start_timer_when_shown"))
        let offMade = await AssistantTools.run("timer", ["timer": "Walk In", "action": "countdown_slide", "start_when_shown": false], confirm: { _ in true })
        let offID = (try? JSONSerialization.jsonObject(with: Data(offMade.text.utf8)) as? [String: Any])?["slide_id"] as? String
        check("start.connector.madeOff", !offMade.isError && offID.flatMap(UUID.init(uuidString:)).flatMap(made)?.startsTimer == false)
        check("start.connector.described", (AssistantTools.definitions.first { $0["name"] as? String == "timer" }?["input_schema"] as? [String: Any])
              .flatMap { $0["properties"] as? [String: Any] }?["start_when_shown"] != nil)
    }

    /// Where it shows reaches every place that can draw a timer: stage layouts' timer and slide boxes, slides, the
    /// themes that draw those slides (a presentation's own and a look's), lower thirds a look shows words in,
    /// messages and props, each linking to Design or Edit.
    @MainActor static func placesEverywhere(timer: TimerDef, _ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, design = DesignWindow.shared
        var sermon = Presentation(name: "Sermon test", kind: .message)
        sermon.groups = [SlideGroup(name: "Point", color: SlideGroup.defaultColor(for: "Point"), slides: [.text("Back in {timer:Walk In}")])]
        store.update(sermon)
        let lookTheme = Theme(name: "Stream words test")
        var lt = LowerThird(name: "Name bar test")
        lt.position = .left
        let screenA = UUID(), screenB = UUID()
        var look = Look(name: "Stream test")
        look.screens[screenA] = ScreenLook(lowerThirdID: lt.id)
        look.screens[screenB] = ScreenLook(themeID: lookTheme.id)
        var monitor = StageLayout(name: "Monitor test")
        monitor.items = [StageItem(kind: .currentSlide, box: Box(x: 0, y: 0, w: 960, h: 540))]
        store.editShow { s in s.themes.append(lookTheme); s.lowerThirds.append(lt); s.looks.append(look); s.stageLayouts.append(monitor) }

        let places = TimerPlaces.of(timer)
        let own = store.baseTheme(for: sermon)
        check("where.theme.own", places.contains { $0.kind == .theme && $0.ownerID == own.id && $0.title.contains("Sermon test") })
        check("where.theme.look", places.contains { $0.kind == .theme && $0.ownerID == lookTheme.id && $0.title.contains("Sermon test") })
        check("where.theme.once", places.filter { $0.kind == .theme && $0.ownerID == own.id }.count == 1)
        check("where.lowerThird", places.contains { $0.kind == .lowerThird && $0.ownerID == lt.id && $0.title == "Name bar test, showing Sermon test" })
        check("where.stage.slideBox", places.contains { $0.kind == .stage && $0.ownerID == monitor.id && $0.title.hasPrefix("Monitor test, current slide box") })
        check("where.stage.timerBoxFirst", places.first?.kind == .stage && places.first?.title.contains("timer box") == true)
        check("where.json", places.first { $0.kind == .lowerThird }?.json["kind"] as? String == "lower_third")
        // A timer no slide names has no theme, lower third or slide-box places.
        let unnamed = TimerDef(name: "Unused test", kind: .countdown, duration: 60)
        check("where.unnamedNone", TimerPlaces.of(unnamed).isEmpty)

        if let p = places.first(where: { $0.kind == .theme && $0.ownerID == lookTheme.id }) { TimerWhereItShows.open(p) }
        await Task.yield()
        check("where.link.theme", ui.editTab == .design && design.pick == .themes(lookTheme.id))
        if let p = places.first(where: { $0.kind == .lowerThird }) { TimerWhereItShows.open(p) }
        await Task.yield()
        check("where.link.lowerThird", ui.editTab == .design && design.pick == .lowerThird(lt.id))
        check("where.link.titles", places.filter { $0.kind == .theme || $0.kind == .lowerThird }.allSatisfy { TimerWhereItShows.linkTitle($0) == "Design" })

        let text = await AssistantTools.run("timer", ["timer": "Walk In", "action": "where"], confirm: { _ in true }).text
        check("where.connector.all", text.contains("lower_third") && text.contains("Name bar test") && text.contains("Stream words test") && text.contains("Monitor test"))
    }
}
#endif
