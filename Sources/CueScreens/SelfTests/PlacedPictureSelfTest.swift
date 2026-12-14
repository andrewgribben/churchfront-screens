// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit

/// Pictures placed on a slide: whole in their box unless set to fill, and still shown on a screen whose look
/// restyles the words (a theme) or draws them as a lower third.
extension BugfixSelfTest {
    @MainActor static func placedPictures(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        let originalShow = store.show
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("placed-pictures-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            live.perform(.clearAll)
            store.editShow { $0 = originalShow }
            try? FileManager.default.removeItem(at: dir)
        }

        // A wide, solid picture: in a tall box, fit leaves clear bars above and below it; fill covers the box.
        let png = dir.appendingPathComponent("Wide Picture.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill(); NSRect(x: 0, y: 0, width: 300, height: 100).fill()
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: png)
        let picture = MediaRef.from(url: png)!

        // Every way a picture gets onto a slide starts it as fit; the slide's own background stays fill.
        let placed = PlacedMedia.element(for: picture)
        check("placedPicture.editorFits", placed.media?.adjust?.scaling == .fit)
        let video = PlacedMedia.element(for: MediaRef(path: "/tmp/Clip.mov", kind: .video))
        check("placedPicture.videoUnchanged", video.media?.adjust == nil)
        let deck = ImageImport.deck("Pictures", [png])
        check("placedPicture.importFits", deck.groups.first?.slides.first?.elements.first?.media?.adjust?.scaling == .fit)
        check("placedPicture.backgroundFills", (picture.adjust?.scaling ?? .fill) == .fill)

        // Fit draws the whole picture, letterboxed: the top of a tall box is clear. Fill covers it.
        func cornerAlpha(_ m: MediaRef) -> CGFloat? {
            guard let img = MediaFilter.image(m, size: CGSize(width: 866, height: 1000)),
                  let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            return NSBitmapImageRep(cgImage: cg).colorAt(x: cg.width / 2, y: 2)?.alphaComponent
        }
        var filled = placed.media!; filled.adjust = nil
        check("placedPicture.fitLetterboxes", (cornerAlpha(placed.media!) ?? 1) < 0.05)
        check("placedPicture.fillCovers", (cornerAlpha(filled) ?? 0) > 0.95)

        // The connector: place_media fits unless told to fill; set_object fits a new picture element, keeps an
        // existing one as it is, and keeps an adjust given with it.
        var p = Presentation(name: "Placed pictures test", kind: .message,
                             groups: [SlideGroup(name: "A", color: .white, slides: [Slide(elements: [SlideElement(text: "")])])])
        store.update(p)
        _ = try? TransitionTools.place(["presentation": p.id.uuidString, "slide": 1, "media": png.path])
        _ = try? TransitionTools.place(["presentation": p.id.uuidString, "slide": 1, "media": png.path, "scaling": "fill"])
        let afterPlace = store.presentation(p.id)?.groups.first?.slides.first?.elements.filter { $0.kind == .media } ?? []
        check("placedPicture.placeMediaFits", afterPlace.first?.media?.adjust?.scaling == .fit)
        check("placedPicture.placeMediaFill", afterPlace.count == 2 && (afterPlace[1].media?.adjust?.scaling ?? .fill) == .fill)

        p = store.presentation(p.id) ?? p
        var slideJSON = (try? ObjectTools.dict(p.groups[0].slides[0])) as? [String: Any] ?? [:]
        var elements = slideJSON["elements"] as? [[String: Any]] ?? []
        elements[1]["media"] = ["path": png.path, "kind": "image"]          // an existing element, written back without adjust
        elements.append(["kind": "media", "box": ["x": 527, "y": 40, "w": 866, "h": 1000], "media": ["path": png.path, "kind": "image"]])
        elements.append(["kind": "media", "box": ["x": 0, "y": 0, "w": 100, "h": 100],
                         "media": ["path": png.path, "kind": "image", "adjust": ["scaling": "fill"]]])
        slideJSON["elements"] = elements
        var groupJSON = (try? ObjectTools.dict(p.groups[0])) as? [String: Any] ?? [:]
        groupJSON["slides"] = [slideJSON]
        let setResult = try? ObjectTools.set("presentation", p.id.uuidString, ["groups": [groupJSON]], replace: false)
        let afterSet = store.presentation(p.id)?.groups.first?.slides.first?.elements.filter { $0.kind == .media } ?? []
        check("placedPicture.setObjectSaved", setResult != nil && afterSet.count == 4)
        check("placedPicture.setObjectKeepsExisting", afterSet.count == 4 && afterSet[0].media?.adjust == nil)
        check("placedPicture.setObjectNewFits", afterSet.count == 4 && afterSet[2].media?.adjust?.scaling == .fit)
        check("placedPicture.setObjectGivenFill", afterSet.count == 4 && afterSet[3].media?.adjust?.scaling == .fill)
        _ = try? TransitionTools.adjust(["presentation": p.id.uuidString, "slide": 1, "placed": 1, "scaling": "fit"])
        check("placedPicture.adjustMediaFits", store.presentation(p.id)?.groups.first?.slides.first?.elements.first { $0.kind == .media }?.media?.adjust?.scaling == .fit)
        store.delete(p.id)
    }

    /// A slide that is only a picture plays on the media layer, so a themed or lower-third look doesn't go blank.
    @MainActor static func pictureSlides(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        let originalShow = store.show
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("picture-slides-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            live.perform(.clearAll)
            store.editShow { $0 = originalShow }
            try? FileManager.default.removeItem(at: dir)
        }
        let png = dir.appendingPathComponent("Wide Picture.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 300, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill(); NSRect(x: 0, y: 0, width: 300, height: 100).fill()
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: png)
        let picture = MediaRef.from(url: png)!
        let placed = PlacedMedia.element(for: picture)
        var filled = picture; filled.adjust = nil
        // The media layer's picture on a screen, when its live look includes that layer.
        func shownMedia(_ screen: UUID) -> MediaRef? { store.liveLook(for: screen).layers.contains(.media) ? live.media : nil }


        // A slide that is only a picture (an empty text box beside it) is media: it plays on the media layer,
        // whole and fitted, on every screen whose look includes that layer, and leaves the slide layer and the
        // lower third empty. Slides with words are unchanged. The next slide takes the picture off.
        var pictureSlide = Slide(elements: [SlideElement(text: ""), SlideElement(kind: .media, box: Box(x: 527, y: 40, w: 866, h: 1000), media: filled)])
        pictureSlide.label = "Picture"
        var both = Slide.text("Words and a picture")
        both.elements.append(SlideElement(kind: .media, box: Box(x: 0, y: 0, w: 400, h: 300), media: placed.media))
        var twoPictures = Slide(elements: [SlideElement(kind: .media, box: .safe, media: filled), SlideElement(kind: .media, box: .safe, media: filled)])
        twoPictures.label = "Two"
        var withShape = pictureSlide; withShape.elements.append(SlideElement(kind: .shape, box: .safe))
        check("pictureSlide.detected", pictureSlide.pictureMedia?.path == png.path && pictureSlide.pictureMedia?.adjust?.scaling == .fit)
        check("pictureSlide.notWithWords", both.pictureMedia == nil)
        check("pictureSlide.notTwoPictures", twoPictures.pictureMedia == nil && withShape.pictureMedia == nil)
        check("pictureSlide.notVideo", Slide(elements: [SlideElement(kind: .media, box: .safe, media: MediaRef(path: "/tmp/a.mov", kind: .video))]).pictureMedia == nil)

        let projector = ScreenConfig(name: "Test projector", enabled: false)
        let stream = ScreenConfig(name: "Test stream", enabled: false)
        let keyed = ScreenConfig(name: "Test stream with media", enabled: false)
        let theme = Theme(name: "Test look theme")
        let lt = LowerThird.starters[0]
        let background = MediaRef(path: "#112233", kind: .color)
        store.editShow { s in
            s.screens += [projector, stream, keyed]
            s.themes.append(theme)
            s.lowerThirds.append(lt)
            var look = Look(name: "Picture test")
            var pl = ScreenLook(); pl.themeID = theme.id; look.screens[projector.id] = pl
            var sl = ScreenLook(); sl.layers = [.slide]; sl.themeID = theme.id; sl.lowerThirdID = lt.id; look.screens[stream.id] = sl
            var kl = ScreenLook(); kl.layers = [.media, .slide]; kl.lowerThirdID = lt.id; look.screens[keyed.id] = kl
            s.looks.append(look); s.lookID = look.id
        }
        var withMedia = Slide.text("Words over a background"); withMedia.media = background
        let shows = Presentation(name: "Picture slides test", kind: .message,
                                 groups: [SlideGroup(name: "A", color: .white, slides: [pictureSlide, both, pictureSlide, withMedia, pictureSlide])])
        store.update(shows)

        live.perform(.clearAll)
        live.perform(.triggerSlide(presentation: shows.id, index: 0))
        check("pictureSlide.playsAsMedia", live.media?.path == png.path && live.media?.adjust?.scaling == .fit)
        check("pictureSlide.projectorMediaLayer", shownMedia(projector.id)?.path == png.path)
        check("pictureSlide.projectorNoSlideLayer", ShownSlide.live(look: store.liveLook(for: projector.id)) == nil)
        check("pictureSlide.keyedMediaLayer", shownMedia(keyed.id)?.path == png.path
              && ShownSlide.live(look: store.liveLook(for: keyed.id)) == nil)
        check("pictureSlide.noMediaLayerNoPicture", shownMedia(stream.id) == nil
              && ShownSlide.live(look: store.liveLook(for: stream.id)) == nil
              && OverlaySnapshot.take(screenID: stream.id).slide == nil)

        live.perform(.triggerSlide(presentation: shows.id, index: 1))
        check("pictureSlide.wordsTakeItOff", live.media == nil)
        check("pictureSlide.wordsStayLowerThird", ShownSlide.live(look: store.liveLook(for: stream.id))?.lowerThird?.id == lt.id)
        let wordsOnProjector = ShownSlide.live(look: store.liveLook(for: projector.id))
        check("pictureSlide.wordsUnchangedOnProjector", wordsOnProjector?.slide.plainText == "Words and a picture"
              && wordsOnProjector?.slide.elements.count == 1)

        live.perform(.triggerSlide(presentation: shows.id, index: 2))
        live.perform(.clear(.media))
        check("pictureSlide.clearMediaTakesItOff", live.media == nil)
        live.perform(.triggerSlide(presentation: shows.id, index: 2))
        live.perform(.triggerSlide(presentation: shows.id, index: 3))
        check("pictureSlide.nextSlideMediaReplacesIt", live.media?.path == background.path)
        live.perform(.triggerSlide(presentation: shows.id, index: 4))
        check("pictureSlide.replacesSlideMedia", live.media?.path == png.path)

        store.delete(shows.id)
    }
}
#endif
