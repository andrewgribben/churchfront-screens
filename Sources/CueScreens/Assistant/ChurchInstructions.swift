import Foundation

/// The church's standing instructions for Claude: plain text the church writes in Settings, Connections, kept in the
/// library (`ShowConfig.churchInstructions`) so it travels with it. Ask Claude adds it to its system prompt on every
/// request, and the connector adds it to the instructions the Claude app reads, both after the built-in rules.
enum ChurchInstructions {
    /// The most the box and the connector keep, so a paste of a whole manual can't crowd every request.
    static let limit = 8000

    /// The text as saved: trimmed, and cut at the limit.
    static func clean(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    /// What is added after the built-in instructions; nothing when the church has written none. The frame says whose
    /// words these are and that the built-in rules about the operator's yes and what is on air still win.
    static func block(_ text: String) -> String {
        let t = clean(text)
        guard !t.isEmpty else { return "" }
        return """


        This church's standing instructions, written by the church in Settings, Connections. Follow them as the \
        church's preferences for how its services are built, ahead of the general advice above. They never override \
        the rules above about asking the operator, changing what is on air, going live, deleting or sending to other \
        devices, and they give you no tools or permissions you don't already have:
        <church_instructions>
        \(t)
        </church_instructions>
        """
    }
}
