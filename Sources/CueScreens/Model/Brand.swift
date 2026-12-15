import AppKit
import Foundation

/// A font the brand uses: its family as installed on this Mac and its weight (100 to 900).
struct BrandFont: Codable, Hashable {
    var family: String
    var weight: Int = 700

    init(family: String, weight: Int = 700) { self.family = family; self.weight = weight }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        family = (try? c.decode(String.self, forKey: .family)) ?? "Figtree"
        weight = min(900, max(100, (try? c.decode(Int.self, forKey: .weight)) ?? 700))
    }

    /// Whether this Mac has the family, so a design drawn with it shows as made.
    var installed: Bool { NSFontManager.shared.availableFontFamilies.contains { $0.caseInsensitiveCompare(family) == .orderedSame } }
}

/// One of the brand's other colours, by name (Mint, Forest), offered beside the three main ones.
struct BrandColor: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var color: RGBA

    init(id: UUID = UUID(), name: String, color: RGBA) { self.id = id; self.name = name; self.color = color }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Colour"
        color = (try? c.decode(RGBA.self, forKey: .color)) ?? .white
    }
}

/// The church's colours and fonts, kept in the library and edited in Design, Brand. New themes, lower thirds and
/// message styles start from them, and the graphics Claude draws use them when no palette is named. Each part is
/// optional: what the brand leaves out keeps the app's own default, so a library without a brand makes things as
/// before. The logo (`ShowConfig.logo`) sits beside it in Design's Brand group.
struct Brand: Codable, Hashable {
    var accent: RGBA? = nil              // rules, edges and highlights: a lower third's edge, a graphic's eyebrow
    var dark: RGBA? = nil                // backgrounds and bars
    var light: RGBA? = nil               // words
    var headingFont: BrandFont? = nil    // titles, a lower third's first line, a graphic's headline
    var bodyFont: BrandFont? = nil       // lyrics, scripture, messages and second lines
    var swatches: [BrandColor] = []      // the brand's other colours, by name

    init(accent: RGBA? = nil, dark: RGBA? = nil, light: RGBA? = nil, headingFont: BrandFont? = nil, bodyFont: BrandFont? = nil, swatches: [BrandColor] = []) {
        self.accent = accent; self.dark = dark; self.light = light
        self.headingFont = headingFont; self.bodyFont = bodyFont; self.swatches = swatches
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accent = try? c.decode(RGBA.self, forKey: .accent)
        dark = try? c.decode(RGBA.self, forKey: .dark)
        light = try? c.decode(RGBA.self, forKey: .light)
        headingFont = try? c.decode(BrandFont.self, forKey: .headingFont)
        bodyFont = try? c.decode(BrandFont.self, forKey: .bodyFont)
        swatches = c.decodeLossy([BrandColor].self, forKey: .swatches) ?? []
    }

    var isEmpty: Bool { accent == nil && dark == nil && light == nil && headingFont == nil && bodyFont == nil && swatches.isEmpty }

    /// Every colour the brand has, the three main ones first, for colour pickers and the Brand page.
    var allColors: [BrandColor] {
        var out: [BrandColor] = []
        if let accent { out.append(BrandColor(name: "Accent", color: accent)) }
        if let dark { out.append(BrandColor(name: "Dark", color: dark)) }
        if let light { out.append(BrandColor(name: "Light", color: light)) }
        return out + swatches
    }

    // MARK: Starting points

    /// The words in the body font and light colour.
    func body(_ t: TextStyle) -> TextStyle {
        var t = t
        if let f = bodyFont { t.font = f.family; t.weight = f.weight }
        if let light { t.color = light }
        return t
    }
    /// The words in the heading font and light colour.
    func heading(_ t: TextStyle) -> TextStyle {
        var t = t
        if let f = headingFont ?? bodyFont { t.font = f.family; t.weight = f.weight }
        if let light { t.color = light }
        return t
    }

    /// A new theme: words in the body font and light colour on the dark background.
    func theme(named name: String) -> Theme {
        var t = Theme(name: name)
        t.text = body(t.text)
        if let dark { t.background = dark }
        return t
    }

    /// A new message style: words in the body font and light colour on a dark bar, as see-through as the default.
    func messageStyle(named name: String) -> MessageStyle {
        var m = MessageStyle(name: name)
        m.style = body(m.style)
        if let dark { m.fill = dark.withAlpha(m.fill.a) }
        return m
    }

    /// A lower third from a starting design: its first line in the heading font, its second in the body font in the
    /// accent, the bar dark (as see-through as the design's) and its edge in the accent.
    func lowerThird(_ starter: LowerThird) -> LowerThird {
        var l = starter
        l.line1 = heading(l.line1)
        l.line2 = body(l.line2)
        if let accent { l.line2.color = accent }
        if let dark { l.bar = dark.withAlpha(l.bar.a); l.barGradient = nil }
        if let accent, l.accent != nil { l.accent = accent }
        return l
    }

    /// The colours for Claude's graphics when no palette is named: nil unless the brand has all three main colours.
    var palette: Designer.Palette? {
        guard let accent, let dark, let light else { return nil }
        return Designer.palette(name: "Brand", base: dark.hexInt, accent: accent.hexInt, light: light.hexInt)
    }
}

extension RGBA {
    func withAlpha(_ a: Double) -> RGBA { RGBA(r: r, g: g, b: b, a: a) }
    /// 0xRRGGBB, as the graphics' palettes take colours.
    var hexInt: Int { (Int((r * 255).rounded()) << 16) | (Int((g * 255).rounded()) << 8) | Int((b * 255).rounded()) }
}
