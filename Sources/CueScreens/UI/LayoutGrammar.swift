import SwiftUI

/// One layout for every screen of the operator window, so switching between Show, Edit and Design moves nothing:
///
///   top bar:   the same in every mode
///   mode row:  one row under it in every mode (Show's service and Customize; Edit's workspaces)
///   left:      what (the service and library; Design's source list), the same width everywhere
///   centre:    Program and Next, then the slides (or the Design page)
///   right:     context (Show's operator panel, Edit's inspector, a Design page's inspector), the same width
///   Stream:    a column beside the right one when the window has room, over it when it doesn't
///
/// Settings, a window of its own, takes the same left width, the same header row and the same gutter.
enum Columns {
    /// The left column: the service and library, Design's source list, Settings' page list.
    static let leftMin: CGFloat = 280
    static let leftOpening: CGFloat = 300
    /// The right column: the operator panel, the inspector, a Design page's inspector.
    static let rightMin: CGFloat = 300
    static let rightOpening: CGFloat = 340
    /// The centre never gets narrower than this.
    static let centreMin: CGFloat = 420
    /// The row under the top bar in every mode, and the header row of every Settings page.
    static let rowHeight: CGFloat = 38
    /// Space between a column's edge and what is in it.
    static let gutter: CGFloat = 16

    /// The window width from which the Stream panel sits beside the right column instead of over it: both side
    /// columns and the centre at their smallest, the panel, and the split view's two dividers.
    static var streamBesideWidth: CGFloat { leftMin + centreMin + rightMin + StreamPanel.width + 2 }

    /// Whether the Stream panel sits beside the right column at this window width.
    static func streamBeside(windowWidth: CGFloat) -> Bool { windowWidth >= streamBesideWidth }

    /// A width a side column was left at, kept within what it may be.
    static func clampLeft(_ w: CGFloat) -> CGFloat { w.isFinite && w >= leftMin ? w : leftOpening }
    static func clampRight(_ w: CGFloat) -> CGFloat { w.isFinite && w >= rightMin ? w : rightOpening }
}

/// The side columns' widths as the operator window draws them now, for the views that draw their own columns
/// (the Design area and its pages) to match.
struct ColumnWidths: Equatable {
    var left: CGFloat = Columns.leftOpening
    var right: CGFloat = Columns.rightOpening
}

private struct ColumnWidthsKey: EnvironmentKey {
    static let defaultValue = ColumnWidths()
}

extension EnvironmentValues {
    /// The side columns' widths a Design page's source list and inspector take.
    var columnWidths: ColumnWidths {
        get { self[ColumnWidthsKey.self] }
        set { self[ColumnWidthsKey.self] = newValue }
    }
}

/// Show mode's row under the top bar, the same height as Edit's workspace row, so the columns start at the same
/// height in both modes. It names the service being run and holds Customize Show Mode.
struct ShowModeBar: View {
    var ui = UIState.shared
    var store = Store.shared

    var body: some View {
        HStack(spacing: 8) {
            Text("Running").font(Signal.sans(13)).foregroundStyle(Signal.inkMuted)
            Text(serviceName).font(Signal.sans(13, .semibold)).lineLimit(1)
            Spacer(minLength: 12)
            CustomizeShowButton(label: true)
        }
        .padding(.horizontal, Columns.gutter).frame(height: Columns.rowHeight)
        .background(Signal.chrome)
        .accessibilityElement(children: .contain)
    }

    private var serviceName: String {
        store.show.playlists.first(where: { $0.id == ui.playlistID })?.name
            ?? store.show.playlists.first?.name ?? "No service"
    }
}
