import Foundation

/// Where a timer is drawn. A timer has no look of its own: a stage layout's timer box, or a {timer:Name} token in a
/// slide, message or prop's words, draws it in that place's own style. Themes and lower thirds have no words of
/// their own, so they show a timer by drawing a slide that names it; a stage layout's slide boxes show it while
/// that slide is up. Edit's Timers tab lists these with links, and the connector's timer tool reads them.
struct TimerPlace: Hashable {
    enum Kind: String { case stage, slide, theme, lowerThird = "lower_third", message, prop }
    var kind: Kind
    var title: String        // "Band, timer box", "Welcome, slide 5", "Announcements, drawing Countdowns"
    var ownerID: UUID        // the stage layout, presentation, theme, lower third, message or prop
    var slideID: UUID? = nil

    var kindTitle: String {
        switch kind {
        case .stage: "Stage"
        case .slide: "Slide"
        case .theme: "Theme"
        case .lowerThird: "Lower third"
        case .message: "Message"
        case .prop: "Prop"
        }
    }

    var json: [String: Any] {
        var d: [String: Any] = ["kind": kind.rawValue, "where": title, "id": ownerID.uuidString]
        if let slideID { d["slide_id"] = slideID.uuidString }
        return d
    }
}

@MainActor
enum TimerPlaces {
    /// Every place this timer shows: stage layouts first (timer boxes, then boxes showing the live or next slide
    /// when a slide names it), then slides (in library order), the themes and lower thirds that draw those slides,
    /// messages and props.
    static func of(_ t: TimerDef, store: Store = .shared) -> [TimerPlace] {
        var out: [TimerPlace] = []
        // The slides naming it, by presentation in library order.
        let presentations = store.presentations.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        var slides: [(p: Presentation, n: Int, slide: Slide)] = []
        for p in presentations {
            for (n, slide) in p.groups.flatMap(\.slides).enumerated() where slide.elements.contains(where: { names(t, in: $0.text) }) {
                slides.append((p, n, slide))
            }
        }
        let drawn = slides.map(\.p).reduce(into: [Presentation]()) { ps, p in if !ps.contains(where: { $0.id == p.id }) { ps.append(p) } }

        for l in store.show.stageLayouts {
            let boxes = l.items.filter { $0.kind == .timer && $0.timerID == t.id }.count
            if boxes > 0 { out.append(TimerPlace(kind: .stage, title: "\(l.name), timer box" + (boxes > 1 ? " ×\(boxes)" : ""), ownerID: l.id)) }
        }
        if !slides.isEmpty {
            for l in store.show.stageLayouts {
                for kind in [StageItemKind.currentSlide, .nextSlide] where l.items.contains(where: { $0.kind == kind }) {
                    out.append(TimerPlace(kind: .stage, title: "\(l.name), \(kind.title.lowercased()) box, while a slide naming it is up", ownerID: l.id))
                }
            }
        }
        for s in slides {
            out.append(TimerPlace(kind: .slide, title: "\(s.p.name), slide \(s.n + 1)", ownerID: s.p.id, slideID: s.slide.id))
        }
        // Themes: each drawing presentation's own (or its type's), then any a look sets on a screen for slides
        // (announcements keep their own theme).
        var themes: [(Theme, [String])] = []
        func addTheme(_ th: Theme?, _ p: Presentation) {
            guard let th else { return }
            if let i = themes.firstIndex(where: { $0.0.id == th.id }) {
                if !themes[i].1.contains(p.name) { themes[i].1.append(p.name) }
            } else { themes.append((th, [p.name])) }
        }
        let screenLooks = store.show.looks.flatMap { look in look.screens.values.filter { $0.layers.contains(.slide) } }
        for p in drawn { addTheme(store.baseTheme(for: p), p) }
        for p in drawn where p.kind != .announcement {
            for sl in screenLooks where sl.lowerThirdID == nil && sl.themeID != nil {
                addTheme(store.theme(p.streamThemeID) ?? store.theme(sl.themeID), p)
            }
        }
        for (th, ps) in themes {
            out.append(TimerPlace(kind: .theme, title: "\(th.name), drawing \(ps.joined(separator: ", "))", ownerID: th.id))
        }
        // Lower thirds: a look's screen that shows the words as a lower third shows a slide naming it in that bar.
        let words = drawn.filter { $0.kind != .announcement }.map(\.name)
        if !words.isEmpty {
            for lt in store.show.lowerThirds where screenLooks.contains(where: { $0.lowerThirdID == lt.id }) {
                out.append(TimerPlace(kind: .lowerThird, title: "\(lt.name), showing \(words.joined(separator: ", "))", ownerID: lt.id))
            }
        }
        for m in store.show.messages where names(t, in: m.template) {
            out.append(TimerPlace(kind: .message, title: m.name, ownerID: m.id))
        }
        for p in store.show.props where p.elements.contains(where: { names(t, in: $0.text) }) {
            out.append(TimerPlace(kind: .prop, title: p.name, ownerID: p.id))
        }
        return out
    }

    /// Whether the words hold this timer's token: {timer:Name}, any case, spaces around the name ignored, as the
    /// screens read it (`TextTokens`).
    static func names(_ t: TimerDef, in text: String) -> Bool {
        guard text.contains("{") else { return false }
        let ns = text as NSString
        return token.matches(in: text, range: NSRange(location: 0, length: ns.length)).contains { m in
            ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(t.name.trimmingCharacters(in: .whitespaces)) == .orderedSame
        }
    }
    private static let token = try! NSRegularExpression(pattern: "\\{\\s*[Tt][Ii][Mm][Ee][Rr]:([^}]+)\\}")

    /// Whether a timer can be started by a countdown slide: a countdown or a count-up. A timer counting to a time
    /// of day (a set time or the next service) runs to its clock, so a slide never starts it.
    static func startsFromSlide(_ t: TimerDef) -> Bool { t.kind == .countdown || t.kind == .elapsed }

    /// The timers this slide starts when it goes live: none unless its Start timer when shown is on, then each
    /// countdown or count-up timer its words name.
    static func startsOnShow(_ slide: Slide, timers: [TimerDef]) -> [UUID] {
        guard slide.startsTimer == true else { return [] }
        return timers.filter { t in startsFromSlide(t) && slide.elements.contains { names(t, in: $0.text) } }.map(\.id)
    }

    /// Every timer a slide's words name, whatever its kind: a slide naming one is a countdown slide, and its
    /// inspector offers Start timer when shown.
    static func named(in slide: Slide, timers: [TimerDef]) -> [TimerDef] {
        timers.filter { t in slide.elements.contains { names(t, in: $0.text) } }
    }

    /// The presentation countdown slides go in: an announcement, so it takes the Announcements theme.
    static let countdownsName = "Countdowns"

    /// Adds a slide showing this timer to the Countdowns presentation (made the first time), in the Announcements
    /// theme. It holds only the timer's token, so a renamed timer needs the slide's words changed too. Its Start
    /// timer when shown is on unless asked otherwise: going live starts the timer if it is not running yet.
    @discardableResult
    static func makeCountdownSlide(_ t: TimerDef, startWhenShown: Bool = true, store: Store = .shared) -> (presentation: UUID, slide: UUID) {
        var slide = Slide.text("{timer:\(t.name)}", label: t.name)
        slide.startsTimer = startWhenShown
        var p = store.presentations.first { $0.kind == .announcement && $0.name == countdownsName }
            ?? Presentation(name: countdownsName, kind: .announcement)
        if p.groups.isEmpty { p.groups = [SlideGroup(name: countdownsName, color: SlideGroup.defaultColor(for: "Title"))] }
        p.groups[p.groups.count - 1].slides.append(slide)
        store.update(p)
        return (p.id, slide.id)
    }
}
