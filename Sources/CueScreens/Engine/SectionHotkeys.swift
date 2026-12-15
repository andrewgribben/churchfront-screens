import AppKit

/// The letter keys that jump to a section of the live (or open) presentation.
///
/// The layout follows ProPresenter's default group hotkeys, so an operator trained there presses the same
/// keys: the home row for Verse 1 to 6, C X Z for Chorus 1 to 3, B N M for Bridge 1 to 3, and the first
/// letter for Pre-Chorus, Tag, Intro, Ending and Outro.
///
/// A key names one section exactly. "Verse" with no number is Verse 1, so A finds "Verse 1" or "Verse";
/// S finds only "Verse 2". Names compare without case, spaces, hyphens or underscores, so "PreChorus",
/// "Pre-Chorus" and "pre chorus" are the same section, while "Final Chorus" is its own section and has no
/// key. A key whose section the presentation lacks does nothing.
enum SectionHotkeys {
    struct Section: Hashable {
        var kind: String        // the name with its number taken off, normalized: "verse", "prechorus"
        var number: Int         // 1 when the name has none
        /// Its name for the connector and the saved keys: "verse2", "prechorus".
        var id: String { SectionHotkeys.numbered.contains(kind) ? "\(kind)\(number)" : kind }

        /// How the key reads in the log and help: "Verse 2", "Pre-Chorus".
        var title: String {
            let name = SectionHotkeys.titles[kind] ?? kind
            return SectionHotkeys.numbered.contains(kind) ? "\(name) \(number)" : name
        }
    }

    /// Sections that have numbered keys. The others are a single section: "Tag 2" is not T.
    static let numbered: Set<String> = ["verse", "chorus", "bridge"]
    static let titles = ["verse": "Verse", "chorus": "Chorus", "bridge": "Bridge", "prechorus": "Pre-Chorus",
                         "tag": "Tag", "intro": "Intro", "ending": "Ending", "outro": "Outro"]

    /// The sections with keys, in the order Settings, Shortcuts and Help list them, each with the key a new Mac
    /// starts with: ProPresenter's layout.
    static let defaults: [(section: Section, key: Character)] = {
        var d: [(Section, Character)] = []
        for (i, c) in "asdfgh".enumerated() { d.append((Section(kind: "verse", number: i + 1), c)) }
        for (i, c) in "cxz".enumerated() { d.append((Section(kind: "chorus", number: i + 1), c)) }
        for (i, c) in "bnm".enumerated() { d.append((Section(kind: "bridge", number: i + 1), c)) }
        d += [(Section(kind: "prechorus", number: 1), "p"), (Section(kind: "tag", number: 1), "t"), (Section(kind: "intro", number: 1), "i"),
              (Section(kind: "ending", number: 1), "e"), (Section(kind: "outro", number: 1), "o")]
        return d
    }()

    /// The key a section has on this Mac: its default unless Settings, Shortcuts gave it another.
    @MainActor static func key(for s: Section) -> Character {
        CustomKeys.shared.sectionOverrides[s.id].flatMap(\.first) ?? defaults.first { $0.section == s }?.key ?? " "
    }

    /// Key (lowercase character) to section, as this Mac has them.
    @MainActor static var keys: [String: Section] {
        var k: [String: Section] = [:]
        for d in defaults { k[String(key(for: d.section))] = d.section }
        return k
    }

    /// The key a slide group's name answers to, for its label in the slide grid: nil when it has none.
    @MainActor static func key(forGroup name: String) -> Character? {
        section(named: name).flatMap { s in defaults.contains { $0.section == s } ? key(for: s) : nil }
    }

    /// Why a section can't take a key, or nil when it can. Section keys are single keys with no Command, Control
    /// or Option: they act only outside text boxes and the editor, as ProPresenter's group keys do.
    @MainActor static func problem(_ key: Character, flags: NSEvent.ModifierFlags = [], for s: Section) -> String? {
        guard flags.intersection([.command, .control, .option]).isEmpty else {
            return "A section key is one key on its own, without Command, Control or Option."
        }
        guard let scalar = key.unicodeScalars.first, key.unicodeScalars.count == 1, scalar.value >= 0x21, scalar.value < 0x7F else {
            return "Use a letter or punctuation key."
        }
        if key.isNumber { return "The number keys run macros in Show mode." }
        if let m = Store.shared.show.macros.first(where: { $0.key == String(key).lowercased() }) {
            return "\(String(key).uppercased()) runs the \(m.name) macro. Clear its key in Edit, Macros first."
        }
        if let other = defaults.first(where: { $0.section != s && self.key(for: $0.section) == Character(key.lowercased()) }) {
            return "\(String(key).uppercased()) is already \(other.section.title). Give that one another key first."
        }
        return nil
    }

    /// Gives a section a key on this Mac. Throws with the reason when it can't take it.
    @MainActor static func setKey(_ key: Character, flags: NSEvent.ModifierFlags = [], for s: Section) throws {
        if let p = problem(key, flags: flags, for: s) { throw AssistantTools.ToolError(message: p) }
        let k = Character(key.lowercased())
        CustomKeys.shared.setSection(s, k == defaults.first { $0.section == s }?.key ? nil : k)
    }

    /// The keys in the order the help lists them, as this Mac has them.
    @MainActor static var helpRows: [(String, String)] {
        func keys(_ kind: String) -> String { defaults.filter { $0.section.kind == kind }.map { String(key(for: $0.section)).uppercased() }.joined(separator: ", ") }
        let singles = ["prechorus", "tag", "intro", "ending", "outro"]
        return [
            (keys("verse"), "Verse 1 to Verse 6 (a plain Verse is Verse 1)"),
            (keys("chorus"), "Chorus 1 to Chorus 3 (a plain Chorus is Chorus 1)"),
            (keys("bridge"), "Bridge 1 to Bridge 3 (a plain Bridge is Bridge 1)"),
            (singles.map(keys).joined(separator: ", "), "Pre-Chorus, Tag, Intro, Ending, Outro"),
        ]
    }

    /// The section a group name is, or nil when it is none of the keyed ones ("Final Chorus", "Verse 2b").
    static func section(named name: String) -> Section? {
        let squeezed = name.lowercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
        let digits = squeezed.reversed().prefix { $0.isASCII && $0.isNumber }
        let kind = String(squeezed.dropLast(digits.count))
        guard titles[kind] != nil else { return nil }
        guard !digits.isEmpty else { return Section(kind: kind, number: 1) }
        guard let n = Int(String(digits.reversed())) else { return nil }
        // Only verses, choruses and bridges are numbered; "Tag 1" is still the tag, "Tag 2" is not.
        guard numbered.contains(kind) || n == 1 else { return nil }
        return Section(kind: kind, number: n)
    }

    /// Where a key goes in the play order: the next place the section starts after `after` (the live
    /// slide's index, or -1), else the first place it starts. Nil when the section isn't there.
    static func target(_ s: Section, in ordered: [PlaySlide], after: Int) -> Int? {
        let starts = ordered.filter { $0.slideIndex == 0 && section(named: $0.group.name) == s }
        return (starts.first { $0.index > after } ?? starts.first)?.index
    }
}
