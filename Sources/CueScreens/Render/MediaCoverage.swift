import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Whether a media item hides everything under it on the media layer, so the video input below it is covered.
/// A picture with see-through parts (a logo PNG on a transparent background, a picture fitted with bars, a
/// color with alpha) leaves the video input showing through those parts.
@MainActor
enum MediaCoverage {
    private struct Key: Hashable { var path: String; var adjust: MediaAdjust; var modified: Date? }
    private static var cache: [Key: Bool] = [:]

    /// True when `m` covers the whole canvas with solid pixels. Videos, cameras, NDI and windows count as solid.
    static func covers(_ m: MediaRef) -> Bool {
        switch m.kind {
        case .image: return imageCovers(m)
        case .color: return (RGBA(hex: m.path)?.a ?? 1) >= 0.999
        case .audio, .web: return false
        case .video, .camera, .ndi, .window: return true
        }
    }

    /// Lays the picture out as the media layer does (its fit, zoom and offset) on a small canvas and reads the
    /// lowest alpha anywhere on it. Cached per file, its adjustments and its modification date.
    private static func imageCovers(_ m: MediaRef) -> Bool {
        let modified = (try? FileManager.default.attributesOfItem(atPath: m.path))?[.modificationDate] as? Date
        let key = Key(path: m.path, adjust: m.adjust ?? MediaAdjust(), modified: modified)
        if let c = cache[key] { return c }
        guard let cg = ImageCache.shared.image(m.path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return true }
        let result: Bool
        switch cg.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            // No alpha channel: only an adjustment that leaves part of the canvas empty can uncover anything.
            result = m.adjust.map { !$0.changesPicture } ?? true || minimumAlpha(CIImage(cgImage: cg), m.adjust) >= 254
        default:
            result = minimumAlpha(CIImage(cgImage: cg), m.adjust) >= 254
        }
        if cache.count > 200 { cache.removeAll() }
        cache[key] = result
        return result
    }

    /// The lowest alpha (0...255) inside a 192 by 108 canvas with `src` laid out on it, empty parts counting as 0.
    private static func minimumAlpha(_ src: CIImage, _ adjust: MediaAdjust?) -> Int {
        let size = CGSize(width: 192, height: 108)
        let rect = CGRect(origin: .zero, size: size)
        let placed = MediaFilter.apply(src, adjust, into: size, pointScale: size.width / canvasSize.width)
            .composited(over: CIImage(color: .clear).cropped(to: rect))
        let f = CIFilter.areaMinimum()
        f.inputImage = placed
        f.extent = rect.insetBy(dx: 1, dy: 1)       // the outermost pixels can be part covered by rounding
        guard let out = f.outputImage else { return 255 }
        var px = [UInt8](repeating: 255, count: 4)
        MediaFilter.context.render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(origin: out.extent.origin, size: CGSize(width: 1, height: 1)),
                                   format: .RGBA8, colorSpace: nil)
        return Int(px[3])
    }
}
