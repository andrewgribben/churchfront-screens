import SwiftUI

/// Everything one screen shows, layer by layer, following the current look.
/// Layers stack bottom to top: video input, media, slide, announcements, props, messages.
/// The video input layer sits under the media layer and changes with the media layer's fades: solid media (a
/// photo, a video) covers it, and media with see-through parts (a logo on a transparent background) is drawn
/// over it, so the camera shows through those parts (`Live.bottomLayers`).
struct ScreenComposite: View {
    var screenID: UUID
    @State private var live = Live.shared
    @State private var store = Store.shared

    var body: some View {
        let screen = store.show.screens.first { $0.id == screenID }
        Group {
            if let screen, screen.role == .stage {
                let layout = store.effectiveStageLayout(for: screen)
                StageComposite(layout: layout, background: stageMatte(for: screen, layout: layout))
            } else {
                audience
            }
        }
        .environment(\.screenContext, screenID)
    }

    private func stageMatte(for screen: ScreenConfig, layout: StageLayout) -> Color {
        if case .ndi = screen.output { return .black }
        return layout.background.color
    }

    private var audience: some View {
        let look = store.liveLook(for: screenID)
        // A screen on a canvas shows its slice of the canvas's media; otherwise the main media layer.
        let screen = store.show.screens.first { $0.id == screenID }
        let fade = Animation.easeInOut(duration: (screen?.slideTransition ?? store.show.slideTransition).seconds)
        let canvas = store.mediaCanvas(forScreen: screen?.id)
        let layers = live.bottomLayers(look: look, canvas: canvas)
        let bottom = layers.media == nil && layers.input == nil ? nil : BottomPictures(media: layers.media, input: layers.input)
        let ownCanvasMedia = canvas.map { live.canvasMedia[$0.id] != nil } ?? false
        let slideShown = slideItem(look)
        let announce = announcementItem(look)
        return ZStack {
            Color.black
            // The media layer covers the whole screen whatever its shape; the
            // words and overlays below stay on the 1920 by 1080 design, fitted.
            CanvasCover {
                // Each layer changes with its own transition.
                // The video input and the media over it change as one picture, so a logo coming in or going
                // out over the camera fades just the logo: the camera underneath stays whole throughout.
                LayerTransition(key: bottom?.key, item: bottom,
                                transition: ownMedia ?? live.mediaTransitionNow, opaque: true) { b in
                    ZStack {
                        if let v = b.input { MediaLayerView(media: v) }
                        if let m = b.media {
                            if let canvas {
                                CanvasPartView(media: m, canvas: canvas, part: screen?.canvasPart ?? CanvasPart(), ownMedia: ownCanvasMedia)
                            } else {
                                MediaLayerView(media: m, usesLivePlayer: m.id != store.show.logo?.id || live.media != nil)
                            }
                        }
                    }
                }
            }
            CanvasFit(background: .clear) {
            ZStack(alignment: .topLeading) {
                // A theme's background is what shows when there's no media: it
                // never covers the media a slide fires.
                LayerTransition(key: slideShown?.key, item: slideShown, transition: s_transition(slideShown), opaque: false,
                                exitLength: { $0.outLength }) { s in
                    if let lt = s.lowerThird {
                        LowerThirdView(design: lt, words: s.slide.plainText).environment(\.buildStart, s.start)
                    } else {
                        SlideCanvas(slide: s.slide, theme: s.theme, drawThemeBackground: bottom == nil, live: true)
                            .environment(\.buildStart, s.start)
                            .environment(\.buildClicks, s.clicks)
                    }
                }
                LayerTransition(key: announce?.key, item: announce, transition: ownWords ?? live.announceTransitionNow, opaque: false,
                                exitLength: { $0.outLength }) { s in
                    SlideCanvas(slide: s.slide, theme: s.theme, drawThemeBackground: bottom == nil, live: true)
                        .environment(\.buildStart, s.start)
                }
                if look.layers.contains(.props) {
                    ForEach(store.show.props.filter { live.props.contains($0.id) }) { prop in
                        ZStack(alignment: .topLeading) {
                            ForEach(prop.elements) { e in ElementView(element: e, theme: store.defaultTheme, useThemeBox: false, live: true) }
                        }
                        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
                        .transition(.opacity)
                    }
                }
                if look.layers.contains(.messages), let msg = live.message,
                   let def = store.show.messages.first(where: { $0.id == msg.id }) {
                    ElementView(element: SlideElement(text: msg.text, box: def.box, style: def.style, fill: def.fill),
                                theme: store.defaultTheme, useThemeBox: false)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(fade, value: live.props)
            .animation(fade, value: live.message)
            .overlay {
                if let k = TestPatterns.shared.active[screenID] { TestPatternView(kind: k, screenName: screen?.name ?? "") }
            }
            }
        }
    }

    /// The slide layer's picture, keyed by slide and theme so the same slide
    /// fired again doesn't fade.
    /// A lower third comes and goes with its own motion: no dissolve on top of it.
    private func s_transition(_ s: ShownSlide?) -> Transition { s?.lowerThird != nil ? .cut : ownWords ?? live.slideTransitionNow }

    /// This screen's own fades: they win over the show's, the presentation's and the slide's.
    private var ownWords: Transition? { store.show.screens.first { $0.id == screenID }?.slideTransition }
    private var ownMedia: Transition? { store.show.screens.first { $0.id == screenID }?.mediaTransition }

    private func slideItem(_ look: ScreenLook) -> ShownSlide? { ShownSlide.live(look: look) }

    private func announcementItem(_ look: ScreenLook) -> ShownSlide? {
        guard look.layers.contains(.announcements), let ps = live.playSlide(live.announcement),
              let p = live.presentation(for: live.announcement) else { return nil }
        return ShownSlide(slide: ps.slide, theme: store.theme(for: p), start: live.announceShownAt)
    }

}

/// The bottom of a screen: the media layer's picture and, under it, the video input when that shows.
struct BottomPictures: Equatable {
    var media: MediaRef?
    var input: MediaRef?
    var key: AnyHashable { AnyHashable([media?.id, input?.id]) }
}

/// A slide as one layer shows it.
struct ShownSlide: Equatable {
    var slide: Slide
    var theme: Theme
    /// When it went live, for text builds; nil draws it finished.
    var start: Date? = nil
    /// Next presses taken by its On Each Next builds.
    var clicks: [Date] = []
    /// Drawn as this lower third instead of a slide.
    var lowerThird: LowerThird? = nil
    var key: AnyHashable { AnyHashable([AnyHashable(slide.id), AnyHashable(theme.id), AnyHashable(lowerThird?.id)]) }

    /// The live slide as `look` shows it, or nil when that look shows none of it.
    ///   - No theme or lower third: the slide as it was made.
    ///   - A theme of its own (the Projector's): the words restyled in that theme.
    ///   - A lower third (the stream's): the words in its bar; a slide without words shows nothing there.
    /// A slide that is only a picture shows nothing here: it plays on the media layer (`Slide.pictureMedia`).
    /// The screens and the video outputs both ask here, so they always agree.
    @MainActor static func live(look: ScreenLook) -> ShownSlide? {
        let live = Live.shared, store = Store.shared
        guard look.layers.contains(.slide), let ps = live.currentSlide, let p = live.presentation(for: live.slide),
              ps.slide.pictureMedia == nil else { return nil }
        if let lt = store.show.lowerThirds.first(where: { $0.id == look.lowerThirdID }) {
            let words = ps.slide.flattened
            guard !words.elements.isEmpty else { return nil }        // no empty lower third bar
            return ShownSlide(slide: words, theme: store.theme(for: p), start: live.slideShownAt, lowerThird: lt)
        }
        let themed = look.themeID != nil
        let shownTheme = theme(for: p, look: look)
        let slide = themed ? ps.slide.restyled(for: shownTheme) : ps.slide
        if (themed || look.lowerThirdID != nil) && slide.elements.isEmpty { return nil }
        return ShownSlide(slide: slide, theme: shownTheme, start: live.slideShownAt, clicks: live.slideClicks)
    }

    /// A screen whose look sets a theme (the stream's lower third) uses the presentation's own stream
    /// theme when it has one.
    @MainActor static func theme(for p: Presentation, look: ScreenLook) -> Theme {
        let store = Store.shared
        if look.themeID != nil, let own = store.theme(p.streamThemeID) { return own }
        return store.theme(look.themeID).map { store.withBuild($0, of: p) } ?? store.theme(for: p)
    }

    /// Seconds its words take to build out, the longest of its text boxes; 0 when none do.
    var outLength: Double {
        if let lt = lowerThird { return lt.outLength }
        return slide.elements.filter { $0.kind == .text }.compactMap { e -> Double? in
            guard let a = e.textStyle(theme.text).animation, a.buildOut else { return nil }
            return a.outLength(units: a.estimatedUnits(e.text))
        }.max() ?? 0
    }
}

// MARK: - Stage

struct StageComposite: View {
    var layout: StageLayout
    var background: Color

    var body: some View {
        CanvasFit(canvas: layout.size, background: background) {
            ZStack(alignment: .topLeading) {
                layout.background.color
                ForEach(layout.items) { item in
                    StageItemView(item: item, liveFeeds: true)
                        .frame(width: item.box.w, height: item.box.h)
                        .position(x: item.box.x + item.box.w / 2, y: item.box.y + item.box.h / 2)
                }
            }
        }
    }
}

struct StageItemView: View {
    var item: StageItem
    /// Camera tiles show the camera live (a stage screen); off, a labelled stand-in (the designer, previews).
    var liveFeeds = false
    @State private var live = Live.shared
    @State private var store = Store.shared

    /// Clocks, timers and messages sit centred; everything else reads from the top left (unless the item says).
    private var centredKind: Bool { [.clock, .timer, .stageMessage, .videoCountdown, .screen, .camera].contains(item.kind) }
    private var alignment: Alignment {
        let h = item.hAlign ?? (centredKind ? .center : .leading)
        let v = item.vAlign ?? (centredKind ? .middle : .top)
        switch (v, h) {
        case (.top, .leading): return .topLeading
        case (.top, .center): return .top
        case (.top, .trailing): return .topTrailing
        case (.middle, .leading): return .leading
        case (.middle, .center): return .center
        case (.middle, .trailing): return .trailing
        case (.bottom, .leading): return .bottomLeading
        case (.bottom, .center): return .bottom
        case (.bottom, .trailing): return .bottomTrailing
        }
    }
    private var textAlign: TextAlignment {
        switch item.hAlign ?? (centredKind ? .center : .leading) { case .leading: .leading; case .center: .center; case .trailing: .trailing }
    }
    private var pad: CGFloat { CGFloat(item.padding ?? 8) }
    private var family: String { item.font ?? "Figtree" }

    /// The item's font at a size, in its weight or the kind's usual one.
    func font(_ size: Double, _ usual: Font.Weight = .bold) -> Font {
        Font.custom(family, size: size).weight(item.weight.map(Self.weight) ?? usual)
    }

    static func weight(_ w: Int) -> Font.Weight {
        switch w {
        case ..<150: .ultraLight
        case ..<250: .thin
        case ..<350: .light
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        case ..<750: .bold
        case ..<850: .heavy
        default: .black
        }
    }

    /// A camera tile where the camera doesn't run: its name on dark grey.
    static func cameraStandIn(_ item: StageItem, size: CGSize) -> some View {
        let name = item.cameraID.map { CameraFeed.displayName($0) ?? "Camera not connected" } ?? "Choose a camera"
        return ZStack {
            Color(white: 0.14)
            VStack(spacing: 8) {
                Image(systemName: "video.fill").font(.system(size: min(size.width, size.height) * 0.18))
                Text(name).font(.system(size: max(14, min(size.width, size.height) * 0.09), weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
            }
            .foregroundStyle(.white.opacity(0.6))
            .padding(8)
        }
    }

    private func cased(_ s: String) -> String { item.uppercase == true ? s.uppercased() : s }

    var body: some View {
        content
            .background {
                if let f = item.fill { RoundedRectangle(cornerRadius: item.cornerRadius ?? 0).fill(f.color) }
            }
            .overlay {
                if let b = item.borderColor, item.kind != .currentSlide, item.kind != .nextSlide {
                    RoundedRectangle(cornerRadius: item.cornerRadius ?? 0).stroke(b.color, lineWidth: item.borderWidth ?? 2)
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch item.kind {
        case .currentSlide: slidePicture(live.currentSlide, cue: live.slide)
        case .nextSlide: slidePicture(live.nextSlide, cue: live.slide)
        case .currentText: lyrics(live.currentSlide)
        case .nextText: lyrics(live.nextSlide)
        case .notes: text(live.currentSlide?.slide.notes ?? "")
        case .clock:
            text(Self.clock(item.clockFormat ?? "h:mm:ss").string(from: live.now), mono: true)
        case .timer:
            let def = store.show.timers.first { $0.id == item.timerID }
            let v = live.timerValue(item.timerID)
            VStack(alignment: textAlign == .leading ? .leading : (textAlign == .trailing ? .trailing : .center), spacing: 2) {
                if let def, item.showLabel ?? true {
                    Text(def.name.uppercased()).font(font(item.size * 0.3)).foregroundStyle(item.labelColor?.color ?? .gray)
                }
                Text(Live.format(seconds: v)).font(font(item.size).monospacedDigit())
                    .foregroundStyle(v < 0 ? (item.overrunColor?.color ?? .red) : item.color.color)
            }
            .minimumScaleFactor(0.3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .padding(pad)
        case .stageMessage:
            if let m = live.stageMessage {
                text(m)
                    .background {
                        // The classic outline, unless the item sets its own border.
                        if item.borderColor == nil && item.fill == nil {
                            RoundedRectangle(cornerRadius: item.cornerRadius ?? 16).stroke(item.color.color, lineWidth: item.borderWidth ?? 4)
                        }
                    }
            }
        case .groupName:
            // The song's key rides with the section when it has a chord chart.
            let key = live.presentation(for: live.slide).flatMap { $0.playKey ?? $0.chartKey }
            let showKey = (item.showKey ?? true) && live.currentSlide?.slide.chords != nil
            text((item.prefix ?? "") + (live.currentSlide?.group.name ?? "") + (showKey ? (key.map { "  ·  Key \($0)" } ?? "") : ""))
        case .nextGroup:
            let cur = live.currentSlide, next = live.nextSlide
            text(next.map { $0.group.id != cur?.group.id ? (item.prefix ?? "Next: ") + $0.group.name : "" } ?? "")
        case .playlistItem: text((item.prefix ?? "") + (live.presentation(for: live.slide)?.name ?? ""))
        case .videoCountdown:
            if let r = live.videoRemaining { text(Live.format(seconds: r), mono: true) }
        case .screen:
            if let id = item.screenID {
                FillSourceView(source: .screen(id), size: CGSize(width: item.box.w, height: item.box.h), live: true)
            }
        case .camera:
            if liveFeeds, let id = item.cameraID {
                CameraLayerView(deviceID: id, holds: true)
            } else {
                Self.cameraStandIn(item, size: CGSize(width: item.box.w, height: item.box.h))
            }
        case .website:
            // The page loads only where feeds run live (the stage screen and its outputs); editors and thumbnails show a stand-in.
            if let a = item.address, !a.isEmpty {
                FillSourceView(source: .media(MediaRef(path: a, kind: .web)), size: CGSize(width: item.box.w, height: item.box.h), live: liveFeeds)
            }
        case .playback:
            // From the playback app: where the band is, and what comes next.
            let sync = PlaybackSync.shared
            if sync.song != nil {
                VStack(alignment: .leading, spacing: item.size * 0.12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.uppercase == false ? (sync.currentSection ?? "") : (sync.currentSection ?? "").uppercased())
                            .font(font(item.size, .heavy)).foregroundStyle(item.color.color)
                        Spacer(minLength: 0)
                        Text(SyncTool.time(sync.position) + (sync.length.map { " / " + SyncTool.time($0) } ?? ""))
                            .font(font(item.size * 0.55).monospacedDigit()).foregroundStyle(item.labelColor?.color ?? .gray)
                    }
                    if let n = sync.nextSection {
                        Text("\(n.name) in \(SyncTool.time(max(0, n.start - sync.position)))")
                            .font(font(item.size * 0.55, .semibold))
                            .foregroundStyle(item.accentColor?.color ?? Color(red: 0.31, green: 0.85, blue: 0.77))
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(pad)
            }
        }
    }

    private static var clocks: [String: DateFormatter] = [:]
    static func clock(_ format: String) -> DateFormatter {
        if let f = clocks[format] { return f }
        let f = DateFormatter(); f.dateFormat = format; clocks[format] = f
        return f
    }

    /// Words, with chords above them when the slide has a chart and the item shows chords.
    @ViewBuilder private func lyrics(_ ps: PlaySlide?) -> some View {
        if item.showChords, let chords = ps?.slide.chords {
            let p = live.presentation(for: live.slide)
            let shown = chords.components(separatedBy: "\n").map {
                Transpose.line($0, from: p?.chartKey, to: p?.playKey ?? p?.chartKey, numbers: item.numbers)
            }.joined(separator: "\n")
            ChordLines(text: item.uppercase == true ? shown.uppercased() : shown, size: item.size, color: item.color.color,
                       chordColor: item.chordColor?.color, family: family, weight: item.weight,
                       chordScale: item.chordScale ?? 0.7, align: textAlign)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                .padding(pad)
        } else {
            text(ps?.slide.plainText ?? "")
        }
    }

    private func text(_ s: String, mono: Bool = false) -> some View {
        var f = font(item.size)
        if mono { f = f.monospacedDigit() }
        return Text(cased(s))
            .font(f)
            .foregroundStyle(item.color.color)
            .minimumScaleFactor(0.3)
            .multilineTextAlignment(textAlign)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .padding(pad)
    }

    @ViewBuilder private func slidePicture(_ ps: PlaySlide?, cue: Live.Cue?) -> some View {
        let edge = RoundedRectangle(cornerRadius: item.cornerRadius ?? 4)
        let border = item.borderColor?.color ?? Color.gray.opacity(0.5)
        if let ps, let p = live.presentation(for: cue) {
            ZStack {
                // The slide's own picture behind its words, so a graphics slide isn't blank on stage.
                Color.black
                if let m = ps.slide.media, let img = StagePicture.image(m) {
                    Image(nsImage: img).resizable().aspectRatio(16 / 9, contentMode: .fit)
                }
                CanvasFit(background: .clear) { SlideCanvas(slide: ps.slide, theme: store.theme(for: p)) }   // CanvasFit fills black by default, which hid the picture
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(edge.stroke(border, lineWidth: item.borderWidth ?? 1))
        } else {
            Color.black.overlay(edge.stroke(border, lineWidth: item.borderWidth ?? 1))
        }
    }
}



/// Lyrics with each chord set above the syllable it lands on, scaled down
/// as a whole when a line would not fit its box. The size is measured from
/// the fonts up front, so it fits in a single pass (the Blackmagic output
/// draws each change once).
struct ChordLines: View {
    var text: String
    var size: Double
    var color: Color
    /// The chords' own colour; nil keeps the usual accent.
    var chordColor: Color? = nil
    /// The stage item's font, weight, chord size and alignment.
    var family = "Figtree"
    var weight: Int? = nil
    var chordScale: Double = 0.7
    var align: TextAlignment = .leading

    private var lyricWeight: Font.Weight { weight.map(StageItemView.weight) ?? .bold }
    private var nsWeight: Int { let w = weight ?? 700; return max(1, min(14, Int((Double(w) - 400) / 100 * 1.4 + 5))) }

    private var lines: [[ChordChart.Segment]] { text.components(separatedBy: "\n").map(ChordChart.segments) }
    private var lyricFont: NSFont {
        NSFontManager.shared.font(withFamily: family, traits: [], weight: nsWeight, size: size)
            ?? NSFont(name: "Figtree-Bold", size: size) ?? .boldSystemFont(ofSize: size)
    }
    private var chordFont: NSFont {
        NSFontManager.shared.font(withFamily: family, traits: [], weight: 11, size: size * chordScale)
            ?? NSFont(name: "Figtree-ExtraBold", size: size * chordScale) ?? .boldSystemFont(ofSize: size * chordScale)
    }

    private func width(_ s: String, _ f: NSFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }

    /// The natural size of the whole block.
    private var natural: CGSize {
        let lineHeight = lyricFont.ascender - lyricFont.descender + chordFont.ascender - chordFont.descender
        let widest = lines.map { segs in
            segs.reduce(CGFloat(0)) { $0 + max(width($1.text.isEmpty ? " " : $1.text, lyricFont), width(($1.chord ?? "") + " ", chordFont)) }
        }.max() ?? 0
        let rows = CGFloat(max(1, lines.count))
        return CGSize(width: widest, height: rows * lineHeight + (rows - 1) * size * 0.18)
    }

    var body: some View {
        GeometryReader { geo in
            let n = natural
            let scale = min(1, geo.size.width / max(1, n.width), geo.size.height / max(1, n.height))
            content(scale: scale)
        }
    }

    /// A chord the way a chart prints it: the root (and minor) full size, the
    /// extension raised and smaller (Am⁷, Gadd⁴, C²), sharps and flats as
    /// ♯ and ♭, the bass after a slash full size. Nashville numbers alike.
    static func chordText(_ chord: String?, size: CGFloat, family: String = "Figtree") -> Text {
        let font = Font.custom(family, size: size).weight(.heavy)
        guard let chord, !chord.isEmpty else { return Text(" ").font(font) }
        func glyphs(_ s: String) -> String { s.replacingOccurrences(of: "#", with: "♯").replacingOccurrences(of: "b", with: "♭") }
        var main = chord, bass = ""
        if let slash = chord.lastIndex(of: "/") { main = String(chord[..<slash]); bass = String(chord[slash...]) }
        // The root: a letter or degree, with its accidental.
        var i = main.startIndex
        if i < main.endIndex, "b#".contains(main[i]) { i = main.index(after: i) }          // ♭7, ♯4
        if i < main.endIndex, main[i].isLetter || main[i].isNumber { i = main.index(after: i) }
        if i < main.endIndex, "b#".contains(main[i]) { i = main.index(after: i) }          // B♭, F♯
        var root = String(main[..<i])
        var ext = String(main[i...])
        if ext.hasPrefix("m"), !ext.hasPrefix("maj") { root += "m"; ext.removeFirst() }
        // Accidentals in the root are spelled as glyphs; "b" in the extension (b5, b9) too, "add" left alone.
        let rootShown = root.prefix(1) == "b" ? "♭" + root.dropFirst() : String(root.first.map(String.init) ?? "") + glyphs(String(root.dropFirst()))
        var t = Text(rootShown).font(font)
        if !ext.isEmpty {
            let shownExt = ext.replacingOccurrences(of: "#", with: "♯").replacingOccurrences(of: #"b(?=\d)"#, with: "♭", options: .regularExpression)
            t = t + Text(shownExt).font(Font.custom(family, size: size * 0.68).weight(.heavy)).baselineOffset(size * 0.38)
        }
        if !bass.isEmpty { t = t + Text("/" + glyphs(String(bass.dropFirst()))).font(font) }
        return t + Text(" ").font(font)
    }

    private func content(scale: CGFloat) -> some View {
        VStack(alignment: align == .center ? .center : (align == .trailing ? .trailing : .leading), spacing: size * 0.18 * scale) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, segs in
                HStack(alignment: .lastTextBaseline, spacing: 0) {
                    ForEach(Array(segs.enumerated()), id: \.offset) { _, seg in
                        VStack(alignment: .leading, spacing: 0) {
                            Self.chordText(seg.chord, size: size * chordScale * scale, family: family)
                                .foregroundStyle(chordColor ?? Color(red: 0.792, green: 0.906, blue: 0.976))
                            Text(seg.text.isEmpty ? " " : seg.text)
                                .font(.custom(family, size: size * scale).weight(lyricWeight))
                                .foregroundStyle(color)
                        }
                        .fixedSize()
                    }
                }
            }
        }
    }
}
