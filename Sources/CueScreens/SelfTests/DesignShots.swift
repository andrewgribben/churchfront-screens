// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_DESIGNSHOTSTEST=<dir> on a throwaway library: draws the operator window off screen on each of Design's
/// sections in turn (the first item of each), and the source list on its own at its column width, and writes each as
/// a PNG, for comparing the Design area before and after a change. Outputs are set to none; nothing goes live.
/// CUESCREENS_SHOTSIZE=<w>x<h> draws at another window size (1560x940 otherwise).
@MainActor
enum DesignShots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_DESIGNSHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, design = DesignWindow.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
            UserDefaults.standard.removeObject(forKey: DesignSection.foldedKey)
            let size = (ProcessInfo.processInfo.environment["CUESCREENS_SHOTSIZE"] ?? "").split(separator: "x").compactMap { Double($0) }
            let wide = size.count == 2 ? NSSize(width: size[0], height: size[1]) : NSSize(width: 1560, height: 940)
            if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) { w.setContentSize(wide) }
            @MainActor func write(_ w: NSWindow?, _ name: String) {
                guard let v = w?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
            @MainActor func shot(_ name: String) async {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                write(NSApp.windows.first { $0.title == TestCopy.mainWindowTitle }, name)
            }
            let picks: [(String, DesignWindow.Pick)] = [
                ("01-looks", .look(nil)), ("02-themes", .themes(nil)), ("03-stage-layouts", .stage(nil)),
                ("04-lower-thirds", .lowerThird(nil)), ("05-message-styles", .messageStyle(nil)),
                ("06-canvases", .canvas(nil)), ("07-transitions", .transitions),
                ("08-brand-colours-fonts", .brand), ("09-brand-logo", .logo),
            ]
            DesignWindow.open(.look(nil))
            for (name, pick) in picks {
                design.pick = pick.resolved
                await shot(name)
            }
            // The source list alone, at the width it has in the window, with every section open.
            let side = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 300, height: 1100), styleMask: [.titled], backing: .buffered, defer: false)
            side.isReleasedWhenClosed = false
            side.contentView = NSHostingView(rootView: DesignSidebar().frame(width: 300, height: 1100).preferredColorScheme(.dark))
            side.orderBack(nil)
            design.pick = .look(nil).resolved
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            write(side, "10-sidebar")
            side.orderOut(nil)
            exit(0)
        }
    }
}
#endif
