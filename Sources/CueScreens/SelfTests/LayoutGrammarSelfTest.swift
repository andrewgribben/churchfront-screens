// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

extension BugfixSelfTest {
    /// One layout grammar: the side columns keep their widths and the columns their top edge across Show, Edit's
    /// workspaces and Design; the Stream panel sits beside the right column on a wide window and over it on a
    /// narrow one; Settings takes the service column's width.
    @MainActor static func layoutGrammar(_ check: (String, Bool) -> Void) async {
        let ui = UIState.shared
        let wasMode = ui.mode, wasTab = ui.editTab, wasPanel = ui.streamPanel
        let savedMode = UserDefaults.standard.string(forKey: "uiMode")
        func settled() async { try? await Task.sleep(nanoseconds: 700_000_000) }

        // The numbers.
        check("layout.columns.rightAtLeastLeftMin", Columns.rightMin >= 300 && Columns.leftMin == SidebarWidth.minimum)
        check("layout.columns.inspectorDefault", SidebarWidth.inspectorDefault == Columns.rightOpening)
        check("layout.stream.besideWide", Columns.streamBeside(windowWidth: 1560))
        check("layout.stream.overNarrow", !Columns.streamBeside(windowWidth: MainView.minWidth) && !Columns.streamBeside(windowWidth: 1300))
        check("layout.clamp", Columns.clampLeft(10) == Columns.leftOpening && Columns.clampRight(.infinity) == Columns.rightOpening
              && Columns.clampRight(420) == 420)

        guard let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }), let content = w.contentView else {
            check("layout.mainWindow", false); return
        }
        let oldSize = content.bounds.size
        defer {
            ui.streamPanel = wasPanel; ui.mode = wasMode; ui.editTab = wasTab
            UserDefaults.standard.set(savedMode, forKey: "uiMode")
            w.setContentSize(oldSize)
        }
        func split() -> NSSplitView? {
            func find(_ v: NSView) -> NSSplitView? {
                if let s = v as? NSSplitView, s.arrangedSubviews.count >= 3 { return s }
                for sub in v.subviews { if let s = find(sub) { return s } }
                return nil
            }
            return find(content)
        }
        /// Left width, right width, and the columns' top edge in the window.
        func measure() -> (left: CGFloat, right: CGFloat, top: CGFloat, width: CGFloat)? {
            guard let s = split() else { return nil }
            let top = s.convert(s.bounds, to: nil).maxY
            return (s.arrangedSubviews[0].frame.width, s.arrangedSubviews[2].frame.width, top, s.frame.width)
        }
        func near(_ a: CGFloat, _ b: CGFloat, _ by: CGFloat = 1.5) -> Bool { abs(a - b) <= by }

        ui.streamPanel = false
        w.setContentSize(NSSize(width: 1560, height: 940))
        ui.mode = .operate; await settled()
        guard let show = measure() else { check("layout.split.show", false); return }
        check("layout.show.rightAtLeastMin", show.right >= Columns.rightMin - 1)
        ui.mode = .program; ui.editTab = .slides; await settled()
        if let edit = measure() {
            check("layout.edit.sameLeft", near(edit.left, show.left))
            check("layout.edit.sameRight", near(edit.right, show.right))
            check("layout.edit.sameTop", near(edit.top, show.top))
        } else { check("layout.split.edit", false) }
        // Macros, Timers, Messages and Props have no service column and no split view: their list and inspector.
        for tab in [UIState.EditTab.macros, .timers, .messages, .props] {
            ui.editTab = tab; await settled()
            check("layout.edit.\(tab.rawValue.lowercased()).noServiceColumn", MainView.componentTab(ui))
        }

        // Design draws its own columns at the widths the split view had.
        ui.editTab = .slides; await settled()
        let before = measure()
        ui.editTab = .design; await settled()
        check("layout.design.leftWidth", before.map { near(Columns.clampLeft(ui.leftColumnWidth), $0.left) } ?? false)
        check("layout.design.rightWidth", before.map { near(Columns.clampRight(ui.rightColumnWidth), $0.right) } ?? false)
        check("layout.design.leftNotTornDown", ui.leftColumnWidth >= Columns.leftMin && ui.rightColumnWidth >= Columns.rightMin)
        // Back from Design the split view comes back at the same widths.
        ui.editTab = .slides; await settled()
        check("layout.design.backSameColumns", zip2(before, measure()).map { near($0.left, $1.left) && near($0.right, $1.right) } ?? false)
        ui.mode = .operate; await settled()
        check("layout.show.backSameColumns", measure().map { near($0.left, show.left) && near($0.right, show.right) && near($0.top, show.top) } ?? false)

        // Wide: the Stream panel is a column of its own, so the split view gives it room and the right column stays.
        ui.streamPanel = true; await settled()
        if let m = measure() {
            check("layout.stream.besideNarrowsSplit", near(m.width, content.bounds.width - StreamPanel.width - 1, 2))
            check("layout.stream.rightColumnStays", m.right >= Columns.rightMin - 1)
            check("layout.stream.leftColumnStays", near(m.left, show.left))
            check("layout.stream.centreKeepsMin", m.width - m.left - m.right >= Columns.centreMin - 3)
        } else { check("layout.split.stream", false) }
        // Narrow: over the right column, as before.
        w.setContentSize(NSSize(width: 1280, height: 860)); await settled()
        let narrow = measure()
        check("layout.stream.overOnNarrow", narrow.map { near($0.width, content.bounds.width, 2) } ?? false)
        ui.streamPanel = false
    }

    private static func zip2<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
        guard let a, let b else { return nil }
        return (a, b)
    }
}
#endif
