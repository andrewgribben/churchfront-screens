// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit

/// On air follows the switch macro: a camera is on air when the input its switch macro plays shows, whatever input it
/// is linked to; with no switch macro its linked input is used. Two cameras on the same source: the one switched to
/// last. A linked input the macro doesn't play is reported (get_cameras) and warned about in setup. Part of the
/// CAMERAS suite and, through Show > Cameras, of BUGFIX. Nothing is drawn or sent.
extension BugfixSelfTest {
    @MainActor static func cameraOnAirRules(_ check: (String, Bool) -> Void) {
        let store = Store.shared
        let wasShow = store.show
        defer { store.editShow { $0 = wasShow } }
        let one = "camera:test:onair-rules-one", two = "camera:test:onair-rules-two", three = "camera:test:onair-rules-three"
        func ref(_ p: String) -> MediaRef { MediaRef(path: p, kind: .camera, loop: true, muted: true) }
        // The owner's setup: each camera's switch macro plays the input linked to the other camera.
        let m1 = Macro(name: "Camera 1", actions: [.playVideoInput(ref(two))])
        let m2 = Macro(name: "Camera 2", actions: [.wait(0.1), .playVideoInput(ref(one))])
        var c1 = Camera(name: "Camera 1", host: "127.0.0.1", port: 8080, inputID: one); c1.switchMacroID = m1.id
        var c2 = Camera(name: "Camera 2", host: "127.0.0.1", port: 8081, inputID: two); c2.switchMacroID = m2.id
        let c3 = Camera(name: "Camera 3", host: "127.0.0.1", port: 8082, inputID: three)
        store.editShow { s in s.cameraSettings.enabled = true; s.macros = [m1, m2]; s.cameras = [c1, c2, c3] }
        let show = store.show

        check("onAir.rules.macroInput", CameraOnAir.airInput(c1, in: show) == two && CameraOnAir.airInput(c2, in: show) == one)
        check("onAir.rules.fallbackLink", CameraOnAir.airInput(c3, in: show) == three)
        check("onAir.rules.crossed", CameraOnAir.state(c1, showing: [two]) == .onAir && CameraOnAir.state(c2, showing: [two]) == .free
              && CameraOnAir.state(c2, showing: [one]) == .onAir && CameraOnAir.state(c1, showing: [one]) == .free)
        check("onAir.rules.fallbackState", CameraOnAir.state(c3, showing: [three]) == .onAir && CameraOnAir.state(c3, showing: [one]) == .free)
        // A dissolve shows both: both are on air until it ends.
        check("onAir.rules.dissolveBoth", CameraOnAir.state(c1, showing: [one, two]) == .onAir && CameraOnAir.state(c2, showing: [one, two]) == .onAir)
        check("onAir.rules.noInput", CameraOnAir.state(Camera(name: "Bare"), showing: [one]) == .noInput)

        // The macro's last live source counts, through a macro it runs; a file played isn't a camera's picture.
        let inner = Macro(name: "Inner", actions: [.playVideoInput(ref(three))])
        let outer = Macro(name: "Outer", actions: [.playVideoInput(ref(one)), .macro(inner.id),
                                                   .playMedia(MediaRef(path: "/tmp/clip.mov", kind: .video))])
        let loop = Macro(name: "Loop", actions: [.playVideoInput(ref(two))])
        let looped = Macro(id: loop.id, name: "Loop", actions: [.playVideoInput(ref(two)), .macro(loop.id)])
        store.editShow { s in s.macros += [inner, outer, looped] }
        check("onAir.rules.nestedLast", CameraOnAir.input(ofMacro: outer.id, in: store.show) == three)
        check("onAir.rules.selfLoopEnds", CameraOnAir.input(ofMacro: loop.id, in: store.show) == two)
        // A background NDI or window source on the media layer is never the camera: the video input layer's wins,
        // wherever it comes in the macro; with none there, a live source on the media layer counts.
        let backdrop = MediaRef(path: "ndi:test:onair-rules-backdrop", kind: .ndi)
        let withBackdrop = Macro(name: "Camera with backdrop", actions: [.playVideoInput(ref(one)), .playMedia(backdrop)])
        let backdropInner = Macro(name: "Backdrop", actions: [.playMedia(MediaRef(path: "window:test|App|Slides", kind: .window))])
        let nestedBackdrop = Macro(name: "Camera, then backdrop macro", actions: [.playVideoInput(ref(two)), .macro(backdropInner.id)])
        let mediaOnly = Macro(name: "Camera on the media layer", actions: [.playMedia(ref(three))])
        store.editShow { s in s.macros += [withBackdrop, backdropInner, nestedBackdrop, mediaOnly] }
        check("onAir.rules.videoInputBeatsMediaLayer", CameraOnAir.input(ofMacro: withBackdrop.id, in: store.show) == one
              && CameraOnAir.input(ofMacro: nestedBackdrop.id, in: store.show) == two)
        check("onAir.rules.mediaLayerWhenNoVideoInput", CameraOnAir.input(ofMacro: mediaOnly.id, in: store.show) == three)

        // A fade's end always tells the views, even when a read in between has already dropped the fade.
        let changesBefore = CameraOnAir.Changes.shared.count
        CameraOnAir.fadeEnded(now: Date())
        check("onAir.rules.fadeEndAlwaysRedraws", CameraOnAir.Changes.shared.count == changesBefore + 1)

        let noPicture = Macro(name: "Lights", actions: [.wait(1)])
        var c4 = Camera(name: "Camera 4", inputID: three); c4.switchMacroID = noPicture.id
        store.editShow { s in s.macros.append(noPicture); s.cameras.append(c4) }
        check("onAir.rules.macroWithoutInputFallsBack", CameraOnAir.airInput(c4, in: store.show) == three)

        // Setup and get_cameras say when the link and the macro disagree; not when they agree or there's no macro.
        check("onAir.rules.disagrees", CameraOnAir.macroDisagrees(c1, in: store.show) == two && CameraOnAir.macroDisagrees(c3, in: store.show) == nil
              && CameraOnAir.macroDisagrees(c4, in: store.show) == nil)
        let warn = CameraSetupInspector.inputWarning(c1, in: store.show) ?? ""
        check("onAir.rules.setupWarning", warn.contains("\u{201C}Camera 1\u{201D} plays") && warn.contains("on air")
              && CameraSetupInspector.inputWarning(c3, in: store.show) == nil)
        let report = CameraTools.report()["cameras"] as? [[String: Any]] ?? []
        let r1 = report.first { $0["name"] as? String == "Camera 1" }, r3 = report.first { $0["name"] as? String == "Camera 3" }
        check("onAir.rules.getCamerasSaysMacroInput", (r1?["switch_macro_input"] as? [String: Any])?["path"] as? String == two
              && r1?["input_note"] != nil && r3?["switch_macro_input"] == nil)

        // Two cameras whose macros play the same source: the one switched to last is on air, the other free.
        var c5 = Camera(name: "Camera 5", inputID: "camera:test:onair-rules-five"); c5.switchMacroID = m1.id
        store.editShow { s in s.cameras = [c1, c5] }
        CameraOnAir.macroRan(m1.id)
        let firstHas = CameraOnAir.lastSwitched == c1.id
        check("onAir.rules.sameSourceLastSwitched", firstHas && CameraOnAir.state(c1, showing: [two]) == .onAir
              && CameraOnAir.state(c5, showing: [two]) == .free)
        let before = CameraOnAir.Changes.shared.count
        CameraOnAir.macroRan(m2.id)
        check("onAir.rules.macroRanRedraws", CameraOnAir.Changes.shared.count == before)
    }
}
#endif
