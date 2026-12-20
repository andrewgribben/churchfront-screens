// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit
import SwiftUI
import CoreImage

/// A lower third with a word build on a video output (the Stream screen), part of the bugfix suite: a long
/// scripture slide (a verse, its reference and a copyright line flattened into the bar) must build all the way, as
/// a short lyric does. The output draws frames only while `OverlaySnapshot.movingUntil` says something moves, so
/// that must cover the whole build of the words actually shown, and the frame drawn last must be the finished one.
/// The design is the one the stream uses (a centred bar that slides up, shrink to fit, words rising one by one);
/// the words are public domain (World English Bible, and a public-domain carol) or made up.
extension BugfixSelfTest {
    /// Only these checks: CUESCREENS_LTBUILDTEST=<report.json> (Tools/dev/run_selftests.sh LTBUILD).
    @MainActor static func lowerThirdBuildRunIfAsked() {
        guard let out = ProcessInfo.processInfo.environment["CUESCREENS_LTBUILDTEST"] else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await lowerThirdLongBuild(check, note: { r[$0] = $1 })
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
            NSApp.terminate(nil)
        }
    }

    /// The stream's lower third design, as the library keeps it.
    static let streamLowerThirdJSON = #"""
    {"accent":{"a":1,"b":0.8376,"g":0.9883,"r":0.4509},"accentSide":"left","accentSize":10,"bar":{"a":0.85,"b":0,"g":0,"r":0},
     "bottom":0,"corner":0,"duration":0.55,"growsWithText":false,"height":278.42,"id":"A4C381DF-3C96-4C0C-9B31-B2163819F1E6",
     "line1":{"capitalization":"asTyped","color":{"a":1,"b":1,"g":1,"r":1},"font":"Greycliff CF","hAlign":"center","italic":false,
              "lineSpacing":12,"list":"none","outline":0,"shadow":false,"shrinkToFit":true,"size":72.03,"tracking":0,"vAlign":"middle","weight":600},
     "line2":{"capitalization":"asTyped","color":{"a":1,"b":1,"g":1,"r":1},"font":"Greycliff CF","hAlign":"leading","italic":false,
              "lineSpacing":12,"list":"none","outline":0,"shadow":false,"shrinkToFit":true,"size":79.65,"tracking":0,"vAlign":"middle","weight":500},
     "lineGap":10.1,"margin":0,"motion":"slide","name":"Stream lower third test","padding":67.55,"position":"center","split":"none",
     "textBuild":{"buildOut":false,"delay":0,"duration":0.45,"effect":"rise","motion":"none","motionSpeed":1,"motionStrength":1,
                  "order":"forward","stagger":0.04,"start":"withSlide","unit":"word"},
     "textDelay":0.2,"width":1920}
    """#

    /// A scripture slide shaped like the one that stalled: the verse and its reference in one box, a copyright line in another.
    static var longScriptureSlide: Slide {
        let verse = SlideElement(text: "For God so loved the world, that he gave his one and only Son, that whoever believes in him should not perish, but have eternal life.\nJohn 3:16 WEB")
        var copyright = SlideElement(text: "Sample copyright line for this test translation, made up for the checks here and long enough to wrap onto a line of its own. All rights reserved.")
        copyright.name = "Copyright"
        return Slide(elements: [verse, copyright])
    }

    static var shortLyricSlide: Slide { Slide(elements: [SlideElement(text: "Silent night holy night\nAll is calm all is bright")]) }

    @MainActor static func lowerThirdLongBuild(_ check: (String, Bool) -> Void, note: (String, Any) -> Void = { _, _ in }) async {
        guard let lt = try? JSONDecoder().decode(LowerThird.self, from: Data(streamLowerThirdJSON.utf8)) else {
            check("ltBuild.design", false); return
        }
        let theme = Store.shared.defaultTheme
        let design = CGSize(width: 1920, height: 1080), scale: CGFloat = 0.5
        func draw(_ s: Slide, start: Date, at t: Double) -> (CGImage?, Double) {
            let snap = OverlaySnapshot(slide: ShownSlide(slide: s.flattened, theme: theme, start: start, lowerThird: lt), defaultTheme: theme)
            let v = AnyView(SnapshotOverlay(snapshot: snap).environment(\.buildNow, start.addingTimeInterval(t)))
            let t0 = Date()
            // As the output's overlay renderer draws a frame: a fresh bitmap, the view painted into it.
            var cg: CGImage?
            if let ctx = CGContext(data: nil, width: Int(design.width * scale), height: Int(design.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                let renderer = ImageRenderer(content: v.frame(width: design.width, height: design.height))
                renderer.proposedSize = ProposedViewSize(design)
                renderer.render { _, paint in ctx.scaleBy(x: scale, y: scale); paint(ctx) }
                cg = ctx.makeImage()
            }
            return (cg, Date().timeIntervalSince(t0))
        }
        for (name, s) in [("verse", longScriptureSlide), ("lyric", shortLyricSlide)] {
            let start = Date(timeIntervalSinceReferenceDate: 10_000)
            var times: [Double] = []
            for t in [0.1, 0.3, 0.6, 1.0, 1.5, 2.0, 3.0] { times.append(draw(s, start: start, at: t).1) }
            note("ltBuild.\(name).drawSeconds", times)
            let snap = OverlaySnapshot(slide: ShownSlide(slide: s.flattened, theme: theme, start: start, lowerThird: lt), defaultTheme: theme)
            let until = snap.movingUntil?.timeIntervalSince(start) ?? -1
            note("ltBuild.\(name).movingUntil", until)
            let words = s.flattened.plainText.split(whereSeparator: \.isWhitespace).count
            let needed = lt.textDelay + (lt.textBuild?.buildLength(units: words) ?? 0)
            note("ltBuild.\(name).buildNeeds", needed)
            check("ltBuild.\(name).drawsUntilBuilt", until >= needed)
        }
        await lowerThirdOnOutput(check, design: lt, note: note)
    }

    /// Both slides live on a screen whose look is the lower third, through the output compositor the stream takes its
    /// frames from: once with the app free, and once with the main thread busy for a second just after the slide goes
    /// live (as with every screen drawing a long verse at once), which is when the stream froze after two words.
    /// Each output's frame a few seconds later must match the finished lower third.
    @MainActor static func lowerThirdOnOutput(_ check: (String, Bool) -> Void, design lt: LowerThird, note: (String, Any) -> Void) async {
        let store = Store.shared, live = Live.shared
        let wasShow = store.show
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cs-ltbuild")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        note("ltBuild.frames", dir.path)
        let screen = ScreenConfig(name: "Lower third build test", enabled: false)
        var look = Look(name: "Lower third build test")
        var sl = ScreenLook(); sl.lowerThirdID = lt.id; look.screens[screen.id] = sl
        store.editShow { s in s.screens.append(screen); s.lowerThirds.append(lt); s.looks.append(look); s.lookID = look.id }
        let ci = CIContext()
        func image(_ c: FrameCompositor, _ name: String) -> CGImage? {
            let img = c.frameImage()
            guard let cg = ci.createCGImage(img, from: CGRect(x: 0, y: 0, width: 960, height: 540)) else { return nil }
            try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            return cg
        }
        /// The share of lit pixels (the words and the accent stripe) in the bottom third, where the bar sits.
        func ink(_ cg: CGImage?) -> Double {
            guard let cg, let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let p = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return -1 }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            var lit = 0, n = 0
            for y in stride(from: cg.height * 2 / 3, to: cg.height, by: 1) {
                for x in stride(from: 0, to: cg.width, by: 1) {
                    let o = y * cg.width * 4 + x * 4
                    if Int(p[o]) + Int(p[o + 1]) + Int(p[o + 2]) > 300 { lit += 1 }
                    n += 1
                }
            }
            return Double(lit) / Double(max(1, n))
        }
        for (name, slide) in [("verse", longScriptureSlide), ("lyric", shortLyricSlide)] {
            var p = Presentation(name: "Lower third build \(name)", kind: name == "verse" ? .scripture : .song,
                                 groups: [SlideGroup(name: "A", color: .white, slides: [slide])])
            p.themeID = nil
            store.update(p)
            for busy in [false, true] {
                let tag = "\(name)\(busy ? ".busy" : "")"
                live.perform(.clearAll)
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                let c = FrameCompositor(screenID: screen.id, width: 960, height: 540, frameRate: 30, keying: false)
                c.start()
                try? await Task.sleep(nanoseconds: 300_000_000)
                live.perform(.triggerSlide(presentation: p.id, index: 0))
                try? await Task.sleep(nanoseconds: 300_000_000)
                if busy { Thread.sleep(forTimeInterval: 1.2) }
                try? await Task.sleep(nanoseconds: 100_000_000)
                let early = ink(image(c, "\(tag)_early"))
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                let late = ink(image(c, "\(tag)_late"))
                // The finished lower third, drawn still.
                c.stop()
                live.perform(.clearAll)
                let ref = FrameCompositor(screenID: screen.id, width: 960, height: 540, frameRate: 30, keying: false)
                live.perform(.triggerSlide(presentation: p.id, index: 0))
                live.slideShownAt = Date().addingTimeInterval(-60)
                ref.refreshOverlay()
                let done = ink(image(ref, "\(tag)_finished"))
                note("ltBuild.\(tag).ink", [early, late, done])
                check("ltBuild.\(tag).buildsCompletely", done > 0.001 && abs(late - done) < done * 0.03)
            }
            live.perform(.clearAll)
            store.delete(p.id)
        }
        store.editShow { $0 = wasShow }
    }
}
#endif
