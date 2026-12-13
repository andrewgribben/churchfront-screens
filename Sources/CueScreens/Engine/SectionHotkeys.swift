import Foundation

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

    /// Key (lowercase character) to section.
    static let keys: [String: Section] = {
        var k: [String: Section] = [:]
        for (i, c) in ["a", "s", "d", "f", "g", "h"].enumerated() { k[c] = Section(kind: "verse", number: i + 1) }
        for (i, c) in ["c", "x", "z"].enumerated() { k[c] = Section(kind: "chorus", number: i + 1) }
        for (i, c) in ["b", "n", "m"].enumerated() { k[c] = Section(kind: "bridge", number: i + 1) }
        k["p"] = Section(kind: "prechorus", number: 1)
        k["t"] = Section(kind: "tag", number: 1)
        k["i"] = Section(kind: "intro", number: 1)
        k["e"] = Section(kind: "ending", number: 1)
        k["o"] = Section(kind: "outro", number: 1)
        return k
    }()

    /// The keys in the order the help lists them.
    static let helpRows: [(String, String)] = [
        ("A, S, D, F, G, H", "Verse 1 to Verse 6 (a plain Verse is Verse 1)"),
        ("C, X, Z", "Chorus 1 to Chorus 3 (a plain Chorus is Chorus 1)"),
        ("B, N, M", "Bridge 1 to Bridge 3 (a plain Bridge is Bridge 1)"),
        ("P, T, I, E, O", "Pre-Chorus, Tag, Intro, Ending, Outro"),
    ]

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
