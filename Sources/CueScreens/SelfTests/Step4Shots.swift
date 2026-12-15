// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// CUESCREENS_STEP4SHOTSTEST=<dir> on a throwaway library: draws the operator window off screen on Design's Brand
/// group (colours and fonts, then the logo), then a new theme, lower third and message style as Design's + makes
/// them from the brand, and Settings' General page with its link to the logo, and writes each as a PNG. Outputs are
/// set to none; nothing goes live. CUESCREENS_SHOTSIZE=<w>x<h> draws at another window size (1560x940 otherwise).
@MainActor
enum Step4Shots {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_STEP4SHOTSTEST"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            let store = Store.shared, ui = UIState.shared, design = DesignWindow.shared
            store.editShow { s in for i in s.screens.indices { s.screens[i].output = .none } }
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
            DesignWindow.open(.brand)
            await shot("13-design-brand-colours-fonts")
            design.pick = .logo
            await shot("14-design-brand-logo")
            let brand = store.show.brand
            let theme = brand.theme(named: ShowCreate.unique("New Theme", store.show.themes.map(\.name)))
            store.editShow { $0.themes.append(theme) }
            design.pick = .themes(theme.id)
            await shot("15-design-new-theme-from-brand")
            var bar = brand.lowerThird(LowerThird.starters[0]); bar.id = UUID()
            store.editShow { $0.lowerThirds.append(bar) }
            design.pick = .lowerThird(bar.id)
            await shot("16-design-new-lower-third-from-brand")
            let style = brand.messageStyle(named: ShowCreate.unique("New message style", store.show.messageStyles.map(\.name)))
            store.editShow { $0.messageStyles.append(style) }
            design.pick = .messageStyle(style.id)
            await shot("17-design-new-message-style-from-brand")
            // Settings, General: the logo line and its link to Design.
            // Drawn in a window of its own off screen, as the Settings window holds it.
            let settings = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 720, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
            settings.contentView = NSHostingView(rootView: GeneralSettings().formStyle(.grouped).frame(width: 720, height: 760).preferredColorScheme(.dark))
            settings.orderBack(nil)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            write(settings, "18-settings-general-logo-link")
            settings.orderOut(nil)
            ui.mode = .program
            exit(0)
        }
    }
}
#endif
