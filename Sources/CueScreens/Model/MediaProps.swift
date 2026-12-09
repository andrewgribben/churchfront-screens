import Foundation
import AVFoundation

/// Props made from one picture or video in a single step: Make Prop in the media browser's menu, a drop on the
/// Overlays panel, and the assistant's and connector's make_prop tool all come through here, so they agree.
///
/// The prop holds one media element named after the file. A 16:9 file, or one too big for the canvas at its own
/// size, fills the canvas (fitted to its own shape, so nothing is cropped or stretched); anything smaller keeps its
/// own pixel size, centred. Pictures keep their transparency; videos play muted and loop. After that it is an
/// ordinary prop: moved and sized in Settings > Overlays, toggled from the Overlays panel.
@MainActor
enum MediaProps {
    /// Only files make props: cameras, NDI, windows, colours and sounds don't.
    nonisolated static func canMake(_ m: MediaRef) -> Bool { m.kind == .image || m.kind == .video }

    /// The file's picture size in pixels, turned upright; nil when it can't be read.
    static func pixelSize(_ m: MediaRef) async -> CGSize? {
        switch m.kind {
        case .image:
            return ImageImport.pixelSize(m.url)
        case .video:
            let asset = AVURLAsset(url: m.url)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let (natural, turn) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
            let r = CGRect(origin: .zero, size: natural).applying(turn)
            return CGSize(width: abs(r.width), height: abs(r.height))
        default:
            return nil
        }
    }

    /// Where the media sits on the 1920x1080 canvas for a file of `size` pixels (nil: unknown, which fills).
    nonisolated static func box(for size: CGSize?) -> Box {
        let cw = Double(canvasSize.width), ch = Double(canvasSize.height)
        guard let size, size.width > 0, size.height > 0 else { return .full }
        let w = Double(size.width), h = Double(size.height)
        let aspect = w / h
        let wide = abs(aspect - cw / ch) < 0.01
        if wide || w >= cw || h >= ch {
            // Fitted to the canvas: a 16:9 file covers it exactly, any other shape is as large as fits.
            var fw = cw, fh = cw / aspect
            if fh > ch { fh = ch; fw = ch * aspect }
            return Box(x: (cw - fw) / 2, y: (ch - fh) / 2, w: fw, h: fh)
        }
        return Box(x: (cw - w) / 2, y: (ch - h) / 2, w: w, h: h)
    }

    /// The name a prop made from `m` takes: the file's name without its extension.
    nonisolated static func name(for m: MediaRef) -> String {
        let stem = ((m.path as NSString).lastPathComponent as NSString).deletingPathExtension
        return stem.isEmpty ? "Prop" : stem
    }

    /// A prop holding `m`, sized as `box(for:)` says. Not yet in the show.
    nonisolated static func prop(from m: MediaRef, size: CGSize?, name: String? = nil) -> Prop {
        var media = m
        media.id = UUID()                       // the prop's own copy: editing it leaves the media bin's alone
        if media.kind == .video {
            media.muted = true
            media.loop = true
            if media.adjust?.end != nil { media.adjust?.end = .loop }
        }
        let title = name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? Self.name(for: m)
        var el = SlideElement(kind: .media, box: box(for: size), media: media)
        el.name = title
        el.keepsShape = true                    // resizing keeps the file's shape
        return Prop(name: title, elements: [el])
    }

    /// Makes a prop from `m`, adds it to the show (and to `collection`, when given) as one undo step, and returns it.
    @discardableResult
    static func make(from m: MediaRef, name: String? = nil, collection: UUID? = nil) async -> Prop? {
        guard canMake(m) else { return nil }
        let p = prop(from: m, size: await pixelSize(m), name: name)
        let store = Store.shared
        store.editShow { s in
            s.props.append(p)
            if let collection, let i = s.propCollections.firstIndex(where: { $0.id == collection }) {
                s.propCollections[i].items.append(p.id)
            }
        }
        Live.shared.log("Made the overlay \(p.name) from \(m.name)")
        return p
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
