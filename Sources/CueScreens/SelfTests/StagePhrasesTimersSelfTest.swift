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
    }
}
#endif
