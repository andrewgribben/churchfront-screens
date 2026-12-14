// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import SwiftUI

/// The app's visual system, part of the bugfix suite: one type scale that every size lands on, bold coming
/// out semibold, the selection and primary fill kept in Refresh blue so they stand out on a busy screen,
/// and GO LIVE turning green while the stream is live.
extension BugfixSelfTest {
    @MainActor static func visualSystem(_ check: (String, Bool) -> Void) {
        // One type scale of six steps; any size lands on one of them, output-screen signs pass through.
        check("visual.scale.steps", Signal.scale == [10, 11, 12, 13, 15, 20])
        check("visual.scale.snaps", Signal.step(9) == 10 && Signal.step(10.5) == 10 && Signal.step(14) == 13
              && Signal.step(17) == 15 && Signal.step(22) == 20 && Signal.step(28) == 20)
        check("visual.scale.everyStep", (8...39).allSatisfy { Signal.scale.contains(Signal.step(CGFloat($0))) })
        check("visual.scale.signs", Signal.step(160) == 160)
        check("visual.weight.noBold", Signal.weight(.bold) == .semibold && Signal.weight(.black) == .semibold
              && Signal.weight(.medium) == .medium)

        // The selection, its wash and the primary fill carry a blue hue rather than a grey.
        check("visual.selected.blue", isBlue(Signal.accent) && isBlue(Signal.accentSoft) && isBlue(Signal.action))
        // Next up reads apart from on air, and on air is red.
        check("visual.tally", isRed(Signal.program) && !isRed(Signal.preview))
        // GO LIVE is green while live, from the one named colour.
        check("visual.goLive.green", GoLiveControl.liveFill == Signal.live && isGreen(Signal.live))
    }

    private static func hsb(_ c: Color) -> (h: Double, s: Double, b: Double) {
        let ns = NSColor(c).usingColorSpace(.sRGB) ?? .black
        return (Double(ns.hueComponent) * 360, Double(ns.saturationComponent), Double(ns.brightnessComponent))
    }
    /// A saturated colour within 15 degrees of pure red.
    private static func isRed(_ c: Color) -> Bool {
        let (h, s, b) = hsb(c)
        return s > 0.45 && b > 0.35 && (h < 15 || h > 345)
    }
    /// A saturated colour in the green range.
    private static func isGreen(_ c: Color) -> Bool {
        let (h, s, b) = hsb(c)
        return s > 0.45 && b > 0.35 && h > 90 && h < 160
    }
    /// A tinted (not grey) colour in the blue range.
    private static func isBlue(_ c: Color) -> Bool {
        let (h, s, _) = hsb(c)
        return s > 0.15 && h > 180 && h < 240
    }
}
#endif
