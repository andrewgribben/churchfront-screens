import AppKit

/// The keys that run macros in Show mode. A macro can have a key of its own (`Macro.key`), set in Edit, Macros.
/// The first ten macros in the list also get 1 to 9 and 0 by position, as before, unless they have a key of their
/// own or another macro took that number as its own key. A key of its own always wins over a position.
///
/// A macro key is one key on its own (no Command, Control, Option or Shift): a letter, number, punctuation key or a
/// function key. It works only in Show mode and outside text boxes, as the number keys always have.
enum MacroKeys {
    /// Function keys by key code, F1 to F19. F1 to F7 and F12 are the clear keys (`KeyControl.clearKeyMap`).
    nonisolated static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19",
    ]

    /// A key as it is stored: a lower case character ("q", "5", ";") or a function key's name ("F8"). Nil when the
    /// words name no key a macro can have. Takes the stored form, a capital letter, or a punctuation key's name
    /// as Help writes it ("Comma").
    nonisolated static func canonical(_ words: String) -> String? {
        let t = words.trimmingCharacters(in: .whitespaces)
        if let f = functionKeys.values.first(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { return f }
        if let named = KeyMap.keyNames.first(where: { $0.value.caseInsensitiveCompare(t) == .orderedSame }) { return String(named.key) }
        guard t.count == 1, let c = t.lowercased().first, let s = c.unicodeScalars.first, c.unicodeScalars.count == 1,
              s.value >= 0x21, s.value < 0x7F else { return nil }
        return String(c)
    }

    /// The key as its button shows it: "Q", "5", "F8".
    nonisolated static func title(_ key: String) -> String { key.count == 1 ? key.uppercased() : key }

    /// The key a press is, without Shift, in the stored form; nil for keys a macro can't have (arrows, Space,
    /// Return, Tab, Delete, Escape).
    nonisolated static func key(of e: NSEvent) -> String? {
        if let f = functionKeys[e.keyCode] { return f }
        guard let ch = e.characters(byApplyingModifiers: []) else { return nil }
        return ch.count == 1 ? canonical(ch) : nil
    }

    /// The number key a place in the list gets: 1 to 9, then 0 for the tenth. Nil after ten.
    nonisolated static func number(at index: Int) -> String? { index < 9 ? "\(index + 1)" : index == 9 ? "0" : nil }

    /// Each macro's key in Show mode: its own, else its number by position when that number is free.
    nonisolated static func assignments(_ macros: [Macro]) -> [UUID: String] {
        var out: [UUID: String] = [:]
        var taken = Set<String>()
        for m in macros { if let k = m.key, taken.insert(k).inserted { out[m.id] = k } }
        for (i, m) in macros.prefix(10).enumerated() where m.key == nil {
            if let n = number(at: i), !taken.contains(n) { out[m.id] = n }
        }
        return out
    }

    /// The macro a key runs in Show mode, or nil.
    nonisolated static func macro(forKey key: String, in macros: [Macro]) -> Macro? {
        if let own = macros.first(where: { $0.key == key }) { return own }
        guard let i = (0..<min(10, macros.count)).first(where: { number(at: $0) == key }), macros[i].key == nil else { return nil }
        return macros[i]
    }

    /// Why a macro can't have this key, or nil when it can. Refuses the clear keys, the song section keys, any menu
    /// command on that key alone, and a key another macro has.
    @MainActor static func problem(_ key: String, for id: UUID, in macros: [Macro]) -> String? {
        let name = title(key)
        if let clear = KeyControl.clearKeyMap.first(where: { $0.key == key }) { return "\(name) is \(clear.title)." }
        if let section = SectionHotkeys.keys[key] { return "\(name) is \(section.title), in Settings, Shortcuts." }
        if key.count == 1, let c = key.first,
           let s = KeyMap.shortcuts.first(where: { $0.modifiers.isEmpty && String($0.key).lowercased() == String(c) }) {
            return "\(name) is \(s.menu), in Settings, Shortcuts."
        }
        if let other = macros.first(where: { $0.id != id && $0.key == key }) { return "\(name) already runs \(other.name)." }
        return nil
    }

    /// The key from a recorded press, or the reason it can't be used.
    @MainActor static func recorded(_ e: NSEvent, for id: UUID, in macros: [Macro]) throws -> String {
        guard e.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else {
            throw AssistantTools.ToolError(message: "Use one key on its own, without Command, Control, Option or Shift.")
        }
        if [123, 124, 125, 126, 49, 116, 121].contains(e.keyCode) { throw AssistantTools.ToolError(message: "The arrows, Space, Page Up and Page Down move the slides.") }
        guard let k = key(of: e) else { throw AssistantTools.ToolError(message: "Use a letter, number, punctuation or function key.") }
        if let p = problem(k, for: id, in: macros) { throw AssistantTools.ToolError(message: p) }
        return k
    }

    /// The key from words (the connector), or the reason it can't be used.
    @MainActor static func named(_ words: String, for id: UUID, in macros: [Macro]) throws -> String {
        let t = words.trimmingCharacters(in: .whitespaces).lowercased()
        if ["space", "left", "right", "up", "down", "return", "enter", "tab", "escape", "delete"].contains(t) {
            throw AssistantTools.ToolError(message: "\(words) can't be a macro key. Use a letter, number, punctuation key or F8 to F11, F13 to F19.")
        }
        guard let k = canonical(words) else {
            throw AssistantTools.ToolError(message: "\(words) names no single key. Give one letter, number or punctuation key, or a function key such as F8; no modifiers.")
        }
        if let p = problem(k, for: id, in: macros) { throw AssistantTools.ToolError(message: p) }
        return k
    }

    /// Macros in the order Show mode listed them when they were in groups: each group but "More" in turn, then
    /// "More", then every macro in no group. A library saved with groups loads in this order, so the buttons and
    /// their number keys stay where the operator had them.
    nonisolated static func shownOrder(_ macros: [Macro], groups: [ItemCollection]) -> [Macro] {
        guard !groups.isEmpty else { return macros }
        let byID = Dictionary(macros.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let isMore = { (c: ItemCollection) in c.name.lowercased() == "more" }
        let ids = groups.filter { !isMore($0) }.flatMap(\.items) + groups.filter(isMore).flatMap(\.items) + macros.map(\.id)
        var seen = Set<UUID>()
        return ids.filter { byID[$0] != nil && seen.insert($0).inserted }.compactMap { byID[$0] }
    }
}
