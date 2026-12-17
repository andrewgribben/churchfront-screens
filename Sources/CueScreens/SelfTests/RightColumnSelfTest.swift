// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

extension BugfixSelfTest {
    /// One right column in Show and Edit: the same tabs in the same order (Sync gated in Show mode), the older
    /// tool names landing on them (Record on the Stream panel), and the shared output previews' picker and height,
    /// kept between launches and driven by remote words.
    @MainActor static func sharedRightColumn(_ check: (String, Bool) -> Void) async {
        let ui = UIState.shared
        let wasMode = ui.mode, wasTab = ui.showTab, wasEdit = ui.editTab, wasPanel = ui.streamPanel
        let wasHeight = ui.outputsHeight
        let wasHidden = UserDefaults.standard.string(forKey: OutputPreviews.hiddenKey)
        defer {
            ui.mode = wasMode; ui.showTab = wasTab; ui.editTab = wasEdit; ui.streamPanel = wasPanel
            ui.outputsHeight = wasHeight
            UserDefaults.standard.set(wasHidden, forKey: OutputPreviews.hiddenKey)
        }
        func settled() async { try? await Task.sleep(nanoseconds: 300_000_000) }

        // The tabs: Show's order, Sync last; Stage is in Messages now. Show mode hides Sync by default.
        check("column.tabs.order", UIState.ShowTab.allCases.map(\.rawValue) == ["Messages", "Timers", "Props", "Macros", "Cameras", "Sync"])
        ui.mode = .operate
        let syncState = Store.shared.show.showProfile.state(.sync)
        check("column.tabs.showSyncGated", UIState.ShowTab.visible.contains(.sync) == (syncState != .hidden))
        if syncState == .hidden {
            ui.showTab = .messages
            _ = CommandParser.parse("show sync"); await settled()
            check("column.tabs.hiddenSyncRefused", ui.showTab == .messages)
        }

        // Every Edit tab gives the whole column to its inspector, with no previews or operator tabs; Show mode shows
        // the shared column.
        ui.mode = .program
        var full: [UIState.EditTab: Bool] = [:]
        for t in UIState.EditTab.allCases { ui.editTab = t; full[t] = RightColumn.fullHeightInspector(ui) }
        check("column.edit.fullHeightInspector", full.values.allSatisfy { $0 } && full.count == UIState.EditTab.allCases.count)
        ui.mode = .operate
        check("column.show.sharedColumn", !RightColumn.fullHeightInspector(ui))
        ui.mode = .program; ui.customizingShow = true
        check("column.customize.sharedColumn", !RightColumn.fullHeightInspector(ui))
        ui.customizingShow = false

        // The older tool names land on the shared tabs; Record opens the Stream panel.
        ui.mode = .program
        ui.tool = .stage
        check("column.tool.alias", ui.showTab == .messages)
        ui.tool = .props
        ui.streamPanel = false
        ui.tool = .record
        check("column.tool.recordOpensStream", ui.streamPanel && ui.showTab == .props)
        ui.streamPanel = false
        ui.editTimer(nil)
        check("column.tool.editTimer", ui.editTab == .timers)

        // The previews' picker: any set of screens, kept in one setting for both modes.
        let screens = Store.shared.show.screens.filter(\.enabled)
        if screens.count >= 2 {
            CommandParser.previews("all", "")
            check("column.previews.all", OutputPreviews.shown().count == screens.count)
            CommandParser.previews("only", screens[1].name)
            check("column.previews.only", OutputPreviews.shown().map(\.id) == [screens[1].id])
            CommandParser.previews("add", screens[0].name)
            check("column.previews.add", Set(OutputPreviews.shown().map(\.id)) == Set([screens[0].id, screens[1].id]))
            CommandParser.previews("remove", screens[1].name)
            check("column.previews.remove", OutputPreviews.shown().map(\.id) == [screens[0].id])
            CommandParser.previews("remove", "No Such Screen")
            check("column.previews.unknownIgnored", OutputPreviews.shown().map(\.id) == [screens[0].id])
            _ = CommandParser.parse("previews all"); await settled()
            check("column.previews.command", OutputPreviews.shown().count == screens.count)
        } else { check("column.previews.screens", false) }
        ui.outputsHeight = 300
        CommandParser.previews("bigger", "")
        check("column.previews.bigger", ui.outputsHeight == 360 && UserDefaults.standard.double(forKey: "outputsHeight") == 360)
        CommandParser.previews("5", "")
        check("column.previews.clamped", ui.outputsHeight == UIState.outputsMin)
        CommandParser.previews("reset", "")
        check("column.previews.reset", ui.outputsHeight == UIState.outputsDefault)
        check("column.previews.remoteList", RemoteCommands.text.flatMap(\.entries).contains { $0.command.hasPrefix("previews") })
    }
}
#endif
