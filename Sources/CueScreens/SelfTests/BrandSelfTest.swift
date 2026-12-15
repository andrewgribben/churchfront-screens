// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

extension BugfixSelfTest {
    /// Rollout step 4: the brand (colours and fonts) kept in the library, empty for a show from before; new themes,
    /// message styles, lower thirds and Claude's graphics start from it; the logo and brand in Design's Brand group,
    /// with a link from Settings; and the connector's brand setting and new objects.
    @MainActor static func brand(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, ui = UIState.shared, design = DesignWindow.shared
        let wasShow = store.show, wasMode = ui.mode, wasEdit = ui.editTab, wasPick = design.pick
        let wasHeading = Designer.brandHeading, wasBody = Designer.brandBody
        defer {
            store.editShow { $0 = wasShow }
            ui.mode = wasMode; ui.editTab = wasEdit; design.pick = wasPick
            Designer.brandHeading = wasHeading; Designer.brandBody = wasBody
        }

        // A show from before has no brand: everything is made as before.
        let old = try? JSONDecoder().decode(ShowConfig.self, from: Data("{}".utf8))
        check("brand.oldShowEmpty", old?.brand.isEmpty == true)
        let none = Brand()
        check("brand.emptyThemeAsBefore", none.theme(named: "T").text == Theme(name: "T").text && none.theme(named: "T").background == Theme(name: "T").background)
        check("brand.emptyStyleAsBefore", none.messageStyle(named: "M").fill == MessageStyle(name: "M").fill && none.messageStyle(named: "M").style == MessageStyle(name: "M").style)
        let starter = LowerThird.starters[0]
        check("brand.emptyLowerThirdAsBefore", none.lowerThird(starter) == starter)
        check("brand.emptyNoPalette", none.palette == nil)

        // Lenient: a bad weight is kept in range, a broken swatch is left out, the rest is read.
        let lenient = try? JSONDecoder().decode(Brand.self, from: Data(#"{"accent":{"r":0,"g":0.73,"b":0.58,"a":1},"headingFont":{"family":"X","weight":5000},"swatches":[{"name":"Mint","color":{"r":0.7,"g":1,"b":0.9,"a":1}},{"name":7}],"dark":"nope"}"#.utf8))
        check("brand.lenient", lenient?.accent != nil && lenient?.dark == nil && lenient?.headingFont?.weight == 900 && lenient?.swatches.count == 2
              && lenient?.swatches.first?.name == "Mint")

        let aqua = RGBA(hex: "#00BB95")!, deep = RGBA(hex: "#1B1A19")!, pale = RGBA(hex: "#EEEBE8")!
        let b = Brand(accent: aqua, dark: deep, light: pale, headingFont: BrandFont(family: "Helvetica Neue", weight: 900),
                      bodyFont: BrandFont(family: "Helvetica Neue", weight: 500), swatches: [BrandColor(name: "Mint", color: RGBA(hex: "#BEFBE2")!)])
        let round = (try? JSONEncoder().encode(b)).flatMap { try? JSONDecoder().decode(Brand.self, from: $0) }
        check("brand.roundTrip", round == b)
        check("brand.allColors", b.allColors.map(\.name) == ["Accent", "Dark", "Light", "Mint"])

        // What new things start from.
        let t = b.theme(named: "New Theme")
        check("brand.theme", t.text.font == "Helvetica Neue" && t.text.weight == 500 && t.text.color == pale && t.background == deep)
        let m = b.messageStyle(named: "New style")
        check("brand.messageStyle", m.style.font == "Helvetica Neue" && m.style.color == pale && m.fill.hexString == deep.hexString
              && m.fill.a == MessageStyle(name: "x").fill.a)
        let bar = b.lowerThird(LowerThird.starters[0]), caption = b.lowerThird(LowerThird.starters[1]), named = b.lowerThird(LowerThird.starters[2])
        check("brand.lowerThird", bar.line1.font == "Helvetica Neue" && bar.line1.weight == 900 && bar.line2.weight == 500 && bar.line2.color == aqua
              && bar.bar.hexString == deep.hexString && bar.bar.a == LowerThird.starters[0].bar.a && bar.accent == aqua)
        check("brand.lowerThirdKeepsNoEdge", caption.accent == nil && named.barGradient == nil && named.accent == aqua)
        check("brand.palette", b.palette?.accent == aqua.hexInt && b.palette?.top == deep.hexInt && b.palette?.text == pale.hexInt
              && Brand(accent: aqua, dark: deep).palette == nil)

        // Fonts for graphics: the brand's when installed, the app's own otherwise.
        let heavy = Designer.brandFont(BrandFont(family: "Helvetica Neue", weight: 900), weight: 900, 40)
        let regular = Designer.brandFont(BrandFont(family: "Helvetica Neue", weight: 400), weight: 400, 40)
        check("brand.fontInstalled", heavy?.familyName == "Helvetica Neue" && regular?.familyName == "Helvetica Neue"
              && heavy?.fontName != regular?.fontName && !(heavy?.fontDescriptor.symbolicTraits.contains(.italic) ?? true))
        check("brand.fontMissing", Designer.brandFont(BrandFont(family: "No Such Font Family", weight: 700), weight: 700, 40) == nil
              && !BrandFont(family: "No Such Font Family").installed && BrandFont(family: "Helvetica Neue").installed)
        Designer.useBrand(b)
        check("brand.graphicsFonts", Designer.bold(40).familyName == "Helvetica Neue" && Designer.regular(40).familyName == "Helvetica Neue")
        Designer.useBrand(Brand())
        check("brand.graphicsFontsDefault", Designer.brandHeading == nil && Designer.bold(40).familyName != nil)

        // The library's brand drives the graphics' colours when no palette is named.
        store.editShow { $0.brand = b }
        check("brand.graphicsPalette", DesignTools.palette([:], fallback: "Holy Light").accent == aqua.hexInt
              && DesignTools.palette(["palette": "Sunrise"], fallback: "Holy Light").name == "Sunrise"
              && DesignTools.palette(["colors": ["base": "#102030", "accent": "#FF0000"]], fallback: "Holy Light").accent == 0xFF0000)

        // Connector: the brand setting, and new themes, styles and lower thirds from it.
        check("brand.connector.listed", ObjectTools.settings.contains { $0.key == "brand" })
        let read = (try? ObjectTools.get("setting", "brand"))?.text ?? ""
        check("brand.connector.read", read.contains("Helvetica Neue") && read.contains("Mint"))
        _ = try? ObjectTools.set("setting", "brand", ["value": ["headingFont": ["family": "Helvetica", "weight": 800]]], replace: false)
        check("brand.connector.write", store.show.brand.headingFont == BrandFont(family: "Helvetica", weight: 800) && store.show.brand.accent == aqua)
        store.editShow { $0.brand = b }
        _ = try? ObjectTools.set("theme", nil, ["name": "Brand test theme"], replace: false)
        let made = store.show.themes.first { $0.name == "Brand test theme" }
        check("brand.connector.newTheme", made?.text.font == "Helvetica Neue" && made?.background == deep)
        _ = try? ObjectTools.set("theme", nil, ["name": "Brand test theme 2", "background": ["r": 1, "g": 0, "b": 0, "a": 1]], replace: false)
        check("brand.connector.newThemeGivenWins", store.show.themes.first { $0.name == "Brand test theme 2" }?.background == RGBA(r: 1, g: 0, b: 0))
        _ = try? ObjectTools.set("message_style", nil, ["name": "Brand test style"], replace: false)
        check("brand.connector.newStyle", store.show.messageStyles.first { $0.name == "Brand test style" }?.style.color == pale)
        _ = try? ObjectTools.set("lower_third", nil, ["name": "Brand test bar"], replace: false)
        let lt = store.show.lowerThirds.first { $0.name == "Brand test bar" }
        check("brand.connector.newLowerThird", lt?.line2.color == aqua && lt?.bar.hexString == deep.hexString)
        if let made {
            _ = try? ObjectTools.set("theme", made.id.uuidString, ["name": "Brand test theme renamed"], replace: false)
            store.editShow { $0.brand.dark = RGBA(r: 0, g: 0, b: 1) }
            check("brand.existingLeftAlone", store.show.themes.first { $0.id == made.id }?.background == deep)
        }
        _ = await AssistantTools.run("set_theme", ["name": "Brand test set_theme"], confirm: { _ in true })
        check("brand.connector.setTheme", store.show.themes.first { $0.name == "Brand test set_theme" }?.text.font == "Helvetica Neue")
        store.editShow { $0.brand = Brand() }
        _ = try? ObjectTools.set("theme", nil, ["name": "Brand test plain"], replace: false)
        check("brand.connector.noBrandAsBefore", store.show.themes.first { $0.name == "Brand test plain" }?.text.font == TextStyle().font)

        // Design's Brand group, the logo's home, and the words that open them.
        check("brand.pick.named", DesignWindow.Pick.named("brand") == .brand && DesignWindow.Pick.named("colours") == .brand
              && DesignWindow.Pick.named("logo") == .logo && DesignSection.named("brand") == .brand)
        DesignWindow.open(.logo)
        await Task.yield()
        check("brand.open.logo", ui.editTab == .design && design.pick == .logo)
        DesignWindow.open(.brand)
        await Task.yield()
        check("brand.open.brand", ui.editTab == .design && design.pick == .brand)
        // More colours: one colour is edited at a time. The pick falls back to the first, and removing the
        // picked one hands the pick to its neighbour.
        let ids = [UUID(), UUID(), UUID()]
        check("brand.morePick", BrandPage.pick(nil, in: ids) == ids[0] && BrandPage.pick(ids[2], in: ids) == ids[2]
              && BrandPage.pick(UUID(), in: ids) == ids[0] && BrandPage.pick(nil, in: []) == nil)
        check("brand.moreRemovePick", BrandPage.pickAfterRemoving(at: 1, rest: [ids[0], ids[2]]) == ids[2]
              && BrandPage.pickAfterRemoving(at: 2, rest: [ids[0], ids[1]]) == ids[1]
              && BrandPage.pickAfterRemoving(at: 0, rest: []) == nil)
        check("brand.changeName", ChangeEntry.partName("brand") == "the brand")
        let tool = AssistantTools.definitions.first { $0["name"] as? String == "design_graphic" }?["description"] as? String ?? ""
        check("brand.connector.graphicsDescribed", tool.contains("brand"))
    }
}
#endif
