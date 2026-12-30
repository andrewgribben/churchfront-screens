// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import WebKit
import AppKit
import CoreImage
import CoreVideo
import AVFoundation
import Network
import SwiftUI

/// Regression checks: CUESCREENS_BUGFIXTEST=<report.json> (or 1, which
/// writes bugfix-report.json in the library) on a throwaway library (CUESCREENS_LIBRARY). Writes every
/// check as true or false plus "failed" (the names of the false ones), then quits.
@MainActor
enum BugfixSelfTest {
    static func runIfAsked() {
        guard let arg = ProcessInfo.processInfo.environment["CUESCREENS_BUGFIXTEST"] else { return }
        let out = arg == "1" ? Store.shared.root.appendingPathComponent("bugfix-report.json").path : arg
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            var r: [String: Any] = [:]
            func check(_ name: String, _ ok: Bool) { r[name] = ok }
            await cuesFollowEdits(check)
            await playlistReorder(check)
            await clearStopsRuns(check)
            httpQuery(check)
            clearMediaKeepsAudio(check)
            lenientDecoding(check)
            websiteAddress(check)
            connectorManifest(check)
            await webBoxRenders(check)
            sameNamedStageScreens(check)
            bundledFonts(check)
            replaceByName(check)
            storeFailures(check)
            await usageTest1018(check)
            slideMoves(check)
            check("timerFormat.huge", !Live.format(seconds: 1e20).isEmpty && !Live.format(seconds: -1e20).isEmpty)
            check("timerFormat.notANumber", Live.format(seconds: .nan) == "0:00" && Live.format(seconds: .infinity) == "0:00")
            check("timerFormat.usual", Live.format(seconds: 3725) == "1:02:05" && Live.format(seconds: -65) == "-1:05")
            namedFiles(check)
            backupsAndMedia(check)
            libraryLocation(check)
            songsWordsOnly(check)
            canvasHold(check)
            canvasMediaAdjust(check)
            await canvasVideoAdjust(check)
            await listenersRetry(check)
            await testCopyPorts(check)
            vocalFollower(check)
            renameInPlace(check)
            await softLoops(check)
            playheads(check)
            await stillFrames(check)
            portraitStage(check)
            multiviewScreenTiles(check)
            editModeChanges(check)
            await securityGuards(check)
            await compatibility(check)
            await presentationStream(check)
            cameraFormats(check)
            await sharedCameras(check)
            await stageCameraTiles(check)
            audioChannels(check)
            recordingsFolder(check)
            mediaBinInputs(check)
            await videoInputLayer(check)
            await transparentMediaOverInput(check)
            await songSearch(check)
            await meTube(check)
            await camerasEngine(check)
            await mediaProps(check)
            await cameraProps(check)
            await cameraSetup(check)
            await camerasTab(check)
            await cameraPresets(check)
            await cameraCues(check)
            await showCameras(check)
            await cameraPractice(check)
            await cameraTracking(check)
            showModeOverlays(check)
            await operatorPanelAndDesign(check)
            visualSystem(check)
            await settingsHomesAndRemotes(check)
            await oneTransitionsControl(check)
            await streamPanel(check)
            await redesignAuditFixes(check)
            await designSidebarFolds(check)
            await layoutGrammar(check)
            await sharedRightColumn(check)
            await editTabsRework(check)
            await messageStyles(check)
            await stagePhrasesAndTimerPlaces(check)
            await brand(check)
            itemEditSwitchesMode(check)
            await slideEditing(check)
            await connectorAudit(check)
            // A self-test run stays out of the Dock and Command-Tab and never activates over the operator's work.
            check("selftest.hidden.accessory", NSApp.activationPolicy() == .accessory && !NSApp.isActive)
            await recordingControls(check)
            await mediaSlides(check)
            await lowerThirdLongBuild(check)
            lowerThirdEveryLine(check)
            await placedPictures(check)
            await sectionHotkeys(check)
            await macroOrderAndKeys(check)
            await macroDrawerDrop(check)
            await askClaude(check)
            await textAsk(check)
            quickWins(check)
            await bibleVersions(check)
            await removedLiveItem(check)
            await liveLayersReported(check)
            cameraPictureParts(check)
            tabsKeptBetweenLaunches(check)
            r["failed"] = r.filter { ($0.value as? Bool) == false }.map(\.key).sorted()
            Store.shared.saveNow()
            if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) {
                try? d.write(to: URL(fileURLWithPath: out))
            }
            NSApp.terminate(nil)
        }
    }

    private static func slide(_ s: String) -> Slide { .text(s) }

    /// get_now reports every layer that is live: an announcement slide on the announcements layer over media is
    /// named with its presentation (the playlist's own copy, by id), slide and item; each screen lists the layers
    /// showing on it; the open slide says it is on air; and edit_playlist won't remove the item on that layer.
    @MainActor private static func liveLayersReported(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared, ui = UIState.shared
        let before = store.show
        let beforeOpen = (ui.presentationID, ui.selectedSlideID)
        live.perform(.clearAll, source: "test")
        let welcome = SlideGroup(name: "Welcome", color: .white, slides: [slide("Good morning")])
        let online = Slide.text("Join us online")
        let shared = Presentation(name: "Layers Notices", kind: .announcement, groups: [welcome])
        var copy = Presentation(name: "Layers Notices", kind: .announcement,
                                groups: [welcome, SlideGroup(name: "Online", color: .white, slides: [online])])
        copy.groups[0].id = UUID(); copy.groups[0].slides[0].id = UUID()
        store.update(shared); store.update(copy)
        let pl = Playlist(name: "Layers Carols", items: [PlaylistItem(kind: .header("Before")), PlaylistItem(kind: .presentation(copy.id))])
        let stream = ScreenConfig(name: "Layers Stream", enabled: true)
        let projector = ScreenConfig(name: "Layers Projector", enabled: true)
        store.editShow { s in
            s.playlists.append(pl)
            s.screens += [stream, projector]
            if let li = s.looks.firstIndex(where: { $0.id == s.lookID }) {
                s.looks[li].screens[stream.id] = ScreenLook(layers: [.media, .slide, .announcements, .props, .messages])
                s.looks[li].screens[projector.id] = ScreenLook(layers: [.media, .slide])
            }
        }
        live.media = MediaRef(path: "#203040", kind: .color)
        live.perform(.triggerPlaylistItem(playlist: pl.id, item: 1, slide: 1), source: "test")
        check("248.setup", live.announcement?.presentationID == copy.id && live.slide == nil)

        let state = AssistantTools.liveState()
        let a = state["announcement"] as? [String: Any]
        check("248.announcementNamed", a?["presentation"] as? String == copy.name && a?["presentation_id"] as? String == copy.id.uuidString
              && a?["n"] as? Int == 2 && a?["group"] as? String == "Online" && a?["playlist"] as? String == pl.name && a?["item"] as? Int == 2)
        let on = state["on_screens"] as? [String: [String]]
        check("248.streamLayers", on?[stream.name] == ["media", "announcements"])
        check("248.projectorLayers", on?[projector.name] == ["media"])

        // Props and a message on the stream's look too.
        let propID = UUID()
        live.props = [propID]
        live.message = Live.LiveMessage(id: UUID(), text: "Car park full")
        check("248.overlays", (AssistantTools.liveState()["on_screens"] as? [String: [String]])?[stream.name]
              == ["media", "announcements", "props", "messages"])
        live.props = []; live.message = nil

        // The slide open in Edit says it is on air on the announcements layer; the same words in the other copy don't.
        ui.presentationID = copy.id; ui.selectedSlideID = online.id
        let sel = ConnectorTools.now()["selected_slide"] as? [String: Any]
        check("248.selectedOnAir", sel?["on_air"] as? [String] == ["announcements"])
        ui.presentationID = shared.id; ui.selectedSlideID = welcome.slides[0].id
        check("248.otherCopyNotOnAir", (ConnectorTools.now()["selected_slide"] as? [String: Any])?["on_air"] == nil)

        // edit_playlist refuses to remove the item live on the announcements layer.
        let removed = await AssistantTools.run("edit_playlist", ["playlist": pl.name, "remove": "2"], confirm: { _ in false })
        check("248.removeRefused", removed.isError && store.playlist(pl.id)?.items.count == 2)

        live.perform(.clearAll, source: "test")
        live.perform(.clear(.announcements), source: "test")
        check("248.clearedGone", AssistantTools.liveState()["announcement"] == nil)
        ui.presentationID = beforeOpen.0; ui.selectedSlideID = beforeOpen.1
        store.editShow { $0 = before }
        store.delete(shared.id); store.delete(copy.id)
    }

    private static func portraitStage(_ check: (String, Bool) -> Void) {
        let store = Store.shared, live = Live.shared
        let originalShow = store.show, originalMedia = live.media
        defer {
            live.media = originalMedia
            store.editShow { $0 = originalShow }
        }

        let projector = ScreenConfig(name: "Test projector", enabled: false)
        let stream = ScreenConfig(name: "Test stream", enabled: false)
        let background = RGBA(r: 0, g: 0, b: 1)
        var layout = StageLayout(name: "Test multiview", background: background)
        let cameraIDs = ["test:portrait-top", "test:portrait-second"]
        let cameras = cameraIDs.map(CameraCaptures.capture)
        for (camera, color) in zip(cameras, [CIColor(red: 1, green: 0, blue: 0), CIColor(red: 1, green: 1, blue: 1)]) {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 64, 36, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
            if let buffer {
                FrameCompositor.context.render(CIImage(color: color), to: buffer,
                                               bounds: CGRect(x: 0, y: 0, width: 64, height: 36),
                                               colorSpace: FrameCompositor.sRGB)
            }
            camera.retain()
            camera.setTestFrame(buffer)
        }
        defer { for camera in cameras { camera.setTestFrame(nil); camera.release() } }
        for (index, screen) in [nil, nil, projector.id, stream.id].enumerated() {
            var item = StageItem(kind: screen == nil ? .camera : .screen,
                                 box: Box(x: 736, y: 12 + Double(index) * 268, w: 448, h: 252),
                                 size: 52)
            item.screenID = screen
            if screen == nil { item.cameraID = cameraIDs[index] }
            layout.items.append(item)
        }
        var label = StageItem(kind: .clock, box: Box(x: 1216, y: 638, w: 340, h: 72), size: 48)
        label.clockFormat = "'Projector'"
        layout.items.append(label)
        label.id = UUID()
        label.box.y = 906
        label.clockFormat = "'Stream'"
        layout.items.append(label)
        let legacy = layout
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let decodedLegacy = (try? encoder.encode(legacy)).flatMap { try? decoder.decode(StageLayout.self, from: $0) }
        check("portraitStage.legacyLayout", decodedLegacy == legacy && decodedLegacy?.size == CGSize(width: 1920, height: 1080))

        var stage = ScreenConfig(name: "Test multiview", role: .stage, output: .ndi(name: "Test multiview", alpha: false),
                                 width: 1080, height: 1920, stageLayoutID: layout.id, enabled: false, lightsShare: "off")
        let decodedScreen = (try? encoder.encode(stage)).flatMap { try? decoder.decode(ScreenConfig.self, from: $0) }
        check("portraitStage.legacyNDIFallback", decodedScreen?.ndiOrientation == .landscape
              && decodedScreen?.previewSize == CGSize(width: 1920, height: 1080))

        layout.convert(to: .portrait)
        let roundTrip = (try? encoder.encode(layout)).flatMap { try? decoder.decode(StageLayout.self, from: $0) }
        check("portraitStage.portraitLayoutPersists", roundTrip == layout && layout.size == CGSize(width: 1080, height: 1920))
        let boxes = layout.items.prefix(4).map { $0.box.rect }
        check("portraitStage.stackedTiles",
              layout.items.map(\.id) == legacy.items.map(\.id) && layout.items.map(\.screenID) == legacy.items.map(\.screenID)
              && layout.items.compactMap(\.cameraID) == cameraIDs
              && boxes.allSatisfy { abs($0.midX - 540) < 0.001 && abs($0.width / $0.height - 16.0 / 9) < 0.001 }
              && zip(boxes, boxes.dropFirst()).allSatisfy { $0.maxY < $1.minY }
              && layout.items.allSatisfy { CGRect(origin: .zero, size: layout.size).contains($0.box.rect) })
        check("portraitStage.usesPortraitHeight", boxes.first!.minY < 200 && boxes.last!.maxY > 1720)
        var repaired = originalShow
        repaired.stageLayouts = [layout]
        Defaults.repair(&repaired)
        check("portraitStage.survivesLibraryRepair", repaired.stageLayouts == [layout])

        let landscapeOutput = NDIOutputs.compositor(screenID: stage.id, format: stage.ndiOrientation, alpha: false)
        stage.stageNDIOrientation = .portrait
        let portraitScreen = (try? encoder.encode(stage)).flatMap { try? decoder.decode(ScreenConfig.self, from: $0) }
        let portraitOutput = NDIOutputs.compositor(screenID: stage.id, format: stage.ndiOrientation, alpha: false)
        var audience = projector
        audience.stageNDIOrientation = .portrait
        check("portraitStage.outputFormats", portraitScreen == stage && stage.previewAspect == 9.0 / 16
              && stage.ndiOrientation == .portrait && audience.ndiOrientation == .landscape
              && landscapeOutput.frameRate == 30 && portraitOutput.frameRate == 30)
        let sink = NDISink(handle: nil, format: .landscape)
        let landscapeKeepsStillAlive = sink.repeatStillEvery == 1
        sink.setFormat(.portrait)
        check("portraitStage.sendsStillFramesAtFullRate", landscapeKeepsStillAlive && sink.repeatStillEvery == nil)
        store.editShow {
            $0.screens = [stage, projector, stream]
            $0.stageLayouts = [layout]
        }
        live.media = MediaRef(path: "#00ff00", kind: .color)

        // Read the same BGRA buffer that NDI would get, with neither a sender nor a running timer.
        typealias Pixel = SIMD3<UInt8>
        func pixel(_ frame: CVPixelBuffer, _ x: Int, _ y: Int) -> Pixel? {
            guard CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(frame) else { return nil }
            let p = base.advanced(by: y * CVPixelBufferGetBytesPerRow(frame) + x * 4).assumingMemoryBound(to: UInt8.self)
            return Pixel(p[2], p[1], p[0])
        }
        portraitOutput.refreshOverlay()
        if let frame = portraitOutput.renderFrame() {
            check("portraitStage.portraitBuffer", CVPixelBufferGetWidth(frame) == 1080 && CVPixelBufferGetHeight(frame) == 1920)
            let samples = boxes.map { pixel(frame, Int($0.minX + 15), Int($0.minY + 15)) }
            check("portraitStage.cameraTilesRender", Array(samples.prefix(2)) == [Pixel(255, 0, 0), Pixel(255, 255, 255)])
            check("portraitStage.uprightContent",
                  Array(samples.suffix(2)) == [Pixel(0, 255, 0), Pixel(0, 255, 0)]
                  && pixel(frame, 0, 0) == Pixel(0, 0, 255) && pixel(frame, 1079, 1919) == Pixel(0, 0, 255))
        } else {
            check("portraitStage.portraitBuffer", false)
            check("portraitStage.cameraTilesRender", false)
            check("portraitStage.uprightContent", false)
        }
        landscapeOutput.refreshOverlay()
        if let frame = landscapeOutput.renderFrame() {
            check("portraitStage.portraitDesignFitsLandscape", pixel(frame, 0, 540) == Pixel(0, 0, 0)
                  && pixel(frame, 960, 0) == Pixel(0, 0, 255))
        } else {
            check("portraitStage.portraitDesignFitsLandscape", false)
        }
        store.editShow { $0.stageLayouts = [legacy] }
        landscapeOutput.refreshOverlay()
        if let frame = landscapeOutput.renderFrame() {
            check("portraitStage.landscapeBuffer", CVPixelBufferGetWidth(frame) == 1920 && CVPixelBufferGetHeight(frame) == 1080
                  && pixel(frame, 751, 27) == Pixel(255, 0, 0) && pixel(frame, 0, 0) == Pixel(0, 0, 255))
        } else {
            check("portraitStage.landscapeBuffer", false)
        }
        portraitOutput.refreshOverlay()
        if let frame = portraitOutput.renderFrame() {
            check("portraitStage.mismatchedCanvasFits", pixel(frame, 0, 0) == Pixel(0, 0, 0)
                  && pixel(frame, 0, 959) == Pixel(0, 0, 255))
        } else {
            check("portraitStage.mismatchedCanvasFits", false)
        }
    }

    // A multiview's screen tile on NDI shows exactly what that screen sends: the video input under the words
    // too, which the tile used to leave out (it drew the screen's words and pictures only).
    private static func multiviewScreenTiles(_ check: (String, Bool) -> Void) {
        let store = Store.shared, live = Live.shared
        let originalShow = store.show, originalMedia = live.media, originalInput = live.videoInput
        defer {
            live.media = originalMedia
            live.videoInput = originalInput
            store.editShow { $0 = originalShow }
        }
        guard let li = store.show.looks.firstIndex(where: { $0.id == store.currentLook.id }) else {
            check("multiviewTile.setup", false); return
        }

        // A made-up camera on the video input, solid cyan.
        let cameraID = "test:multiview-input"
        let camera = CameraCaptures.capture(cameraID)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 64, 36, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        if let buffer {
            FrameCompositor.context.render(CIImage(color: CIColor(red: 0, green: 1, blue: 1)), to: buffer,
                                           bounds: CGRect(x: 0, y: 0, width: 64, height: 36), colorSpace: FrameCompositor.sRGB)
        }
        camera.retain()
        camera.setTestFrame(buffer)
        defer { camera.setTestFrame(nil); camera.release() }

        // Projector without the video input layer, Stream with it; a multiview with a tile for each and a
        // label over the stream tile, on a blue background.
        let projector = ScreenConfig(name: "Test projector", enabled: false)
        let stream = ScreenConfig(name: "Test stream", enabled: false)
        var layout = StageLayout(name: "Test multiview tiles", background: RGBA(r: 0, g: 0, b: 1))
        for (i, id) in [projector.id, stream.id].enumerated() {
            var item = StageItem(kind: .screen, box: Box(x: 40 + Double(i) * 960, y: 300, w: 800, h: 450), size: 52)
            item.screenID = id
            layout.items.append(item)
        }
        var label = StageItem(kind: .clock, box: Box(x: 1000, y: 310, w: 300, h: 56), size: 40)
        label.clockFormat = "'Stream'"
        layout.items.append(label)
        let stage = ScreenConfig(name: "Test multiview", role: .stage, output: .ndi(name: "Test multiview", alpha: false),
                                 stageLayoutID: layout.id, enabled: false, lightsShare: "off")
        store.editShow {
            $0.screens = [stage, projector, stream]
            $0.stageLayouts = [layout]
            $0.looks[li].screens[projector.id] = ScreenLook(layers: [.media, .slide, .messages])
            $0.looks[li].screens[stream.id] = ScreenLook(layers: [.videoInput, .media, .slide, .messages])
        }
        live.media = nil
        live.videoInput = MediaRef(path: "camera:" + cameraID, kind: .camera, loop: true, muted: true)

        typealias Pixel = SIMD3<UInt8>
        func pixel(_ frame: CVPixelBuffer, _ x: Int, _ y: Int) -> Pixel? {
            guard CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(frame) else { return nil }
            let p = base.advanced(by: y * CVPixelBufferGetBytesPerRow(frame) + x * 4).assumingMemoryBound(to: UInt8.self)
            return Pixel(p[2], p[1], p[0])
        }

        // What the stream's own NDI output sends: the camera.
        let streamOut = NDIOutputs.compositor(screenID: stream.id, format: .landscape, alpha: false)
        streamOut.refreshOverlay()
        let sent = streamOut.renderFrame().flatMap { pixel($0, 960, 700) }
        check("multiviewTile.streamSendsCamera", sent == Pixel(0, 255, 255))

        let multiview = NDIOutputs.compositor(screenID: stage.id, format: .landscape, alpha: false)
        multiview.refreshOverlay()
        if let frame = multiview.renderFrame() {
            // Tile centres: the stream's tile shows the camera as the stream sends it; the projector's has no video input.
            let streamTile = pixel(frame, 1000 + 400, 300 + 300), projectorTile = pixel(frame, 40 + 400, 300 + 225)
            check("multiviewTile.streamTileShowsCamera", streamTile == Pixel(0, 255, 255) && streamTile == sent)
            check("multiviewTile.projectorTileLeavesInputOut", projectorTile == Pixel(0, 0, 0))
            check("multiviewTile.backgroundAround", pixel(frame, 10, 10) == Pixel(0, 0, 255))
            // The label over the tile still draws over the camera: something other than cyan inside its box.
            let labelBox = (1000..<1300).flatMap { x in stride(from: 315, to: 360, by: 3).map { (x, $0) } }
            check("multiviewTile.labelOverTile", labelBox.contains { pixel(frame, $0.0, $0.1) != Pixel(0, 255, 255) })
        } else {
            check("multiviewTile.streamTileShowsCamera", false)
        }

        // Tiles nest as on the displays: never its own screen, and at most two deep.
        let own = layout.items[1]
        check("multiviewTile.nesting", FrameCompositor.showsScreen(own, own: stage.id, depth: 0)
              && !FrameCompositor.showsScreen(own, own: stream.id, depth: 0)
              && !FrameCompositor.showsScreen(own, own: stage.id, depth: 2)
              && FrameCompositor.screenTiles(layout, own: stage.id, depth: 0).map(\.0) == [projector.id, stream.id])
    }

    // Bug 1: the live cue stays on its slide when the presentation changes.
    private static func cuesFollowEdits(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        let s1 = slide("one"), s2 = slide("two"), s3 = slide("three"), s4 = slide("four")
        let a = SlideGroup(name: "Verse", color: .white, slides: [s1, s2])
        let b = SlideGroup(name: "Chorus", color: .white, slides: [s3])
        let c = SlideGroup(name: "Bridge", color: .white, slides: [s4])
        var p = Presentation(name: "Bugfix Song", kind: .song, groups: [a, b, c])
        store.update(p)
        live.perform(.triggerSlide(presentation: p.id, index: 3), source: "test")
        check("1.liveOnFour", live.currentSlide?.slide.id == s4.id)

        // A slide pasted before it moves it one later: the screens stay on "four".
        p.groups[0].slides.insert(slide("zero"), at: 0)
        store.update(p)
        check("1.pasteBefore.index", live.slide?.index == 4)
        check("1.pasteBefore.sameSlide", live.currentSlide?.slide.id == s4.id)

        // An arrangement putting the bridge first.
        let arr = Arrangement(name: "Bridge first", groupIDs: [c.id, a.id, b.id])
        p.arrangements = [arr]; p.arrangementID = arr.id
        store.update(p)
        check("1.arrangement.sameSlide", live.currentSlide?.slide.id == s4.id && live.slide?.index == 0)

        // A repeated group: the second Verse stays the second one when a slide is added to the chorus.
        let rep = Arrangement(name: "Repeat", groupIDs: [a.id, b.id, a.id])
        p.arrangements = [rep]; p.arrangementID = rep.id
        store.update(p)
        // Order: zero one two three zero one two; trigger the second "one" (index 5).
        live.perform(.triggerSlide(presentation: p.id, index: 5), source: "test")
        p.groups[1].slides.append(slide("three b"))
        store.update(p)
        let occ = store.presentation(p.id)?.occurrence(at: live.slide?.index ?? -1)
        check("1.repeat.secondOccurrence", live.currentSlide?.slide.id == s1.id && occ?.1 == 1 && live.slide?.index == 6)

        // The live slide deleted: the screens stay up (clamped), never blank.
        p.arrangementID = nil; p.arrangements = []
        store.update(p)
        live.perform(.triggerSlide(presentation: p.id, index: 5), source: "test")   // "four", the last
        p.groups[2].slides.removeAll()
        store.update(p)
        check("1.deleted.stillShowing", live.currentSlide != nil)
        live.perform(.clear(.slide), source: "test")
    }

    // Bug 2: playlist item indexes follow their item when the playlist is reordered.
    private static func playlistReorder(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared, ui = UIState.shared
        let songs = (0..<3).map { i in Presentation(name: "Reorder \(i)", kind: .song, groups: [SlideGroup(name: "V", color: .white, slides: [slide("r\(i)")])]) }
        songs.forEach { store.update($0) }
        let pl = Playlist(name: "Bugfix Reorder", items: songs.map { PlaylistItem(kind: .presentation($0.id)) })
        store.editShow { $0.playlists.append(pl) }
        ui.playlistID = pl.id; ui.itemIndex = 2
        live.perform(.triggerPlaylistItem(playlist: pl.id, item: 2, slide: 0), source: "test")
        check("2.liveOnItem2", live.slide?.itemIndex == 2)
        store.editShow { s in
            if let i = s.playlists.firstIndex(where: { $0.id == pl.id }) { s.playlists[i].items.move(fromOffsets: IndexSet(integer: 2), toOffset: 0) }
        }
        check("2.live.followsItem", live.slide?.itemIndex == 0 && live.slide?.presentationID == songs[2].id)
        check("2.ui.followsItem", ui.itemIndex == 0)
        check("2.focus.followsItem", live.focusItemIndex == 0)
        // Next goes on from the item's new place: item 1 (song 0).
        live.perform(.next, source: "test")
        check("2.next.fromNewPlace", live.slide?.itemIndex == 1 && live.slide?.presentationID == songs[0].id)
        live.perform(.clear(.slide), source: "test")
    }

    // Bug 3: Clear all stops a macro still waiting.
    private static func clearStopsRuns(_ check: (String, Bool) -> Void) async {
        let live = Live.shared
        live.perform(.hideStageMessage, source: "test")
        live.run([.wait(0.4), .stageMessage("late")])
        live.perform(.clearAll, source: "test")
        try? await Task.sleep(nanoseconds: 900_000_000)
        check("3.clearAll.stopsWaitingMacro", live.stageMessage == nil)

        live.run([.wait(0.3), .stageMessage("late logo")])
        live.perform(.clearToLogo, source: "test")
        try? await Task.sleep(nanoseconds: 700_000_000)
        check("3.clearToLogo.stopsWaitingMacro", live.stageMessage == nil)

        // A macro that clears goes on with its own next steps.
        live.run([.clearAll, .wait(0.2), .stageMessage("after")])
        try? await Task.sleep(nanoseconds: 600_000_000)
        check("3.selfClearingMacro.continues", live.stageMessage == "after")

        // An ordinary macro still runs to the end.
        live.run([.wait(0.2), .stageMessage("done")])
        try? await Task.sleep(nanoseconds: 600_000_000)
        check("3.ordinaryMacro.runs", live.stageMessage == "done")
        live.perform(.hideStageMessage, source: "test")
    }

    // Bug 5: "?=" and other empty pairs in a query.
    private static func httpQuery(_ check: (String, Bool) -> Void) {
        for (name, target) in [("5.equalsOnly", "/api/x?="), ("5.mixed", "/api/x?=&a=1&=b&c&&d=%20e"), ("5.ampOnly", "/v1/status?&")] {
            let raw = Data("GET \(target) HTTP/1.1\r\nHost: x\r\n\r\n".utf8)
            if case .complete(let req) = HTTPServer.parse(raw) {
                if name == "5.mixed" { check(name, req.query["a"] == "1" && req.query["c"] == "" && req.query["d"] == " e" && req.query[""] == nil) }
                else { check(name, req.query.isEmpty) }
            } else { check(name, false) }
        }
        check("5.forbiddenStatusLine", String(decoding: HTTPResponse.error(403, "x").encoded, as: UTF8.self).hasPrefix("HTTP/1.1 403 Forbidden\r\n"))
    }

    // Bug 10: clearing media leaves the music; "clear audio" is Stop music only.
    private static func clearMediaKeepsAudio(_ check: (String, Bool) -> Void) {
        let live = Live.shared
        check("10.parse.clearAudio", CommandParser.parse("clear audio") == [.stopAudio])
        check("10.parse.clearMusic", CommandParser.parse("clear music") == [.stopAudio])
        check("10.parse.clearMedia", CommandParser.parse("clear media") == [.clear(.media)])
        live.audio = MediaRef(path: "/tmp/cs-bugfix-none.mp3", kind: .audio, loop: false)   // a stand-in: nothing plays
        live.perform(.clear(.media), source: "test")
        check("10.clearMedia.keepsAudio", live.audio != nil)
        live.perform(.stopAudio, source: "test")
        check("10.stopAudio.stops", live.audio == nil)
    }

    // Two stage screens with the same name (both left as "New screen") must not stop the live summary.
    private static func sameNamedStageScreens(_ check: (String, Bool) -> Void) {
        let store = Store.shared
        let keep = store.show.screens
        guard let layout = store.show.stageLayouts.first?.id else { check("stageNames.layout", false); return }
        let twin = { ScreenConfig(name: "Stage Twin", role: .stage, stageLayoutID: layout) }
        store.editShow { $0.screens += [twin(), twin()] }
        let stages = AssistantTools.liveState()["stage_layouts"] as? [String: String]
        check("stageNames.summaryKept", stages?["Stage Twin"] != nil)
        store.editShow { $0.screens = keep }
    }

    /// A website box: the hidden browser loads a page and its picture reaches the feed within a few seconds.
    private static func webBoxRenders(_ check: (String, Bool) -> Void) async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cuescreens-web-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let page = dir.appendingPathComponent("index.html")
        try? "<html><body style='background:#c00'><h1>Test</h1></body></html>".write(to: page, atomically: true, encoding: .utf8)
        // A box can't be pointed at a local file: the feed is refused and no page window opens.
        let pageWindows = { NSApp.windows.filter { $0.contentView is WKWebView } }
        let before = pageWindows().count
        let fileBox = MediaRef(path: page.absoluteString, kind: .web)
        FillFeeds.shared.retain(fileBox)
        check("web.refusesFileFeed", pageWindows().count == before && WebAddress.url(page.absoluteString) == nil)
        FillFeeds.shared.release(fileBox)
        let feed = WebFeed(url: page)
        feed.start()
        // The page's window never takes the keyboard, and stays out of the Window menu.
        let opened = pageWindows()
        check("web.windowNeverKey", opened.count == before + 1 && opened.allSatisfy { !$0.canBecomeKey && !$0.canBecomeMain && $0.isExcludedFromWindowsMenu })
        var pb: CVPixelBuffer?
        for _ in 0..<80 where pb == nil {
            try? await Task.sleep(nanoseconds: 100_000_000)
            pb = feed.frame()
        }
        feed.stop()
        check("web.feedDelivers", pb != nil)
        if let pb { check("web.feedSize", CVPixelBufferGetWidth(pb) == Int(WebFeed.size.width) && CVPixelBufferGetHeight(pb) == Int(WebFeed.size.height)) }
    }

    /// A website's address: a bare host gets https; other schemes are refused; its name is the host.
    /// The connector's manifest lists every tool the bridge serves, and the packaged connector matches: the one in
    /// this app's bundle, or CUESCREENS_CONNECTOR_FILE (Tools/dev/run_selftests.sh points it at Connector/CueScreens.mcpb).
    private static func connectorManifest(_ check: (String, Bool) -> Void) {
        let served = MCPBridge.mcpTools().compactMap { $0["name"] as? String }
        let listed = MCPBridge.manifestTools()
        check("connector.manifestToolsAreServed", !served.isEmpty && listed.compactMap { $0["name"] } == served)
        check("connector.manifestDescriptions", listed.allSatisfy { !($0["description"] ?? "").isEmpty && ($0["description"] ?? "").count <= 200 })
        let named = ProcessInfo.processInfo.environment["CUESCREENS_CONNECTOR_FILE"].map { URL(fileURLWithPath: $0) }
        guard let file = named ?? Connector.connectorFile else { return }
        let m = Connector.manifest(inPackage: file)
        check("connector.packagedManifestCurrent", m.map(Connector.manifestIsCurrent) ?? false)
        // A stale manifest is caught by name; another app version or a dropped tool reads as out of date too.
        check("connector.staleManifestCaught", !Connector.manifestIsCurrent(["tools": [["name": "get_show"]], "version": "0.0.1"]))
    }

    private static func websiteAddress(_ check: (String, Bool) -> Void) {
        check("web.bareHost", WebAddress.normalized("growchurch.de") == "https://growchurch.de")
        check("web.refusesFTP", WebAddress.normalized("ftp://growchurch.de") == nil)
        check("web.urlRefusesFile", WebAddress.url("file:///etc/hosts") == nil && WebAddress.url("https://example.org/a") != nil)
        check("web.name", WebAddress.name(of: "https://www.growchurch.de/zeiten") == "growchurch.de")
        // A stage website item keeps its address through a save and a reload.
        var site = StageItem(kind: .website, box: Box(x: 0, y: 0, w: 900, h: 506))
        site.address = "https://example.org/a"
        let reloaded = (try? JSONEncoder().encode(site)).flatMap { try? JSONDecoder().decode(StageItem.self, from: $0) }
        check("web.stageItemKeepsAddress", reloaded?.address == "https://example.org/a")
        // In the stage editor's narrow inspector the website field stacks under its label; in the shape bar it is one line.
        func fieldHeight(_ width: CGFloat) -> CGFloat {
            NSHostingView(rootView: WebAddressField(path: "https://example.org", onCommit: { _ in }).frame(width: width)).fittingSize.height
        }
        check("web.addressFieldStacksWhenNarrow", fieldHeight(240) > fieldHeight(600) + 8)
    }

    /// Figtree ships with the app: every face the UI, themes and graphics ask for resolves, on a Mac without it installed.
    private static func bundledFonts(_ check: (String, Bool) -> Void) {
        for face in ["Regular", "Medium", "SemiBold", "Bold", "ExtraBold", "Black"] {
            check("fonts.figtree\(face)", NSFont(name: "Figtree-\(face)", size: 12)?.familyName == "Figtree")
        }
        // Themes and the UI ask by family, as Font.custom("Figtree") does.
        check("fonts.figtreeFamily", NSFontManager.shared.font(withFamily: "Figtree", traits: [], weight: 5, size: 12) != nil)
    }

    // Bug 14: lenient decoders, and lists that skip only the bad entry.
    private static func lenientDecoding(_ check: (String, Bool) -> Void) {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let pid = UUID().uuidString, gid = UUID().uuidString
        let show = """
        {
          "playlists": [
            {"name": "Good", "items": [
              {"kind": {"presentation": {"_0": "\(pid)"}}},
              {"kind": {"hologram": {"_0": "x"}}},
              {"id": "\(UUID().uuidString)", "kind": {"header": {"_0": "Worship"}}, "color": {"r": 1, "g": 0, "b": 0}}
            ]},
            {"items": "not a list"},
            42
          ],
          "macros": [
            {"name": "Mixed", "actions": [{"clearAll": {}}, {"teleport": {}}, {"stageMessage": {"_0": "hi"}}]},
            {"actions": []}
          ],
          "screens": [{"name": "Front", "output": {"hologram": {}}}, {"name": "Side", "role": "stage"}],
          "looks": [{"name": "Stream", "screens": []}, {}],
          "timers": [{"name": "Walk in", "duration": 600}],
          "messages": [{"name": "Kids", "template": "{Name}"}],
          "mappings": [{"trigger": {"osc": {"_0": "/go"}}, "action": {"next": {}}}, {"trigger": {"osc": {"_0": "/x"}}}],
          "macroCollections": [{"name": "A", "items": ["\(UUID().uuidString)", "not a uuid"]}],
          "canvases": [{"name": "Wide"}]
        }
        """
        do {
            let s = try dec.decode(ShowConfig.self, from: Data(show.utf8))
            check("14.playlists.badOneSkipped", s.playlists.count == 2)
            check("14.playlistItems.badItemSkipped", s.playlists.first?.items.count == 2)
            check("14.playlist.defaultName", s.playlists.count > 1 && s.playlists[1].name == "Playlist" && s.playlists[1].items.isEmpty)
            check("14.rgba.alphaDefault", s.playlists.first?.items.last?.color?.a == 1)
            check("14.macro.unknownActionSkipped", s.macros.first?.actions.count == 2)
            check("14.macro.defaults", s.macros.count == 2 && s.macros[1].name == "Macro" && s.macros[0].color == .refresh)
            check("14.screen.unknownOutputIsNone", s.screens.first?.output == OutputTarget.none && s.screens.first?.width == 1920)
            check("14.screen.role", s.screens.count == 2 && s.screens[1].role == .stage)
            check("14.looks", s.looks.count == 2 && s.looks[1].name == "Look")
            check("14.timer.defaults", s.timers.first?.kind == .countdown && s.timers.first?.duration == 600 && s.timers.first?.allowsOverrun == true)
            check("14.message.defaults", s.messages.first?.box == MessageDef(name: "", template: "").box)
            check("14.mapping.missingActionSkipped", s.mappings.count == 1)
            check("14.collection.oldGroupsLoad", s.macros.map(\.name) == ["Mixed", "Macro"])
        } catch {
            check("14.show.decodes", false)
        }
        let pres = """
        {"name": "Lenient", "groups": [
            {"id": "\(gid)", "name": "Chorus", "slides": [{"elements": [{"text": "hi"}]}, 7]},
            {"slides": "nope"},
            "garbage"
          ],
          "arrangements": [{"groupIDs": ["\(gid)", "bad"]}],
          "timeline": [{"slideID": "\(UUID().uuidString)", "time": 2.5}, {"time": 3}],
          "ccli": {"author": "Someone"},
          "otherTimings": {"x": {"cues": []}}
        }
        """
        do {
            let p = try dec.decode(Presentation.self, from: Data(pres.utf8))
            check("14.groups.badOneSkipped", p.groups.count == 2)
            check("14.group.colorDefault", p.groups.first?.color == SlideGroup.defaultColor(for: "Chorus"))
            check("14.slides.badOneSkipped", p.groups.first?.slides.count == 1)
            check("14.arrangement.lossyIDs", p.arrangements.first?.groupIDs.count == 1 && p.arrangements.first?.name == "Arrangement")
            check("14.timeline.occurrenceDefault", p.timeline.count == 1 && p.timeline.first?.occurrence == 0)
            check("14.ccli.partial", p.ccli.author == "Someone" && p.ccli.songNumber == "")
            check("14.storedTiming.fromMapDefault", p.otherTimings["x"]?.fromMap == false)
        } catch {
            check("14.presentation.decodes", false)
        }
        // Round trip: encoders unchanged, so what is written reads back the same.
        let m = MediaRef(path: "/tmp/a.mov", kind: .video, loop: false, muted: true)
        let back = (try? JSONEncoder().encode(m)).flatMap { try? JSONDecoder().decode(MediaRef.self, from: $0) }
        check("14.mediaRef.roundTrip", back == m)
        check("14.mediaRef.kindRequired", (try? JSONDecoder().decode(MediaRef.self, from: Data(#"{"path": "/x"}"#.utf8))) == nil)
        check("14.box.partial", (try? JSONDecoder().decode(Box.self, from: Data(#"{"x": 5}"#.utf8)))?.w == canvasSize.width)
        check("14.canvasPart.partial", (try? JSONDecoder().decode(CanvasPart.self, from: Data(#"{"w": 0.5}"#.utf8))) == CanvasPart(x: 0, y: 0, w: 0.5, h: 1))
        check("14.screenLook.lossyLayers", (try? JSONDecoder().decode(ScreenLook.self, from: Data(#"{"layers": ["slide", "holograms"]}"#.utf8)))?.layers == [.slide])
    }

    // Bug 18: saving a macro, message or timer again by name keeps its id.
    private static func replaceByName(_ check: (String, Bool) -> Void) {
        var list = [Macro(name: "A"), Macro(name: "B", actions: [.next])]
        let id = list[1].id
        AssistantTools.replaceByName(&list, Macro(name: "B", actions: [.previous]))
        check("18.macro.idKept", list.count == 2 && list[1].id == id && list[1].actions == [.previous])
        AssistantTools.replaceByName(&list, Macro(name: "C"))
        check("18.macro.newAppended", list.count == 3 && list[2].name == "C")
    }

    // Bugs 13 and 16: an unreadable show.json is never saved over; a failed save stays dirty and is reported.
    private static func storeFailures(_ check: (String, Bool) -> Void) {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cs-bugfix-store-\(UUID().uuidString)")
        try? fm.createDirectory(at: root.appendingPathComponent("Presentations"), withIntermediateDirectories: true)
        let showFile = root.appendingPathComponent("show.json")
        let original = Data("{\"precious\": true}".utf8)
        try? original.write(to: showFile)
        try? fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: showFile.path)
        let s = Store(root: root)
        s.editShow { $0.playlists.append(Playlist(name: "Should not be saved")) }
        s.saveNow()
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: showFile.path)
        check("13.unreadable.locked", s.showFileLocked)
        check("13.unreadable.notOverwritten", (try? Data(contentsOf: showFile)) == original)
        check("13.unreadable.noStarterLibrary", s.presentations.isEmpty)

        // A presentation that can't be written (the folder read only) stays dirty and saves once it can.
        let dir = root.appendingPathComponent("Presentations")
        try? fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        let p = Presentation(name: "Unsaved", groups: [SlideGroup(name: "V", color: .white, slides: [.text("x")])])
        let before = s.problems.count
        s.update(p)
        s.saveNow()
        let file = dir.appendingPathComponent("Unsaved.json")   // named as in the app
        check("16.failedSave.reported", s.problems.count > before && !fm.fileExists(atPath: file.path))
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        s.saveNow()
        check("16.failedSave.retried", fm.fileExists(atPath: file.path))
        try? fm.removeItem(at: root)
    }

    // Usage test: the connector keeps the operator's work on slides it did not change, connector
    // announcement loops step, a slide takes the screens from the announcements, Reopen Output Windows brings back
    // a closed window, and a stage box off the canvas is pulled back on.
    private static func usageTest1018(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        // update_presentation keeps spans, style and the element on an unchanged slide.
        var point1 = Slide.text("Roots grow in the dark")
        point1.elements[0].spans = [{ var t = TextSpan(text: "Roots"); t.bold = true; return t }(), TextSpan(text: " grow in the dark")]
        point1.elements[0].style = store.defaultTheme.text
        point1.notes = "kept notes"
        let elementID = point1.elements[0].id
        var point3 = Slide.text("Old words here")
        point3.elements[0].spans = [{ var t = TextSpan(text: "Old"); t.italic = true; return t }(), TextSpan(text: " words here")]
        let msg = Presentation(name: "Usage 1018 Message", kind: .message, groups: [
            SlideGroup(name: "Point 1", color: .white, slides: [point1]),
            SlideGroup(name: "Point 3", color: .white, slides: [point3])])
        store.update(msg)
        _ = await AssistantTools.run("update_presentation", ["presentation": msg.id.uuidString, "groups": [
            ["name": "Point 1", "slides": [["text": "Roots grow in the dark"]]],
            ["name": "Point 3", "slides": [["text": "Old words changed here"]]]]], confirm: { _ in true })
        let after = store.presentation(msg.id)
        let e1 = after?.groups.first?.slides.first?.elements.first
        check("15.update.unchanged.sameElement", e1?.id == elementID)
        check("15.update.unchanged.keepsSpans", e1?.spans?.first?.bold == true && e1?.spans?.first?.text == "Roots")
        check("15.update.unchanged.keepsStyle", e1?.style != nil)
        check("15.update.unchanged.keepsNotes", after?.groups.first?.slides.first?.notes == "kept notes")
        let e3 = after?.groups.last?.slides.first?.elements.first
        check("15.update.changed.newText", e3?.text == "Old words changed here")
        check("15.update.changed.spansFollow", e3?.spans?.first?.italic == true && e3?.spans?.first?.text == "Old"
              && e3?.spans.map { $0.map(\.text).joined() } == "Old words changed here")

        // create_presentation: an announcement loop with no times steps every 8 seconds.
        let made = await AssistantTools.run("create_presentation", ["name": "Usage 1018 Announcements", "kind": "announcement",
            "groups": [["name": "Cards", "slides": [["text": ""], ["text": ""], ["text": "", "auto_advance_seconds": 12.0]]]]],
            confirm: { _ in true })
        let ann = store.presentations.first { $0.name == "Usage 1018 Announcements" }
        let times = ann?.groups.first?.slides.map(\.autoAdvance) ?? []
        check("15.create.announcementLoops", ann?.loops == true && !made.isError)
        check("15.create.announcementTimed", times == [8, 8, 12])

        // A slide of another kind clears the announcements and the card it put on the media layer.
        if var a = ann {
            let card = MediaRef(path: "#203040", kind: .color)
            a.groups[0].slides[0].media = card
            store.update(a)
            live.perform(.clearAll, source: "test")
            live.perform(.triggerSlide(presentation: a.id, index: 0), source: "test")
            check("15.announcement.up", live.announcement != nil && live.media != nil)
            live.perform(.triggerSlide(presentation: a.id, index: 1), source: "test")
            check("15.announcement.nextKeepsLayer", live.announcement?.index == 1)
            live.perform(.triggerSlide(presentation: msg.id, index: 0), source: "test")
            check("15.slide.clearsAnnouncement", live.announcement == nil && live.slide?.presentationID == msg.id)
            check("15.slide.clearsAnnouncementCard", live.media == nil)
            live.perform(.clearAll, source: "test")
        } else {
            check("15.announcement.up", false)
        }

        // Reopen Output Windows brings back a window closed with its close button.
        if let i = store.show.screens.firstIndex(where: { $0.role == .audience }) {
            let sid = store.show.screens[i].id, name = store.show.screens[i].name, before = store.show.screens[i].output
            store.editShow { $0.screens[i].output = .window; $0.screens[i].enabled = true }
            live.showScreens = true
            OutputWindows.shared.sync()
            let w = NSApp.windows.first { $0.title == name && $0.frameAutosaveName == "Output-\(sid.uuidString)" }
            check("15.window.opened", w?.isVisible == true)
            w?.close()
            check("15.window.closed", w?.isVisible == false)
            OutputWindows.shared.sync(force: true)
            check("15.window.reopened", w?.isVisible == true)
            let c = w.map { $0.contentRect(forFrameRect: $0.frame) }
            check("15.window.screenShape", c.map { abs($0.width / $0.height - 16.0 / 9.0) < 0.02 } ?? false)
            store.editShow { $0.screens[i].output = before }
            OutputWindows.shared.sync()
        }

        // A stage box that runs off the canvas is pulled back on when the show loads.
        var show = store.show
        if !show.stageLayouts.isEmpty, !show.stageLayouts[0].items.isEmpty {
            show.stageLayouts[0].items[0].box = Box(x: 40, y: 40, w: 1920, h: 640)
            Defaults.repair(&show)
            let b = show.stageLayouts[0].items[0].box
            check("15.stage.boxOnCanvas", b.x + b.w <= 1920 && b.w == 1880)
        }
    }

    // Slides moved by hand. Songs move whole sections; everything else moves one slide.
    private static func slideMoves(_ check: (String, Bool) -> Void) {
        func names(_ p: Presentation, _ a: UUID? = nil) -> [String] { p.playOrder(a).map { $0.slide.label.isEmpty ? $0.group.name : $0.slide.label } }
        func words(_ p: Presentation, _ a: UUID? = nil) -> [String] { p.playOrder(a).map { $0.slide.elements.first?.text ?? "" } }
        let v = SlideGroup(name: "Verse", color: .white, slides: [slide("v1"), slide("v2")])
        let c = SlideGroup(name: "Chorus", color: .white, slides: [slide("c1"), slide("c2")])
        let b = SlideGroup(name: "Bridge", color: .white, slides: [slide("b1")])
        var song = Presentation(name: "Move Song", kind: .song, groups: [v, c, b])
        // Dragging v2 onto b1 (later): Verse lands after Bridge, both its slides together.
        check("209.song.later", song.moveSlides(from: 1, to: 4, arrangement: nil) && words(song) == ["c1", "c2", "b1", "v1", "v2"])
        // Dragging b1 onto c2 (earlier): Bridge lands before Chorus.
        check("209.song.earlier", song.moveSlides(from: 2, to: 1, arrangement: nil) && words(song) == ["b1", "c1", "c2", "v1", "v2"])
        check("209.song.sameSection", !song.moveSlides(from: 1, to: 2, arrangement: nil))
        // In an arrangement only that place moves; the groups as written stay put.
        let arr = Arrangement(name: "A", groupIDs: [v.id, c.id, v.id, c.id, b.id])
        song.arrangements = [arr]; song.arrangementID = arr.id
        let written = song.groups.map(\.id)
        check("209.song.arrangement", song.moveSlides(from: 8, to: 0, arrangement: arr.id)
              && words(song, arr.id) == ["b1", "v1", "v2", "c1", "c2", "v1", "v2", "c1", "c2"] && song.groups.map(\.id) == written)

        // A sermon in one group: a slide moves on its own.
        var sermon = Presentation(name: "Move Sermon", kind: .message, groups: [SlideGroup(name: "Sermon", color: .white, slides: (1...5).map { slide("s\($0)") })])
        check("209.message.later", sermon.moveSlides(from: 0, to: 3, arrangement: nil) && words(sermon) == ["s2", "s3", "s4", "s1", "s5"])
        check("209.message.earlier", sermon.moveSlides(from: 4, to: 0, arrangement: nil) && words(sermon) == ["s5", "s2", "s3", "s4", "s1"])
        // One-slide groups move whole and keep their names.
        var tmpl = Presentation(name: "Move Template", kind: .message, groups: ["Title", "Scripture", "Point 1"].map { SlideGroup(name: $0, color: .white, slides: [slide($0)]) })
        check("209.message.loneGroups", tmpl.moveSlides(from: 2, to: 0, arrangement: nil) && names(tmpl) == ["Point 1", "Title", "Scripture"] && tmpl.groups.count == 3)
        // A lone slide into a bigger group keeps its group's name as its label; the empty group goes.
        tmpl.groups[1].slides.append(slide("Title 2"))
        check("209.message.intoGroup", tmpl.moveSlides(from: 0, to: 2, arrangement: nil) && words(tmpl) == ["Title", "Title 2", "Point 1", "Scripture"]
              && names(tmpl)[2] == "Point 1" && tmpl.groups.count == 2)
        // Announcements move single slides too.
        var ann = Presentation(name: "Move Loop", kind: .announcement, groups: [SlideGroup(name: "Announcements", color: .white, slides: (1...3).map { slide("a\($0)") })])
        check("209.announcement", ann.moveSlides(from: 2, to: 0, arrangement: nil) && words(ann) == ["a3", "a1", "a2"])
    }


    // Presentation files are named as in the app, follow renames, number duplicates, and old id names are renamed.
    private static func namedFiles(_ check: (String, Bool) -> Void) {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cs-bugfix-names-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("Presentations")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data("{}".utf8).write(to: root.appendingPathComponent("show.json"))
        func files() -> Set<String> { Set(((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".json") }) }
        // An old library: a file named by id.
        let old = Presentation(name: "Way Maker", groups: [SlideGroup(name: "V", color: .white, slides: [.text("x")])])
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try? enc.encode(old).write(to: dir.appendingPathComponent("\(old.id.uuidString).json"))
        let s = Store(root: root)
        check("212.migrated", files() == ["Way Maker.json"] && s.presentation(old.id) != nil)
        // Same name twice, and names Finder can't take.
        let twin = Presentation(name: "Way Maker", groups: [])
        let odd = Presentation(name: "AM/PM: Welcome", groups: [])
        s.update(twin); s.update(odd); s.saveNow()
        check("212.duplicateNumbered", files() == ["Way Maker.json", "Way Maker 2.json", "AM-PM- Welcome.json"])
        // A rename moves the file; a change of capitals only keeps one file.
        var r = s.presentation(old.id)!; r.name = "Way Maker (Live)"; s.update(r); s.saveNow()
        check("212.renamed", files() == ["Way Maker (Live).json", "Way Maker 2.json", "AM-PM- Welcome.json"])
        r.name = "way maker (live)"; s.update(r); s.saveNow()
        check("212.caseOnly", files().count == 3 && files().contains("way maker (live).json"))
        // Reopened: same names, nothing renamed, everything there.
        let again = Store(root: root)
        check("212.stable", files().count == 3 && again.presentations.count == 3 && again.presentation(twin.id) != nil)
        try? fm.removeItem(at: root)
    }


    // Data-only backups that restore (and undo), and missing media found, relinked and moved.
    private static func backupsAndMedia(_ check: (String, Bool) -> Void) {
        let store = Store.shared, fm = FileManager.default
        let keep = Presentation(name: "Backup Keeper", groups: [SlideGroup(name: "V", color: .white, slides: [.text("k")])])
        store.update(keep)
        guard let dest = Backups.shared.backUp(note: "test") else { check("213.backup.made", false); return }
        check("213.backup.made", fm.fileExists(atPath: dest.appendingPathComponent("show.json").path)
              && fm.fileExists(atPath: dest.appendingPathComponent("Presentations/Backup Keeper.json").path))
        check("213.backup.noMedia", !fm.fileExists(atPath: dest.appendingPathComponent("Media").path))
        // Something added after the backup goes when it is restored, and comes back with undo.
        let later = Presentation(name: "Made After Backup", groups: [SlideGroup(name: "V", color: .white, slides: [.text("x")])])
        store.update(later)
        if let e = Backups.shared.entries.first(where: { $0.folder.lastPathComponent == dest.lastPathComponent }) {
            try? Backups.shared.restore(e)
        }
        check("213.restore", store.presentation(later.id) == nil && store.presentation(keep.id) != nil)
        store.undo()
        check("213.restore.undo", store.presentation(later.id) != nil)
        check("213.backups.kept", fm.fileExists(atPath: dest.appendingPathComponent("show.json").path) && Backups.shared.entries.count >= 2)

        // Missing media: a slide's file deleted, found missing, relinked; a file moved in from a temporary place.
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cs-media-\(UUID().uuidString)")
        let other = tmp.appendingPathComponent("Media Folder")
        try? fm.createDirectory(at: other, withIntermediateDirectories: true)
        let a = tmp.appendingPathComponent("bg.png"), b = other.appendingPathComponent("bg found.png")
        try? Data([1]).write(to: a); try? Data([2]).write(to: b)
        var slide = Slide.text("m"); slide.media = MediaRef(path: a.path, kind: .image)
        let p = Presentation(name: "Media Check", groups: [SlideGroup(name: "V", color: .white, slides: [slide])])
        store.update(p)
        try? fm.removeItem(at: a)
        let miss = MediaCheck.missing()
        check("213.missing.found", miss.contains { $0.path == a.path && $0.usedBy.contains("Media Check") })
        MediaCheck.relink(a.path, to: b.path)
        check("213.relinked", store.presentation(p.id)?.groups.first?.slides.first?.media?.path == b.path
              && !MediaCheck.missing().contains { $0.path == a.path })
        let moved = try? MediaCheck.move(b.path, into: tmp)
        check("213.moved", moved.map { fm.fileExists(atPath: $0) && store.presentation(p.id)?.groups.first?.slides.first?.media?.path == $0 } ?? false
              && !fm.fileExists(atPath: b.path))
        try? fm.removeItem(at: tmp)
    }


    // Moving a library copies its own files; a move lands in the folder or a CueScreens folder in it;
    // the lock tells another Mac (recent) from a stale one or a copy here that has quit.
    private static func libraryLocation(_ check: (String, Bool) -> Void) {
        let fm = FileManager.default
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cs-libloc-\(UUID().uuidString)")
        let src = tmp.appendingPathComponent("src"), empty = tmp.appendingPathComponent("empty"), busy = tmp.appendingPathComponent("busy")
        for d in [src.appendingPathComponent("Presentations"), src.appendingPathComponent("Media"), empty, busy] { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
        try? Data("{}".utf8).write(to: src.appendingPathComponent("show.json"))
        try? Data("{}".utf8).write(to: src.appendingPathComponent("Presentations/Song.json"))
        try? Data([1]).write(to: busy.appendingPathComponent("other file.txt"))
        check("214.isLibrary", LibraryLocation.isLibrary(src) && !LibraryLocation.isLibrary(empty))
        check("214.target.empty", LibraryLocation.moveTarget(in: empty) == empty)
        check("214.target.busy", LibraryLocation.moveTarget(in: busy) == busy.appendingPathComponent(LibraryLocation.folderName))
        let dest = LibraryLocation.moveTarget(in: busy)
        try? LibraryLocation.copyLibrary(from: src, to: dest)
        check("214.copied", LibraryLocation.isLibrary(dest) && fm.fileExists(atPath: dest.appendingPathComponent("Presentations/Song.json").path)
              && fm.fileExists(atPath: src.appendingPathComponent("show.json").path))
        func hold(_ host: String, _ pid: Int32, _ ago: Double) {
            let o: [String: Any] = ["host": host, "pid": Int(pid), "at": Date().timeIntervalSince1970 - ago]
            try? JSONSerialization.data(withJSONObject: o).write(to: src.appendingPathComponent(LibraryLock.name))
        }
        hold("Another Mac", 123, 30)
        check("214.lock.otherMac", LibraryLock.otherHolder(src)?.host == "Another Mac")
        hold("Another Mac", 123, 600)
        check("214.lock.stale", LibraryLock.otherHolder(src) == nil)
        hold(LibraryLock.host, 999_999, 5)
        check("214.lock.quitHere", LibraryLock.otherHolder(src) == nil)
        hold(LibraryLock.host, getpid(), 5)
        check("214.lock.mine", LibraryLock.otherHolder(src) == nil)
        try? fm.removeItem(at: tmp)
    }


    // A screen set to words only for songs leaves out the media layer while a song is live, not otherwise.
    private static func songsWordsOnly(_ check: (String, Bool) -> Void) {
        let store = Store.shared, live = Live.shared
        guard let screen = store.show.screens.first, let li = store.show.looks.firstIndex(where: { $0.id == store.currentLook.id }) else {
            check("218.setup", false); return
        }
        let before = store.show.looks[li]
        store.editShow { $0.looks[li].screens[screen.id] = ScreenLook(layers: [.media, .slide], songsWordsOnly: true) }
        let song = Presentation(name: "Key Song", kind: .song, groups: [SlideGroup(name: "V", color: .white, slides: [.text("la")])])
        let other = Presentation(name: "Key Graphic", kind: .other, groups: [SlideGroup(name: "G", color: .white, slides: [.text("")])])
        store.update(song); store.update(other)
        live.perform(.triggerSlide(presentation: other.id, index: 0), source: "test")
        check("218.other.media", store.liveLook(for: screen.id).layers.contains(.media))
        live.perform(.triggerSlide(presentation: song.id, index: 0), source: "test")
        let l = store.liveLook(for: screen.id)
        check("218.song.wordsOnly", !l.layers.contains(.media) && l.layers.contains(.slide))
        store.editShow { $0.looks[li].screens[screen.id] = ScreenLook(layers: [.media, .slide]) }
        check("218.off.media", store.liveLook(for: screen.id).layers.contains(.media))
        live.perform(.clear(.slide), source: "test")
        store.editShow { $0.looks[li] = before }
    }


    // A canvas video with no frame yet holds its change back (no dissolve over black), for at most 2.5 s.
    private static func canvasHold(_ check: (String, Bool) -> Void) {
        var t = FrameCompositor.LayerTrack()
        let canvas = MediaCanvas(name: "Test LED")
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        t.set(key: "old", picture: .still(red), transition: .cut, now: 0)
        t.set(key: "new", picture: .canvas(.loop("/nonexistent/never-ready-\(UUID().uuidString).mp4"), canvas, CanvasPart()),
              transition: Transition(kind: .dissolve, duration: 1), now: 10)
        t.holdUntilReady(10.6)
        check("219.held", t.entries.count == 2 && t.entries[1].start == 10.6 && t.progress(t.entries[1], 10.6) == 0)
        t.holdUntilReady(13)
        check("219.gaveUp", t.entries[1].start == 10.6)
        var s = FrameCompositor.LayerTrack()
        s.set(key: "a", picture: .still(red), transition: .cut, now: 0)
        s.set(key: "b", picture: .still(red), transition: Transition(kind: .dissolve, duration: 1), now: 10)
        s.holdUntilReady(10.5)
        check("219.stillNotHeld", s.entries[1].start == 10)
    }


    // A screen on a canvas that follows the main media layer lays the media's adjust (fit, fill, stretch, zoom,
    // offsets, flips, colour) out exactly as a screen on no canvas does when the canvas is the screen's size, and
    // across the whole canvas when the canvas spans several screens. Both the frame outputs' compositing and the
    // SwiftUI screen view. Test picture: a portrait 300 by 600 drawn here, left half red, right half blue, a green
    // band along the top, so a crop, a fit or a flip each shows.
    private static func canvasMediaAdjust(_ check: (String, Bool) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("canvas-adjust-\(UUID().uuidString.prefix(6))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("portrait.png")
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: 300, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { check("canvasAdjust.setup", false); return }
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 150, height: 600))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 150, y: 0, width: 150, height: 600))
        ctx.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 500, width: 300, height: 100))
        guard let cg = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]),
              (try? png.write(to: file)) != nil else { check("canvasAdjust.setup", false); return }
        defer { try? FileManager.default.removeItem(at: dir) }
        let src = CIImage(cgImage: cg)

        // RGBA bytes of `img` over `bounds` (Core Image, y up), and of a CGImage drawn at `w` by `h`.
        func pixels(_ img: CIImage, _ bounds: CGRect) -> [UInt8] {
            var b = [UInt8](repeating: 0, count: Int(bounds.width) * Int(bounds.height) * 4)
            MediaFilter.context.render(img.composited(over: CIImage(color: .black).cropped(to: bounds)), toBitmap: &b,
                                       rowBytes: Int(bounds.width) * 4, bounds: bounds, format: .RGBA8, colorSpace: cs)
            return b
        }
        func pixels(_ cg: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
            var b = [UInt8](repeating: 0, count: w * h * 4)
            b.withUnsafeMutableBytes { raw in
                let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.setFillColor(.black); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            return b
        }
        // Mean and worst difference per channel; a few pixels along edges may differ by resampling.
        func diff(_ a: [UInt8], _ b: [UInt8]) -> (mean: Double, bad: Double) {
            guard a.count == b.count, !a.isEmpty else { return (255, 1) }
            var sum = 0, bad = 0
            for i in a.indices { let d = abs(Int(a[i]) - Int(b[i])); sum += d; if d > 40 { bad += 1 } }
            return (Double(sum) / Double(a.count), Double(bad) / Double(a.count))
        }
        func same(_ a: [UInt8], _ b: [UInt8]) -> Bool { let d = diff(a, b); return d.mean < 2 && d.bad < 0.01 }
        // The colour at (x, y) of a bitmap from `pixels(CIImage)` (row 0 is the bottom) or `pixels(CGImage)` (row 0 the top).
        func rgb(_ p: [UInt8], _ w: Int, _ x: Int, _ y: Int) -> (Int, Int, Int) { let i = (y * w + x) * 4; return (Int(p[i]), Int(p[i + 1]), Int(p[i + 2])) }
        func dark(_ c: (Int, Int, Int)) -> Bool { c.0 < 20 && c.1 < 20 && c.2 < 20 }

        func adjust(_ f: (inout MediaAdjust) -> Void) -> MediaAdjust { var a = MediaAdjust(); f(&a); return a }
        let cases: [(String, MediaAdjust?)] = [
            ("plain", nil),
            ("fit", adjust { $0.scaling = .fit }),
            ("fill", adjust { $0.scaling = .fill; $0.zoom = 1.001 }),
            ("stretch", adjust { $0.scaling = .stretch }),
            ("zoomOffset", adjust { $0.scaling = .fit; $0.zoom = 1.6; $0.offsetX = 240; $0.offsetY = -120 }),
            ("flips", adjust { $0.scaling = .fit; $0.flipH = true; $0.flipV = true }),
            ("colour", adjust { $0.scaling = .fit; $0.brightness = 0.15; $0.contrast = 1.3; $0.saturation = 0.2 }),
        ]
        let s: CGFloat = 0.25                                   // 480 by 270 pixels for the 1920 by 1080 screen
        let screenPx = CGRect(x: 0, y: 0, width: 480, height: 270)
        let screenSized = MediaCanvas(name: "Screen sized", width: 1920, height: 1080)
        // The canvas path as the frame outputs take it (FrameCompositor's image case).
        func canvasFrame(_ m: MediaRef, _ canvas: MediaCanvas, _ part: CanvasPart) -> [UInt8] {
            let still = CanvasCompositing.adjustedStill(m, part: part, scale: CanvasCompositing.stillScale(part.canvasDesignSize(), upTo: s))
                ?? ImageCache.shared.image(m.path)
            guard let cg = still?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
            return pixels(CanvasCompositing.image(CIImage(cgImage: cg), canvas: canvas, part: part, in: screenPx), screenPx)
        }
        for (name, a) in cases {
            var m = MediaRef(path: file.path, kind: .image); m.adjust = a
            // A screen on no canvas, as the frame outputs draw it (`AdjustedImages` for an adjusted picture, the
            // same filter's fill for a plain one).
            let reference = pixels(MediaFilter.apply(src, a, into: screenPx.size, pointScale: s), screenPx)
            check("canvasAdjust.frames.\(name)", same(canvasFrame(m, screenSized, CanvasPart()), reference))

            // The SwiftUI screen view: a canvas screen's media against the same media on no canvas.
            func draw<V: View>(_ v: V) -> [UInt8] {
                let r = ImageRenderer(content: v.frame(width: canvasSize.width, height: canvasSize.height).background(Color.black))
                r.scale = s
                return r.cgImage.map { pixels($0, 480, 270) } ?? []
            }
            let plainView = draw(MediaLayerView(media: m, usesLivePlayer: false))
            let canvasView = draw(CanvasPartView(media: m, canvas: screenSized, part: CanvasPart(), ownMedia: false))
            check("canvasAdjust.view.\(name)", !plainView.isEmpty && same(canvasView, plainView))
        }
        // Fit really fits: the portrait picture leaves the screen's sides dark, on a canvas as off it.
        do {
            var m = MediaRef(path: file.path, kind: .image); m.adjust = adjust { $0.scaling = .fit }
            let p = canvasFrame(m, screenSized, CanvasPart())
            check("canvasAdjust.fit.sidesDark", p.count == 480 * 270 * 4 && dark(rgb(p, 480, 20, 135)) && dark(rgb(p, 480, 460, 135))
                  && rgb(p, 480, 230, 135).0 > 200 && rgb(p, 480, 250, 135).2 > 200)
        }

        // A canvas across three screens: the adjust lays the picture across the whole canvas, and each screen
        // shows its third of that.
        let wide = MediaCanvas(name: "Three wide", width: 5760, height: 1080)
        let wholePx = CGRect(x: 0, y: 0, width: 1440, height: 270)
        for (name, a) in cases {
            var m = MediaRef(path: file.path, kind: .image); m.adjust = a
            let whole = MediaFilter.apply(src, a, into: wholePx.size, pointScale: s)
            var ok = true
            for i in 0..<3 {
                let slice = whole.transformed(by: CGAffineTransform(translationX: -480 * CGFloat(i), y: 0))
                ok = ok && same(canvasFrame(m, wide, CanvasPart.slice(i, of: 3)), pixels(slice, screenPx))
            }
            check("canvasAdjust.span.\(name)", ok)
        }
        do {
            // Fit on the wide canvas: the picture stands in the middle screen only.
            var m = MediaRef(path: file.path, kind: .image); m.adjust = adjust { $0.scaling = .fit }
            let left = canvasFrame(m, wide, .slice(0, of: 3)), middle = canvasFrame(m, wide, .slice(1, of: 3))
            check("canvasAdjust.span.fitMiddle", left.count == middle.count && dark(rgb(left, 480, 240, 135)) && !dark(rgb(middle, 480, 230, 135)))
            // An offset of one screen's width moves it to the right-hand screen.
            m.adjust?.offsetX = 1920
            let right = canvasFrame(m, wide, .slice(2, of: 3)), middle2 = canvasFrame(m, wide, .slice(1, of: 3))
            check("canvasAdjust.span.offsetMoves", dark(rgb(middle2, 480, 240, 135)) && !dark(rgb(right, 480, 230, 135)))
            // The SwiftUI view's slices agree.
            func draw(_ part: CanvasPart) -> [UInt8] {
                let r = ImageRenderer(content: CanvasPartView(media: m, canvas: wide, part: part, ownMedia: false)
                    .frame(width: canvasSize.width, height: canvasSize.height).background(Color.black))
                r.scale = s
                return r.cgImage.map { pixels($0, 480, 270) } ?? []
            }
            let vRight = draw(.slice(2, of: 3)), vMiddle = draw(.slice(1, of: 3))
            check("canvasAdjust.span.view", !vRight.isEmpty && dark(rgb(vMiddle, 480, 240, 135)) && !dark(rgb(vRight, 480, 230, 135)))
        }
    }


    // Canvas videos honour the media's adjust as canvas pictures do (canvasAdjust.*): a canvas's own clip, and a
    // main-layer video on a canvas of another shape than the screen, are fitted, moved and coloured across the whole
    // canvas, and each screen shows its slice of that. Test clip: two seconds of the portrait picture the stills use
    // (left half red, right half blue, a green band along the top), 320 by 640, ProRes so colours stay true.
    private static func canvasVideoAdjust(_ check: (String, Bool) -> Void) async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("canvas-video-\(UUID().uuidString.prefix(6))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("portrait.mov")
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let W = 320, H = 640
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { check("canvasVideo.setup", false); return }
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W / 2, height: H))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); ctx.fill(CGRect(x: W / 2, y: 0, width: W / 2, height: H))
        ctx.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: H - 100, width: W, height: 100))
        guard let cg = ctx.makeImage(), await writeClip(cg, to: file, seconds: 2) else { check("canvasVideo.setup", false); return }
        // What a screen sees: the clip's own first frame, so the codec's rounding is in the reference too.
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        guard let first = try? await gen.image(at: .zero).image else { check("canvasVideo.setup", false); return }
        let src = CIImage(cgImage: first)

        func pixels(_ img: CIImage, _ bounds: CGRect) -> [UInt8] {
            var b = [UInt8](repeating: 0, count: Int(bounds.width) * Int(bounds.height) * 4)
            MediaFilter.context.render(img.composited(over: CIImage(color: .black).cropped(to: bounds)), toBitmap: &b,
                                       rowBytes: Int(bounds.width) * 4, bounds: bounds, format: .RGBA8, colorSpace: cs)
            return b
        }
        func same(_ a: [UInt8], _ b: [UInt8]) -> Bool {
            guard a.count == b.count, !a.isEmpty else { return false }
            var sum = 0, bad = 0
            for i in a.indices { let d = abs(Int(a[i]) - Int(b[i])); sum += d; if d > 40 { bad += 1 } }
            return Double(sum) / Double(a.count) < 4 && Double(bad) / Double(a.count) < 0.02
        }
        func rgb(_ p: [UInt8], _ x: Int, _ y: Int) -> (Int, Int, Int) { let i = (y * 480 + x) * 4; return (Int(p[i]), Int(p[i + 1]), Int(p[i + 2])) }
        func dark(_ c: (Int, Int, Int)) -> Bool { c.0 < 20 && c.1 < 20 && c.2 < 20 }
        func adjust(_ f: (inout MediaAdjust) -> Void) -> MediaAdjust { var a = MediaAdjust(); f(&a); return a }
        // The frame a canvas player has, waited for (players take a moment to open).
        func frame(_ key: String) async -> CIImage? {
            for _ in 0..<60 {
                if let pb = CanvasPlayers.shared.frame(key, hostTime: CACurrentMediaTime()) { return CIImage(cvPixelBuffer: pb) }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return nil
        }

        let s: CGFloat = 0.25
        let screenPx = CGRect(x: 0, y: 0, width: 480, height: 270), wholePx = CGRect(x: 0, y: 0, width: 1440, height: 270)
        let wide = MediaCanvas(name: "Three wide", width: 5760, height: 1080)
        let screenSized = MediaCanvas(name: "Screen sized", width: 1920, height: 1080)
        // Each screen's slice of a canvas video against the whole canvas adjusted at once.
        func slicesMatch(_ img: CIImage, _ a: MediaAdjust?) -> Bool {
            let whole = MediaFilter.apply(src, a, into: wholePx.size, pointScale: s)
            return (0..<3).allSatisfy { i in
                same(pixels(CanvasCompositing.image(img, canvas: wide, part: .slice(i, of: 3), in: screenPx), screenPx),
                     pixels(whole.transformed(by: CGAffineTransform(translationX: -480 * CGFloat(i), y: 0)), screenPx))
            }
        }
        // CUESCREENS_CANVASVIDEO_SHOTS=<folder> saves each screen's slice of every canvas video checked here, as PNGs.
        let shots = ProcessInfo.processInfo.environment["CUESCREENS_CANVASVIDEO_SHOTS"].map { URL(fileURLWithPath: $0) }
        func save(_ img: CIImage, _ name: String) {
            guard let shots else { return }
            try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
            let slices = (0..<3).map { i in CanvasCompositing.image(img, canvas: wide, part: .slice(i, of: 3), in: screenPx)
                .transformed(by: CGAffineTransform(translationX: CGFloat(i) * 490, y: 0)) }
            let strip = slices.reduce(CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 1460, height: 270))) { $1.composited(over: $0) }
            if let cg = MediaFilter.context.createCGImage(strip, from: strip.extent),
               let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                try? png.write(to: shots.appendingPathComponent("\(name).png"))
            }
        }
        let cases: [(String, MediaAdjust)] = [
            ("fit", adjust { $0.scaling = .fit }),
            ("zoomOffset", adjust { $0.scaling = .fit; $0.zoom = 1.6; $0.offsetX = 240; $0.offsetY = -120 }),
            ("flips", adjust { $0.scaling = .fit; $0.flipH = true; $0.flipV = true }),
            ("colour", adjust { $0.scaling = .fit; $0.brightness = 0.15; $0.contrast = 1.3; $0.saturation = 0.2 }),
        ]

        // A canvas's own clip: adjusted across the whole canvas inside its player.
        let wideDesign = CanvasPart.slice(0, of: 3).canvasDesignSize()
        check("canvasVideo.own.wideDesign", CanvasVideo.sameShape(wideDesign, CGSize(width: 5760, height: 1080)))
        var plain = MediaRef(path: file.path, kind: .video); plain.muted = true
        check("canvasVideo.own.plainKeyIsPath", CanvasPlayers.key(plain, design: wideDesign) == file.path)
        for (name, a) in cases {
            var m = plain; m.adjust = a
            let k = CanvasPlayers.shared.prepare(m, design: wideDesign)
            let img = await frame(k)
            check("canvasVideo.own.size.\(name)", img?.extent.size == CGSize(width: 5760, height: 1080))
            check("canvasVideo.own.span.\(name)", img.map { slicesMatch($0, a) } ?? false)
            if let img { save(img, "own-clip-\(name)") }
            // Every screen on the canvas, and its SwiftUI view, plays that one player.
            if case .clip(let k2)? = CanvasVideo.source(m, part: .slice(2, of: 3), own: true) {
                check("canvasVideo.own.sharedPlayer.\(name)", k2 == k && CanvasPlayers.shared.player(key: k2) != nil)
            } else { check("canvasVideo.own.sharedPlayer.\(name)", false) }
        }
        do {
            // Fit on the wide canvas leaves the outer screens dark; on a screen-sized canvas it matches a screen on no canvas.
            var m = plain; m.adjust = adjust { $0.scaling = .fit }
            if let img = await frame(CanvasPlayers.shared.prepare(m, design: wideDesign)) {
                let left = pixels(CanvasCompositing.image(img, canvas: wide, part: .slice(0, of: 3), in: screenPx), screenPx)
                let mid = pixels(CanvasCompositing.image(img, canvas: wide, part: .slice(1, of: 3), in: screenPx), screenPx)
                check("canvasVideo.own.fitMiddle", dark(rgb(left, 240, 135)) && !dark(rgb(mid, 230, 135)))
            } else { check("canvasVideo.own.fitMiddle", false) }
            let k = CanvasPlayers.shared.prepare(m, design: canvasSize)
            let img = await frame(k)
            check("canvasVideo.own.screenSized", img.map {
                same(pixels(CanvasCompositing.image($0, canvas: screenSized, part: CanvasPart(), in: screenPx), screenPx),
                     pixels(MediaFilter.apply(src, m.adjust, into: screenPx.size, pointScale: s), screenPx))
            } ?? false)
            // A plain clip keeps its unadjusted player, keyed by path.
            let pk = CanvasPlayers.shared.prepare(plain, design: wideDesign)
            check("canvasVideo.own.plainUnadjusted", pk == file.path && CanvasPlayers.shared.player(key: pk)?.currentItem?.videoComposition == nil)
            // The playheads find and drive every player of the file; players no canvas uses are let go.
            check("canvasVideo.own.playheadsSeeAll", CanvasPlayers.shared.all(file.path).count == cases.count + 2
                  && CanvasPlayers.shared.existing(file.path) === CanvasPlayers.shared.player(key: pk))
            CanvasPlayers.shared.keep(only: [pk])
            check("canvasVideo.own.release", CanvasPlayers.shared.all(file.path).count == 1)
            CanvasPlayers.shared.keep(only: [])
        }

        // A main-layer video: the deck plays it at 16:9; a canvas of another shape gets a mirror at its own shape.
        do {
            var m = plain; m.loop = true; m.adjust = adjust { $0.scaling = .fit; $0.offsetX = 1920 }
            MediaDeck.shared.start(m, overlap: 0, onEnd: { _ in })
            guard let slot = MediaDeck.shared.slotIfShowing(m) else { check("canvasVideo.main.deck", false); return }
            let source = CanvasVideo.source(m, part: .slice(1, of: 3), own: false)
            guard case .clip(let k)? = source, let mirror = CanvasPlayers.shared.player(key: k) else { check("canvasVideo.main.mirror", false); return }
            check("canvasVideo.main.mirror", mirror !== slot.player && mirror.isMuted)
            check("canvasVideo.main.oneMirror", { if case .clip(let k2)? = CanvasVideo.source(m, part: .slice(2, of: 3), own: false) { return k2 == k }; return false }())
            let img = await frame(k)
            check("canvasVideo.main.span", img.map { slicesMatch($0, m.adjust) } ?? false)
            if let img { save(img, "main-video-fit-offset1920") }
            // How it looked before: the deck's 16:9 adjusted frame filled across the canvas.
            save(MediaFilter.apply(src, m.adjust, into: canvasSize), "main-video-fit-offset1920-before")
            // The offset of one screen's width puts the fitted clip on the right-hand screen.
            if let img {
                let mid = pixels(CanvasCompositing.image(img, canvas: wide, part: .slice(1, of: 3), in: screenPx), screenPx)
                let right = pixels(CanvasCompositing.image(img, canvas: wide, part: .slice(2, of: 3), in: screenPx), screenPx)
                check("canvasVideo.main.offsetMoves", dark(rgb(mid, 240, 135)) && !dark(rgb(right, 230, 135)))
            } else { check("canvasVideo.main.offsetMoves", false) }
            // A screen-sized canvas, and a plain video on any canvas, use the deck's own player.
            if case .deck(let d)? = CanvasVideo.source(m, part: CanvasPart(), own: false) { check("canvasVideo.main.screenSizedUsesDeck", d === slot) }
            else { check("canvasVideo.main.screenSizedUsesDeck", false) }
            // Kept at the deck's time, paused with it.
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            check("canvasVideo.main.inStep", abs(mirror.currentTime().seconds - slot.player.currentTime().seconds) < 0.1 && mirror.rate != 0)
            slot.player.pause()
            _ = await slot.player.seek(to: CMTime(seconds: 0.5, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            try? await Task.sleep(nanoseconds: 900_000_000)
            check("canvasVideo.main.pausesWithDeck", mirror.rate == 0 && abs(mirror.currentTime().seconds - 0.5) < 0.05)
            // Let go a few seconds after the deck stops showing it.
            MediaDeck.shared.stop(after: 0)
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            check("canvasVideo.main.released", CanvasPlayers.shared.player(key: k) == nil && CanvasPlayers.shared.loaded.mirrors == 0)
        }
        do {
            var m = plain; m.loop = true
            MediaDeck.shared.start(m, overlap: 0, onEnd: { _ in })
            if case .deck? = CanvasVideo.source(m, part: .slice(1, of: 3), own: false) { check("canvasVideo.main.plainUsesDeck", true) }
            else { check("canvasVideo.main.plainUsesDeck", false) }
            MediaDeck.shared.stop(after: 0)
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    // A listener whose port another app holds at start (a test copy that took it while the app restarted) comes up
    // by itself once the port is free: Churchfront Sync's TCP listener tried once and stayed off until the next
    // restart, and the control servers gave up after three tries a second apart.
    private static func listenersRetry(_ check: (String, Bool) -> Void) async {
        // A TCP port held by a plain listening socket, as another app holds it.
        func hold() -> (fd: Int32, port: UInt16)? {
            let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            guard fd >= 0 else { return nil }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = 0; addr.sin_addr = in_addr(s_addr: INADDR_ANY)
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let ok = withUnsafeMutablePointer(to: &addr) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) == 0 && listen(fd, 4) == 0 && getsockname(fd, $0, &len) == 0 }
            }
            guard ok else { close(fd); return nil }
            return (fd, UInt16(bigEndian: addr.sin_port))
        }
        // Whether something accepts a TCP connection on `port` here.
        func answers(_ port: UInt16) -> Bool {
            let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian; addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            return withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 } }
        }
        func wait(_ seconds: Double, until ok: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 10) { if ok() { return true }; try? await Task.sleep(nanoseconds: 100_000_000) }
            return ok()
        }

        // Churchfront Sync.
        let saved = Store.shared.show.control, savedInterval = PlaybackSync.listenRetryInterval
        PlaybackSync.listenRetryInterval = 0.5
        if let (fd, port) = hold() {
            Store.shared.show.control.syncEnabled = true
            Store.shared.show.control.syncPort = Int(port)
            PlaybackSync.shared.start()
            let refused = await wait(1.5) { PlaybackSync.shared.status.contains("in use") }
            check("listenerRetry.sync.portTakenShows", refused && !PlaybackSync.shared.isListening)
            // Past the quick tries: still waiting for the port, not given up.
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            close(fd)
            let back = await wait(4) { PlaybackSync.shared.isListening }
            check("listenerRetry.sync.comesBack", back && answers(port))
            PlaybackSync.shared.stop()
            check("listenerRetry.sync.stopEndsRetries", !(await wait(1.5) { PlaybackSync.shared.isListening }) && !answers(port))
        } else { check("listenerRetry.sync.setup", false) }
        PlaybackSync.listenRetryInterval = savedInterval
        Store.shared.show.control = saved
        PlaybackSync.shared.start()

        // The control servers (TCP, HTTP, Presentation API, RossTalk), the same way.
        let savedNet = NetServer.retryInterval
        NetServer.retryInterval = 0.5
        if let (fd, port) = hold() {
            let server = NetServer(name: "RetryTest")
            server.start(port: Int(port), udp: false)
            try? await Task.sleep(nanoseconds: 4_500_000_000)   // past the three quick tries
            check("listenerRetry.net.portTakenShows", (ControlServices.shared.status["RetryTest"] ?? "").contains("in use"))
            close(fd)
            check("listenerRetry.net.comesBack", await wait(4) { answers(port) })
            server.stop()
        } else { check("listenerRetry.net.setup", false) }
        NetServer.retryInterval = savedNet
    }

    // A test copy (this run is one) has its own control ports, 1000 above the installed app's, so a copy started while
    // the installed app restarts can't take its ports (Sync stayed off once when one did) and never shares them.
    private static func testCopyPorts(_ check: (String, Bool) -> Void) async {
        let prod = ControlPorts.production
        check("testPorts.thisRunIsTestCopy", TestCopy.isTestCopy)
        check("testPorts.installedAppUnchanged", prod.allSatisfy { ControlPorts.defaultPort($0, testCopy: false) == $0 && ControlPorts.listening($0, testCopy: false) == $0 })
        check("testPorts.testCopyBlock", prod.allSatisfy { ControlPorts.defaultPort($0, testCopy: true) == $0 + 1000 && ControlPorts.listening($0, testCopy: true) == $0 + 1000 })
        check("testPorts.ownChoiceStays", ControlPorts.listening(6000, testCopy: true) == 6000 && ControlPorts.listening(58134, testCopy: true) == 58134)
        // A fresh library here, and one saved without ports, use the test block; none is a production port.
        let fresh = ControlSettings()
        let ports = [fresh.rossTalkPort, fresh.tcpPort, fresh.udpPort, fresh.oscPort, fresh.httpPort, fresh.syncPort, fresh.proPresenterAPIPort]
        check("testPorts.freshDefaults", ports == prod.map { $0 + 1000 })
        let decoded = try? JSONDecoder().decode(ControlSettings.self, from: Data("{}".utf8))
        check("testPorts.decodedDefaults", decoded?.syncPort == 58134 && decoded?.tcpPort == 58130 && decoded?.proPresenterAPIPort == 51001)

        // A library with the production ports saved (a copy of the church's): Sync and the control servers listen
        // 1000 higher, never on the installed app's ports.
        func wait(_ seconds: Double, until ok: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 10) { if ok() { return true }; try? await Task.sleep(nanoseconds: 100_000_000) }
            return ok()
        }
        let store = Store.shared, saved = store.show.control
        store.show.control.syncEnabled = true
        store.show.control.syncPort = 57134
        store.show.control.tcpEnabled = true
        store.show.control.tcpPort = 57130
        ControlServices.shared.restart()
        let sync = await wait(3) { PlaybackSync.shared.status.contains("58134") }
        check("testPorts.syncMovesUp", sync && !PlaybackSync.shared.status.contains("57134"))
        let tcp = await wait(3) { (ControlServices.shared.status["TCP"] ?? "").contains("58130") }
        check("testPorts.controlMovesUp", tcp && !(ControlServices.shared.status["TCP"] ?? "").contains("57130"))
        if !tcp { check("testPorts.controlStatus: \(ControlServices.shared.status["TCP"] ?? "none")", false) }
        store.show.control = saved
        ControlServices.shared.restart()
    }

    /// `cg` held for `seconds` at 30 frames a second, as a ProRes 422 QuickTime file.
    private static func writeClip(_ cg: CGImage, to url: URL, seconds: Int) async -> Bool {
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return false }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: cg.width, AVVideoHeightKey: cg.height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: cg.width,
            kCVPixelBufferHeightKey as String: cg.height])
        guard w.canAdd(input) else { return false }
        w.add(input)
        guard w.startWriting() else { return false }
        w.startSession(atSourceTime: .zero)
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, cg.width, cg.height, kCVPixelFormatType_32BGRA, nil, &pb)
        guard let pb else { return false }
        CVPixelBufferLockBaseAddress(pb, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: cg.width, height: cg.height, bitsPerComponent: 8,
                          bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        c?.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        CVPixelBufferUnlockBaseAddress(pb, [])
        for i in 0..<(seconds * 30) {
            while !input.isReadyForMoreMediaData { try? await Task.sleep(nanoseconds: 5_000_000) }
            guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)) else { return false }
        }
        input.markAsFinished()
        await w.finishWriting()
        return w.status == .completed
    }


    // The vocal follower's rules, with heard words and no audio.
    // Soft loops. Off, a file plays as it is; a made copy is FADE shorter, the source's size, and its last
    // frame leads into its first (Beach Waves 3, 1080p, where this Mac has it).
    private static func softLoops(_ check: (String, Bool) -> Void) async {
        // A clip named through a linked folder is the same clip.
        do {
            let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent("softloop-link-\(UUID().uuidString.prefix(6))")
            let real = base.appendingPathComponent("Real"), link = base.appendingPathComponent("Link")
            try? fm.createDirectory(at: real, withIntermediateDirectories: true)
            fm.createFile(atPath: real.appendingPathComponent("clip.mov").path, contents: Data([0]))
            try? fm.createSymbolicLink(at: link, withDestinationURL: real)
            check("237.linkedFolder", SoftLoop.canonical(link.appendingPathComponent("clip.mov").path) == SoftLoop.canonical(real.appendingPathComponent("clip.mov").path))
            try? fm.removeItem(at: base)
        }
        // A looping background clip to test with: CUESCREENS_SOFTLOOP_CLIP=<path to a .mov or .mp4>; skipped without one.
        let src = NSString(string: ProcessInfo.processInfo.environment["CUESCREENS_SOFTLOOP_CLIP"] ?? "~/Movies/softloop-test.mov").expandingTildeInPath
        check("232.offPlaysOriginal", SoftLoop.shared.playablePath(src) == src)
        guard FileManager.default.fileExists(atPath: src) else { check("232.skippedNoClip", true); return }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("softloop-test-\(UUID().uuidString).mp4")
        let ok = await SoftLoop.makeSoftLoop(src: URL(fileURLWithPath: src), out: out, fade: SoftLoop.fade)
        check("232.made", ok)
        guard ok else { return }
        let a = AVURLAsset(url: URL(fileURLWithPath: src)), b = AVURLAsset(url: out)
        let da = (try? await a.load(.duration).seconds) ?? 0, db = (try? await b.load(.duration).seconds) ?? 0
        check("232.fadeShorter", abs((da - db) - SoftLoop.fade) < 0.15)
        let sa = try? await a.loadTracks(withMediaType: .video).first?.load(.naturalSize)
        let sb = try? await b.loadTracks(withMediaType: .video).first?.load(.naturalSize)
        check("232.sameSize", sa != nil && sa == sb)
        // The seam: the copy's last frame against its first, and against a frame 2 s before the end.
        let gen = AVAssetImageGenerator(asset: b); gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        func frame(_ t: Double) async -> [UInt8]? {
            guard let (img, _) = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)) else { return nil }
            let w = 64, h = 36
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let d = ctx.data else { return nil }
            return Array(UnsafeBufferPointer(start: d.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
        }
        func diff(_ x: [UInt8]?, _ y: [UInt8]?) -> Double {
            guard let x, let y, x.count == y.count else { return 999 }
            return Double(zip(x, y).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(x.count)
        }
        let first = await frame(0), last = await frame(db - 0.06), earlier = await frame(db - SoftLoop.fade - 0.06)
        check("232.seamless", diff(last, first) < diff(earlier, first) && diff(last, first) < 6)
        try? FileManager.default.removeItem(at: out)
    }

    // The playheads' times, and nothing shown when nothing timed is on the outputs.
    private static func playheads(_ check: (String, Bool) -> Void) {
        check("233.clock", PlayheadStrip.clock(0) == "0:00" && PlayheadStrip.clock(65.9) == "1:05" && PlayheadStrip.clock(3725) == "1:02:05")
        Live.shared.perform(.clearAll, source: "test")
        check("233.nothingTimed", PlayheadStrip.heads(live: Live.shared, deck: AudioDeck.shared, store: Store.shared).filter { $0.id != "music" }.isEmpty)
    }

    // A still screen isn't rendered or sent again for a sink that only needs a still now and then; others get every
    // frame. CueLights isn't shared to when it isn't open.
    private final class CountingSink: FrameSink, @unchecked Sendable {
        let every: Double?; private let lock = NSLock(); private var n = 0
        init(every: Double?) { self.every = every }
        var repeatStillEvery: Double? { every }
        var count: Int { lock.lock(); defer { lock.unlock() }; return n }
        func deliver(_ buffer: CVPixelBuffer) { lock.lock(); n += 1; lock.unlock() }
    }
    @MainActor private static func stillFrames(_ check: (String, Bool) -> Void) async {
        Live.shared.perform(.clearAll, source: "test")
        check("236.pictures", FrameCompositor.isStill(.still(CIImage.empty())) && FrameCompositor.isStill(.overlay(CIImage.empty(), videos: []))
              && !FrameCompositor.isStill(.camera("test:a")) && !FrameCompositor.isStill(.ndi(NDIFeed.shared)))
        let id = UUID()
        let a = FrameCompositor(screenID: id, width: 320, height: 180, frameRate: 30, keying: false)
        let b = FrameCompositor(screenID: id, width: 320, height: 180, frameRate: 30, keying: false)
        let still = CountingSink(every: 1), every = CountingSink(every: nil)
        a.add(still); b.add(every); a.start(); b.start()
        try? await Task.sleep(nanoseconds: 1_600_000_000)
        a.stop(); b.stop()
        check("236.stillSkipped", still.count >= 1 && still.count <= 4)
        check("236.everyFrame", every.count >= 30)
        check("236.noCueLightsNoShare", LightsShareOutputs.cueLightsRunning || LightsShareOutputs.shared.running.isEmpty)
    }

    // Renaming a presentation by its name (double-click in the library or the slide grid's title).
    /// Who set up a slide's cues and a macro's steps, the Changes list, and taking back one older change.
    private static func editModeChanges(_ check: (String, Bool) -> Void) {
        let store = Store.shared
        let p = Presentation(name: "Edit Mode Test", kind: .song, groups: [SlideGroup(name: "V", color: .white, slides: [.text("one"), .text("two")])])
        Store.withTestActing { store.update(p) }
        let sid = p.groups[0].slides[0].id
        // Claude adds a cue through the connector.
        let before = store.snapshot()
        Store.connectorActing = true
        store.editSlide(sid, in: p.id) { $0.actions = [.clearAll] }
        Store.connectorActing = false
        store.registerConnectorUndo(before, name: "Claude: a cue on Edit Mode Test")
        let cue = store.presentation(p.id)?.groups[0].slides[0]
        check("239.aiStamped", cue?.cuesBy == "ai" && cue?.actions == [.clearAll])
        let aiEntry = store.changes.last
        check("239.aiLogged", aiEntry?.who == .ai && aiEntry?.name == "Claude: a cue on Edit Mode Test")
        // Then someone at the Mac adds a macro.
        let m = Macro(name: "Edit Mode Test Macro", actions: [.stopAudio])
        Store.withTestActing { store.editShow { $0.macros.append(m) } }
        check("239.youStamped", store.show.macros.first { $0.id == m.id }?.stepsBy == "you")
        check("239.youLogged", store.changes.last?.who == .you && store.changes.last?.name == "Added the Edit Mode Test Macro macro")
        // Taking back Claude's older change leaves the newer macro alone.
        if let e = aiEntry {
            check("239.noLaterOverlap", store.laterChanges(over: e).isEmpty)
            store.revert(e)
            check("239.revertedOne", store.presentation(p.id)?.groups[0].slides[0].actions.isEmpty == true)
            check("239.keptLater", store.show.macros.contains { $0.id == m.id })
            check("239.markedUndone", store.changes.first { $0.id == e.id }?.undone == true && store.changes.last?.name.hasPrefix("Took back") == true)
        }
        if let look = store.show.looks.first {
            check("239.sentence", Action.setLook(look.id).sentence == "Every screen to the \(look.name) look" && Action.setLook(look.id).stepTag == "Look")
        }
        store.editShow { $0.macros.removeAll { $0.id == m.id } }
        store.delete(p.id)
    }

    private static func renameInPlace(_ check: (String, Bool) -> Void) {
        let store = Store.shared
        let p = Presentation(name: "Rename Me", kind: .song, groups: [SlideGroup(name: "V", color: .white, slides: [.text("x")])])
        store.update(p); store.saveNow()
        let dir = store.root.appendingPathComponent("Presentations")
        func has(_ f: String) -> Bool { FileManager.default.fileExists(atPath: dir.appendingPathComponent(f).path) }
        check("231.renamed", RenamableName.rename(p.id, to: "  Renamed Song  ") && store.presentation(p.id)?.name == "Renamed Song")
        store.saveNow()
        check("231.fileFollows", has("Renamed Song.json") && !has("Rename Me.json"))
        check("231.emptyKeeps", !RenamableName.rename(p.id, to: "   ") && store.presentation(p.id)?.name == "Renamed Song")
        check("231.sameIsNoChange", !RenamableName.rename(p.id, to: "Renamed Song"))
    }

    /// Security: what Claude sets up never sends off this Mac without the operator's yes, and the
    /// network rules for other computers.
    private static func securityGuards(_ check: (String, Bool) -> Void) async {
        let store = Store.shared
        let macro: [String: Any] = ["name": "Guard Test", "actions": [["http": ["method": "POST", "url": "https://guard-test.invalid/x", "body": "hi"]]]]
        var asked = ""
        let no = await AssistantTools.run("set_object", ["kind": "macro", "object": macro]) { q in asked = q; return false }
        check("sec.outboundAsked", asked.contains("guard-test.invalid"))
        check("sec.outboundRefusedUndone", no.isError && !store.show.macros.contains { $0.name == "Guard Test" })
        let yes = await AssistantTools.run("set_object", ["kind": "macro", "object": macro]) { _ in true }
        check("sec.outboundAllowedKept", !yes.isError && store.show.macros.contains { $0.name == "Guard Test" })
        var askedAgain = false
        _ = await AssistantTools.run("set_object", ["kind": "macro", "id": "Guard Test", "object": ["name": "Guard Test"]]) { _ in askedAgain = true; return true }
        check("sec.knownDestinationNotAskedAgain", !askedAgain)
        _ = await AssistantTools.run("delete_object", ["kind": "macro", "id": "Guard Test"]) { _ in true }
        // A new object may come with its own id in lower case: it is added under that id, and the same id
        // given again (any case) is refused as taken.
        let fresh = UUID()
        let added = await AssistantTools.run("set_object", ["kind": "macro", "object": ["id": fresh.uuidString.lowercased(), "name": "Id Case Test"]]) { _ in true }
        check("objects.lowercaseIdAdded", !added.isError && store.show.macros.contains { $0.id == fresh && $0.name == "Id Case Test" })
        let twin = await AssistantTools.run("set_object", ["kind": "macro", "object": ["id": fresh.uuidString.lowercased(), "name": "Id Case Twin"]]) { _ in true }
        check("objects.takenIdRefused", twin.isError && twin.text.contains("exists") && store.show.macros.filter { $0.id == fresh }.count == 1)
        _ = await AssistantTools.run("delete_object", ["kind": "macro", "id": fresh.uuidString]) { _ in true }
        var streamAsked = false
        let stream = await AssistantTools.run("broadcast", ["action": "status", "server": "rtmp://guard-test.invalid/live"]) { _ in streamAsked = true; return false }
        check("sec.streamServerAsked", streamAsked && Broadcast.shared.customServer != "rtmp://guard-test.invalid/live" && !stream.isError)
        check("sec.streamAddressRules", Broadcast.isStreamAddress("rtmp://a.example/live") && !Broadcast.isStreamAddress("file:/tmp/x")
              && !Broadcast.isStreamAddress("rtmp://a.example/live|file:/tmp/x") && !Broadcast.isStreamAddress("rtmp://a.example/[f=flv]x"))
        var readAsked = false
        _ = await AssistantTools.run("read_document", ["path": "~/.ssh/notes.txt"]) { _ in readAsked = true; return false }
        check("sec.hiddenFileAsked", readAsked)
        check("sec.documentsFree", DocumentText.isUsualPlace("~/Documents/Sermon.docx") && !DocumentText.isUsualPlace("~/Library/Keychains/x.txt"))
        let keep = store.show.control
        store.editShow { $0.control.allowRemoteControl = false; $0.control.allowedHosts = [] }
        // The real call (a setting named control), with a harmless port change alongside, so the check proves the
        // call reached the control settings and only the network keys were held back.
        let aiTry = await AssistantTools.run("set_object", ["kind": "setting", "id": "control", "object": ["value": [
            "allowRemoteControl": true, "allowedHosts": ["1.2.3.4"], "tcpPort": 57999]]]) { _ in true }
        check("sec.aiControlCallApplied", !aiTry.isError && store.show.control.tcpPort == 57999)
        check("sec.aiCantOpenNetwork", !store.show.control.allowRemoteControl && store.show.control.allowedHosts.isEmpty)
        NetAccess.update(store.show.control)
        check("sec.loopbackAlways", NetAccess.allows(host: "127.0.0.1") && NetAccess.allows(host: "::1"))
        check("sec.remoteOffRefused", !NetAccess.allows(host: "192.168.1.20"))
        var on = store.show.control; on.allowRemoteControl = true; on.allowedHosts = ["192.168.1.20"]
        NetAccess.update(on)
        check("sec.allowListed", NetAccess.allows(host: "::ffff:192.168.1.20") && !NetAccess.allows(host: "192.168.1.21"))
        check("sec.networkNoWindow", !TextCommand.run("window Finder", source: "TCP") && !TextCommand.run("camera", source: "HTTP"))
        // UDP sync can't act on the screens; its sender's address can be faked.
        let beforeUDP = Live.shared.stageMessage
        let udpCommand = try! JSONSerialization.data(withJSONObject: ["type": "command", "text": "stage UDP test"])
        PlaybackSync.shared.receive(udpCommand, from: nil, overUDP: true)
        check("sec.udpNoCommand", Live.shared.stageMessage == beforeUDP)
        PlaybackSync.shared.receive(udpCommand, from: nil)          // the same message from this app itself does act
        check("sec.syncCommandStillWorks", Live.shared.stageMessage == "UDP test")
        Live.shared.perform(.hideStageMessage, source: "Test")
        check("sec.udpConnectionOnly", PlaybackSync.connectionOnly == ["cue", "command"])
        // The web remote: five wrong passwords from one address lock that address out, and nobody else.
        PasswordGuard.reset()
        for _ in 0..<PasswordGuard.limit { PasswordGuard.failed("192.168.1.30") }
        check("sec.guessLockout", PasswordGuard.isLockedOut("::ffff:192.168.1.30") && !PasswordGuard.isLockedOut("192.168.1.31"))
        check("sec.guessLockoutEnds", !PasswordGuard.isLockedOut("192.168.1.30", now: Date().addingTimeInterval(PasswordGuard.lockout + 1)))
        PasswordGuard.reset()
        for _ in 0..<(PasswordGuard.limit - 1) { PasswordGuard.failed("192.168.1.32") }
        PasswordGuard.succeeded("192.168.1.32"); PasswordGuard.failed("192.168.1.32")
        check("sec.guessResetOnSuccess", !PasswordGuard.isLockedOut("192.168.1.32"))
        PasswordGuard.reset()
        check("sec.remoteNoLocalStorage", !RemotePage.html.contains("localStorage.setItem"))
        check("names.ndiPrefix", NDIOutputs.prefix == "Churchfront Screens ")
        check("names.remoteTitle", RemotePage.html.contains("<title>\(AppIdentity.name) Remote</title>"))
        await releaseReviewGuards(check)
        store.editShow { $0.control = keep }
        NetAccess.update(store.show.control)
    }

    /// The pre-release review's findings: every way around a guard gets the same answer as the direct way.
    private static func releaseReviewGuards(_ check: (String, Bool) -> Void) async {
        let store = Store.shared
        store.editShow { $0.control.allowRemoteControl = false; $0.control.allowedHosts = [] }
        NetAccess.update(store.show.control)

        // Sync: a Bonjour service name proves nothing about who answers, so it is never trusted by name.
        let service = NWConnection(to: .service(name: "Guard Test", type: "_cfplayback._tcp", domain: "local.", interface: nil), using: .tcp)
        check("sec.serviceNameNotTrusted", !NetAccess.allows(service))
        // This Mac's own network address counts as this Mac (Bonjour resolves an app here to it); others don't.
        let mine = NetAccess.localAddresses().first { !NetAccess.isLoopback($0) && !$0.hasPrefix("fe80") }
        check("sec.thisMacAddressLocal", mine.map { NetAccess.isThisMac($0) && NetAccess.allows(host: $0) } ?? true)
        check("sec.otherAddressRefused", !NetAccess.isThisMac("203.0.113.5") && !NetAccess.allows(host: "203.0.113.5"))

        // Network commands: a window or camera is refused however the command is worded.
        let win = WindowFeed.ref(bundleID: "", app: "guard-test-app", title: "")
        store.editShow { $0.media.append(win) }
        let wrapped = "go to media \(win.id.uuidString)"
        let parsed = CommandParser.parse(wrapped)
        check("sec.wrapperParsesToWindow", parsed.contains(where: TextCommand.capturesThisMac))
        check("sec.wrapperRefusedFromNetwork", !TextCommand.run(wrapped, source: "TCP") && !TextCommand.run("media\t\(win.id.uuidString)", source: "OSC"))
        check("sec.otherCommandsStillWork", !CommandParser.parse("go to slide 1").contains(where: TextCommand.capturesThisMac))
        store.editShow { $0.media.removeAll { $0.id == win.id } }

        // Files: importing (or attaching a chart) from a hidden folder asks first, like reading does.
        let hidden = FileManager.default.temporaryDirectory.appendingPathComponent(".guard-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        let note = hidden.appendingPathComponent("Guard Test Notes.txt")
        try? "Line one of a harmless test file".write(to: note, atomically: true, encoding: .utf8)
        let count = store.presentations.count
        var importAsked = false
        let imp = await AssistantTools.run("import_library", ["path": note.path]) { _ in importAsked = true; return false }
        check("sec.importAsksOutsideUsualPlaces", importAsked && imp.isError && store.presentations.count == count)
        var chartAsked = false
        _ = await AssistantTools.run("attach_chord_chart", ["presentation": "anything", "path": note.path]) { _ in chartAsked = true; return false }
        check("sec.chartAsksOutsideUsualPlaces", chartAsked)
        try? FileManager.default.removeItem(at: hidden)

        // Outbound: RossTalk is a destination like the rest, and a refused one leaves nothing behind.
        check("sec.rossTalkIsDestination", Action.sendRossTalk(host: "10.0.0.9", port: 7788, command: "GPI 1").destination == "RossTalk 10.0.0.9:7788")
        let ross: [String: Any] = ["name": "Ross Guard Test", "actions": [["sendRossTalk": ["host": "guard-test.invalid", "port": 7788, "command": "GPI 1"]]]]
        var rossAsked = ""
        let rossNo = await AssistantTools.run("set_object", ["kind": "macro", "object": ross]) { q in rossAsked = q; return false }
        check("sec.rossTalkAsked", rossAsked.contains("RossTalk guard-test.invalid:7788"))
        check("sec.rossTalkRefusedUndone", rossNo.isError && !store.show.macros.contains { $0.name == "Ross Guard Test" })

        // The Director address is the operator's to set, or Claude's with a yes.
        let dir = store.show.control.directorAddress
        _ = await AssistantTools.run("set_object", ["kind": "setting", "id": "control", "object": ["value": ["directorAddress": "198.51.100.7"]]]) { _ in true }
        check("sec.directorAddressOperatorOnly", store.show.control.directorAddress == dir)
        var dirAsked = false
        let dirNo = await AssistantTools.run("playback", ["action": "follow", "on": true, "director_address": "198.51.100.7"]) { _ in dirAsked = true; return false }
        check("sec.directorAddressAsked", dirAsked && dirNo.isError && store.show.control.directorAddress == dir)

        // Release tidy-up: no company folder baked in.
        check("names.noCompanyChartFolder", !(ChordCharts.defaultFolder?.path.contains("Dropbox-Churchfront") ?? false))
    }

    private static func vocalFollower(_ check: (String, Bool) -> Void) {
        let n = VocalFollower.normalise
        let song: [[String]] = [[],                                                          // 0 intro
            n("Spirit is my calm reflection\nThe Lamp on which I stand"),                    // 1 (10 words)
            n("When everything around me is moving\nI've never been more sure"),            // 2 (11 words)
            n("She can't She can't"),                                                           // 3 (4 words), then a blank
            [],                                                                               // 4 interlude
            n("Snow came and heat blew")]                                                     // 5
        func feed(_ f: inout VocalFollower, _ text: String, from t: Double = 0) -> [VocalFollower.Move] {
            n(text).enumerated().map { f.heard($0.element, at: t + Double($0.offset) * 0.4) }
        }
        // Out of the intro on the first sung words, then the flip at the second to last word, not before.
        var f = VocalFollower(slides: song, index: 0)
        let a = feed(&f, "spirit is")
        check("222.fromBlank", a.last == .go(1) && f.locked)
        let b = feed(&f, "my calm reflection the lamp on which", from: 1)
        check("222.notEarly", !b.contains { $0 != .none } && f.index == 1)
        check("222.flipSecondToLast", f.heard("i", at: 5) == .go(2))
        // Third to last as the setting.
        var g = VocalFollower(slides: song, index: 2, flipWords: 3)
        let c = feed(&g, "when everything around me is moving ive never been")
        check("222.flipThirdToLast", c.last == .go(3) && c.dropLast().allSatisfy { $0 == .none })
        // Before a blank: no flip on words; the blank after the singing stops (quiet 1.5 s), not while singing.
        var h = VocalFollower(slides: song, index: 3)
        let d = feed(&h, "she cant she cant", from: 10)
        check("222.holdBeforeBlank", d.allSatisfy { $0 == .none } && h.index == 3)
        check("222.holdWhileLoud", h.tick(now: 12.5, quiet: false) == .none)
        check("222.holdShortQuiet", h.tick(now: 12.2, quiet: true) == .none)
        check("222.blankAfterQuiet", h.tick(now: 13.0, quiet: true) == .go(4))
        var h2 = VocalFollower(slides: song, index: 3)
        _ = feed(&h2, "she cant she cant", from: 10)
        check("222.blankAfterLongHold", h2.tick(now: 17.5, quiet: false) == .go(4))
        // Out of the interlude on the next line's first words.
        let e = feed(&h, "snow came", from: 20)
        check("222.outOfInterlude", e.last == .go(5))
        // The singer is a slide ahead: re-lock forward; never back.
        var r = VocalFollower(slides: song, index: 1)
        _ = feed(&r, "spirit is my")
        let fwd = feed(&r, "when everything around", from: 2)
        check("222.relockForward", fwd.contains(.go(2)) && r.index == 2)
        let back = feed(&r, "spirit is my calm", from: 4)
        check("222.neverBack", back.allSatisfy { $0 == .none } && r.index == 2)
        // A recogniser's near miss still counts; a different word doesn't.
        check("222.nearMiss", VocalFollower.same("reflections", "reflection") && VocalFollower.same("everythin", "everything") && !VocalFollower.same("lamp", "ramp"))
        // Words missed in a line, then the next line heard half right ("we through inspiration").
        let ff: [[String]] = [n("That I put my hope in morning\nWhen it's always been my guide"),
                              n("We're grateful through inspiration\nSo why would we stop now"), n("We won't we won't")]
        var s = VocalFollower(slides: ff, index: 0)
        _ = feed(&s, "that i put my hope in morning")
        let skip = feed(&s, "my guide", from: 4)
        let on = feed(&s, "we through inspiration", from: 6)
        check("222.missedWordsStillFlip", skip.contains(.go(1)) || on.contains(.go(1)))
        check("222.relockLongWords", s.index >= 1)
        var s2 = VocalFollower(slides: ff, index: 0)
        _ = feed(&s2, "that i put my hope")
        check("222.distinctiveSkip", s2.heard("always", at: 3) == .none && s2.progress == 10)
        // Locked with the pace known, it flips by where the singer must be, without hearing the flip word.
        // Slide 1 has 11 words (flip at the 10th), sung at 0.6 s a word; at most two words guessed.
        var pr = VocalFollower(slides: song, index: 1); pr.pace = 0.6
        _ = n("spirit is my").enumerated().map { pr.heard($0.element, at: Double($0.offset) * 0.6) }
        check("228.capped", pr.tick(now: 2.0, quiet: false) == .none && pr.index == 1)
        _ = n("calm reflection the lamp on").enumerated().map { pr.heard($0.element, at: 1.8 + Double($0.offset) * 0.6) }
        check("228.predictedEarly", pr.tick(now: 4.5, quiet: false) == .none)
        check("228.predictedFlip", pr.tick(now: 5.4, quiet: false) == .go(2))
        check("228.newSlideWaits", pr.tick(now: 9.0, quiet: false) == .none && pr.index == 2)
        // A pause (nothing placed for longer than four words take): it waits for words.
        var pp = VocalFollower(slides: song, index: 1); pp.pace = 0.6
        _ = n("spirit is my calm reflection").enumerated().map { pp.heard($0.element, at: Double($0.offset) * 0.6) }
        check("228.pauseWaits", pp.tick(now: 2.4 + 3.2, quiet: true) == .none)
        // The last words are placed together. A guess sent again, or revised, doesn't move it twice; one
        // word that is in a slide further on doesn't jump there (slide 7 to 13 on "she").
        var g2 = VocalFollower(slides: song, index: 1)
        _ = g2.place(n("spirit is my"), at: 0)
        _ = g2.place(n("spirit is my"), at: 0.5)
        _ = g2.place(n("spirit is"), at: 0.6)
        check("229.revisionNoDouble", g2.progress == 3 && g2.index == 1)
        _ = g2.place(n("spirit is my calm"), at: 1.2)
        check("229.nextWord", g2.progress == 4)
        check("229.oneWordNoJump", g2.place(n("spirit is my calm she"), at: 1.8) == .none && g2.index == 1)
        // The refrain of Calm Reflection as a recogniser heard it (slides 11 to 17), placed as the app does, the
        // last eight words each time. Late settled words ("should she stop now") don't move it on; "can" is "can't";
        // a cut-off "f" is dropped; it never goes back and never races through the short slides.
        check("230.contraction", VocalFollower.same("can", "cant") && !VocalFollower.same("lamp", "ramp") && n("she can t f") == ["she", "can", "t"].filter { $0.count > 1 })
        let ffr: [[String]] = ["Since I placed my hope in Jesus\nShe's always been my guide", "She's thankful in every season\nSo why would She stop now",
            "She can't She can't\nShe can't stop", "She can't stop", "She can't She can't\nShe can't stop", "She can't stop",
            "Spirit is my calm reflection\nThe Lamp on which I stand"].map(n)
        func sing(_ f: inout VocalFollower, _ hist: inout [String], _ text: String, _ t: inout Double) -> [Int] {
            var moves: [Int] = []
            for w in n(text) {
                hist.append(w); t += 0.45
                if case .go(let j) = f.place(Array(hist.suffix(8)), at: t) { moves.append(j) }
                if case .go(let j) = f.tick(now: t, quiet: false) { moves.append(j) }
            }
            return moves
        }
        var rf = VocalFollower(slides: ffr, index: 1); rf.pace = 0.36
        var hist: [String] = [], tt = 0.0
        _ = sing(&rf, &hist, "shes thankful in every season so why would she", &tt)
        let late = sing(&rf, &hist, "should she stop now", &tt)
        check("230.lateWordsStay", late.count <= 1 && rf.index <= 2)
        let rest = sing(&rf, &hist, "she can she can she can f she can f she can she can she can stop she can stop spirit is my", &tt)
        check("230.inOrder", rest == rest.sorted() && Set(rest).count == rest.count && rf.index == 6)
        var cf = VocalFollower(slides: ffr, index: 1); cf.pace = 0.36
        var ch: [String] = [], ct = 0.0
        let clean = sing(&cf, &ch, "shes thankful in every season so why would she stop now she cant she cant she cant stop she cant stop she cant she cant she cant stop she cant stop spirit is my", &ct)
        check("230.cleanEverySlide", clean == [2, 3, 4, 5, 6])
        // The operator moves it: it follows from there.
        var o = VocalFollower(slides: song, index: 1)
        _ = feed(&o, "spirit is my")
        o.moved(to: 5)
        check("222.operatorWins", o.index == 5 && o.progress == 0)
    }


    /// The MIDI note map, the presentation API compatibility port and ProPresenter follow's parsing (
    /// Brought to the public app), with their safety: all off in a new library, the API port answers
    /// only its own paths and refuses web pages, and Claude can't switch the port on.
    private static func compatibility(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        let fresh = ControlSettings()
        check("compat.offByDefault", !fresh.midiMap.enabled && !fresh.proPresenterAPIEnabled && !fresh.proPresenterFollow)
        if let d = "{}".data(using: .utf8), let c = try? JSONDecoder().decode(ControlSettings.self, from: d) {
            check("compat.offWhenMissing", !c.midiMap.enabled && !c.proPresenterAPIEnabled && !c.proPresenterFollow)
        } else { check("compat.offWhenMissing", false) }
        let keep = store.show.control
        let keepMacros = store.show.macros, keepPlaylists = store.show.playlists

        // MIDI map
        let song = Presentation(name: "Compat Test Song", kind: .song, groups: [SlideGroup(name: "Verse", color: .white, slides: [.text("one"), .text("two"), .text("three")])])
        store.update(song)
        let pl = Playlist(name: "Compat Test", items: [PlaylistItem(kind: .header("Worship")), PlaylistItem(kind: .presentation(song.id))])
        let m1 = Macro(name: "Compat A", actions: [.stageMessage("A ran")])
        let m2 = Macro(name: "Compat B", actions: [.stageMessage("B ran")])
        store.editShow { s in
            s.playlists.append(pl); s.macros = [m2, m1] + s.macros
            s.control.midiMap = MIDIMap()
        }
        func note(_ n: Int, _ v: Int, ch: Int = 2) -> Bool {
            MIDIMapRunner.handle(MIDIService.Message(kind: .noteOn, channel: ch, number: n, value: v), source: "test")
        }
        check("compat.midiOffIgnored", !note(100, 127))
        store.editShow { $0.control.midiMap.enabled = true }
        check("compat.midiWrongChannel", !note(100, 127, ch: 1))
        check("compat.midiNoteOffIgnored", !note(100, 0))
        _ = note(117, store.playlistNumber(pl.id) ?? 0); _ = note(118, 2); _ = note(119, 3)
        try? await Task.sleep(nanoseconds: 200_000_000)
        check("compat.midiTriggersSlide", live.slide?.presentationID == song.id && live.slide?.index == 2)
        _ = note(101, 127)
        check("compat.midiClearSlide", live.slide == nil)
        check("compat.midiSelectMacroCollectionTaken", note(126, 1))   // still the map's note; macros are one list
        _ = note(127, 1)
        try? await Task.sleep(nanoseconds: 200_000_000)
        check("compat.midiMacroByPlace", live.stageMessage == "B ran")
        check("compat.midiMissingHandled", note(127, 50))
        store.editShow { $0.control.midiMap.channel = 5; $0.control.midiMap.notes["clearAll"] = 60 }
        check("compat.midiRemapped", note(60, 127, ch: 5) && !note(100, 127, ch: 5))

        // Presentation API port
        func req(_ path: String, method: String = "GET", headers: [String: String] = [:]) -> HTTPResponse {
            PresentationAPI.serve(HTTPRequest(method: method, path: path, query: [:], headers: headers, body: Data()))
        }
        check("compat.apiVersion", req("/version").status == 200)
        check("compat.apiNoRemoteAPI", req("/api/status").status == 404 && req("/remote").status == 404)
        check("compat.apiRefusesWebPages", req("/v1/trigger/next", headers: ["origin": "https://evil.example", "host": "127.0.0.1:50001"]).status == 403
              && req("/v1/trigger/next", headers: ["host": "evil.example"]).status == 403
              && req("/v1/trigger/next", headers: ["sec-fetch-site": "cross-site"]).status == 403)
        check("compat.apiTriggersSlide", req("/v1/presentation/\(song.id.uuidString)/1/trigger").status == 204 && live.slide?.index == 1)
        check("compat.apiStatusSlide", String(decoding: req("/v1/status/slide").body, as: UTF8.self).contains("two"))
        check("compat.apiGroup", req("/v1/presentation/Compat Test Song/group/verse/trigger").status == 204 && live.slide?.index == 0)
        check("compat.apiMacro", req("/v1/macro/Compat A/trigger").status == 204)
        live.perform(.clearAll, source: "test")
        store.editShow { $0.control.proPresenterAPIEnabled = false }
        _ = await AssistantTools.run("set_object", ["kind": "control", "object": ["proPresenterAPIEnabled": true, "proPresenterAPIPort": 1234]]) { _ in true }
        check("compat.aiCantOpenAPI", !store.show.control.proPresenterAPIEnabled && store.show.control.proPresenterAPIPort != 1234)

        // ProPresenter follow: reading the published API's answers
        let version = Data(#"{"name":"ProPresenter","host_description":"ProPresenter 21.4","api_version":"v1"}"#.utf8)
        check("compat.followReadsVersion", ProPresenterMirror.version(version)?.contains("ProPresenter") == true)
        check("compat.followNothingLive", ProPresenterMirror.live(Data(#"{"presentation_index":null}"#.utf8)) == nil)

        store.delete(song.id)
        store.editShow { s in s.control = keep; s.macros = keepMacros; s.playlists = keepPlaylists }
    }


    // MARK: Video and sound inputs

    /// Cameras run at the best format they have up to 1080p60, or the one picked in Settings.
    private static func cameraFormats(_ check: (String, Bool) -> Void) {
        let webcam = [CameraFormatOption(width: 1920, height: 1080, rates: [5...30]),
                      CameraFormatOption(width: 1920, height: 1080, rates: [60...60]),
                      CameraFormatOption(width: 1280, height: 720, rates: [5...60]),
                      CameraFormatOption(width: 3840, height: 2160, rates: [30...30])]
        let best = CameraFormats.pick(webcam, choice: nil)
        check("240.best1080p60", best?.index == 1 && best?.fps == 60)
        let ntsc = CameraFormats.pick([CameraFormatOption(width: 1920, height: 1080, rates: [5...59.94])], choice: nil)
        check("240.best5994", ntsc.map { abs($0.fps - 59.94) < 0.001 } == true)
        let chosen = CameraFormats.pick(webcam, choice: CameraFormatChoice(width: 1280, height: 720, fps: 30))
        check("240.chosen", chosen?.index == 2 && chosen?.fps == 30)
        let notOffered = CameraFormats.pick(webcam, choice: CameraFormatChoice(width: 2560, height: 1440, fps: 60))
        check("240.notOfferedFallsBack", notOffered?.index == 1 && notOffered?.fps == 60)
        let fast = CameraFormats.pick([CameraFormatOption(width: 1280, height: 720, rates: [120...120]),
                                       CameraFormatOption(width: 640, height: 480, rates: [30...30])], choice: nil)
        check("240.tooFastSkipped", fast?.index == 1 && fast?.fps == 30)
        let big = CameraFormats.pick([CameraFormatOption(width: 3840, height: 2160, rates: [30...30]),
                                      CameraFormatOption(width: 4096, height: 2160, rates: [24...24])], choice: nil)
        check("240.only4K", big?.index == 0 && big?.fps == 30)
        check("240.rates", CameraFormats.rates(webcam, width: 1920, height: 1080).first == 60
              && CameraFormats.rates(webcam, width: 1920, height: 1080).contains(30)
              && !CameraFormats.rates(webcam, width: 1920, height: 1080).contains(50))
        check("240.sizes", CameraFormats.sizes(webcam).map(\.width) == [3840, 1920, 1280])
        // Saved per camera on this Mac; "best" takes it back.
        CameraFormats.set(CameraFormatChoice(width: 1280, height: 720, fps: 30), for: "test:format")
        check("240.saved", CameraFormats.choice(for: "test:format") == CameraFormatChoice(width: 1280, height: 720, fps: 30))
        CameraFormats.set(nil, for: "test:format")
        check("240.cleared", CameraFormats.choice(for: "test:format") == nil)
        let names = CameraFeed.names([("a", "USB Video"), ("b", "USB Video"), ("c", "FaceTime HD Camera")])
        check("240.sameNames", names["a"] == "USB Video" && names["b"] == "USB Video 2" && names["c"] == "FaceTime HD Camera")
    }

    /// One capture per camera, shared by the media layer and fills; several cameras at once.
    @MainActor private static func sharedCameras(_ check: (String, Bool) -> Void) async {
        let a = MediaRef(path: "camera:test:a", kind: .camera, loop: true, muted: true)
        let b = MediaRef(path: "camera:test:b", kind: .camera, loop: true, muted: true)
        CameraFeed.shared.start(a)
        FillFeeds.shared.retain(a)
        FillFeeds.shared.retain(b)
        let capA = CameraCaptures.existing("test:a")
        check("241.oneSession", capA != nil && capA === CameraCaptures.capture("test:a") && capA?.holders == 2)
        check("241.twoAtOnce", CameraCaptures.existing("test:b")?.holders == 1 && Set(CameraCaptures.held.map(\.deviceID)).isSuperset(of: ["test:a", "test:b"]))
        check("241.mediaLayerFollows", CameraFeed.shared.deviceID == "test:a")
        // The media layer moves to camera b: a is still held by the fill, b by both.
        CameraFeed.shared.start(b)
        check("241.switch", capA?.holders == 1 && CameraCaptures.existing("test:b")?.holders == 2)
        CameraFeed.shared.stop()
        FillFeeds.shared.release(a)
        FillFeeds.shared.release(b)
        try? await Task.sleep(nanoseconds: 2_000_000_000)          // the fills' grace
        check("241.released", capA?.holders == 0 && CameraCaptures.existing("test:b")?.holders == 0)
        // A canvas playing a camera holds it while it's there.
        let cid = UUID()
        Live.shared.playOnCanvas(cid, MediaRef(path: "camera:test:canvas", kind: .camera, loop: true, muted: true))
        check("241.canvasHolds", CameraCaptures.existing("test:canvas")?.holders == 1)
        Live.shared.playOnCanvas(cid, nil)
        try? await Task.sleep(nanoseconds: 1_000_000_000 + UInt64(max(0, Store.shared.show.mediaTransition.seconds) * 1_000_000_000))
        check("241.canvasLetGo", CameraCaptures.existing("test:canvas")?.holders == 0)
    }

    /// A stage layout's camera tiles: saved, held by a stage output while it shows them, and cut through the
    /// drawn picture so the camera's frames show under it.
    @MainActor private static func stageCameraTiles(_ check: (String, Bool) -> Void) async {
        let store = Store.shared
        var layout = StageLayout(name: "Camera Tile Test")
        var tile = StageItem(kind: .camera, box: Box(x: 960, y: 0, w: 960, h: 540))
        tile.cameraID = "test:tile"
        layout.items = [StageItem(kind: .clock, box: Box(x: 0, y: 600, w: 600, h: 200)), tile]
        layout.background = RGBA(r: 0.2, g: 0.2, b: 0.2, a: 1)
        let data = try? JSONEncoder().encode(layout)
        let back = data.flatMap { try? JSONDecoder().decode(StageLayout.self, from: $0) }
        check("242.saved", back?.items.last?.kind == .camera && back?.items.last?.cameraID == "test:tile")
        check("242.tiles", FrameCompositor.cameraTiles(layout).map { $0.0 } == ["test:tile"])
        store.editShow { $0.stageLayouts.append(layout) }
        // The drawn picture has a hole where the camera goes, and the background everywhere else.
        if let cg = FrameCompositor.drawForTest(AnyView(OverlayStage(layout: layout)), scale: 0.25, designSize: layout.size) {
            func alpha(_ x: Int, _ y: Int) -> UInt8 {
                var px = [UInt8](repeating: 0, count: 4)
                let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                ctx?.draw(cg, in: CGRect(x: -x, y: -(cg.height - 1 - y), width: cg.width, height: cg.height))
                return px[3]
            }
            check("242.hole", alpha(cg.width * 3 / 4, cg.height / 4) == 0 && alpha(cg.width / 4, cg.height / 8) == 255)
        } else {
            check("242.hole", false)
        }
        // A stage screen's output holds the camera while it shows the layout.
        // Disable the fixture screen so the app's previews don't also hold its camera.
        let screen = ScreenConfig(name: "Camera Tile Stage", role: .stage, stageLayoutID: layout.id, enabled: false)
        store.editShow { $0.screens.append(screen) }
        Live.shared.stageLayouts[screen.id] = layout.id
        // Counted against what already holds it: with Show mode left on in this build's saved settings, the main
        // window's live preview of the new stage screen holds the camera too (as it should), so the output's own
        // hold is the difference.
        try? await Task.sleep(nanoseconds: 500_000_000)
        let before = CameraCaptures.existing("test:tile")?.holders ?? 0
        let c = FrameCompositor(screenID: screen.id, width: 320, height: 180, frameRate: 30, keying: false)
        c.start()
        try? await Task.sleep(nanoseconds: 500_000_000)
        check("242.outputHolds", (CameraCaptures.existing("test:tile")?.holders ?? 0) == before + 1)
        c.stop()
        check("242.outputLetsGo", (CameraCaptures.existing("test:tile")?.holders ?? 0) == before)
        Live.shared.stageLayouts[screen.id] = nil
        store.editShow { sh in sh.screens.removeAll { $0.id == screen.id }; sh.stageLayouts.removeAll { $0.id == layout.id } }
        // With the screen gone, nothing (a preview included) still holds its camera.
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        check("242.nothingLeftHolding", (CameraCaptures.existing("test:tile")?.holders ?? 0) == 0)
    }

    /// The record and stream sound takes the chosen channels of the input (13 and 14 of an XR18's 18).
    private static func audioChannels(_ check: (String, Bool) -> Void) {
        check("243.parse", AudioChannelPick.parse("13-14") == AudioChannelPick(mode: .pair, left: 13, right: 14)
              && AudioChannelPick.parse("1,4") == AudioChannelPick(mode: .pair, left: 1, right: 4)
              && AudioChannelPick.parse("mono 3") == AudioChannelPick(mode: .mono, left: 3, right: 0)
              && AudioChannelPick.parse("mono 3,4") == AudioChannelPick(mode: .mono, left: 3, right: 4)
              && AudioChannelPick.parse("channels 13 and 14") == AudioChannelPick(mode: .pair, left: 13, right: 14)
              && AudioChannelPick.parse("loud") == nil)
        let xr = AudioChannelPick(mode: .pair, left: 13, right: 14)
        check("243.fitted", xr.fitted(to: 18) == xr && xr.fitted(to: 2) == AudioChannelPick(mode: .pair, left: 2, right: 2)
              && AudioChannelPick().fitted(to: 1) == AudioChannelPick(mode: .pair, left: 1, right: 1))
        // The stream's sound is the app's own capture (the same chosen channels as the recording): ffmpeg only
        // passes the app's FLV on, never capturing or filtering sound itself.
        let args = Streamer.arguments(targets: ["rtmp://example.invalid/live/key"])
        check("243.streamArgs", args.contains("copy") && args.contains("pipe:0") && !args.contains("avfoundation") && !args.contains("-af")
              && !args.contains("rawvideo") && !args.contains("+nobuffer"))
        // 18 channels in, each channel's samples at (channel number) / 100: the recording gets 13 and 14.
        func sample(channels: Int, frames: Int, int16: Bool) -> CMSampleBuffer? {
            let bytesPer = int16 ? 2 : 4
            var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
                                                   mFormatFlags: (int16 ? kAudioFormatFlagIsSignedInteger : kAudioFormatFlagIsFloat) | kAudioFormatFlagIsPacked,
                                                   mBytesPerPacket: UInt32(channels * bytesPer), mFramesPerPacket: 1, mBytesPerFrame: UInt32(channels * bytesPer),
                                                   mChannelsPerFrame: UInt32(channels), mBitsPerChannel: UInt32(bytesPer * 8), mReserved: 0)
            var fmt: CMAudioFormatDescription?
            CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
            var data = Data()
            for _ in 0..<frames {
                for c in 0..<channels {
                    let v = Float(c + 1) / 100
                    if int16 { withUnsafeBytes(of: Int16(v * 32768)) { data.append(contentsOf: $0) } }
                    else { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
                }
            }
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil, customBlockSource: nil,
                                               offsetToData: 0, dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
            guard let block, let fmt else { return nil }
            _ = data.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count) }
            var sb: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: fmt, sampleCount: frames,
                                                                 presentationTimeStamp: CMTime(value: 7, timescale: 1), packetDescriptions: nil, sampleBufferOut: &sb)
            return sb
        }
        func stereo(_ sb: CMSampleBuffer?) -> [Float]? {
            guard let sb, let block = CMSampleBufferGetDataBuffer(sb),
                  let fmt = CMSampleBufferGetFormatDescription(sb), CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee.mChannelsPerFrame == 2 else { return nil }
            var out = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            _ = out.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            return out
        }
        let close = { (a: Float, b: Float) in abs(a - b) < 0.001 }
        let in18 = sample(channels: 18, frames: 64, int16: false)
        let pair = stereo(xr.stereo(from: in18!))
        check("243.pair", pair?.count == 128 && close(pair![0], 0.13) && close(pair![1], 0.14) && close(pair![126], 0.13) && close(pair![127], 0.14))
        check("243.timing", xr.stereo(from: in18!).map { CMSampleBufferGetPresentationTimeStamp($0) == CMTime(value: 7, timescale: 1) && CMSampleBufferGetNumSamples($0) == 64 } == true)
        let mono = stereo(AudioChannelPick(mode: .mono, left: 3, right: 4).stereo(from: in18!))
        check("243.mono", mono.map { close($0[0], 0.035) && close($0[1], 0.035) } == true)
        let int16 = stereo(AudioChannelPick(mode: .pair, left: 1, right: 4).stereo(from: sample(channels: 6, frames: 16, int16: true)!))
        check("243.int16", int16.map { close($0[0], 0.01) && close($0[1], 0.04) } == true)
        // Saved with the device.
        let b = Broadcast.shared
        let before = b.channelPicks
        b.channelPicks["test:xr18"] = xr
        let saved = UserDefaults.standard.data(forKey: "recordAudioChannels").flatMap { try? JSONDecoder().decode([String: AudioChannelPick].self, from: $0) }
        check("243.savedWithDevice", saved?["test:xr18"] == xr)
        b.channelPicks = before
    }

    /// Recordings go to the chosen folder; one that isn't there (an unplugged drive) is never made again in its place.
    @MainActor static func recordingsFolder(_ check: (String, Bool) -> Void) {
        let fm = FileManager.default
        let was = LibraryLocation.chosenRecordings
        check("244.default", was != nil || LibraryLocation.recordingsFolder == LibraryLocation.defaultRecordingsFolder)
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cs-rec-\(UUID().uuidString)")
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        LibraryLocation.setRecordings(tmp)
        check("244.chosen", LibraryLocation.recordingsFolder.path == tmp.path && !LibraryLocation.recordingsFolderMissing
              && (try? LibraryLocation.recordingsFolderForRecording(ask: false))?.path == tmp.path)
        let gone = tmp.appendingPathComponent("Unplugged Drive/Recordings")
        LibraryLocation.setRecordings(gone)
        check("244.missing", LibraryLocation.recordingsFolderMissing)
        var threw = false
        do { _ = try LibraryLocation.recordingsFolderForRecording(ask: false) } catch is LibraryLocation.RecordingsMissing { threw = true } catch {}
        check("244.missingThrows", threw)
        threw = false
        do { try Broadcast.shared.startRecording(ask: false) } catch { threw = true }
        check("244.noRecording", threw && !Broadcast.shared.recording && !fm.fileExists(atPath: gone.path))
        LibraryLocation.setRecordings(nil)
        check("244.backToDefault", LibraryLocation.chosenRecordings == nil && LibraryLocation.recordingsFolder == LibraryLocation.defaultRecordingsFolder)
        if let was { UserDefaults.standard.set(was, forKey: LibraryLocation.recordingsKey) }
        try? fm.removeItem(at: tmp)
    }

    /// The media bin's Show filter on Video keeps cameras and inputs (they are live video).
    private static func mediaBinInputs(_ check: (String, Bool) -> Void) {
        let cam = MediaRef(path: "camera:test:bin", kind: .camera, loop: true, muted: true)
        let ndi = MediaRef(path: "ndi:TEST (Cam)", kind: .ndi, loop: true, muted: true)
        let vid = MediaRef(path: "/tmp/clip.mov", kind: .video)
        let pic = MediaRef(path: "/tmp/still.png", kind: .image)
        let video = MediaPane.shown([cam, ndi, vid, pic], kind: .video, source: .bin)
        check("245.videoKeepsInputs", video.map(\.path) == [cam.path, ndi.path, vid.path])
        check("245.inputsUnfiltered", MediaPane.shown([cam, ndi], kind: .image, source: .inputs).count == 2
              && MediaPane.shown([cam, ndi], kind: .video, source: .inputs).count == 2)
        check("245.imageStill", MediaPane.shown([cam, vid, pic], kind: .image, source: .bin).map(\.path) == [pic.path])
    }


    /// The video input layer: a camera under the media that Clear All leaves up (unless the show says otherwise),
    /// that media covers and uncovers, that looks show or leave out, and that older shows' looks gain where they
    /// showed media.
    /// Media with see-through parts (a logo PNG on a transparent background) lets the video input show through
    /// them; solid media (a photo, a JPG, a solid color) still covers it. Checks what decides it, what get_now
    /// reports, and the pixels an output sends.
    @MainActor private static func transparentMediaOverInput(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        guard let screen = store.show.screens.first(where: { $0.role == .audience }),
              let li = store.show.looks.firstIndex(where: { $0.id == store.currentLook.id }) else {
            check("247.setup", false); return
        }
        let beforeLook = store.show.looks[li]
        live.perform(.clearAll, source: "test")
        live.perform(.clear(.videoInput), source: "test")
        store.editShow { $0.looks[li].screens[screen.id] = ScreenLook(layers: [.videoInput, .media, .slide]) }

        // Made-up pictures: a red square on a transparent background, and a solid blue one as PNG and JPEG.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("screens-transparent-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ name: String, type: String, draw: (CGContext) -> Void) -> MediaRef {
            let url = dir.appendingPathComponent(name)
            if let ctx = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0, space: FrameCompositor.sRGB,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.clear(CGRect(x: 0, y: 0, width: 320, height: 180))
                draw(ctx)
                if let img = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, img, nil)
                    CGImageDestinationFinalize(dest)
                }
            }
            return MediaRef(path: url.path, kind: .image)
        }
        let logo = write("logo.png", type: "public.png") { $0.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); $0.fill(CGRect(x: 110, y: 40, width: 100, height: 100)) }
        let solidPNG = write("solid.png", type: "public.png") { $0.setFillColor(red: 0, green: 0, blue: 1, alpha: 1); $0.fill(CGRect(x: 0, y: 0, width: 320, height: 180)) }
        let solidJPG = write("solid.jpg", type: "public.jpeg") { $0.setFillColor(red: 0, green: 0, blue: 1, alpha: 1); $0.fill(CGRect(x: 0, y: 0, width: 320, height: 180)) }
        check("247.coverage", !MediaCoverage.covers(logo) && MediaCoverage.covers(solidPNG) && MediaCoverage.covers(solidJPG)
              && MediaCoverage.covers(MediaRef(path: "#203040", kind: .color)) && !MediaCoverage.covers(MediaRef(path: "#20304080", kind: .color)))
        // A solid picture fitted inside the canvas with bars leaves the bars see-through.
        var fitted = solidJPG
        var fit = MediaAdjust()
        fit.scaling = .fit
        fit.zoom = 0.5
        fitted.adjust = fit
        check("247.fittedBarsShowThrough", !MediaCoverage.covers(fitted))

        // A green camera on the video input.
        let cam = MediaRef(path: "camera:test:transparent", kind: .camera, loop: true, muted: true)
        let capture = CameraCaptures.capture("test:transparent")
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 64, 36, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        if let buffer {
            FrameCompositor.context.render(CIImage(color: CIColor(red: 0, green: 1, blue: 0)), to: buffer,
                                           bounds: CGRect(x: 0, y: 0, width: 64, height: 36), colorSpace: FrameCompositor.sRGB)
        }
        live.perform(.playVideoInput(cam), source: "test")
        capture.setTestFrame(buffer)

        typealias Pixel = SIMD3<UInt8>
        func pixel(_ frame: CVPixelBuffer, _ x: Int, _ y: Int) -> Pixel? {
            guard CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(frame) else { return nil }
            let p = base.advanced(by: y * CVPixelBufferGetBytesPerRow(frame) + x * 4).assumingMemoryBound(to: UInt8.self)
            return Pixel(p[2], p[1], p[0])
        }
        func near(_ p: Pixel?, _ q: Pixel) -> Bool {
            guard let p else { return false }
            return zip([p.x, p.y, p.z], [q.x, q.y, q.z]).allSatisfy { abs(Int($0) - Int($1)) < 12 }
        }
        // A fresh output each time, so its first picture shows at once with no transition.
        func frame() -> CVPixelBuffer? {
            let c = FrameCompositor(screenID: screen.id, width: 320, height: 180, frameRate: 30, keying: false)
            c.refreshOverlay()
            return c.renderFrame()
        }
        func showing() -> Bool {
            ((AssistantTools.liveState()["video_input"] as? [String: Any])?["showing_on"] as? [String])?.contains(screen.name) == true
        }

        // The logo over the camera: the camera shows around it, and get_now says so.
        live.perform(.playMedia(logo), source: "test")
        let layers = live.bottomLayers(forScreen: screen.id)
        check("247.transparentShowsThrough", layers.media?.path == logo.path && layers.input?.path == cam.path)
        check("247.getNowTransparent", showing())
        let f1 = frame()
        check("247.outputCameraAroundLogo", f1.map { near(pixel($0, 10, 10), Pixel(0, 255, 0)) && near(pixel($0, 160, 90), Pixel(255, 0, 0)) } == true)

        // Solid media still covers it, as a PNG and as a JPEG.
        for (name, m) in [("PNG", solidPNG), ("JPG", solidJPG)] {
            live.perform(.playMedia(m), source: "test")
            check("247.solid\(name)Covers", live.bottomLayers(forScreen: screen.id).input == nil && !showing())
            check("247.outputSolid\(name)", frame().map { near(pixel($0, 10, 10), Pixel(0, 0, 255)) && near(pixel($0, 160, 90), Pixel(0, 0, 255)) } == true)
        }
        // A look without the video input leaves it out under a transparent logo too.
        live.perform(.playMedia(logo), source: "test")
        store.editShow { $0.looks[li].screens[screen.id] = ScreenLook(layers: [.media, .slide]) }
        check("247.lookExcludes", live.bottomLayers(forScreen: screen.id).input == nil
              && frame().map { near(pixel($0, 10, 10), Pixel(0, 0, 0)) } == true)

        live.perform(.clearAll, source: "test")
        live.perform(.clear(.videoInput), source: "test")
        capture.setTestFrame(nil)
        store.editShow { $0.looks[li] = beforeLook }
    }

    @MainActor private static func videoInputLayer(_ check: (String, Bool) -> Void) async {
        let store = Store.shared, live = Live.shared
        guard let screen = store.show.screens.first(where: { $0.role == .audience }),
              let li = store.show.looks.firstIndex(where: { $0.id == store.currentLook.id }) else {
            check("246.setup", false); return
        }
        let beforeLook = store.show.looks[li]
        let fade = { UInt64((live.mediaOverlap + 0.6) * 1_000_000_000) }
        live.perform(.clearAll, source: "test")
        live.perform(.clear(.videoInput), source: "test")
        store.editShow { $0.looks[li].screens[screen.id] = ScreenLook(layers: [.videoInput, .media, .slide]) }

        // The bottom of the stack, in order.
        check("246.order", Layer.allCases.first == .videoInput && Layer.allCases.dropFirst().first == .media && Layer.videoInput.title == "Video input")

        // A camera on the layer runs through the video input's own hold on the shared capture.
        let cam = MediaRef(path: "camera:test:input", kind: .camera, loop: true, muted: true)
        live.perform(.playVideoInput(cam), source: "test")
        check("246.plays", live.videoInput?.path == cam.path && live.media == nil && CameraFeed.input.deviceID == "test:input")
        check("246.oneHold", CameraCaptures.existing("test:input")?.holders == 1)
        // The media layer showing the same camera shares the capture.
        CameraFeed.shared.start(cam)
        check("246.sharedCapture", CameraCaptures.existing("test:input")?.holders == 2)
        CameraFeed.shared.stop()
        check("246.showsThrough", live.bottomPicture(forScreen: screen.id).map { $0.isVideoInput && $0.media.path == cam.path } == true)

        // Clear All and Clear to logo leave it up.
        live.perform(.clearAll, source: "test")
        check("246.clearAllLeavesIt", live.videoInput?.path == cam.path && CameraFeed.input.deviceID == "test:input")
        live.perform(.clearToLogo, source: "test")
        check("246.clearToLogoLeavesIt", live.videoInput?.path == cam.path)
        live.perform(.clearAll, source: "test")

        // Media covers it and uncovers it.
        let color = MediaRef(path: "#203040", kind: .color)
        live.perform(.playMedia(color), source: "test")
        check("246.mediaCovers", live.bottomPicture(forScreen: screen.id).map { !$0.isVideoInput && $0.media.path == color.path } == true
              && live.videoInput?.path == cam.path)
        live.perform(.clear(.media), source: "test")
        check("246.mediaUncovers", live.bottomPicture(forScreen: screen.id)?.isVideoInput == true)

        // Looks: one without the layer doesn't show it; one with it but without media shows it under media.
        store.editShow { $0.looks[li].screens[screen.id] = ScreenLook(layers: [.media, .slide]) }
        check("246.lookExcludes", live.bottomPicture(forScreen: screen.id) == nil)
        store.editShow { $0.looks[li].screens[screen.id] = ScreenLook(layers: [.videoInput, .slide]) }
        live.perform(.playMedia(color), source: "test")
        check("246.lookIncludes", live.bottomPicture(forScreen: screen.id)?.isVideoInput == true)
        live.perform(.clear(.media), source: "test")
        // A song on a words-only key leaves it out with the media.
        store.editShow { $0.looks[li].screens[screen.id] = ScreenLook(layers: [.videoInput, .media, .slide], songsWordsOnly: true) }
        let song = Presentation(name: "Input Key Song", kind: .song, groups: [SlideGroup(name: "V", color: .white, slides: [.text("la")])])
        store.update(song)
        live.perform(.triggerSlide(presentation: song.id, index: 0), source: "test")
        check("246.wordsOnlyLeavesItOut", !store.liveLook(for: screen.id).layers.contains(.videoInput))
        live.perform(.clear(.slide), source: "test")
        store.editShow { $0.looks[li].screens[screen.id] = ScreenLook(layers: [.videoInput, .media, .slide]) }

        // get_now says what it plays and where.
        let now = AssistantTools.liveState()["video_input"] as? [String: Any]
        check("246.getNow", (now?["source"] as? String) != nil && (now?["showing_on"] as? [String])?.contains(screen.name) == true)
        // The engine's copy carries it.
        check("246.engineState", ScreensState(live).videoInput?.path == cam.path && ScreensState(live).showsAnything)

        // Its own clear takes it down, and lets the camera go after the fade.
        live.perform(.clear(.videoInput), source: "test")
        check("246.clearStops", live.videoInput == nil && live.bottomPicture(forScreen: screen.id) == nil)
        try? await Task.sleep(nanoseconds: fade())
        check("246.cameraLetGo", CameraFeed.input.deviceID == nil && (CameraCaptures.existing("test:input")?.holders ?? 0) == 0)

        // Clear all and Clear to logo never take it down, from any route (F1, the menu, a command), even for a
        // show saved when a setting could make them: operators keep the camera up through Clear All.
        live.perform(.playVideoInput(cam), source: "test")
        live.perform(KeyControl.clearKeys[122] ?? .next, source: "key")
        check("246.clearAllKeepsIt", live.videoInput?.path == cam.path)
        live.perform(.clearToLogo, source: "test")
        check("246.clearToLogoKeepsIt", live.videoInput?.path == cam.path)
        for cmd in ["clear all", "clear", "logo"] {
            for a in CommandParser.parse(cmd) { live.perform(a, source: "test") }
        }
        check("246.clearCommandsKeepIt", live.videoInput?.path == cam.path)
        let oldSetting = try? JSONDecoder().decode(ShowConfig.self, from: Data(#"{"clearAllClearsVideoInput": true}"#.utf8))
        check("246.oldSettingLoads", oldSetting != nil)
        check("246.noKeyClearsIt", !KeyControl.clearKeyMap.contains { $0.action == .clear(.videoInput) })
        live.perform(.clear(.videoInput), source: "test")

        // A file asked onto the video input goes to the media layer, its only place.
        live.perform(.playVideoInput(color), source: "test")
        check("246.fileToMedia", live.videoInput == nil && live.media?.path == color.path)
        live.perform(.clearAll, source: "test")

        // Commands and the tools' names for the layer.
        check("246.clearCommand", CommandParser.parse("clear input") == [.clear(.videoInput)] && CommandParser.parse("clear video input") == [.clear(.videoInput)]
              && CommandParser.parse("clear video") == [.clear(.media)])
        let onMedia = CommandParser.layerSuffix("Cam 1 on media"), onInput = CommandParser.layerSuffix("Zoom on the video input")
        check("246.layerSuffix", onMedia.0 == "Cam 1" && onMedia.1 == .media && onInput.0 == "Zoom" && onInput.1 == .videoInput
              && CommandParser.layerSuffix("Front").1 == nil && CommandParser.layerSuffix("on media").0.isEmpty)
        check("246.toolNames", AssistantTools.layer(named: "video") == .videoInput && AssistantTools.layer(named: "video_input") == .videoInput
              && AssistantTools.layer(named: "media") == .media && AssistantTools.layer(named: "overlays") == .props)
        check("246.binClick", MediaPane.click(cam) == .playVideoInput(cam) && MediaPane.click(color) == .playMedia(color)
              && MediaPane.click(NDIFeed.ref(for: "TEST (Cam)")).isVideoInputPlay)
        // From the network a camera stays refused, on either layer.
        check("246.networkRefused", TextCommand.capturesThisMac(.playVideoInput(cam)))

        // Older shows: each look gains the layer wherever it showed media, once.
        let a = UUID(), b = UUID()
        let old = """
        {"looks": [{"id": "\(UUID().uuidString)", "name": "Old", "screens": ["\(a.uuidString)", {"layers": ["media", "slide"]}, "\(b.uuidString)", {"layers": ["slide"]}]}]}
        """
        let decoded = try? JSONDecoder().decode(ShowConfig.self, from: Data(old.utf8))
        check("246.oldShowLoads", decoded?.looks.count == 1 && decoded?.videoInputLooks == true)
        check("246.oldLookGainsIt", decoded?.looks.first?.look(for: a).layers == [.videoInput, .media, .slide]
              && decoded?.looks.first?.look(for: b).layers == [.slide])
        // Saved again, a look that leaves it out keeps it out.
        var saved = decoded ?? ShowConfig()
        if !saved.looks.isEmpty { saved.looks[0].screens[a]?.layers.remove(.videoInput) }
        let again = (try? JSONEncoder().encode(saved)).flatMap { try? JSONDecoder().decode(ShowConfig.self, from: $0) }
        check("246.newLookKept", again?.looks.first?.look(for: a).layers == [.media, .slide])
        // An old action and an old engine state still read.
        var oldState = (try? JSONEncoder().encode(ScreensState(live))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        oldState.removeValue(forKey: "videoInput")
        let oldData = (try? JSONSerialization.data(withJSONObject: oldState)) ?? Data()
        check("246.oldEngineState", !oldState.isEmpty && (try? JSONDecoder().decode(ScreensState.self, from: oldData))?.videoInput == nil
              && (try? JSONDecoder().decode(ScreensState.self, from: oldData)) != nil)
        let action = (try? JSONEncoder().encode(Action.playVideoInput(cam))).flatMap { try? JSONDecoder().decode(Action.self, from: $0) }
        check("246.actionSaves", action == .playVideoInput(cam))

        store.editShow { $0.looks[li] = beforeLook }
    }

    // The UX review's quick wins: ProPresenter 7's clear keys, Show mode's locked controls, the renamed words
    // with the old ones still working, plain errors, and test copies that never open ports.
    /// Show's right-column tab, Edit's tab and Show's lower panel tab reopen as the operator left them. A relaunch
    /// is a fresh UIState reading what the last one saved, then the launch step that checks Show's tab is still in
    /// the row.
    private static func tabsKeptBetweenLaunches(_ check: (String, Bool) -> Void) {
        let ui = UIState.shared, store = Store.shared
        let wasTab = ui.showTab, wasOrder = ui.showTabOrder, wasEdit = ui.editTab, wasBottom = ui.bottom
        let wasCameras = store.show.cameraSettings.enabled
        defer {
            store.editShow { $0.cameraSettings.enabled = wasCameras }
            ui.showTabOrder = wasOrder; ui.showTab = wasTab; ui.editTab = wasEdit; ui.bottom = wasBottom
        }
        func relaunch() -> UIState { let u = UIState(); u.restoreShowTab(); return u }
        ui.showTabOrder = UIState.ShowTab.allCases

        // Restored: the tab picked last, not Messages.
        ui.showTab = .timers
        check("tabsKept.show.restored", relaunch().showTab == .timers)
        ui.showTab = .macros
        check("tabsKept.show.restoredAgain", relaunch().showTab == .macros)
        check("tabsKept.show.noSavedOpensFirst", UIState.ShowTab.restored(nil, visible: [.props, .messages]) == .props
              && UIState.ShowTab.restored("Nonsense", visible: [.timers, .messages]) == .timers)

        // Fallback: Cameras saved, camera control off at launch: the first tab in the operator's order.
        store.editShow { $0.cameraSettings.enabled = true }
        ui.showTab = .cameras
        check("tabsKept.show.camerasRestored", relaunch().showTab == .cameras)
        store.editShow { $0.cameraSettings.enabled = false }
        ui.showTabOrder = TabOrder.move(.props, onto: .messages, in: UIState.ShowTab.allCases)
        ui.showTab = .cameras
        let fell = relaunch()
        check("tabsKept.show.missingFallsBackToFirst", fell.showTab == .props && UIState.ShowTab.visible.first == .props)
        check("tabsKept.show.restoredHelper", UIState.ShowTab.restored("Cameras", visible: [.timers, .messages]) == .timers)
        store.editShow { $0.cameraSettings.enabled = true }

        // Reorder, then relaunch: the choice follows the tab, not its place in the row.
        ui.showTabOrder = UIState.ShowTab.allCases
        ui.showTab = .timers   // second in the row
        ui.showTabOrder = TabOrder.move(.timers, onto: .sync, in: ui.showTabOrder)   // dragged to the end
        let moved = relaunch()
        check("tabsKept.show.reorderFollowsTab", moved.showTab == .timers && moved.showTabOrder.last == .timers
              && moved.showTabOrder.firstIndex(of: .timers) != 1)
        ui.showTabOrder = TabOrder.move(.macros, onto: .messages, in: ui.showTabOrder)   // another tab takes the front
        check("tabsKept.show.reorderKeepsChoice", relaunch().showTab == .timers)

        // Edit's tab and the lower panel's tab were kept already; they still are.
        ui.editTab = .props
        check("tabsKept.edit.restored", UIState().editTab == .props)
        ui.bottom = .bibles
        check("tabsKept.lower.restored", UIState().bottom == .bibles)
    }

    private static func quickWins(_ check: (String, Bool) -> Void) {
        // Clear keys on ProPresenter 7's layout (its public "Keyboard Shortcuts in ProPresenter" article).
        let keys = KeyControl.clearKeys
        check("qw.keys.f1All", keys[122] == .clearAll)
        check("qw.keys.f2Slide", keys[120] == .clear(.slide))
        check("qw.keys.f3Media", keys[99] == .clear(.media))
        check("qw.keys.f4Props", keys[118] == .clear(.props))
        check("qw.keys.f5Audio", keys[96] == .stopAudio)
        check("qw.keys.f6Messages", keys[97] == .clear(.messages))
        check("qw.keys.f7Announcements", keys[98] == .clear(.announcements))
        check("qw.keys.f12Logo", keys[111] == .clearToLogo)
        check("qw.keys.count", keys.count == 8 && KeyControl.clearKeyMap.count == 8)
        check("qw.keys.names", KeyControl.clearKeyMap.map(\.key) == ["F1", "F2", "F3", "F4", "F5", "F6", "F7", "F12"])
        check("qw.keys.buttonLabels", KeyControl.key(for: .clear(.messages)) == "F6" && KeyControl.key(for: .clearToLogo) == "F12"
              && KeyControl.key(for: .stopAudio) == "F5" && KeyControl.key(for: .clear(.videoInput)) == nil)
        // The hard rule: no clear key, Clear all included, ever takes the video input (camera) layer down.
        check("qw.keys.neverVideoInput", !keys.values.contains(.clear(.videoInput)))
        check("qw.keys.menuTitle", KeyControl.clearKeyMap.last?.menuTitle == "Clear to Logo")

        // Test copies: any CUESCREENS_*TEST variable skips the control services and the connector.
        check("qw.testCopy.named", AppLaunch.isTestCopy(["CUESCREENS_BUGFIXTEST": "/tmp/x.json"]))
        check("qw.testCopy.anyNew", AppLaunch.isTestCopy(["CUESCREENS_SOMETHINGNEWTEST": "1"]))
        check("qw.testCopy.snapshot", AppLaunch.isTestCopy(["CUESCREENS_SNAPSHOT": "/tmp/shots"]))
        check("qw.testCopy.notLibrary", !AppLaunch.isTestCopy(["CUESCREENS_LIBRARY": "/tmp/lib", "HOME": "/Users/x"]))

        // Show mode's standard locks the Look menu and the Outputs switch in place instead of hiding them.
        check("qw.show.lookLocked", ShowProfile().state(.lookMenu) == .locked)
        check("qw.show.outputsLocked", ShowProfile().state(.outputsSwitch) == .locked)
        check("qw.show.screensStillHidden", ShowProfile().state(.screensButton) == .hidden)

        // Props, everywhere on screen; the old word still works in commands, so Companion buttons keep working.
        check("qw.props.titles", Layer.props.title == "Props" && UIState.Tool.props.rawValue == "Props" && ShowGate.overlays.title == "Props")
        check("qw.props.clearAlias", CommandParser.parse("clear overlays") == [.clear(.props)] && CommandParser.parse("clear props") == [.clear(.props)]
              && CommandParser.parse("clear overlay") == [.clear(.props)])
        check("qw.props.layerAlias", AssistantTools.layer(named: "props") == .props && AssistantTools.layer(named: "overlays") == .props)
        check("qw.props.helpKeys", HelpView.keyRows.contains { $0.0 == "F4" && $0.1.contains("props") }
              && HelpView.keyRows.contains { $0.0 == "F12" } && HelpView.keyRows.contains { $0.0 == "Command M" && $0.1.contains("Minimize") })
        check("qw.schedule.name", UIState.Bottom.clock.rawValue == "Schedule")

        // One name for the Design area, which replaced the Looks, Themes and Stage window and its Settings link page.
        check("qw.design.title", DesignWindow.title == "Design" && !SettingsView.Page.allCases.contains { $0.rawValue == "looks" })

        // Plain errors, never the system's NWError text.
        let inUse = PlainNetworkError.describe(NWError.posix(.EADDRINUSE), port: 57134)
        check("qw.errors.portInUse", inUse.hasPrefix("Port 57134 is in use by another app") && !inUse.contains("NWError"))
        check("qw.errors.refused", PlainNetworkError.describe(NWError.posix(.ECONNREFUSED)).contains("refused"))
        check("qw.errors.posix", PlainNetworkError.describe(POSIXError(.EADDRINUSE), port: 8080).hasPrefix("Port 8080"))

        // Setup, Video out: no card connected reads 0 cards, matching "No Blackmagic card found".
        check("qw.hardware.none", VideoOutPage.cardsFound(devices: 0, layoutCards: 1) == 0)
        check("qw.hardware.some", VideoOutPage.cardsFound(devices: 2, layoutCards: 1) == 1)

        // The Font menu always names the font in use, the default face included.
        check("qw.font.listed", TextStyleEditor.choices(for: "Figtree", families: ["Helvetica"]) == ["Figtree", "Helvetica"]
              && TextStyleEditor.choices(for: "Helvetica", families: ["Helvetica"]) == ["Helvetica"])
        check("qw.font.label", TextStyleEditor.label("Figtree", families: []) == "Figtree (default)"
              && TextStyleEditor.label("Gone Sans", families: ["Helvetica"]) == "Gone Sans (not on this Mac)"
              && TextStyleEditor.label("Helvetica", families: ["Helvetica"]) == "Helvetica")
    }

    // Section keys follow ProPresenter's layout and find one exact section each.
    private static func sectionHotkeys(_ check: (String, Bool) -> Void) async {
        typealias S = SectionHotkeys.Section
        let sec = SectionHotkeys.section(named:)
        // Names: number, plain is 1, case, spacing and hyphens; sections with no key.
        check("sk.name.verse1", sec("Verse 1") == S(kind: "verse", number: 1))
        check("sk.name.plainVerse", sec("Verse") == S(kind: "verse", number: 1))
        check("sk.name.case", sec("vERSE 3") == S(kind: "verse", number: 3) && sec("CHORUS") == S(kind: "chorus", number: 1))
        check("sk.name.noSpace", sec("Chorus2") == S(kind: "chorus", number: 2))
        let pre = S(kind: "prechorus", number: 1)
        check("sk.name.preChorus", ["Pre-Chorus", "PreChorus", "Pre Chorus", "pre-chorus", "PRE CHORUS"].allSatisfy { sec($0) == pre })
        check("sk.name.finalChorus", sec("Final Chorus") == nil)
        check("sk.name.others", sec("Verse 2b") == nil && sec("Interlude") == nil && sec("Tag 2") == nil && sec("Tag") == S(kind: "tag", number: 1))
        // The key map.
        let k = SectionHotkeys.keys
        check("sk.keys.verses", ["a", "s", "d", "f", "g", "h"].enumerated().allSatisfy { k[$0.element] == S(kind: "verse", number: $0.offset + 1) })
        check("sk.keys.choruses", k["c"] == S(kind: "chorus", number: 1) && k["x"] == S(kind: "chorus", number: 2) && k["z"] == S(kind: "chorus", number: 3))
        check("sk.keys.bridges", k["b"] == S(kind: "bridge", number: 1) && k["n"] == S(kind: "bridge", number: 2) && k["m"] == S(kind: "bridge", number: 3))
        check("sk.keys.singles", k["p"] == pre && k["t"]?.kind == "tag" && k["i"]?.kind == "intro" && k["e"]?.kind == "ending" && k["o"]?.kind == "outro")
        check("sk.keys.noV", k["v"] == nil)

        // A song: Intro, Verse 1, Chorus, Verse 2, Pre Chorus, Chorus 2, Final Chorus, played Intro V1 C V2 PC C2 V1 Final.
        let store = Store.shared, live = Live.shared, ui = UIState.shared
        func g(_ n: String, _ count: Int = 2) -> SlideGroup { SlideGroup(name: n, color: .white, slides: (0..<count).map { slide("\(n) \($0)") }) }
        let intro = g("Intro", 1), v1 = g("Verse 1"), c1 = g("Chorus"), v2 = g("verse 2"), pc = g("Pre Chorus"), c2 = g("Chorus 2"), fin = g("Final Chorus")
        var p = Presentation(name: "Section Keys Song", kind: .song, groups: [intro, v1, c1, v2, pc, c2, fin])
        let arr = Arrangement(name: "Sung", groupIDs: [intro.id, v1.id, c1.id, v2.id, pc.id, c2.id, v1.id, fin.id])
        p.arrangements = [arr]; p.arrangementID = arr.id
        store.update(p)
        let o = p.ordered()
        func start(_ grp: SlideGroup, _ nth: Int = 0) -> Int? { o.filter { $0.group.id == grp.id && $0.slideIndex == 0 }[safe: nth]?.index }
        let t = { (key: String, after: Int) in SectionHotkeys.target(k[key]!, in: o, after: after) }
        check("sk.target.first", t("a", -1) == start(v1) && t("c", -1) == start(c1) && t("x", -1) == start(c2) && t("s", -1) == start(v2))
        check("sk.target.nextAfterLive", t("a", start(c1)!) == start(v1, 1))
        check("sk.target.wraps", t("a", start(v1, 1)!) == start(v1))
        check("sk.target.preChorus", t("p", -1) == start(pc) && t("i", -1) == start(intro))
        check("sk.target.missing", t("z", -1) == nil && t("b", -1) == nil && t("e", -1) == nil && t("o", -1) == nil && t("h", -1) == nil)
        // A song whose only chorus is "Chorus 2": C doesn't find it, X does.
        let only2 = [PlaySlide(index: 0, groupIndex: 0, slideIndex: 0, group: g("Chorus 2"), slide: slide("x"))]
        check("sk.target.chorus2NotC", SectionHotkeys.target(k["c"]!, in: only2, after: -1) == nil && SectionHotkeys.target(k["x"]!, in: only2, after: -1) == 0)

        // Through the engine: live on Verse 1.
        live.perform(.triggerSlide(presentation: p.id, index: start(v1)!), source: "test")
        live.jumpToSection(k["c"]!, source: "test")
        check("sk.live.chorus", live.slide?.index == start(c1) && live.slide?.presentationID == p.id)
        live.jumpToSection(k["x"]!, source: "test")
        check("sk.live.chorus2", live.slide?.index == start(c2))
        live.jumpToSection(k["z"]!, source: "test")
        check("sk.live.missingStays", live.slide?.index == start(c2))
        live.jumpToSection(k["a"]!, source: "test")
        check("sk.live.verse1Next", live.slide?.index == start(v1, 1))

        // Through the key handler on the operator window: letters jump; typing in a text field doesn't.
        let wasShow = ui.showMode, wasTab = ui.editTab
        ui.mode = .operate
        if let w = NSApp.windows.first(where: { $0.title == TestCopy.mainWindowTitle }) {
            func key(_ c: String, _ code: UInt16) -> Bool {
                let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber,
                                         context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!
                return KeyControl.shared.handle(e)
            }
            w.makeFirstResponder(nil)
            live.perform(.triggerSlide(presentation: p.id, index: start(intro)!), source: "test")
            check("sk.key.s", key("s", 1) && live.slide?.index == start(v2))
            check("sk.key.p", key("p", 35) && live.slide?.index == start(pc))
            check("sk.key.missingSwallowed", key("m", 46) && live.slide?.index == start(pc))
            check("sk.key.vUnbound", !key("v", 9) && live.slide?.index == start(pc))
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
            w.contentView?.addSubview(field)
            w.makeFirstResponder(field)
            check("sk.key.typingIgnored", w.firstResponder is NSTextView && !key("c", 8) && live.slide?.index == start(pc))
            w.makeFirstResponder(nil)
            field.removeFromSuperview()
        } else {
            check("sk.key.mainWindow", false)
        }
        ui.showMode = wasShow; ui.editTab = wasTab
        live.perform(.clear(.slide), source: "test")
        store.delete(p.id)
    }
}
private extension Action {
    var isVideoInputPlay: Bool { if case .playVideoInput = self { return true } else { return false } }
}
#endif
