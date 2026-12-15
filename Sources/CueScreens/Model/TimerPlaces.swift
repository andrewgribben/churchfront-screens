import Foundation

/// Where a timer is drawn. A timer has no look of its own: a stage layout's timer box, or a {timer:Name} token in a
/// slide, message or prop's words, draws it in that place's own style. Edit's Timers tab lists these with links, and
/// the connector's timer tool reads them.
struct TimerPlace: Hashable {
    enum Kind: String { case stage, slide, message, prop }
    var kind: Kind
    var title: String        // "Band, timer box", "Welcome, slide 5"
    var ownerID: UUID        // the stage layout, presentation, message or prop
    var slideID: UUID? = nil

    var kindTitle: String {
        switch kind {
        case .stage: "Stage"
        case .slide: "Slide"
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
    /// Every place this timer shows, stage layouts first, then slides (in library order), messages and props.
    static func of(_ t: TimerDef, store: Store = .shared) -> [TimerPlace] {
        var out: [TimerPlace] = []
        for l in store.show.stageLayouts {
            let boxes = l.items.filter { $0.kind == .timer && $0.timerID == t.id }.count
            if boxes > 0 { out.append(TimerPlace(kind: .stage, title: "\(l.name), timer box" + (boxes > 1 ? " ×\(boxes)" : ""), ownerID: l.id)) }
        }
        for p in store.presentations.sorted(by: { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) {
            for (n, slide) in p.groups.flatMap(\.slides).enumerated() where slide.elements.contains(where: { names(t, in: $0.text) }) {
                out.append(TimerPlace(kind: .slide, title: "\(p.name), slide \(n + 1)", ownerID: p.id, slideID: slide.id))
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

    /// The presentation countdown slides go in: an announcement, so it takes the Announcements theme.
    static let countdownsName = "Countdowns"

    /// Adds a slide showing this timer to the Countdowns presentation (made the first time), in the Announcements
    /// theme. It holds only the timer's token, so a renamed timer needs the slide's words changed too. It starts
    /// nothing: put the slide in the service, and start the timer from Show, a cue or a macro.
    @discardableResult
    static func makeCountdownSlide(_ t: TimerDef, store: Store = .shared) -> (presentation: UUID, slide: UUID) {
        let slide = Slide.text("{timer:\(t.name)}", label: t.name)
        var p = store.presentations.first { $0.kind == .announcement && $0.name == countdownsName }
            ?? Presentation(name: countdownsName, kind: .announcement)
        if p.groups.isEmpty { p.groups = [SlideGroup(name: countdownsName, color: SlideGroup.defaultColor(for: "Title"))] }
        p.groups[p.groups.count - 1].slides.append(slide)
        store.update(p)
        return (p.id, slide.id)
    }
}
