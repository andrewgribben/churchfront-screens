// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

/// The media bin's Show filter, part of the bugfix suite: Video keeps live inputs, and Cameras and inputs
/// is never filtered.
extension BugfixSelfTest {
    static func mediaFilter(_ check: (String, Bool) -> Void) {
        let cam = MediaRef(path: "camera:test:bin", kind: .camera, loop: true, muted: true)
        let ndi = MediaRef(path: "ndi:TEST (Cam)", kind: .ndi, loop: true, muted: true)
        let vid = MediaRef(path: "/tmp/clip.mov", kind: .video)
        let pic = MediaRef(path: "/tmp/still.png", kind: .image)
        let video = MediaPane.shown([cam, ndi, vid, pic], kind: .video, source: .bin)
        check("mediaFilter.videoKeepsInputs", video.map(\.path) == [cam.path, ndi.path, vid.path])
        check("mediaFilter.inputsUnfiltered", MediaPane.shown([cam, ndi], kind: .image, source: .inputs).count == 2
              && MediaPane.shown([cam, ndi], kind: .video, source: .inputs).count == 2)
        check("mediaFilter.imageOnlyPictures", MediaPane.shown([cam, vid, pic], kind: .image, source: .bin).map(\.path) == [pic.path])
        check("mediaFilter.allKeepsEverything", MediaPane.shown([cam, vid, pic], kind: .all, source: .bin).count == 3)
    }
}
#endif
