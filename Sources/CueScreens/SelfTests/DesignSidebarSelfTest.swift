// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// The Design sidebar's sections fold and open by their own header, part of the bugfix suite: every section has a
/// name, folding is kept under its own key (so sections folded by the system's hover chevron before start open), a
/// fold hides the section's rows in the drawn list and opening brings them back, a + opens its section, and remotes
/// and the connector fold and open them. CUESCREENS_DESIGNSIDEBAR_SHOTS=<dir> also writes pictures of the sidebar
/// open and with sections folded.
extension BugfixSelfTest {
    @MainActor static func designSidebarFolds(_ check: (String, Bool) -> Void) async {
        let defaults = UserDefaults.standard, key = DesignSection.foldedKey
        let was = defaults.string(forKey: key)
        defer { if let was { defaults.set(was, forKey: key) } else { defaults.removeObject(forKey: key) } }
        func settled() async { try? await Task.sleep(nanoseconds: 300_000_000) }

        // Every section the sidebar shows has a case and a title, and words find them.
        check("designFold.sections", DesignSection.allCases.map(\.title)
              == ["Looks", "Themes", "Stage layouts", "Lower thirds", "Message styles", "Canvases", "Show", "Brand"])
        check("designFold.named", DesignSection.named("themes") == .themes && DesignSection.named("Stage layouts") == .stage
              && DesignSection.named("lower third") == .lowerThirds && DesignSection.named("lowerThirds") == .lowerThirds
              && DesignSection.named("canvas") == .canvases && DesignSection.named("transitions") == .show
              && DesignSection.named("nothing") == nil)

        // Nothing kept yet: every section is open. Unknown names in the setting are dropped.
        defaults.removeObject(forKey: key)
        check("designFold.startsOpen", DesignSection.allCases.allSatisfy(DesignSection.isOpen))
        defaults.set("themes\nnot-a-section", forKey: key)
        check("designFold.lenient", DesignSection.folded == [.themes])
        // Props left Design for their own Edit tab: a kept "props" fold is dropped like any unknown name.
        defaults.set("props\nthemes", forKey: key)
        check("designFold.noProps", DesignSection.folded == [.themes] && DesignSection.named("props") == nil)

        // Fold, open and flip, kept in the setting.
        defaults.removeObject(forKey: key)
        DesignSection.set(.themes, open: false)
        DesignSection.set(.canvases, open: nil)
        check("designFold.folds", !DesignSection.isOpen(.themes) && !DesignSection.isOpen(.canvases) && DesignSection.isOpen(.looks)
              && defaults.string(forKey: key) == "canvases\nthemes")
        DesignSection.set(.canvases, open: nil)
        DesignSection.set(.themes, open: true)
        check("designFold.opens", DesignSection.allCases.allSatisfy(DesignSection.isOpen) && defaults.string(forKey: key) == "")

        // Remotes and the connector's live tool.
        check("designFold.parse", ViewCommands.resolve(head: "view", rest: "design themes fold") == .some(.designSection(.themes, false))
              && ViewCommands.resolve(head: "view", rest: "design lower thirds open") == .some(.designSection(.lowerThirds, true))
              && ViewCommands.resolve(head: "view", rest: "design stage layouts") == .some(.designSection(.stage, nil))
              && ViewCommands.resolve(head: "view", rest: "design nothing") == .some(nil)
              && ViewCommands.resolve(head: "view", rest: "monitors off") == .some(.view(.monitors, false)))
        _ = CommandParser.parse("view design canvases fold"); await settled()
        let view = ConnectorTools.now()["view"] as? [String: Any]
        check("designFold.remote", !DesignSection.isOpen(.canvases) && view?["design_folded"] as? [String] == ["canvases"])
        _ = CommandParser.parse("view design canvases open"); await settled()
        check("designFold.remoteOpens", DesignSection.isOpen(.canvases))
        let live = AssistantTools.definitions.first { $0["name"] as? String == "live" }?["description"] as? String ?? ""
        check("designFold.liveDescribed", live.contains("view design <section>"))
        check("designFold.helpListed", RemoteCommands.text.flatMap(\.entries).contains { $0.command.hasPrefix("view design") })

        // The drawn sidebar: a fold takes the section's rows away, its header stays, and opening brings them back.
        let store = Store.shared
        var added: UUID?
        if store.show.themes.isEmpty { let t = Theme(name: "Fold test theme"); added = t.id; store.editShow { $0.themes.append(t) } }
        defer { if let added { store.editShow { $0.themes.removeAll { $0.id == added } } } }
        let shots = ProcessInfo.processInfo.environment["CUESCREENS_DESIGNSIDEBAR_SHOTS"].map { URL(fileURLWithPath: $0) }
        if let shots { try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true) }
        let w = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 300, height: 1100), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.contentView = NSHostingView(rootView: DesignSidebar().frame(width: 300, height: 1100).preferredColorScheme(.dark))
        w.orderFront(nil)
        defer { w.close() }
        func rows() async -> Int {
            try? await Task.sleep(nanoseconds: 900_000_000)
            func table(_ v: NSView) -> NSTableView? { (v as? NSTableView) ?? v.subviews.lazy.compactMap(table).first }
            return w.contentView.flatMap(table)?.numberOfRows ?? -1
        }
        func shot(_ name: String) {
            guard let shots, let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: shots.appendingPathComponent(name + ".png"))
        }
        defaults.removeObject(forKey: key)
        let open = await rows()
        shot("design-sidebar-open")
        // One line a row: every item row has the same height, and headers one other, so no row carries a second
        // line (the themes' types, the transitions' summary) or a badge that makes it taller.
        func table(_ v: NSView) -> NSTableView? { (v as? NSTableView) ?? v.subviews.lazy.compactMap(table).first }
        if let t = w.contentView.flatMap(table), t.numberOfRows > 0 {
            let heights = Set((0..<t.numberOfRows).map { Int(t.rect(ofRow: $0).height.rounded()) })
            check("designSidebar.oneLine", heights.count <= 2)
        } else { check("designSidebar.oneLine", false) }
        check("designSidebar.status", SourceRow.Status.onAir.text == "On air" && SourceRow.Status.onStage.text == "On stage"
              && SourceRow.Status.onAir.color == Signal.program && SourceRow.Status.onStage.color != Signal.program)
        check("designSidebar.addLabels", DesignSection.allCases.map(\.singular).prefix(6)
              == ["look", "theme", "stage layout", "lower third", "message style", "canvas"])
        DesignSection.set(.themes, open: false)
        let folded = await rows()
        shot("design-sidebar-themes-folded")
        for s in DesignSection.allCases { DesignSection.set(s, open: false) }
        let allFolded = await rows()
        shot("design-sidebar-all-folded")
        defaults.removeObject(forKey: key)
        let reopened = await rows()
        check("designFold.drawn", open > 0 && folded == open - store.show.themes.count && reopened == open)
        // Folded, each section keeps its header row (the chevron and title), so it can be opened again.
        check("designFold.headersStay", allFolded >= 0 && allFolded <= DesignSection.allCases.count && allFolded < open)
    }
}
#endif
