import Foundation
import SwiftUI

// MARK: - Basics

/// Every size in a slide is in design points on a 1920 by 1080 canvas.
/// Screens scale that canvas to their own resolution.
let canvasSize = CGSize(width: 1920, height: 1080)

struct RGBA: Codable, Hashable {
    var r: Double, g: Double, b: Double, a: Double = 1

    static let white = RGBA(r: 1, g: 1, b: 1)
    static let black = RGBA(r: 0, g: 0, b: 0)
    static let clear = RGBA(r: 0, g: 0, b: 0, a: 0)
    // Brand
    static let midnight = RGBA(r: 9 / 255, g: 14 / 255, b: 20 / 255)
    static let grey = RGBA(r: 230 / 255, g: 231 / 255, b: 232 / 255)
    static let refresh = RGBA(r: 202 / 255, g: 231 / 255, b: 249 / 255)

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    var hexString: String { String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded())) }

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        self.init(r: Double(ns.redComponent), g: Double(ns.greenComponent),
                  b: Double(ns.blueComponent), a: Double(ns.alphaComponent))
    }

    /// "#RRGGBB" or "#RRGGBBAA"
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        if s.count == 6 {
            self.init(r: Double((v >> 16) & 0xff) / 255, g: Double((v >> 8) & 0xff) / 255, b: Double(v & 0xff) / 255)
        } else {
            self.init(r: Double((v >> 24) & 0xff) / 255, g: Double((v >> 16) & 0xff) / 255,
                      b: Double((v >> 8) & 0xff) / 255, a: Double(v & 0xff) / 255)
        }
    }
}

/// A rectangle in canvas points.
struct Box: Codable, Hashable {
    var x: Double, y: Double, w: Double, h: Double
    static let full = Box(x: 0, y: 0, w: canvasSize.width, h: canvasSize.height)
    static let safe = Box(x: 120, y: 90, w: 1680, h: 900)
    static let lowerThird = Box(x: 120, y: 760, w: 1680, h: 260)
    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

enum HAlign: String, Codable, CaseIterable { case leading, center, trailing }
enum VAlign: String, Codable, CaseIterable { case top, middle, bottom }

struct TextStyle: Codable, Hashable {
    var font: String = "Figtree"
    var weight: Int = 700                 // 100 to 900
    var italic: Bool = false
    var size: Double = 88
    var color: RGBA = .white
    var hAlign: HAlign = .center
    var vAlign: VAlign = .middle
    var lineSpacing: Double = 8
    var uppercase: Bool = false
    var shadow: Bool = true
    var outline: Double = 0               // points, 0 is none
    var outlineColor: RGBA = .black
    var shrinkToFit: Bool = true
    // Text effects. Each is nil or zero for "none", so older libraries draw as before.
    var tracking: Double = 0              // letter spacing, points
    var shadowStyle: TextShadow? = nil    // the shadow's look when `shadow` is on; nil is the classic soft one
    var glow: TextGlow? = nil
    var gradient: TextGradient? = nil     // the color fades to this one
    var lineBox: LineBox? = nil           // a box behind each line, as captions and lower thirds do
    var animation: TextAnimation? = nil   // the build when the words go live
    var capitalization: Capitalization = .asTyped   // beside `uppercase` (All caps)
    var scroll: TextScroll? = nil         // the words run across or up the box, as a ticker
    var list: ListStyle = .none           // a bullet or a number before each paragraph

    init() {}

    init(from decoder: Decoder) throws {
        // Lenient: every field optional, so older libraries keep loading.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TextStyle()
        font = (try? c.decode(String.self, forKey: .font)) ?? d.font
        weight = (try? c.decode(Int.self, forKey: .weight)) ?? d.weight
        italic = (try? c.decode(Bool.self, forKey: .italic)) ?? d.italic
        size = (try? c.decode(Double.self, forKey: .size)) ?? d.size
        color = (try? c.decode(RGBA.self, forKey: .color)) ?? d.color
        hAlign = (try? c.decode(HAlign.self, forKey: .hAlign)) ?? d.hAlign
        vAlign = (try? c.decode(VAlign.self, forKey: .vAlign)) ?? d.vAlign
        lineSpacing = (try? c.decode(Double.self, forKey: .lineSpacing)) ?? d.lineSpacing
        uppercase = (try? c.decode(Bool.self, forKey: .uppercase)) ?? d.uppercase
        shadow = (try? c.decode(Bool.self, forKey: .shadow)) ?? d.shadow
        outline = (try? c.decode(Double.self, forKey: .outline)) ?? d.outline
        outlineColor = (try? c.decode(RGBA.self, forKey: .outlineColor)) ?? d.outlineColor
        shrinkToFit = (try? c.decode(Bool.self, forKey: .shrinkToFit)) ?? d.shrinkToFit
        tracking = (try? c.decode(Double.self, forKey: .tracking)) ?? d.tracking
        shadowStyle = try? c.decode(TextShadow.self, forKey: .shadowStyle)
        glow = try? c.decode(TextGlow.self, forKey: .glow)
        gradient = try? c.decode(TextGradient.self, forKey: .gradient)
        lineBox = try? c.decode(LineBox.self, forKey: .lineBox)
        animation = try? c.decode(TextAnimation.self, forKey: .animation)
        capitalization = (try? c.decode(Capitalization.self, forKey: .capitalization)) ?? .asTyped
        scroll = try? c.decode(TextScroll.self, forKey: .scroll)
        list = (try? c.decode(ListStyle.self, forKey: .list)) ?? .none
    }

    /// The words with this style's capitals.
    func cased(_ s: String) -> String {
        if uppercase { return s.uppercased() }
        switch capitalization {
        case .asTyped: return s
        case .lower: return s.lowercased()
        case .title: return s.capitalized
        case .sentence:
            // A capital at the start of each line.
            return s.split(separator: "\n", omittingEmptySubsequences: false).map { line in
                guard let f = line.first else { return String(line) }
                return f.uppercased() + line.dropFirst().lowercased()
            }.joined(separator: "\n")
        }
    }
}

// MARK: - Media

enum MediaKind: String, Codable { case image, video, audio, color, camera, ndi, window, web }   // camera: path is "camera:<device id>"; window: "window:<bundle id>|<app>|<title>"; web: the page's address

/// A video downloaded through MeTube, kept in Show's YouTube tab. The file lives in the library's Media/YouTube
/// folder and plays once, holding its last frame, like any video put on a slide.
struct YouTubeVideo: Codable, Hashable, Identifiable {
    var id = UUID()
    var videoID: String = ""      // the site's own id (YouTube's 11 characters); empty when it isn't known
    var title: String
    var link: String              // the page it was downloaded from
    var media: MediaRef
    var added = Date()

    var fileExists: Bool { FileManager.default.fileExists(atPath: media.path) }
}

struct MediaRef: Codable, Hashable, Identifiable {
    var id = UUID()
    var path: String                     // absolute path, or "#RRGGBB" for a color
    var kind: MediaKind
    var loop: Bool = true
    var muted: Bool = false
    var adjust: MediaAdjust? = nil       // fit, color, trim, speed; nil is as it is
    var name: String { kind == .color ? path : (kind == .camera ? CameraFeed.name(of: self) : (kind == .ndi ? NDIFeed.shortName(NDIFeed.name(of: self)) : (kind == .window ? WindowFeed.name(of: self) : (kind == .web ? WebAddress.name(of: path) : (path as NSString).lastPathComponent)))) }
    var url: URL { URL(fileURLWithPath: path) }

    /// What happens when a video reaches its end (or its out point).
    var endBehavior: MediaAdjust.End { adjust?.end ?? (loop ? .loop : .hold) }

    /// Two refs show the same thing when they are the same file with the
    /// same adjustments: a slide that fires the background already playing
    /// leaves it playing instead of starting it over.
    func showsSame(as o: MediaRef?) -> Bool {
        guard let o else { return false }
        return path == o.path && kind == o.kind && (adjust ?? MediaAdjust()) == (o.adjust ?? MediaAdjust())
    }

    /// A picture shows whole, letterboxed in its box or the screen, never cropped: how every
    /// picture placed on a slide starts, and a picture dropped into a service as its own slide.
    /// Fill (cover and crop) is still one choice away in `adjust.scaling`. Videos are left as they are.
    mutating func fitWhole() {
        guard kind == .image else { return }
        var a = adjust ?? MediaAdjust()
        a.scaling = .fit
        adjust = a
    }

    static func from(url: URL) -> MediaRef? {
        let ext = url.pathExtension.lowercased()
        let images = ["jpg", "jpeg", "png", "heic", "tif", "tiff", "gif", "bmp", "webp"]
        let videos = ["mov", "mp4", "m4v", "avi", "mxf"]
        let audio = ["mp3", "m4a", "wav", "aif", "aiff", "caf", "aac"]
        if images.contains(ext) { return MediaRef(path: url.path, kind: .image, loop: false) }
        if videos.contains(ext) { return MediaRef(path: url.path, kind: .video) }
        if audio.contains(ext) { return MediaRef(path: url.path, kind: .audio, loop: false) }
        return nil
    }
}

// MARK: - Slides

enum ElementKind: String, Codable { case text, image, shape, media }   // media: a picture or video placed on the slide

/// A text box's build: the theme's (it changes when the theme does), none, or its own.
enum ElementBuild: Codable, Hashable {
    case theme, off
    case own(TextAnimation)
}

struct SlideElement: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: ElementKind = .text
    var text: String = ""
    var box: Box = .safe
    var style: TextStyle? = nil          // nil follows the theme
    var imagePath: String? = nil
    var fill: RGBA? = nil                // shape fill, or a box behind text
    var cornerRadius: Double = 0
    var media: MediaRef? = nil           // for `.media`: the picture or video in the box
    // Editing
    var shape: ShapeKind = .rectangle    // for `.shape`
    var stroke: RGBA? = nil              // an outline around a shape or a text box
    var strokeWidth: Double = 0
    var rotation: Double = 0             // degrees, about the box's center
    var opacity: Double = 1
    var locked: Bool = false             // can't be dragged or resized on the canvas
    var name: String = ""                // shown in the object list; empty uses the kind and text
    var source: FillSource? = nil        // fills the box: media, another screen's output, a live slide
    var spans: [TextSpan]? = nil         // words formatted one by one over `text`; nil is all as the style
    // Shape options
    var flipX = false
    var flipY = false
    var feather: Double = 0              // soft edges, points
    var dropShadow: TextShadow? = nil    // a shadow behind the whole object
    var sourceFillsText = false          // `source` fills the letters instead of the box behind them
    var keepsShape = false               // width and height change together
    var build: ElementBuild? = nil       // its build, apart from its font and look; nil in older libraries (`textStyle`)
    var slot: ThemeSlot? = nil           // a part of the theme's text box (a column of parallel scripture); nil is all of it

    init(id: UUID = UUID(), kind: ElementKind = .text, text: String = "", box: Box = .safe, style: TextStyle? = nil,
         imagePath: String? = nil, fill: RGBA? = nil, cornerRadius: Double = 0, media: MediaRef? = nil) {
        self.id = id; self.kind = kind; self.text = text; self.box = box; self.style = style
        self.imagePath = imagePath; self.fill = fill; self.cornerRadius = cornerRadius; self.media = media
    }

    init(from decoder: Decoder) throws {
        // Lenient: a key an older library lacks takes its default instead of failing the whole slide.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        kind = (try? c.decode(ElementKind.self, forKey: .kind)) ?? .text
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
        box = (try? c.decode(Box.self, forKey: .box)) ?? .safe
        style = try? c.decode(TextStyle.self, forKey: .style)
        imagePath = try? c.decode(String.self, forKey: .imagePath)
        fill = try? c.decode(RGBA.self, forKey: .fill)
        cornerRadius = (try? c.decode(Double.self, forKey: .cornerRadius)) ?? 0
        media = try? c.decode(MediaRef.self, forKey: .media)
        shape = (try? c.decode(ShapeKind.self, forKey: .shape)) ?? .rectangle
        stroke = try? c.decode(RGBA.self, forKey: .stroke)
        strokeWidth = (try? c.decode(Double.self, forKey: .strokeWidth)) ?? 0
        rotation = (try? c.decode(Double.self, forKey: .rotation)) ?? 0
        opacity = (try? c.decode(Double.self, forKey: .opacity)) ?? 1
        locked = (try? c.decode(Bool.self, forKey: .locked)) ?? false
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        source = try? c.decode(FillSource.self, forKey: .source)
        spans = try? c.decode([TextSpan].self, forKey: .spans)
        flipX = (try? c.decode(Bool.self, forKey: .flipX)) ?? false
        flipY = (try? c.decode(Bool.self, forKey: .flipY)) ?? false
        feather = (try? c.decode(Double.self, forKey: .feather)) ?? 0
        dropShadow = try? c.decode(TextShadow.self, forKey: .dropShadow)
        sourceFillsText = (try? c.decode(Bool.self, forKey: .sourceFillsText)) ?? false
        keepsShape = (try? c.decode(Bool.self, forKey: .keepsShape)) ?? false
        build = try? c.decode(ElementBuild.self, forKey: .build)
        slot = try? c.decode(ThemeSlot.self, forKey: .slot)
    }

    /// Where it is drawn. Text in the default box follows the theme's text box (so a lower third look moves
    /// lyrics down), or its slot of that box; `themeBox` off keeps the default box itself.
    func shownBox(_ theme: Theme, themeBox: Bool = true) -> Box {
        guard kind == .text, box == .safe else { return box }
        let base = themeBox ? theme.textBox : box
        return slot?.box(in: base) ?? base
    }

    /// The style a text box draws with: its own or the theme's, with its build on top. Text in a slot
    /// that follows the theme takes the slot's size, weight and vertical alignment.
    func textStyle(_ themeText: TextStyle) -> TextStyle {
        var s = style ?? themeText
        if style == nil, let slot {
            s.size *= slot.scale
            if let w = slot.weight { s.weight = w }
            if let v = slot.vAlign { s.vAlign = v }
        }
        switch build {
        case nil: break                                  // older libraries: the build lives in the style
        case .theme?: s.animation = themeText.animation
        case .off?: s.animation = nil
        case .own(let a)?: s.animation = a
        }
        return s
    }

    /// Where its build comes from, as the Build card shows it.
    var buildChoice: ElementBuild {
        if let build { return build }
        guard let style else { return .theme }
        return style.animation.map { .own($0) } ?? .off
    }

    /// What the object list calls it.
    var title: String {
        if !name.isEmpty { return name }
        switch kind {
        case .text:
            let first = text.split(separator: "\n").first.map(String.init) ?? ""
            return first.isEmpty ? "Text" : String(first.prefix(28))
        case .media: return media?.name ?? "Media"
        case .image: return "Picture"
        case .shape: return shape.title
        }
    }
}

/// A part of the theme's text box, as fractions of it: one of `columns` side by side, from `top` to `bottom`
/// of its height. Text placed this way moves and resizes with the theme, at the theme's size times `scale`.
/// Parallel scripture lays out its versions so: a column each, with the abbreviation above and the
/// reference below.
struct ThemeSlot: Codable, Hashable {
    var column = 0
    var columns = 1
    var top = 0.0
    var bottom = 1.0
    var scale = 1.0
    var vAlign: VAlign? = nil
    var weight: Int? = nil

    /// The gap between columns, as a fraction of the box's width.
    static let gap = 0.04

    init(column: Int = 0, columns: Int = 1, top: Double = 0, bottom: Double = 1, scale: Double = 1, vAlign: VAlign? = nil, weight: Int? = nil) {
        self.column = column; self.columns = columns; self.top = top; self.bottom = bottom
        self.scale = scale; self.vAlign = vAlign; self.weight = weight
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        column = (try? c.decode(Int.self, forKey: .column)) ?? 0
        columns = (try? c.decode(Int.self, forKey: .columns)) ?? 1
        top = (try? c.decode(Double.self, forKey: .top)) ?? 0
        bottom = (try? c.decode(Double.self, forKey: .bottom)) ?? 1
        scale = (try? c.decode(Double.self, forKey: .scale)) ?? 1
        vAlign = try? c.decode(VAlign.self, forKey: .vAlign)
        weight = try? c.decode(Int.self, forKey: .weight)
    }

    func box(in b: Box) -> Box {
        let n = Double(max(1, columns))
        let gap = n > 1 ? b.w * Self.gap : 0
        let w = (b.w - gap * (n - 1)) / n
        let i = Double(min(max(0, column), max(1, columns) - 1))
        let t = min(max(0, top), 1), bt = min(max(t, bottom), 1)
        return Box(x: b.x + i * (w + gap), y: b.y + t * b.h, w: w, h: (bt - t) * b.h)
    }
}

/// What fills an object's box, beyond a color: media in the words or shape, and a screen's
/// output or the live slide for multiviews and confidence screens.
enum FillSource: Codable, Hashable {
    case media(MediaRef)                 // a picture or video
    case screen(UUID)                    // everything that screen shows
    case currentSlide
    case nextSlide

    @MainActor var title: String {
        switch self {
        case .media(let m): m.name
        case .screen(let id): "\(Store.shared.show.screens.first { $0.id == id }?.name ?? "A screen") output"
        case .currentSlide: "Current slide"
        case .nextSlide: "Next slide"
        }
    }
}

/// The shapes a slide can hold.
enum ShapeKind: String, Codable, CaseIterable {
    case rectangle, ellipse, line, triangle
    var title: String { switch self { case .rectangle: "Rectangle"; case .ellipse: "Ellipse"; case .line: "Line"; case .triangle: "Triangle" } }
    var icon: String { switch self { case .rectangle: "rectangle"; case .ellipse: "circle"; case .line: "line.diagonal"; case .triangle: "triangle" } }
}

struct Slide: Codable, Hashable, Identifiable {
    var id = UUID()
    var label: String = ""
    var elements: [SlideElement] = []
    var notes: String = ""
    var media: MediaRef? = nil           // fired on the media layer with the slide
    var audio: MediaRef? = nil           // played with the slide, on its own (a walk-in track, a sound cue)
    var actions: [Action] = []           // fired when the slide goes live
    var enabled: Bool = true
    var autoAdvance: Double? = nil       // seconds
    var chords: String? = nil            // the words with [chord] marks, for the stage only
    var transition: Transition? = nil    // into this slide, on the slide layer; nil is the presentation's
    var mediaTransition: Transition? = nil   // for the media this slide fires; nil is the presentation's
    var background: RGBA? = nil          // a color behind this slide's objects, over the theme's
    /// Who last set what it does when it goes live: "ai" (a connector call) or "you" (the operator).
    var cuesBy: String? = nil
    /// What a lower third or a screen with its own theme shows when the slide holds more than fits there
    /// (parallel scripture shows its first version there); nil is every text box's words.
    var condensed: CondensedWords? = nil
    /// A countdown slide's "Start timer when shown": going live starts each countdown or count-up timer its words
    /// name ({timer:Name}) that is not already running. nil (every slide from before) and false start nothing.
    var startsTimer: Bool? = nil
    /// An audience look applied only while this slide is live.
    var audienceLookID: UUID? = nil
    /// Advance to the immediately following slide in this presentation at the countdown's zero.
    var advanceOnTimerID: UUID? = nil

    /// Text a stage display or remote shows: every text element joined.
    var plainText: String {
        elements.filter { $0.kind == .text }.map(\.text).joined(separator: "\n")
    }

    /// The slide as one block of words in the theme's own text box, for
    /// lower thirds: custom layouts and sizes would not fit the bar.
    var flattened: Slide {
        var s = self
        let words = condensedWords ?? elements
            .filter { $0.kind == .text && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map(\.text).joined(separator: "\n")
        s.elements = words.isEmpty ? [] : [SlideElement(text: words)]
        s.background = nil               // a lower third never covers the stream
        return s
    }

    /// The slide as a screen whose look sets its own theme shows it: one block of words in that theme's box,
    /// except a slide with columns (parallel scripture) on a theme with room for them (a box at least half the
    /// screen high), which keeps its columns, laid out in that theme's box and type. A shorter box, a lower
    /// third's, shows the condensed words.
    func restyled(for theme: Theme) -> Slide {
        guard condensed != nil, elements.contains(where: { ($0.slot?.columns ?? 1) > 1 }),
              theme.textBox.h >= canvasSize.height / 2 else { return flattened }
        var s = self
        s.background = nil
        return s
    }

    /// The words `condensed` picks, as they read now (edits to that text box included); nil when it picks none
    /// or its text box is gone.
    var condensedWords: String? {
        guard let c = condensed, let e = elements.first(where: { $0.id == c.element && $0.kind == .text }) else { return nil }
        return [e.text, c.line].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// The picture a slide is made of when it is nothing else: one placed picture, no words (an
    /// empty text box doesn't count), no shapes or other objects. Such a slide is media, not words:
    /// it plays on the media layer, whole and fitted to the screen, wherever a look includes that
    /// layer, and leaves the slide layer (and any lower third) empty. Nil for any other slide.
    var pictureMedia: MediaRef? {
        var found: MediaRef? = nil
        for e in elements {
            switch e.kind {
            case .text:
                guard e.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, e.fill == nil, e.source == nil else { return nil }
            case .media:
                guard found == nil, let m = e.media, m.kind == .image else { return nil }
                found = m
            case .image:
                guard found == nil, let path = e.imagePath else { return nil }
                found = MediaRef(path: path, kind: .image, loop: false)
            case .shape:
                return nil
            }
        }
        guard var m = found else { return nil }
        m.fitWhole()
        return m
    }

    static func text(_ s: String, label: String = "") -> Slide {
        Slide(label: label, elements: [SlideElement(text: s)])
    }

    init(id: UUID = UUID(), label: String = "", elements: [SlideElement] = [], notes: String = "",
         media: MediaRef? = nil, actions: [Action] = [], enabled: Bool = true, autoAdvance: Double? = nil) {
        self.id = id; self.label = label; self.elements = elements; self.notes = notes
        self.media = media; self.actions = actions; self.enabled = enabled; self.autoAdvance = autoAdvance
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        label = (try? c.decode(String.self, forKey: .label)) ?? ""
        elements = c.decodeLossy([SlideElement].self, forKey: .elements) ?? []
        notes = (try? c.decode(String.self, forKey: .notes)) ?? ""
        media = try? c.decode(MediaRef.self, forKey: .media)
        actions = c.decodeLossy([Action].self, forKey: .actions) ?? []
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        autoAdvance = try? c.decode(Double.self, forKey: .autoAdvance)
        chords = try? c.decode(String.self, forKey: .chords)
        // Older versions saved these three but never read them back.
        audio = try? c.decode(MediaRef.self, forKey: .audio)
        transition = try? c.decode(Transition.self, forKey: .transition)
        mediaTransition = try? c.decode(Transition.self, forKey: .mediaTransition)
        background = try? c.decode(RGBA.self, forKey: .background)
        cuesBy = try? c.decode(String.self, forKey: .cuesBy)
        condensed = try? c.decode(CondensedWords.self, forKey: .condensed)
        startsTimer = try? c.decode(Bool.self, forKey: .startsTimer)
        audienceLookID = try? c.decode(UUID.self, forKey: .audienceLookID)
        advanceOnTimerID = try? c.decode(UUID.self, forKey: .advanceOnTimerID)
    }
}

/// One text box's words and a line after them: what a slide shows where all of it would not fit.
struct CondensedWords: Codable, Hashable {
    var element: UUID
    var line: String = ""
}

struct SlideGroup: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var color: RGBA
    var slides: [Slide] = []

    /// Group colors, keyed by the start of the group name.
    static func defaultColor(for name: String) -> RGBA {
        let n = name.lowercased()
        // Muted, so the slides read first and the colors only sort sections.
        let table: [(String, String)] = [
            ("verse", "#7D93AB"), ("chorus", "#B68E8C"), ("pre", "#BBA67F"),
            ("bridge", "#9D90B3"), ("tag", "#88A59B"), ("intro", "#7E868F"),
            ("outro", "#7E868F"), ("ending", "#7E868F"), ("interlude", "#8CA7B5"),
            ("instrumental", "#8CA7B5"), ("vamp", "#AA8FA2"), ("title", "#A9C6D8"),
            ("scripture", "#91A98C"), ("point", "#B7AA84"),
        ]
        for (k, hex) in table where n.hasPrefix(k) { return RGBA(hex: hex)! }
        return RGBA(hex: "#8B939C")!
    }
}

struct Arrangement: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var groupIDs: [UUID]
}

struct CCLIInfo: Codable, Hashable {
    var songNumber: String = ""
    var author: String = ""
    var publisher: String = ""
    var copyrightYear: String = ""
}

enum PresentationKind: String, Codable, CaseIterable {
    case song, message, announcement, scripture, other

    var title: String {
        switch self {
        case .song: "Song"
        case .message: "Message"
        case .announcement: "Announcement"
        case .scripture: "Scripture"
        case .other: "Other"
        }
    }
    /// The Library section's name.
    var plural: String {
        switch self {
        case .song: "Songs"
        case .message: "Messages"
        case .announcement: "Announcements"
        case .scripture: "Scripture"
        case .other: "Other"
        }
    }
    var icon: String {
        switch self {
        case .song: "music.note"
        case .message: "text.book.closed"
        case .announcement: "megaphone"
        case .scripture: "book"
        case .other: "rectangle.on.rectangle"
        }
    }
}

struct Presentation: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var kind: PresentationKind = .song
    var groups: [SlideGroup] = []
    var arrangements: [Arrangement] = []
    var arrangementID: UUID? = nil
    var themeID: UUID? = nil             // an override; nil follows its type's theme
    var build: ElementBuild? = nil       // the build for every slide; nil or.theme follows the theme
    var ccli = CCLIInfo()
    var loops: Bool = false              // announcements loop back to the first slide
    var modified = Date()
    var key: String? = nil               // the key the chord chart is written in
    var playKey: String? = nil           // the key the band plays it in; nil is the chart's key
    var streamThemeID: UUID? = nil       // its own lower third on screens whose look sets a theme (the stream)
    var timeline: [SlideCue] = []        // when each slide fires in the song's track, for playback sync
    var timelineFromMap = false          // made from a playback app's song map, not recorded by hand
    var timingSource: String? = nil      // the Director song `timeline` is for (versions of one song)
    var loudness: [String: [Float]]? = nil   // the band's power each second of the track, by part, from the audio the song was timed with (for CueLights)
    var reviewNote: String? = nil        // shown until someone checks it (slides made from audio)
    var introMode: String? = nil         // nil automatic; "words" first words from the top; "blank" blank until sung
    var otherTimings: [String: StoredTiming] = [:]   // other versions' timings, by Director song id ("" unclaimed)
    var slideTransition: Transition? = nil   // nil is the show's
    var mediaTransition: Transition? = nil

    /// Slides in play order: the chosen arrangement, or groups as written.
    func ordered() -> [PlaySlide] {
        let groupOrder: [SlideGroup]
        if let aid = arrangementID, let arr = arrangements.first(where: { $0.id == aid }) {
            groupOrder = arr.groupIDs.compactMap { gid in groups.first { $0.id == gid } }
        } else {
            groupOrder = groups
        }
        var out: [PlaySlide] = []
        for (gi, g) in groupOrder.enumerated() {
            for (si, s) in g.slides.enumerated() {
                out.append(PlaySlide(index: out.count, groupIndex: gi, slideIndex: si,
                                     group: g, slide: s))
            }
        }
        return out
    }

    init(id: UUID = UUID(), name: String, kind: PresentationKind = .song, groups: [SlideGroup] = []) {
        self.id = id; self.name = name; self.kind = kind; self.groups = groups
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Untitled"
        kind = (try? c.decode(PresentationKind.self, forKey: .kind)) ?? .song
        groups = c.decodeLossy([SlideGroup].self, forKey: .groups) ?? []
        arrangements = c.decodeLossy([Arrangement].self, forKey: .arrangements) ?? []
        arrangementID = try? c.decode(UUID.self, forKey: .arrangementID)
        build = try? c.decode(ElementBuild.self, forKey: .build)
        themeID = try? c.decode(UUID.self, forKey: .themeID)
        ccli = (try? c.decode(CCLIInfo.self, forKey: .ccli)) ?? CCLIInfo()
        loops = (try? c.decode(Bool.self, forKey: .loops)) ?? false
        modified = (try? c.decode(Date.self, forKey: .modified)) ?? Date()
        key = try? c.decode(String.self, forKey: .key)
        playKey = try? c.decode(String.self, forKey: .playKey)
        streamThemeID = try? c.decode(UUID.self, forKey: .streamThemeID)
        timeline = c.decodeLossy([SlideCue].self, forKey: .timeline) ?? []
        timelineFromMap = (try? c.decode(Bool.self, forKey: .timelineFromMap)) ?? false
        timingSource = try? c.decode(String.self, forKey: .timingSource)
        loudness = try? c.decode([String: [Float]].self, forKey: .loudness)
        reviewNote = try? c.decode(String.self, forKey: .reviewNote)
        introMode = try? c.decode(String.self, forKey: .introMode)
        otherTimings = (try? c.decode([String: StoredTiming].self, forKey: .otherTimings)) ?? [:]
        slideTransition = try? c.decode(Transition.self, forKey: .slideTransition)
        mediaTransition = try? c.decode(Transition.self, forKey: .mediaTransition)
    }
}

/// A slide's time in the song's track. A slide that repeats (a chorus sung
/// twice) is told apart by `occurrence`, its count in play order, so cues
/// survive edits elsewhere in the song.
struct SlideCue: Codable, Hashable {
    var slideID: UUID
    var occurrence: Int = 0
    var time: Double
}

extension Presentation {
    /// Play order index for each cue, sorted by time.
    func timedOrder() -> [(index: Int, time: Double)] {
        var seen: [UUID: Int] = [:]
        var at: [String: Int] = [:]
        for ps in ordered() {
            let n = seen[ps.slide.id, default: 0]
            seen[ps.slide.id] = n + 1
            at["\(ps.slide.id)#\(n)"] = ps.index
        }
        return timeline.compactMap { c in at["\(c.slideID)#\(c.occurrence)"].map { ($0, c.time) } }.sorted { $0.time < $1.time }
    }

    /// The occurrence of the slide at a play order index.
    func occurrence(at index: Int) -> (UUID, Int)? {
        let o = ordered()
        guard o.indices.contains(index) else { return nil }
        let id = o[index].slide.id
        return (id, o[..<index].filter { $0.slide.id == id }.count)
    }
}

/// A slide timing kept for another version of the song (another Director song with the same slides).
struct StoredTiming: Codable, Hashable {
    var cues: [SlideCue]
    var fromMap: Bool
}

/// One slide in play order, with where it came from.
struct PlaySlide: Hashable, Identifiable {
    var index: Int
    var groupIndex: Int
    var slideIndex: Int
    var group: SlideGroup
    var slide: Slide
    var id: String { "\(index)-\(slide.id)" }
}

// MARK: - Themes

struct Theme: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var text = TextStyle()
    var textBox: Box = .safe
    var background: RGBA = .black
    var media: MediaRef? = nil           // theme background image or loop

    init(id: UUID = UUID(), name: String, text: TextStyle = TextStyle(), textBox: Box = .safe, background: RGBA = .black, media: MediaRef? = nil) {
        self.id = id; self.name = name; self.text = text; self.textBox = textBox; self.background = background; self.media = media
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Theme"
        text = (try? c.decode(TextStyle.self, forKey: .text)) ?? TextStyle()
        textBox = (try? c.decode(Box.self, forKey: .textBox)) ?? .safe
        background = (try? c.decode(RGBA.self, forKey: .background)) ?? .black
        media = try? c.decode(MediaRef.self, forKey: .media)
    }
}

// MARK: - Playlists

enum PlaylistItemKind: Codable, Hashable {
    case presentation(UUID)
    case header(String)                  // its color is the item's `color`
    case media(MediaRef)
    case placeholder(String)             // a slot to fill later
}

struct PlaylistItem: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: PlaylistItemKind
    var arrangementID: UUID? = nil
    var color: RGBA? = nil
    var label: String? = nil             // Director's title when it differs from the slides' (versions of one song)
}

struct Playlist: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var date: Date? = nil
    var items: [PlaylistItem] = []
    var directorSetlistID: UUID? = nil   // kept in step with this Churchfront Director setlist (ServiceSync)
}

// MARK: - Layers, screens and looks

/// The layers, bottom to top, in the order they stack.
enum Layer: String, Codable, CaseIterable, Identifiable {
    /// A live source (a camera, an NDI source or a window) under everything else. Media covers it; Clear All
    /// and Clear to logo always leave it up (only its own clear takes it down).
    case videoInput = "video"
    case media, slide, announcements, props, messages
    var id: String { rawValue }
    var title: String {
        switch self {
        case .videoInput: "Video input"
        case .media: "Media"
        case .slide: "Slide"
        case .announcements: "Announcements"
        case .props: "Props"
        case .messages: "Messages"
        }
    }
}

enum ScreenRole: String, Codable, CaseIterable { case audience, stage }

enum OutputTarget: Codable, Hashable {
    case none
    case display(String)                 // NSScreen localizedName
    case window                          // a movable window, for testing
    case decklink(device: Int, mode: String, keyer: Bool)
    case decklinkFillKey(fill: Int, key: Int, mode: String)  // fill on one output, key on another (Duo 2, Quad 2), when the card's keyer isn't used
    case ndi(name: String, alpha: Bool)  // an NDI source on the network; alpha keeps transparency (lower thirds into vMix or OBS)
    case decklinkGroup(tiles: [DeckLinkTile])  // one screen across several outputs, each a region sent 1:1 in its top left
}

/// One output of a group: a region of the screen, in the screen's pixels from its top left, sent at its own
/// size in the top left corner of that output's signal. An LED wall's processor reads each half from there.
struct DeckLinkTile: Codable, Hashable {
    var device: Int
    var mode: String = "1080p5994"
    var x = 0, y = 0, w = 1920, h = 1080
    var region: CGRect { CGRect(x: x, y: y, width: w, height: h) }

    /// Equal slices across a screen, one per output (an LED wall fed by two or more outputs).
    static func split(width: Int, height: Int, devices: [Int], mode: String) -> [DeckLinkTile] {
        let n = max(1, devices.count)
        return devices.enumerated().map { i, d in
            let x0 = width * i / n, x1 = width * (i + 1) / n
            return DeckLinkTile(device: d, mode: mode, x: x0, y: 0, w: x1 - x0, h: height)
        }
    }
}

struct ScreenConfig: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var role: ScreenRole = .audience
    var output: OutputTarget = .none
    var width: Int = 1920
    var height: Int = 1080
    var stageLayoutID: UUID? = nil
    var stageNDIOrientation: StageOrientation? = nil
    var enabled: Bool = true
    var shape: ScreenShape? = nil        // region, mask and edge blend
    var lightsShare: String? = nil       // "words", or "off"; nil or "full" the whole picture (every screen is shared unless turned off)
    var canvasID: UUID? = nil            // the canvas this screen's media layer comes from; nil: the screen's own
    var canvasPart: CanvasPart? = nil    // which part of that canvas; nil is all of it
    var slideTransition: Transition? = nil   // this screen's own words fade (slide and announcement layers); wins over the show, presentation and slide
    var mediaTransition: Transition? = nil   // this screen's own media fade; nil follows the show, presentation and slide

    var ndiOrientation: StageOrientation { role == .stage ? stageNDIOrientation ?? .landscape : .landscape }

    var previewSize: CGSize {
        if case .ndi = output, role == .stage { return ndiOrientation.size }
        return CGSize(width: width, height: height)
    }

    var previewAspect: CGFloat { previewSize.width / max(1, previewSize.height) }
}

struct ScreenLook: Codable, Hashable {
    var layers: Set<Layer> = Set(Layer.allCases)
    var themeID: UUID? = nil             // overrides the presentation's theme
    var stageLayoutID: UUID? = nil       // a stage screen's layout in this look; nil keeps the screen's own
    var lowerThirdID: UUID? = nil        // this screen shows the words as this lower third (wins over themeID)
    var songsWordsOnly: Bool = false     // while a song is live, leave out the media and video input layers (a key shows lyrics; other items full screen)
}

struct Look: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var screens: [UUID: ScreenLook] = [:]

    func look(for screen: UUID) -> ScreenLook { screens[screen] ?? ScreenLook() }
}

// MARK: - Stage

enum StageItemKind: String, Codable, CaseIterable {
    case currentSlide, nextSlide, currentText, nextText, notes, clock, timer
    case stageMessage, groupName, nextGroup, playlistItem, videoCountdown, playback
    case screen                          // another screen's output, for a multiview
    case camera                          // a camera or capture card, live, for a multiview
    case website                         // a web page, its address in `address`
    var title: String {
        switch self {
        case .currentSlide: "Current slide"
        case .nextSlide: "Next slide"
        case .currentText: "Current text"
        case .nextText: "Next text"
        case .notes: "Slide notes"
        case .clock: "Clock"
        case .timer: "Timer"
        case .stageMessage: "Stage message"
        case .groupName: "Group name"
        case .nextGroup: "Next group"
        case .playlistItem: "Playlist item"
        case .videoCountdown: "Video countdown"
        case .playback: "Playback (section and time)"
        case .screen: "Screen output"
        case .camera: "Camera"
        case .website: "Website"
        }
    }
}

struct StageItem: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind: StageItemKind
    var box: Box
    var size: Double = 60
    var color: RGBA = .white
    var timerID: UUID? = nil
    var showChords: Bool = true          // current and next text show chords when the song has them
    var numbers: Bool = false            // Nashville numbers instead of letters
    var screenID: UUID? = nil            // for `.screen`
    var cameraID: String? = nil          // for `.camera`: the camera's device id
    var address: String? = nil           // for `.website`: the page's address
    var chordColor: RGBA? = nil          // chords in their own colour; nil is the accent
    // The look of a stage item, all optional so older layouts draw as before (nil = the built-in default).
    var font: String? = nil              // family; nil is Figtree
    var weight: Int? = nil               // 100 to 900; nil is each kind's usual weight
    var hAlign: HAlign? = nil            // nil: centred for clocks, timers and messages, left for the rest
    var vAlign: VAlign? = nil            // nil: middle for clocks, timers and messages, top for the rest
    var uppercase: Bool? = nil
    var chordScale: Double? = nil        // chord size against the words; nil is 0.7
    var fill: RGBA? = nil                // a box behind the item
    var cornerRadius: Double? = nil
    var borderColor: RGBA? = nil         // nil: none (a stage message keeps its outline in the text colour)
    var borderWidth: Double? = nil
    var padding: Double? = nil           // inside the box; nil is 8
    var labelColor: RGBA? = nil          // timer name, playback times; nil is grey
    var showLabel: Bool? = nil           // the timer's name above it; nil shows it
    var overrunColor: RGBA? = nil        // a timer past zero; nil is red
    var accentColor: RGBA? = nil         // playback's next-section line; nil is teal
    var prefix: String? = nil            // before the words, e.g. the next group's "Next: "
    var showKey: Bool? = nil             // the song's key beside the group name; nil shows it
    var clockFormat: String? = nil       // e.g. "h:mm", "HH:mm:ss"; nil is "h:mm:ss"

    init(id: UUID = UUID(), kind: StageItemKind, box: Box, size: Double = 60, color: RGBA = .white,
         timerID: UUID? = nil, showChords: Bool = true) {
        self.id = id; self.kind = kind; self.box = box; self.size = size; self.color = color
        self.timerID = timerID; self.showChords = showChords
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        kind = (try? c.decode(StageItemKind.self, forKey: .kind)) ?? .clock
        box = (try? c.decode(Box.self, forKey: .box)) ?? Box(x: 100, y: 100, w: 600, h: 140)
        size = (try? c.decode(Double.self, forKey: .size)) ?? 60
        color = (try? c.decode(RGBA.self, forKey: .color)) ?? .white
        timerID = try? c.decode(UUID.self, forKey: .timerID)
        showChords = (try? c.decode(Bool.self, forKey: .showChords)) ?? true
        numbers = (try? c.decode(Bool.self, forKey: .numbers)) ?? false
        screenID = try? c.decode(UUID.self, forKey: .screenID)
        cameraID = try? c.decode(String.self, forKey: .cameraID)
        address = try? c.decode(String.self, forKey: .address)
        chordColor = try? c.decode(RGBA.self, forKey: .chordColor)
        font = try? c.decode(String.self, forKey: .font)
        weight = try? c.decode(Int.self, forKey: .weight)
        hAlign = try? c.decode(HAlign.self, forKey: .hAlign)
        vAlign = try? c.decode(VAlign.self, forKey: .vAlign)
        uppercase = try? c.decode(Bool.self, forKey: .uppercase)
        chordScale = try? c.decode(Double.self, forKey: .chordScale)
        fill = try? c.decode(RGBA.self, forKey: .fill)
        cornerRadius = try? c.decode(Double.self, forKey: .cornerRadius)
        borderColor = try? c.decode(RGBA.self, forKey: .borderColor)
        borderWidth = try? c.decode(Double.self, forKey: .borderWidth)
        padding = try? c.decode(Double.self, forKey: .padding)
        labelColor = try? c.decode(RGBA.self, forKey: .labelColor)
        showLabel = try? c.decode(Bool.self, forKey: .showLabel)
        overrunColor = try? c.decode(RGBA.self, forKey: .overrunColor)
        accentColor = try? c.decode(RGBA.self, forKey: .accentColor)
        prefix = try? c.decode(String.self, forKey: .prefix)
        showKey = try? c.decode(Bool.self, forKey: .showKey)
        clockFormat = try? c.decode(String.self, forKey: .clockFormat)
    }
}

enum StageOrientation: String, Codable, CaseIterable {
    case landscape, portrait

    var width: Int { self == .portrait ? 1080 : 1920 }
    var height: Int { self == .portrait ? 1920 : 1080 }
    var size: CGSize { CGSize(width: width, height: height) }
    var aspect: CGFloat { size.width / size.height }
    var title: String { "\(rawValue.capitalized) \(width) × \(height)" }
}

struct StageLayout: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var background: RGBA = .black
    var items: [StageItem] = []
    var orientation: StageOrientation? = nil

    var canvasOrientation: StageOrientation { orientation ?? .landscape }
    var size: CGSize { canvasOrientation.size }

    /// Keep each item upright and its shape unchanged. Fit the group about the canvas centre
    /// so a centred column stays centred even when it has labels to one side.
    mutating func convert(to orientation: StageOrientation) {
        guard orientation != canvasOrientation else { return }
        let old = size, new = orientation.size
        let halfWidth = items.reduce(1.0) { max($0, abs($1.box.x - old.width / 2), abs($1.box.x + $1.box.w - old.width / 2)) }
        let halfHeight = items.reduce(1.0) { max($0, abs($1.box.y - old.height / 2), abs($1.box.y + $1.box.h - old.height / 2)) }
        let scale = min(max(new.width / old.width, new.height / old.height),
                        (new.width - 24) / (2 * halfWidth), (new.height - 24) / (2 * halfHeight))
        var spacingX = max(scale, new.width / old.width)
        var spacingY = max(scale, new.height / old.height)
        for item in items {
            let b = item.box
            let dx = abs(b.rect.midX - old.width / 2), dy = abs(b.rect.midY - old.height / 2)
            if dx > 0 { spacingX = min(spacingX, ((new.width - b.w * scale) / 2 - 12) / dx) }
            if dy > 0 { spacingY = min(spacingY, ((new.height - b.h * scale) / 2 - 12) / dy) }
        }
        for i in items.indices {
            let b = items[i].box
            items[i].box = Box(x: new.width / 2 + (b.rect.midX - old.width / 2) * spacingX - b.w * scale / 2,
                               y: new.height / 2 + (b.rect.midY - old.height / 2) * spacingY - b.h * scale / 2,
                               w: b.w * scale, h: b.h * scale)
            items[i].size *= scale
            items[i].padding = (items[i].padding ?? 8) * scale
            items[i].cornerRadius = items[i].cornerRadius.map { $0 * scale }
            items[i].borderWidth = items[i].borderWidth.map { $0 * scale }
        }
        self.orientation = orientation
    }
}

// MARK: - Props, messages, timers, macros

struct Prop: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var elements: [SlideElement] = []
    var autoClear: Double? = nil         // seconds on screen before it takes itself down

    init(id: UUID = UUID(), name: String, elements: [SlideElement] = [], autoClear: Double? = nil) {
        self.id = id; self.name = name; self.elements = elements; self.autoClear = autoClear
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Prop"
        elements = c.decodeLossy([SlideElement].self, forKey: .elements) ?? []
        autoClear = try? c.decode(Double.self, forKey: .autoClear)
    }
}

/// How a message looks on the audience screens: its text style, box and bar colour. Many messages share one, so a
/// church styles its messages once in Design, and each message picks a style in Messages.
struct MessageStyle: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var style = TextStyle()
    var box = MessageStyle.bottom
    var fill = RGBA(r: 0, g: 0, b: 0, a: 0.75)

    static let bottom = Box(x: 0, y: 960, w: 1920, h: 120)
    static let top = Box(x: 0, y: 0, w: 1920, h: 120)
    static let fullScreen = Box(x: 0, y: 0, w: 1920, h: 1080)

    /// Places a style can start from, with their names.
    static let places: [(name: String, box: Box)] = [("Bottom", bottom), ("Top", top), ("Full screen", fullScreen)]

    init(id: UUID = UUID(), name: String, style: TextStyle = TextStyle(), box: Box = MessageStyle.bottom,
         fill: RGBA = RGBA(r: 0, g: 0, b: 0, a: 0.75)) {
        self.id = id; self.name = name; self.style = style; self.box = box; self.fill = fill
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MessageStyle(name: "Message style")
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? d.name
        style = (try? c.decode(TextStyle.self, forKey: .style)) ?? d.style
        box = (try? c.decode(Box.self, forKey: .box)) ?? d.box
        fill = (try? c.decode(RGBA.self, forKey: .fill)) ?? d.fill
    }

    /// The same look, whatever the name.
    func looksLike(_ m: MessageDef) -> Bool { style == m.style && box == m.box && fill == m.fill }

    /// A name for a style made from older messages' own look, by where its box sits.
    static func describe(_ box: Box) -> String {
        if box.h >= 900 { return "Full-screen card" }
        return box.y + box.h / 2 < 540 ? "Bar along the top" : "Bar along the bottom"
    }
}

struct MessageDef: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var template: String                 // "{Name}, please come to the kids check in"
    /// The message's look: a style in `ShowConfig.messageStyles`. Nil (an older show) or one that is gone is settled
    /// by `ShowConfig.settleMessageStyles`, which picks or makes a style from the fields below.
    var styleID: UUID? = nil
    /// The look as older copies stored it on each message. Kept in step with the message's style (so older copies
    /// and anything reading these still draw it right), and read when the message has no style yet.
    var style = TextStyle()
    var box = MessageStyle.bottom
    var fill = RGBA(r: 0, g: 0, b: 0, a: 0.75)
    /// Where it shows: the audience screens (the messages layer, as every message did before; nil reads as this),
    /// the stage screens (as the stage message), or both.
    var destination: MessageDestination? = nil
    var shows: MessageDestination { destination ?? .audience }

    /// The {tokens} in the template, in order, once each. A field can start filled in:
    /// {Message=Owner of a } puts "Owner of a " in the box for the operator to finish.
    var tokens: [String] { fields.map(\.name) }

    /// What a field starts with, "" when the template gives nothing.
    func start(_ token: String) -> String { fields.first { $0.name == token }?.start ?? "" }

    private var fields: [(name: String, start: String)] {
        var out: [(name: String, start: String)] = []
        let s = template as NSString
        for m in MessageDef.fieldPattern.matches(in: template, range: NSRange(location: 0, length: s.length)) {
            let (name, start) = MessageDef.split(s.substring(with: m.range(at: 1)))
            // Live tokens ({time}, {timer:Name}) fill themselves; the operator types the rest.
            if !out.contains(where: { $0.name == name }), !MessageDef.liveTokens.contains(where: { name.lowercased() == $0 || name.lowercased().hasPrefix("timer:") }) {
                out.append((name, start))
            }
        }
        return out
    }

    private static let fieldPattern = try! NSRegularExpression(pattern: "\\{([^}]+)\\}")

    private static func split(_ raw: String) -> (String, String) {
        guard let eq = raw.firstIndex(of: "=") else { return (raw, "") }
        return (raw[..<eq].trimmingCharacters(in: .whitespaces), String(raw[raw.index(after: eq)...]))
    }

    static let liveTokens = ["time", "time:seconds", "date", "day"]

    func render(_ values: [String: String]) -> String {
        var s = template
        let ns = template as NSString
        for m in MessageDef.fieldPattern.matches(in: template, range: NSRange(location: 0, length: ns.length)).reversed() {
            let raw = ns.substring(with: m.range(at: 1))
            guard raw.contains("=") else { continue }
            let (name, start) = MessageDef.split(raw)
            s = (s as NSString).replacingCharacters(in: m.range, with: values[name] ?? start)
        }
        for (k, v) in values { s = s.replacingOccurrences(of: "{\(k)}", with: v) }
        return s
    }
}

/// Where a message goes up: the audience screens' messages layer, the stage screens (as the stage message), or both.
enum MessageDestination: String, Codable, CaseIterable, Identifiable {
    case audience, stage, both
    var id: String { rawValue }
    var title: String {
        switch self {
        case .audience: "Audience"
        case .stage: "Stage"
        case .both: "Both"
        }
    }
    var toAudience: Bool { self != .stage }
    var toStage: Bool { self != .audience }
    static func named(_ s: String) -> MessageDestination? {
        switch s.lowercased().trimmingCharacters(in: .whitespaces) {
        case "audience", "front", "screens", "audience screens": .audience
        case "stage", "stage screens", "band": .stage
        case "both", "all", "audience and stage": .both
        default: nil
        }
    }
}

enum TimerKind: String, Codable, CaseIterable { case countdown, countdownToTime, elapsed, toNextService }   

/// When the church meets. A timer can count down to the next of these (8:30 or 10:30 on a Sunday),
/// so one countdown cue serves every service.
struct ServiceTime: Codable, Hashable, Identifiable {
    var id = UUID()
    var weekday = 1          // 1 Sunday ... 7 Saturday
    var hour = 10
    var minute = 30

    init(id: UUID = UUID(), weekday: Int = 1, hour: Int = 10, minute: Int = 30) {
        self.id = id; self.weekday = weekday; self.hour = hour; self.minute = minute
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        weekday = min(7, max(1, (try? c.decode(Int.self, forKey: .weekday)) ?? 1))
        hour = min(23, max(0, (try? c.decode(Int.self, forKey: .hour)) ?? 10))
        minute = min(59, max(0, (try? c.decode(Int.self, forKey: .minute)) ?? 30))
    }

    /// A service counted to stays the one counted to for this long after it starts, so a countdown
    /// cued a few minutes late still counts to it (and runs past zero) rather than jumping to the next.
    static let grace: TimeInterval = 20 * 60

    /// The start of the next service at or after `now` less the grace, or nil with no service times.
    static func next(after now: Date, in times: [ServiceTime]) -> Date? {
        let cal = Calendar.current
        let from = now.addingTimeInterval(-grace)
        return times.compactMap { t in
            cal.nextDate(after: from, matching: DateComponents(hour: t.hour, minute: t.minute, second: 0, weekday: t.weekday), matchingPolicy: .nextTime)
        }.min()
    }
}

/// The stream going live at a time each week (Sunday 10:25), and ending when the operator ends it (the default), at a
/// time, or after a while. GoLiveScheduler warns the operator first, goes live to the saved destination, and ends only
/// a stream it started, and only when the entry has an end. An entry can name a macro (a pre-live look, an
/// announcement loop) that runs as the schedule goes live. The recording follows the stream through "Record when
/// streaming"; nothing here records on its own.
struct ScheduledGoLive: Codable, Hashable, Identifiable {
    var id = UUID()
    var enabled = true
    var weekday = 1          // 1 Sunday ... 7 Saturday
    var hour = 10
    var minute = 25
    var noEnd = true         // true: runs until the operator ends it; false: ends by `endsAtTime`
    var endsAtTime = false   // false: ends after `minutes`; true: ends at endHour:endMinute
    var minutes = 90
    var endHour = 12
    var endMinute = 0
    var macroID: UUID?       // a macro run as the schedule goes live; nil runs none

    /// How a go-live ends, as the schedule editor offers it.
    enum EndMode: String, CaseIterable, Hashable { case none, after, at }

    /// With neither `minutes` nor an end time it has no end, unless `noEnd` says otherwise.
    init(id: UUID = UUID(), enabled: Bool = true, weekday: Int = 1, hour: Int = 10, minute: Int = 25,
         endsAtTime: Bool = false, minutes: Int? = nil, endHour: Int = 12, endMinute: Int = 0, noEnd: Bool? = nil, macroID: UUID? = nil) {
        self.id = id; self.enabled = enabled; self.weekday = weekday; self.hour = hour; self.minute = minute
        self.endsAtTime = endsAtTime; self.minutes = minutes ?? 90; self.endHour = endHour; self.endMinute = endMinute
        self.noEnd = noEnd ?? (!endsAtTime && minutes == nil)
        self.macroID = macroID
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ScheduledGoLive()
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? d.enabled
        weekday = min(7, max(1, (try? c.decode(Int.self, forKey: .weekday)) ?? d.weekday))
        hour = min(23, max(0, (try? c.decode(Int.self, forKey: .hour)) ?? d.hour))
        minute = min(59, max(0, (try? c.decode(Int.self, forKey: .minute)) ?? d.minute))
        endsAtTime = (try? c.decode(Bool.self, forKey: .endsAtTime)) ?? d.endsAtTime
        let givenMinutes = try? c.decode(Int.self, forKey: .minutes)
        minutes = min(Self.longest, max(1, givenMinutes ?? d.minutes))
        endHour = min(23, max(0, (try? c.decode(Int.self, forKey: .endHour)) ?? d.endHour))
        endMinute = min(59, max(0, (try? c.decode(Int.self, forKey: .endMinute)) ?? d.endMinute))
        // Schedules saved before an end was optional always wrote minutes, so they keep the end they had. An entry
        // given without minutes or an end time (the connector's set_object) has no end.
        noEnd = (try? c.decode(Bool.self, forKey: .noEnd)) ?? (givenMinutes == nil && !endsAtTime)
        macroID = try? c.decodeIfPresent(UUID.self, forKey: .macroID)
    }

    /// Twelve hours: an end time earlier in the day than the start is the next morning, up to this.
    static let longest = 12 * 60
    /// A go-live with no end that is first seen after its start (the app opened late) still goes live up to this
    /// many minutes after the start, the window an end would otherwise give.
    static let lateStart = 60

    var endMode: EndMode {
        get { noEnd ? .none : endsAtTime ? .at : .after }
        set { noEnd = newValue == .none; if newValue != .none { endsAtTime = newValue == .at } }
    }

    /// How long it stays live, in minutes, when it has an end: to the end time (the next day when that is earlier),
    /// or `minutes`. Unused for an entry with no end.
    var length: Int {
        guard endsAtTime else { return min(Self.longest, max(1, minutes)) }
        var m = (endHour * 60 + endMinute) - (hour * 60 + minute)
        if m <= 0 { m += 24 * 60 }
        return min(Self.longest, m)
    }

    /// When a run starting at `start` ends: nil when the operator ends it.
    func end(from start: Date) -> Date? { noEnd ? nil : start.addingTimeInterval(TimeInterval(length * 60)) }

    /// How long after its start a go-live first seen late still happens: to its end, or `lateStart` with no end.
    var window: TimeInterval { TimeInterval((noEnd ? Self.lateStart : length) * 60) }

    /// The start and end (nil with no end) of the run going on at `now`, if one is: within its end, or for one with
    /// no end within `lateStart` of its start.
    func occurrence(at now: Date, calendar cal: Calendar = .current) -> (start: Date, end: Date?)? {
        let span = window
        guard let start = cal.nextDate(after: now.addingTimeInterval(-span - 1), matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday),
                                       matchingPolicy: .nextTime), start <= now else { return nil }
        return now < start.addingTimeInterval(span) ? (start, end(from: start)) : nil
    }

    /// The next start after `now`.
    func nextStart(after now: Date, calendar cal: Calendar = .current) -> Date? {
        cal.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday), matchingPolicy: .nextTime)
    }

    /// `schedule` with one go-live per service time added, starting `lead` minutes before it and staying live
    /// `minutes`. A start already in the schedule isn't added twice.
    static func adding(forServices times: [ServiceTime], to schedule: [ScheduledGoLive], lead: Int = 5, minutes: Int = 90) -> [ScheduledGoLive] {
        var out = schedule
        for t in times {
            var m = t.hour * 60 + t.minute - lead
            var day = t.weekday
            if m < 0 { m += 24 * 60; day = day == 1 ? 7 : day - 1 }
            let r = ScheduledGoLive(weekday: day, hour: m / 60, minute: m % 60, minutes: minutes)
            if !out.contains(where: { $0.weekday == r.weekday && $0.hour == r.hour && $0.minute == r.minute }) { out.append(r) }
        }
        return out
    }

    static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    /// "Sunday 10:25 until you end it", "Sunday 10:25 to 11:45" or "Sunday 10:25 for 90 min": what the operator is
    /// asked and shown.
    var text: String {
        String(format: "%@ %d:%02d ", Self.weekdays[weekday - 1], hour, minute) + endText
    }
    /// The text with the macro it runs, by name from `macros`: "Sunday 11:10 until you end it, running Pre-live".
    func text(macros: [Macro]) -> String {
        guard let id = macroID else { return text }
        return text + ", running " + (macros.first { $0.id == id }.map { $0.name } ?? "a macro that no longer exists")
    }
    /// How it ends, as text: "until you end it", "to 11:45" or "for 90 min".
    var endText: String {
        switch endMode {
        case .none: "until you end it"
        case .at: String(format: "to %d:%02d", endHour, endMinute)
        case .after: "for \(length) min"
        }
    }
}

/// The show's go-live schedule: the times, and how long before each the operator is warned.
struct GoLiveSchedule: Codable, Hashable {
    var warningMinutes = 2
    var entries: [ScheduledGoLive] = []

    static let warningRange = 1...15

    init(warningMinutes: Int = 2, entries: [ScheduledGoLive] = []) { self.warningMinutes = warningMinutes; self.entries = entries }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        warningMinutes = min(Self.warningRange.upperBound, max(Self.warningRange.lowerBound, (try? c.decode(Int.self, forKey: .warningMinutes)) ?? 2))
        entries = c.decodeLossy([ScheduledGoLive].self, forKey: .entries) ?? []
    }
}

struct TimerDef: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var kind: TimerKind = .countdown
    var duration: Double = 300           // seconds, for countdown
    var target: Date = Date()            // time of day, for countdownToTime
    var allowsOverrun: Bool = true
    var cues: [TimerCue] = []            // actions run as it passes a time
}

/// When a running timer passes `at` seconds (left, for a countdown; counted, for an elapsed
/// timer), its actions run once: at 1:00 left, put up the big countdown slide.
struct TimerCue: Codable, Hashable {
    var at: Double
    var actions: [Action] = []

    init(at: Double, actions: [Action] = []) { self.at = at; self.actions = actions }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        at = (try? c.decode(Double.self, forKey: .at)) ?? 0
        actions = c.decodeLossy([Action].self, forKey: .actions) ?? []
    }
}

struct Macro: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var color: RGBA = .refresh
    var actions: [Action] = []
    /// A moment of the service (Worship, Sermon): its button stays lit in Show mode until another moment runs.
    var moment = false
    /// An SF Symbol for its button in Show mode; nil draws a bolt.
    var icon: String?
    /// Who last set its steps: "ai" (a connector call) or "you" (the operator).
    var stepsBy: String?
    /// Its own key in Show mode (`MacroKeys`): a lower case character or a function key's name ("F8"). Nil: the first
    /// ten macros get 1 to 9 and 0 by position.
    var key: String?

    init(id: UUID = UUID(), name: String, color: RGBA = .refresh, actions: [Action] = [], moment: Bool = false, icon: String? = nil, stepsBy: String? = nil, key: String? = nil) {
        self.id = id; self.name = name; self.color = color; self.actions = actions; self.moment = moment; self.icon = icon; self.stepsBy = stepsBy
        self.key = key
    }
}

// MARK: - Actions

enum MIDIMessageKind: String, Codable, CaseIterable { case noteOn, noteOff, controlChange, programChange }

/// Everything the app can be told to do, from a button, a slide, a macro,
/// MIDI, RossTalk, TCP, UDP, OSC or HTTP.
enum Action: Codable, Hashable {
    case next
    case previous
    case nextItem                               // next playlist item
    case previousItem
    case triggerSlide(presentation: UUID, index: Int)
    case triggerPlaylistItem(playlist: UUID, item: Int, slide: Int)
    case triggerGroup(name: String)             // "Chorus" in the live presentation
    case clearAll
    case clear(Layer)
    case clearToLogo
    case setLook(UUID)
    case setStageLayout(screen: UUID?, layout: UUID)   // a stage layout on one stage screen, or every one (nil)
    case macro(UUID)
    case toggleProp(UUID)
    case showMessage(UUID, [String: String])
    case hideMessage
    case stageMessage(String)
    case hideStageMessage
    case startTimer(UUID)
    case stopTimer(UUID)
    case resetTimer(UUID)
    case playMedia(MediaRef)
    case playVideoInput(MediaRef)               // a camera, NDI source or window on the video input layer
    case canvasMedia(canvas: UUID, media: MediaRef?)   // a canvas's own media; nil clears it (back to the main layer)
    case spanCanvas(canvas: UUID, on: Bool?)    // media across the canvas's screens, or each its own; nil toggles
    case playAudioPlaylist(UUID)                // the audio bin's music, with crossfades
    case nextTrack
    case stopAudio                              // fades the music out, leaves video alone
    case pauseMedia
    case resumeMedia
    case wait(Double)                           // seconds, inside a macro
    case showMode(Bool?)                        // the operator window's Show mode, or Edit mode; nil toggles
    case record(Bool?)                          // start (true) or stop (false) recording; nil toggles
    case stream(Bool?)                          // go live (true) or end the stream (false); nil toggles
    /// A PTZ camera to one of its presets (the camera's own slot, as the joystick numbers it); with `thenSwitch`,
    /// once it has had time to get there, the camera goes on air by its switch macro (else its video input).
    /// `after` is that wait in seconds; nil is the preset's travel time, else the camera's (`CameraCues`).
    case cameraPreset(camera: UUID, preset: Int, thenSwitch: Bool, after: Double?)
    case cameraStop(UUID?)                      // stop a PTZ camera moving (nil: every camera); never moves one
    // Outbound communication
    case sendMIDI(port: String, kind: MIDIMessageKind, channel: Int, number: Int, value: Int)
    case sendTCP(host: String, port: Int, text: String)
    case sendUDP(host: String, port: Int, text: String)
    case sendOSC(host: String, port: Int, address: String, args: [String])
    case sendRossTalk(host: String, port: Int, command: String)
    case http(method: String, url: String, body: String)

    var title: String {
        switch self {
        case .next: "Next slide"
        case .previous: "Previous slide"
        case .nextItem: "Next playlist item"
        case .previousItem: "Previous playlist item"
        case .triggerSlide(_, let i): "Trigger slide \(i + 1)"
        case .triggerPlaylistItem(_, let i, let s): "Playlist item \(i + 1), slide \(s + 1)"
        case .triggerGroup(let n): "Go to \(n)"
        case .clearAll: "Clear all"
        case .clear(let l): "Clear \(l.title.lowercased())"
        case .clearToLogo: "Clear to logo"
        case .setLook: "Change look"
        case .setStageLayout(_, let id): "Stage: \(Store.shared.show.stageLayouts.first { $0.id == id }?.name ?? "layout")"
        case .macro: "Run macro"
        case .toggleProp: "Toggle prop"
        case .showMessage: "Show message"
        case .hideMessage: "Hide message"
        case .stageMessage(let s): "Stage message: \(s)"
        case .hideStageMessage: "Hide stage message"
        case .startTimer: "Start timer"
        case .stopTimer: "Stop timer"
        case .resetTimer: "Reset timer"
        case .playMedia(let m): "Play \(m.name)"
        case .playVideoInput(let m): "Video input: \(m.name)"
        case .canvasMedia(let c, let m): m.map { "Play \($0.name) on \(Store.shared.canvas(c)?.name ?? "a canvas")" } ?? "Clear \(Store.shared.canvas(c)?.name ?? "a canvas")"
        case .spanCanvas(let c, let on): "\(Store.shared.canvas(c)?.name ?? "Canvas"): " + (on.map { $0 ? "span across screens" : "each screen its own" } ?? "toggle spanning")
        case .playAudioPlaylist: "Play music"
        case .nextTrack: "Next track"
        case .stopAudio: "Stop music"
        case .pauseMedia: "Pause media"
        case .resumeMedia: "Resume media"
        case .wait(let s): "Wait \(s) s"
        case .showMode(let on): on == nil ? "Toggle Show mode" : (on! ? "Show mode" : "Edit mode")
        case .record(let on): on == nil ? "Toggle recording" : (on! ? "Start recording" : "Stop recording")
        case .stream(let on): on == nil ? "Toggle the stream" : (on! ? "Go live" : "End the stream")
        case .cameraPreset(_, let n, let sw, _): sw ? "Camera to preset \(n), then switch" : "Camera to preset \(n)"
        case .cameraStop(let id): id == nil ? "Stop every camera" : "Stop the camera"
        case .sendMIDI(_, let k, let ch, let n, let v): "MIDI \(k.rawValue) ch \(ch) \(n) \(v)"
        case .sendTCP(let h, let p, let t): "TCP \(h):\(p) \(t)"
        case .sendUDP(let h, let p, let t): "UDP \(h):\(p) \(t)"
        case .sendOSC(_, _, let a, let args) where args.isEmpty && Lightkey.parse(a) != nil: "Lightkey \(Lightkey.parse(a)!.page): \(Lightkey.parse(a)!.cue)"
        case .sendOSC(let h, let p, let a, _): "OSC \(h):\(p) \(a)"
        case .sendRossTalk(let h, _, let c): "RossTalk \(h) \(c)"
        case .http(let m, let u, _): "\(m) \(u)"
        }
    }
}

// MARK: - Control input mappings

enum ControlTrigger: Codable, Hashable {
    case midiNote(channel: Int?, note: Int)            // channel nil is any, 1 to 16
    case midiCC(channel: Int?, cc: Int, value: Int?)   // value nil is any non zero
    case midiProgram(channel: Int?, program: Int)
    case rossGPI(Int)
    case rossCC(bank: Int, number: Int)
    case text(String)                                  // TCP or UDP line
    case osc(String)                                   // OSC address

    var title: String {
        switch self {
        case .midiNote(let ch, let n): "MIDI note \(n)" + (ch.map { " ch \($0)" } ?? "")
        case .midiCC(let ch, let cc, let v): "MIDI CC \(cc)" + (v.map { "=\($0)" } ?? "") + (ch.map { " ch \($0)" } ?? "")
        case .midiProgram(let ch, let p): "MIDI program \(p)" + (ch.map { " ch \($0)" } ?? "")
        case .rossGPI(let n): "RossTalk GPI \(n)"
        case .rossCC(let b, let n): "RossTalk CC \(b):\(n)"
        case .text(let s): "Text \"\(s)\""
        case .osc(let a): "OSC \(a)"
        }
    }
}

struct ControlMapping: Codable, Hashable, Identifiable {
    var id = UUID()
    var trigger: ControlTrigger
    var action: Action
    var enabled: Bool = true
}

/// The ports the control services listen on. The installed app keeps the production ports. Every other copy (a test
/// copy with its own bundle id, `swift run`, the self-tests, any CUESCREENS_*TEST run: `TestCopy`) gets its own
/// block 1000 higher, both as a fresh library's defaults and when it listens: a test copy on a library that has the
/// production ports saved (a copy of the church's library) listens 1000 higher too. So a test copy started while the
/// installed app restarts can't take its ports, and never shares them (Sync's UDP socket allows sharing a port).
enum ControlPorts {
    static let testCopyOffset = 1000
    /// RossTalk, TCP, UDP, OSC, HTTP, Sync and the Presentation API, as the installed app has them by default.
    static let production: [Int] = [7788, 57130, 57131, 57132, 57133, 57134, 50001]
    /// A fresh library's port: `port` in the installed app, 1000 higher in a test copy.
    static func defaultPort(_ port: Int, testCopy: Bool = TestCopy.isTestCopy) -> Int { testCopy ? port + testCopyOffset : port }
    /// The port this copy listens on for a library's `port`: as set in the installed app; in a test copy, a
    /// production port moves 1000 higher (any other port is the operator's own choice and stays).
    static func listening(_ port: Int, testCopy: Bool = TestCopy.isTestCopy) -> Int {
        testCopy && production.contains(port) ? port + testCopyOffset : port
    }
}

struct ControlSettings: Codable, Hashable {
    var midiEnabled = true
    var midiSources: [String] = []       // empty is every source
    // Network control is off in a new library: the operator turns on what they use (security review).
    // Libraries saved before then keep their saved values, so a church's Companion setup keeps working.
    var rossTalkEnabled = false
    var rossTalkPort = ControlPorts.defaultPort(7788)
    var tcpEnabled = false
    var tcpPort = ControlPorts.defaultPort(57130)
    var udpEnabled = false
    var udpPort = ControlPorts.defaultPort(57131)
    var oscEnabled = false
    var oscPort = ControlPorts.defaultPort(57132)
    var httpEnabled = false
    var httpPort = ControlPorts.defaultPort(57133)
    var remotePassword = ""              // the web remote's /api needs it from another computer; kept out of shared files
    /// Control from another computer (RossTalk, TCP, UDP, OSC, HTTP, Sync). Off: only this Mac. See NetAccess.
    var allowRemoteControl = false
    /// With allowRemoteControl, only these addresses (empty is any address on the network).
    var allowedHosts: [String] = []
    var syncEnabled = true               // Churchfront Sync: follow a playback app
    var syncPort = ControlPorts.defaultPort(57134)
    var followPlayback = true
    var syncServicesWithDirector = true  // Director's setlists as services (ServiceSync)
    var directorAddress = ""             // a Director Bonjour can't find (another VLAN): host or host:port
    var makeSlidesFromAudio = true       // a Director song with no slides here gets them from its audio
    var slideLead = 0.7                  // seconds every timed slide comes up ahead of its time, on top of the half beat
    var midiMap = MIDIMap()              // the MIDI note map: controllers and shows built on its layout; off in a new library
    /// Answer a presentation-app network API (the request shapes ProPresenter publishes), so playback and
    /// show apps built to drive that API drive this app. Off in a new library; other computers also need
    /// "Accept control from other computers" (NetAccess).
    var proPresenterAPIEnabled = false
    var proPresenterAPIPort = ControlPorts.defaultPort(50001)
    /// Let a remote (TCP, UDP, OSC, HTTP, RossTalk) start the live stream with a command such as "go live". Off by
    /// default, so a mis-pressed Stream Deck key can't put the church on air; ending the stream always works, and
    /// macros and triggers set up on this Mac go on doing what they were set up to do.
    var allowRemoteGoLive = false
    // Following the band from any track app.
    var guideEnabled = false             // hear the guide track on an audio input
    var guideDevice = ""                 // its input device's UID; empty is the Mac's default input
    var guideChannel = 1                 // which channel of it, 1 based; 0 mixes them all
    var guideTiming = "count"            // GuideCalls.Timing: when a call's section starts
    var guideBars = 1.0                  // for "bars": bars after the call
    var guideSeconds = 2.0               // for "seconds", and the fallback with no count and no tempo
    var guideCountAdvances = true        // a count with no section name moves to the next section
    // Follow the singer on an isolated vocal mic.
    var vocalEnabled = false
    var vocalDevice = ""                 // its input device's UID; empty is the Mac's default input
    var vocalChannel = 1                 // 1 based; 0 mixes them all
    var vocalFlipWords = 2               // the next slide goes up at the second (2) or third (3) to last word
    var midiSectionsEnabled = false      // MIDI notes or program changes as section markers
    var midiSectionChannel = 16          // 1 to 16; 0 is any channel
    var midiSections: [String] = MIDISections.defaultNames   // note (or program) number to section name; "Next" is the next section
    var midiClockTempo = true            // MIDI clock gives the tempo when it arrives
    var proPresenterFollow = false       // put up the live slide ProPresenter reports through its published API
    var proPresenterFollowAddress = ""   // host:port of ProPresenter on another Mac; empty is this Mac, port found
    // Where CueScreens sends its sound (music, slide audio, video sound), as Dante Virtual Soundcard.
    var audioOutputDevice = ""           // the output device's UID; empty is the Mac's default output
    var audioOutputName = ""             // its name, to find it again if its UID changes

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ControlSettings()
        midiEnabled = (try? c.decode(Bool.self, forKey: .midiEnabled)) ?? d.midiEnabled
        midiSources = (try? c.decode([String].self, forKey: .midiSources)) ?? d.midiSources
        rossTalkEnabled = (try? c.decode(Bool.self, forKey: .rossTalkEnabled)) ?? d.rossTalkEnabled
        rossTalkPort = (try? c.decode(Int.self, forKey: .rossTalkPort)) ?? d.rossTalkPort
        tcpEnabled = (try? c.decode(Bool.self, forKey: .tcpEnabled)) ?? d.tcpEnabled
        tcpPort = (try? c.decode(Int.self, forKey: .tcpPort)) ?? d.tcpPort
        udpEnabled = (try? c.decode(Bool.self, forKey: .udpEnabled)) ?? d.udpEnabled
        udpPort = (try? c.decode(Int.self, forKey: .udpPort)) ?? d.udpPort
        oscEnabled = (try? c.decode(Bool.self, forKey: .oscEnabled)) ?? d.oscEnabled
        oscPort = (try? c.decode(Int.self, forKey: .oscPort)) ?? d.oscPort
        httpEnabled = (try? c.decode(Bool.self, forKey: .httpEnabled)) ?? d.httpEnabled
        httpPort = (try? c.decode(Int.self, forKey: .httpPort)) ?? d.httpPort
        remotePassword = (try? c.decode(String.self, forKey: .remotePassword)) ?? d.remotePassword
        // A library saved before this setting existed was reachable from the network: keep it that way.
        allowRemoteControl = (try? c.decode(Bool.self, forKey: .allowRemoteControl)) ?? true
        allowedHosts = (try? c.decode([String].self, forKey: .allowedHosts)) ?? d.allowedHosts
        syncEnabled = (try? c.decode(Bool.self, forKey: .syncEnabled)) ?? d.syncEnabled
        syncPort = (try? c.decode(Int.self, forKey: .syncPort)) ?? d.syncPort
        followPlayback = (try? c.decode(Bool.self, forKey: .followPlayback)) ?? d.followPlayback
        syncServicesWithDirector = (try? c.decode(Bool.self, forKey: .syncServicesWithDirector)) ?? d.syncServicesWithDirector
        directorAddress = (try? c.decode(String.self, forKey: .directorAddress)) ?? d.directorAddress
        makeSlidesFromAudio = (try? c.decode(Bool.self, forKey: .makeSlidesFromAudio)) ?? d.makeSlidesFromAudio
        slideLead = (try? c.decode(Double.self, forKey: .slideLead)) ?? d.slideLead
        midiMap = (try? c.decode(MIDIMap.self, forKey: .midiMap)) ?? d.midiMap
        proPresenterAPIEnabled = (try? c.decode(Bool.self, forKey: .proPresenterAPIEnabled)) ?? d.proPresenterAPIEnabled
        proPresenterAPIPort = (try? c.decode(Int.self, forKey: .proPresenterAPIPort)) ?? d.proPresenterAPIPort
        allowRemoteGoLive = (try? c.decode(Bool.self, forKey: .allowRemoteGoLive)) ?? d.allowRemoteGoLive
        guideEnabled = (try? c.decode(Bool.self, forKey: .guideEnabled)) ?? d.guideEnabled
        guideDevice = (try? c.decode(String.self, forKey: .guideDevice)) ?? d.guideDevice
        guideChannel = (try? c.decode(Int.self, forKey: .guideChannel)) ?? d.guideChannel
        guideTiming = (try? c.decode(String.self, forKey: .guideTiming)) ?? d.guideTiming
        guideBars = (try? c.decode(Double.self, forKey: .guideBars)) ?? d.guideBars
        guideSeconds = (try? c.decode(Double.self, forKey: .guideSeconds)) ?? d.guideSeconds
        guideCountAdvances = (try? c.decode(Bool.self, forKey: .guideCountAdvances)) ?? d.guideCountAdvances
        vocalEnabled = (try? c.decode(Bool.self, forKey: .vocalEnabled)) ?? d.vocalEnabled
        vocalDevice = (try? c.decode(String.self, forKey: .vocalDevice)) ?? d.vocalDevice
        vocalChannel = (try? c.decode(Int.self, forKey: .vocalChannel)) ?? d.vocalChannel
        vocalFlipWords = (try? c.decode(Int.self, forKey: .vocalFlipWords)) ?? d.vocalFlipWords
        midiSectionsEnabled = (try? c.decode(Bool.self, forKey: .midiSectionsEnabled)) ?? d.midiSectionsEnabled
        midiSectionChannel = (try? c.decode(Int.self, forKey: .midiSectionChannel)) ?? d.midiSectionChannel
        midiSections = (try? c.decode([String].self, forKey: .midiSections)) ?? d.midiSections
        midiClockTempo = (try? c.decode(Bool.self, forKey: .midiClockTempo)) ?? d.midiClockTempo
        proPresenterFollow = (try? c.decode(Bool.self, forKey: .proPresenterFollow)) ?? d.proPresenterFollow
        proPresenterFollowAddress = (try? c.decode(String.self, forKey: .proPresenterFollowAddress)) ?? d.proPresenterFollowAddress
        audioOutputDevice = (try? c.decode(String.self, forKey: .audioOutputDevice)) ?? d.audioOutputDevice
        audioOutputName = (try? c.decode(String.self, forKey: .audioOutputName)) ?? d.audioOutputName
    }
}

// MARK: - The show file

/// Everything but the presentations, which live one file each.
/// Music played as a set, one track after another.
struct AudioPlaylist: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var tracks: [MediaRef] = []
    var shuffle = false
    var loop = true
    var crossfade: Double = 3            // seconds between tracks
    /// For music brought in from YouTube through MeTube: the YouTube playlist's id (its list= in a link), and each
    /// downloaded video's YouTube id with the path of its track, so downloading the playlist again adds only new videos.
    var youtubeList: String? = nil
    var youtubeTracks: [String: String] = [:]

    init(id: UUID = UUID(), name: String, tracks: [MediaRef] = []) { self.id = id; self.name = name; self.tracks = tracks }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "Music"
        tracks = c.decodeLossy([MediaRef].self, forKey: .tracks) ?? []
        shuffle = (try? c.decode(Bool.self, forKey: .shuffle)) ?? false
        loop = (try? c.decode(Bool.self, forKey: .loop)) ?? true
        crossfade = (try? c.decode(Double.self, forKey: .crossfade)) ?? 3
        youtubeList = try? c.decode(String.self, forKey: .youtubeList)
        youtubeTracks = (try? c.decode([String: String].self, forKey: .youtubeTracks)) ?? [:]
    }
    private enum CodingKeys: String, CodingKey { case id, name, tracks, shuffle, loop, crossfade, youtubeList, youtubeTracks }
    // Written only when set, so a playlist that didn't come from YouTube saves as it always has.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(tracks, forKey: .tracks)
        try c.encode(shuffle, forKey: .shuffle); try c.encode(loop, forKey: .loop); try c.encode(crossfade, forKey: .crossfade)
        try c.encodeIfPresent(youtubeList, forKey: .youtubeList)
        if !youtubeTracks.isEmpty { try c.encode(youtubeTracks, forKey: .youtubeTracks) }
    }
}

struct ShowConfig: Codable {
    var themes: [Theme] = []
    var playlists: [Playlist] = []
    var screens: [ScreenConfig] = []
    var looks: [Look] = []
    var lookID: UUID? = nil
    var stageLayouts: [StageLayout] = []
    var props: [Prop] = []
    var messages: [MessageDef] = []
    var timers: [TimerDef] = []
    var macros: [Macro] = []
    var mappings: [ControlMapping] = []
    var control = ControlSettings()
    var media: [MediaRef] = []           // the media bin
    var logo: MediaRef? = nil
    var transition: Double = 0.4         // the old single dissolve time; read once into the two below
    var slideTransition = Transition(kind: .dissolve, duration: 0.4)   // the slide layer (text)
    var mediaTransition = Transition(kind: .dissolve, duration: 0.6)   // the media layer
    var audioPlaylists: [AudioPlaylist] = []   // walk-in music and the like
    var propCollections: [ItemCollection] = []   // and its prop (overlay) collections
    var canvases: [MediaCanvas] = []     // content across screens, and media per screen
    var directorLinks: [String: UUID] = [:]  // a Director song id to the presentation the operator gave it (ServiceSync)
    var typeThemes: [String: UUID]? = nil    // each presentation type's theme, by `PresentationKind` raw value; nil until seeded
    var showProfile = ShowProfile()          // what Show mode leaves open, locks or hides
    var lowerThirds: [LowerThird] = []       // lower third designs, for a look's stream or side screens
    var messageStyles: [MessageStyle] = []   // how messages look; each message picks one (`MessageDef.styleID`)
    /// The stage message's quick phrases, one tap each in Show's Stage card; edited in Edit, Messages. A show saved
    /// before they were kept here gets the five the card always had.
    var stagePhrases: [String] = ShowConfig.defaultStagePhrases
    var brand = Brand()                      // the church's colours and fonts, Design, Brand; empty until set
    /// The church's own standing instructions for Claude (Settings, Connections): added to what Ask Claude and the
    /// connector are told, after the built-in rules. Empty until the church writes some.
    var churchInstructions = ""
    static let defaultStagePhrases = ["Wrap it up", "Two minutes", "Go to chorus", "Stretch", "Watch me"]
    var mediaCollections: [ItemCollection] = []  // named groups of media bin items
    var mediaFolders: [MediaFolder] = []          // folders on this Mac the media and audio browser shows in place
    var youtube: [YouTubeVideo] = []              // videos downloaded through MeTube, newest first (Show's YouTube tab)
    var serviceTimes: [ServiceTime] = []          // when the church meets, for countdowns to the next service
    var actionColors: [String: RGBA] = [:]        // each kind of slide action's chip colour, by ActionCategory raw value; missing ones take the default
    var playlistFolders: [ItemCollection] = []    // folders of playlists (items are playlist ids, in order)
    var softLoops: [String] = []                  // video files that loop with a 2 s soft crossfade (`SoftLoop`)
    var goLiveSchedule = GoLiveSchedule()         // the stream going live and ending by the clock (GoLiveScheduler)
    /// Looks in this show know the video input layer. A show saved before it existed has none; on loading, each
    /// of its looks shows video input wherever it showed media (where a camera used to play), and this turns true.
    var videoInputLooks = true
    var cameras: [Camera] = []                    // PTZ cameras Screens moves (Settings, Video inputs); their logins are in the Keychain
    var cameraSettings = CameraSettings()         // camera control on or off (operator only)
    var cameraPresets: [CameraPreset] = []        // names, pictures and travel times of the cameras' own preset slots

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        themes = c.decodeLossy([Theme].self, forKey: .themes) ?? []
        playlists = c.decodeLossy([Playlist].self, forKey: .playlists) ?? []
        screens = c.decodeLossy([ScreenConfig].self, forKey: .screens) ?? []
        looks = c.decodeLossy([Look].self, forKey: .looks) ?? []
        lookID = try? c.decode(UUID.self, forKey: .lookID)
        stageLayouts = c.decodeLossy([StageLayout].self, forKey: .stageLayouts) ?? []
        props = c.decodeLossy([Prop].self, forKey: .props) ?? []
        messages = c.decodeLossy([MessageDef].self, forKey: .messages) ?? []
        timers = c.decodeLossy([TimerDef].self, forKey: .timers) ?? []
        macros = c.decodeLossy([Macro].self, forKey: .macros) ?? []
        mappings = c.decodeLossy([ControlMapping].self, forKey: .mappings) ?? []
        control = (try? c.decode(ControlSettings.self, forKey: .control)) ?? ControlSettings()
        media = c.decodeLossy([MediaRef].self, forKey: .media) ?? []
        logo = try? c.decode(MediaRef.self, forKey: .logo)
        transition = (try? c.decode(Double.self, forKey: .transition)) ?? 0.4
        slideTransition = (try? c.decode(Transition.self, forKey: .slideTransition)) ?? Transition(kind: .dissolve, duration: transition)
        mediaTransition = (try? c.decode(Transition.self, forKey: .mediaTransition)) ?? Transition(kind: .dissolve, duration: max(transition, 0.6))
        audioPlaylists = c.decodeLossy([AudioPlaylist].self, forKey: .audioPlaylists) ?? []
        // Macros are one list in the order the operator sets. A show saved with groups of macros (macroCollections)
        // takes the order Show mode listed them in, and the groups go.
        let legacy = try decoder.container(keyedBy: NameKey.self)
        if let groups = legacy.decodeLossy([ItemCollection].self, forKey: "macroCollections") {
            macros = MacroKeys.shownOrder(macros, groups: groups)
        }
        settleMacroKeys()
        propCollections = c.decodeLossy([ItemCollection].self, forKey: .propCollections) ?? []
        canvases = c.decodeLossy([MediaCanvas].self, forKey: .canvases) ?? []
        lowerThirds = c.decodeLossy([LowerThird].self, forKey: .lowerThirds) ?? []
        messageStyles = c.decodeLossy([MessageStyle].self, forKey: .messageStyles) ?? []
        stagePhrases = (try? c.decode([String].self, forKey: .stagePhrases)) ?? Self.defaultStagePhrases
        brand = (try? c.decode(Brand.self, forKey: .brand)) ?? Brand()
        churchInstructions = (try? c.decode(String.self, forKey: .churchInstructions)) ?? ""
        mediaCollections = c.decodeLossy([ItemCollection].self, forKey: .mediaCollections) ?? []
        mediaFolders = c.decodeLossy([MediaFolder].self, forKey: .mediaFolders) ?? []
        youtube = c.decodeLossy([YouTubeVideo].self, forKey: .youtube) ?? []
        serviceTimes = c.decodeLossy([ServiceTime].self, forKey: .serviceTimes) ?? []
        playlistFolders = c.decodeLossy([ItemCollection].self, forKey: .playlistFolders) ?? []
        actionColors = (try? c.decode([String: RGBA].self, forKey: .actionColors)) ?? [:]
        softLoops = (try? c.decode([String].self, forKey: .softLoops)) ?? []
        directorLinks = (try? c.decode([String: UUID].self, forKey: .directorLinks)) ?? [:]
        typeThemes = try? c.decode([String: UUID].self, forKey: .typeThemes)
        showProfile = (try? c.decode(ShowProfile.self, forKey: .showProfile)) ?? ShowProfile()
        // A show saved with the earlier recording schedule (`recordSchedule`) loses it here: those times only ever
        // recorded, and turning them into going live would put the church on air without anyone asking.
        goLiveSchedule = (try? c.decode(GoLiveSchedule.self, forKey: .goLiveSchedule)) ?? GoLiveSchedule()
        if (try? c.decode(Bool.self, forKey: .videoInputLooks)) != true { Self.addVideoInput(to: &looks) }
        videoInputLooks = true
        cameras = c.decodeLossy([Camera].self, forKey: .cameras) ?? []
        cameraSettings = (try? c.decode(CameraSettings.self, forKey: .cameraSettings)) ?? CameraSettings()
        cameraPresets = c.decodeLossy([CameraPreset].self, forKey: .cameraPresets) ?? []
        settleMessageStyles()
        settleCameras()
    }

    /// Two macros never share a key (an imported or copied macro brings its own): the first in the list keeps it.
    mutating func settleMacroKeys() {
        var keys = Set<String>()
        for i in macros.indices { if let k = macros[i].key, !keys.insert(k).inserted { macros[i].key = nil } }
    }

    /// Moves a macro so it sits before the one at `target` (macros.count: last), as a drop between rows does.
    /// The order is Show mode's, and the first ten take the number keys 1 to 9 and 0 by it.
    mutating func moveMacro(_ id: UUID, to target: Int) {
        guard let from = macros.firstIndex(where: { $0.id == id }) else { return }
        let to = max(0, min(from < target ? target - 1 : target, macros.count - 1))
        guard to != from else { return }
        macros.insert(macros.remove(at: from), at: to)
    }

    /// Gives every message a style and keeps each message's own look fields in step with it. A show saved before
    /// message styles has none: each distinct look among its messages becomes one style (identical looks share one),
    /// so every message looks as it did. A message with no style, or one whose style is gone (a message imported
    /// from another library, or saved by an older copy), joins a style that looks the same, or else gets a new one
    /// made from its own fields, keeping the id it names so messages that shared it still share it. Runs on loading
    /// and after every change to the show, and changes nothing when all is settled.
    mutating func settleMessageStyles() {
        var taken = Set(messageStyles.map(\.name))
        for i in messages.indices {
            let m = messages[i]
            if let id = m.styleID, let s = messageStyles.first(where: { $0.id == id }) {
                if !s.looksLike(m) { messages[i].style = s.style; messages[i].box = s.box; messages[i].fill = s.fill }
                continue
            }
            if let same = messageStyles.first(where: { $0.looksLike(m) }) {
                messages[i].styleID = same.id
                continue
            }
            var name = MessageStyle.describe(m.box), n = 2
            while taken.contains(name) { name = "\(MessageStyle.describe(m.box)) \(n)"; n += 1 }
            taken.insert(name)
            let s = MessageStyle(id: m.styleID ?? UUID(), name: name, style: m.style, box: m.box, fill: m.fill)
            messageStyles.append(s)
            messages[i].styleID = s.id
        }
    }

    /// The style a message is drawn with: its own, or one made from its fields until it is settled.
    func messageStyle(for m: MessageDef) -> MessageStyle {
        m.styleID.flatMap { id in messageStyles.first { $0.id == id } }
            ?? MessageStyle(id: m.styleID ?? m.id, name: MessageStyle.describe(m.box), style: m.style, box: m.box, fill: m.fill)
    }

    /// A message up on the audience screens, as the box drawn there.
    func messageElement(_ m: MessageDef, text: String) -> SlideElement {
        let s = messageStyle(for: m)
        return SlideElement(text: text, box: s.box, style: s.style, fill: s.fill)
    }

    /// The messages that pick this style.
    func messages(styled id: UUID) -> [MessageDef] { messages.filter { $0.styleID == id } }

    /// The style a new message starts with: the first one, so a new message looks like the others.
    var newMessageStyleID: UUID? { messageStyles.first?.id }

    /// An older show's looks: the video input layer wherever the media layer was, so a camera that played on the
    /// media layer still shows on the same screens from the new layer.
    static func addVideoInput(to looks: inout [Look]) {
        for i in looks.indices {
            for (screen, var sl) in looks[i].screens where sl.layers.contains(.media) {
                sl.layers.insert(.videoInput)
                looks[i].screens[screen] = sl
            }
        }
    }
}

/// A named, ordered set of macros or overlays
///. A macro or overlay can be in more than one.
struct ItemCollection: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var items: [UUID] = []
}

/// The MIDI note map: each function on its note, on one channel. The
/// default numbers follow the layout in ProPresenter's published MIDI settings. For the indexed ones the
/// note's velocity is the number of the thing (1 to 127): playlist 3, macro 5.
enum MIDIMapFunction: String, Codable, CaseIterable, Identifiable {
    case clearAll, clearSlide, clearMedia, clearAnnouncements, clearProps, clearMessages, clearAudio, clearToLogo
    case startTimer, stopTimer, resetTimer
    case selectPlaylist, selectPlaylistItem, triggerSlide
    case triggerMedia, selectAudioPlaylist, triggerAudio
    case selectPropCollection, toggleProp, selectMacroCollection, triggerMacro

    var id: String { rawValue }

    /// Kept so a saved map still reads, but no longer listed: macros are one list with no collections to select.
    var retired: Bool { self == .selectMacroCollection }

    /// The published layout's numbers.
    var defaultNote: Int {
        switch self {
        case .clearAll: 100
        case .clearSlide: 101
        case .clearMedia: 102
        case .clearAnnouncements: 103
        case .clearProps: 104
        case .clearMessages: 105
        case .clearAudio: 106
        case .clearToLogo: 107
        case .startTimer: 108
        case .stopTimer: 109
        case .resetTimer: 110
        case .selectPlaylist: 117
        case .selectPlaylistItem: 118
        case .triggerSlide: 119
        case .triggerMedia: 121
        case .selectAudioPlaylist: 122
        case .triggerAudio: 123
        case .selectPropCollection: 124
        case .toggleProp: 125
        case .selectMacroCollection: 126
        case .triggerMacro: 127
        }
    }

    var title: String {
        switch self {
        case .clearAll: "All"
        case .clearSlide: "Slide"
        case .clearMedia: "Background (media)"
        case .clearAnnouncements: "Announcements"
        case .clearProps: "Props"
        case .clearMessages: "Messages"
        case .clearAudio: "Audio"
        case .clearToLogo: "To logo"
        case .startTimer: "Start timer"
        case .stopTimer: "Stop timer"
        case .resetTimer: "Reset timer"
        case .selectPlaylist: "Select playlist"
        case .selectPlaylistItem: "Select playlist item"
        case .triggerSlide: "Trigger slide"
        case .triggerMedia: "Trigger media"
        case .selectAudioPlaylist: "Select audio playlist"
        case .triggerAudio: "Trigger audio"
        case .selectPropCollection: "Select prop collection"
        case .toggleProp: "Toggle prop"
        case .selectMacroCollection: "Select macro collection"
        case .triggerMacro: "Trigger macro"
        }
    }

    enum Section: String, CaseIterable { case clear = "Clear", timers = "Timers", presentation = "Playlists and slides", media = "Media and audio", collections = "Props and macros" }
    var section: Section {
        switch self {
        case .clearAll, .clearSlide, .clearMedia, .clearAnnouncements, .clearProps, .clearMessages, .clearAudio, .clearToLogo: .clear
        case .startTimer, .stopTimer, .resetTimer: .timers
        case .selectPlaylist, .selectPlaylistItem, .triggerSlide: .presentation
        case .triggerMedia, .selectAudioPlaylist, .triggerAudio: .media
        case .selectPropCollection, .toggleProp, .selectMacroCollection, .triggerMacro: .collections
        }
    }

    /// The velocity picks which one (the clears ignore it).
    var indexed: Bool { section != .clear }

    /// Note names with middle C as C3: 60 is C3, 100 is E6.
    static func noteName(_ n: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        guard (0...127).contains(n) else { return "" }
        return names[n % 12] + String(n / 12 - 2)
    }
}

struct MIDIMap: Codable, Hashable {
    var enabled = false                  // off until the operator turns it on
    var channel = 2
    var notes: [String: Int] = [:]       // function -> note; a missing one is its default
    /// Where the defaults start: 100 is the published layout, 0 fills from note 0.
    var base = 100
    /// Only notes from this MIDI source; empty is any source.
    var source = ""

    func note(_ f: MIDIMapFunction) -> Int? {
        let n = notes[f.rawValue] ?? f.defaultNote - 100 + base
        return (0...127).contains(n) ? n : nil       // -1 turns a function off
    }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        channel = (try? c.decode(Int.self, forKey: .channel)) ?? 2
        notes = (try? c.decode([String: Int].self, forKey: .notes)) ?? [:]
        base = (try? c.decode(Int.self, forKey: .base)) ?? 100
        source = (try? c.decode(String.self, forKey: .source)) ?? ""
    }
}
