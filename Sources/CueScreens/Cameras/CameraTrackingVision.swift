// Adapted from Churchfront Video (our own fork, /Volumes/External/Development/churchfront-video, branch
// onvif/all-together, Sources/CueVideo/Tracker.swift and Sources/CueVideo/Identity.swift), Apache-2.0 like this app.
// Changed here: the three shot sizes keep their standard framing only (no framing changes from a setup file, the
// church's decision), and following someone by name from a stage scan was left behind (also the church's decision).

import Foundation
import Vision
import CoreGraphics
import CoreVideo

/// The three shots Follow a person frames, as a broadcast camera operator would:
/// - Eyes on or near the upper third line, with modest headroom (more above the head on wide shots, less on close).
/// - Frame edges between joints: a close shot ends at mid-chest, a waist shot just below the waist, a full shot leaves
///   a little room under the feet.
/// - Lead room: a person walking one way gets more space on that side.
/// - A dead zone, so the camera doesn't chase small moves.
///
/// Sizes are measured by the head: the drop from the eyes to the shoulders as a share of the frame height. That stays
/// visible in every shot size and grows as the shot gets tighter.
enum ShotSize: String, CaseIterable, Identifiable, Codable {
    case close, waist, full
    var id: String { rawValue }

    /// The button's word: Close, Waist, Full.
    var word: String {
        switch self { case .close: return "Close"; case .waist: return "Waist"; case .full: return "Full" }
    }
    var longName: String {
        switch self { case .close: return "shoulders up"; case .waist: return "waist up"; case .full: return "full length" }
    }

    /// Close, Waist, Full or their longer names, any case.
    static func named(_ s: String) -> ShotSize? {
        switch s.lowercased().trimmingCharacters(in: .whitespaces) {
        case "close", "shoulders", "shoulders up", "tight": return .close
        case "waist", "waist up", "mid", "medium": return .waist
        case "full", "full length", "wide": return .full
        default: return nil
        }
    }

    /// Where the eyes sit, down from the top of the frame (0 to 1).
    var eyeLine: Double { switch self { case .close: return 0.29; case .waist: return 0.29; case .full: return 0.12 } }
    /// Eyes to shoulders as a share of frame height for this size.
    var scale: Double { switch self { case .close: return 0.36; case .waist: return 0.21; case .full: return 0.097 } }
    /// How far off centre someone walking one way sits, giving lead room.
    var leadRoom: Double { switch self { case .close: return 0.09; case .waist: return 0.11; case .full: return 0.13 } }
    /// How far they can drift across, or up and down, before the camera moves.
    var deadX: Double { switch self { case .close: return 0.08; case .waist: return 0.07; case .full: return 0.06 } }
    var deadY: Double { switch self { case .close: return 0.05; case .waist: return 0.05; case .full: return 0.04 } }

    /// The size a framing is closest to, from its head scale and what's in shot.
    static func classify(scale: Double?, anklesInShot: Bool, hipsInShot: Bool) -> ShotSize? {
        if let s = scale {
            if s < 0.145 { return .full }      // between the full and waist standards
            if s < 0.275 { return anklesInShot ? .full : .waist }
            return hipsInShot ? .waist : .close
        }
        if anklesInShot { return .full }
        return hipsInShot ? .waist : nil
    }
}

/// One person found in a picture. Coordinates are 0 to 1 with the origin top left.
struct TrackedPerson {
    /// Everything of them in view, arms and legs included.
    var box: CGRect
    /// Head and torso only: where they are, however their arms move.
    var core: CGRect
    /// Between the eyes (or the nose, or the ears).
    var eye: CGPoint
    /// Eyes to shoulders, as a share of frame height. Nil when the body landmarks aren't clear.
    var scale: Double?
    var hipsInShot = false
    var anklesInShot = false
    /// -1 facing left in the picture, 1 facing right, 0 toward the camera or unclear.
    var facing = 0
    /// Shoulder to shoulder against the eyes-to-shoulders drop. Narrower than usual for them means their whole body has
    /// turned, not just the head.
    var shoulderSpan: Double?
    /// What they look like, for telling people apart. Nil when they're too small to tell.
    var appearance: Appearance?
    /// Found by outline alone, with no landmarks: the eye point is a guess from the outline.
    var outline = false

    var size: ShotSize? { ShotSize.classify(scale: scale, anklesInShot: anklesInShot, hipsInShot: hipsInShot) }
}

extension CGRect {
    var trackingCenter: CGPoint { CGPoint(x: midX, y: midY) }
}

/// Finding people in a camera's picture with Apple's Vision framework, on this Mac.
enum PeopleFinder {
    /// People in a picture, with their landmarks where Vision can see them. Safe off the main thread.
    static func detect(_ img: CGImage, looks: Bool = true) -> [TrackedPerson] {
        detect(width: img.width, height: img.height, looks: looks) { VNImageRequestHandler(cgImage: img) }
    }

    /// The same, straight from a decoded camera picture: no conversion to a CGImage on the way. `upsideDown`: the
    /// camera hangs upside down, so Vision turns the picture round first and every place it finds is where it shows
    /// on screen (people upside down are also found far less reliably).
    static func detect(_ pb: CVPixelBuffer, looks: Bool = true, upsideDown: Bool = false) -> [TrackedPerson] {
        detect(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb), looks: looks) {
            VNImageRequestHandler(cvPixelBuffer: pb, orientation: orientation(upsideDown: upsideDown))
        }
    }

    /// How Vision is told to read a camera's picture: turned half round for a camera that hangs upside down, so every
    /// place it finds (and so every click on Show's turned picture) is in the picture as it shows on screen.
    static func orientation(upsideDown: Bool) -> CGImagePropertyOrientation { upsideDown ? .down : .up }

    /// `looks`: also work out what the biggest few people look like (the costliest part, so the tracker asks for it
    /// only every few pictures).
    static func detect(width: Int, height: Int, looks: Bool, handler: () -> VNImageRequestHandler) -> [TrackedPerson] {
        let pose = VNDetectHumanBodyPoseRequest()
        let rects = VNDetectHumanRectanglesRequest()
        rects.upperBodyOnly = true
        let h = handler()   // one handler for the picture: Vision keeps what it has worked out between requests
        do { try h.perform([pose, rects]) } catch { return [] }

        var found: [TrackedPerson] = []
        for o in pose.results ?? [] {
            guard let pts = try? o.recognizedPoints(.all) else { continue }
            func at(_ j: VNHumanBodyPoseObservation.JointName, _ min: Float = 0.3) -> CGPoint? {
                guard let p = pts[j], p.confidence >= min else { return nil }
                return CGPoint(x: p.location.x, y: 1 - p.location.y)
            }
            func mid(_ a: CGPoint?, _ b: CGPoint?) -> CGPoint? {
                switch (a, b) {
                case let (a?, b?): return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                default: return a ?? b
                }
            }
            let eyes = mid(at(.leftEye), at(.rightEye))
            let ears = mid(at(.leftEar), at(.rightEar))
            guard let eye = eyes ?? at(.nose) ?? ears else { continue }
            let ls = at(.leftShoulder), rs = at(.rightShoulder)
            let shoulders = mid(ls, rs) ?? at(.neck)
            let all = pts.values.filter { $0.confidence >= 0.3 }.map { CGPoint(x: $0.location.x, y: 1 - $0.location.y) }
            guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(), let maxY = all.map(\.y).max() else { continue }
            // Shot size in one unit (the eyes-to-shoulders drop), from the longest span in view, since a small span is
            // only a few pixels on a wide shot: eyes to ankles is about 7.8 times eyes to shoulders on a standing
            // adult, eyes to hips about 3.7 times (measured on the stage cameras with Vision's own joints). The larger
            // of the long spans keeps someone sitting down from looking far away.
            let hip = mid(at(.leftHip), at(.rightHip)) ?? at(.root)
            let ankle = mid(at(.leftAnkle), at(.rightAnkle))
            var long: [Double] = []
            if let a = ankle, a.y - eye.y > 0.05 { long.append(Double(a.y - eye.y) / 7.8) }
            if let h = hip, h.y - eye.y > 0.03 { long.append(Double(h.y - eye.y) / 3.7) }
            let short = shoulders.map { Double($0.y - eye.y) }.flatMap { $0 > 0.01 ? $0 : nil }
            let scale: Double? = long.max() ?? short
            // The top of the head is about half the eyes-to-shoulders drop above the eyes.
            let top = eye.y - CGFloat(scale ?? 0.05) * 0.6
            // Head and torso without the arms or legs: a raised arm widens the whole box but leaves this where it is,
            // so a gesture never reads as moving.
            let trunk = [eye, shoulders, ls, rs, hip, at(.leftHip), at(.rightHip), at(.nose), at(.leftEar), at(.rightEar)].compactMap { $0 }
            let tMinX = trunk.map(\.x).min() ?? eye.x, tMaxX = trunk.map(\.x).max() ?? eye.x
            let tMaxY = trunk.map(\.y).max() ?? eye.y
            // With only the head in view, allow for the shoulders.
            let pad = CGFloat(shoulders == nil ? (scale ?? 0.05) : 0)
            let core = CGRect(x: tMinX - pad, y: top, width: max(0.02, tMaxX - tMinX + pad * 2), height: max(0.02, tMaxY - top))
            var p = TrackedPerson(box: CGRect(x: minX, y: top, width: max(0.02, maxX - minX), height: max(0.02, maxY - top)),
                                  core: core, eye: eye, scale: scale)
            p.hipsInShot = at(.root) != nil || at(.leftHip) != nil || at(.rightHip) != nil
            p.anklesInShot = at(.leftAnkle) != nil || at(.rightAnkle) != nil
            // Facing: the nose sits off the line between the shoulders on the side they face.
            if let nose = at(.nose), let l = ls, let r = rs {
                let w = abs(l.x - r.x)
                let off = (nose.x - (l.x + r.x) / 2) / max(w, 0.01)
                if w > 0.02, abs(off) > 0.3 { p.facing = off > 0 ? 1 : -1 }
            } else if at(.leftEar) != nil, at(.rightEar) == nil, let n = at(.nose), let e = at(.leftEar) {
                p.facing = n.x > e.x ? 1 : -1  // profile: only one ear shows
            } else if at(.rightEar) != nil, at(.leftEar) == nil, let n = at(.nose), let e = at(.rightEar) {
                p.facing = n.x > e.x ? 1 : -1
            }
            // x is in frame widths; a 16:9 width is 16/9 heights.
            if let l = ls, let r = rs, let sc = scale, sc > 0.005 { p.shoulderSpan = Double(abs(l.x - r.x)) * 16 / 9 / sc }
            found.append(p)
        }
        // People too small or turned away for landmarks still show as a body: follow them by their outline (no shot
        // size or zoom from these).
        for r in rects.results ?? [] where r.confidence > 0.3 {
            let b = r.boundingBox
            let box = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
            if found.contains(where: { $0.box.intersects(box) && box.contains($0.eye) }) { continue }
            found.append(TrackedPerson(box: box, core: box, eye: CGPoint(x: box.midX, y: box.minY + box.height * 0.12), scale: nil, outline: true))
        }
        // What each person looks like (the biggest few in the shot), to tell them apart.
        guard looks else { return found }
        let biggest = found.indices.sorted { found[$0].box.width * found[$0].box.height > found[$1].box.width * found[$1].box.height }
        for i in biggest.prefix(4) { found[i].appearance = Appearance.of(found[i].box, width: width, height: height, handler: { h }) }
        return found
    }
}

/// What a person looks like in a picture, as a fingerprint of their clothes, build and colouring (Apple's Vision
/// framework, worked out on this Mac). Two pictures of the same person in the same outfit sit close together; two
/// different people sit farther apart. It is not face recognition, holds nothing that names anyone, and is kept only
/// in memory while following.
///
/// Measured on the booth's cameras: the same crop moved or resized a little scores about 0.2 to 0.3, different things
/// 0.7 to 1.1.
struct Appearance {
    let print: VNFeaturePrintObservation

    /// How different two looks are: near 0 is the same, about 1 is someone else.
    func distance(to other: Appearance) -> Double? {
        var d: Float = 0
        do { try print.computeDistance(&d, to: other.print) } catch { return nil }
        return Double(d)
    }

    /// The closest this look comes to any of several pictures of one person.
    func distance(to gallery: [Appearance]) -> Double? { gallery.compactMap { distance(to: $0) }.min() }

    /// The look of whoever is inside `box` (0 to 1, origin top left) in a picture `width` × `height` pixels. Nil when
    /// they're too small to tell.
    static func of(_ box: CGRect, width: Int, height: Int, handler: () -> VNImageRequestHandler) -> Appearance? {
        // The middle of the box: arms held out reach into the background on both sides.
        let core = box.insetBy(dx: box.width * 0.1, dy: 0).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !core.isNull, core.width * CGFloat(width) >= 20, core.height * CGFloat(height) >= 24 else { return nil }
        let req = VNGenerateImageFeaturePrintRequest()
        req.revision = VNGenerateImageFeaturePrintRequestRevision2  // distances only compare within one revision
        // Vision's region is 0 to 1 with the origin bottom left.
        req.regionOfInterest = CGRect(x: core.minX, y: 1 - core.maxY, width: core.width, height: core.height)
        do { try handler().perform([req]) } catch { return nil }
        return (req.results?.first as? VNFeaturePrintObservation).map(Appearance.init)
    }
}

/// Deciding which person in a new picture is the one being followed, from where everyone is and what they look like.
/// Free of pictures and cameras so it can be tested on its own.
enum IdentityMatch {
    /// One person in the picture: how far they are from where the followed person was (a share of the frame), and how
    /// different they look from them (nil when it can't be told).
    struct Candidate {
        var position: Double
        var appearance: Double?
    }

    /// What's been learned while following: how much the followed person's own look varies from picture to picture,
    /// and how different the other people near them look.
    struct Model {
        var own: Double?
        var others: Double?

        /// The most different someone can look and still be taken for the followed person when there's no one to
        /// compare them with: halfway between "them" and "the others" once both are known. Before that it leans
        /// generous, because wrongly refusing the right person stops the camera following at all.
        var limit: Double? {
            guard let own else { return nil }
            if let others, others > own { return max(0.45, own + (others - own) * 0.5) }
            return max(0.6, own * 3)
        }
    }

    enum Choice: Equatable {
        /// Follow this person. `sure` when their look confirms it (safe to learn from).
        case take(Int, sure: Bool)
        /// None of them is clearly the one: hold the shot and keep looking.
        case wait
    }

    /// - reach: how far from their last place the followed person could be by now.
    /// - gone: seconds since they were last seen for certain.
    static func choose(_ people: [Candidate], reach: Double, gone: Double, model: Model) -> Choice {
        let near = people.indices.filter { people[$0].position < reach }
        guard let nearest = near.min(by: { people[$0].position < people[$1].position }) else { return .wait }
        let known = near.filter { people[$0].appearance != nil }
            .sorted { people[$0].appearance! < people[$1].appearance! }
        // Seen a moment ago: where they were still counts for a lot. After a gap it doesn't.
        let continuous = gone < 0.7

        if known.count >= 2 {
            // Two or more people it could be (they crossed, or stand together): the one who looks most like the
            // followed person, if one is a distinctly better fit than the next.
            let best = people[known[0]].appearance!, next = people[known[1]].appearance!
            let clear = best < next * 0.8 && (model.limit.map { best < $0 * 1.3 } ?? true)
            if clear { return .take(known[0], sure: true) }
            return continuous ? .take(nearest, sure: false) : .wait
        }
        if known.count == 1, near.count == 1, let limit = model.limit {
            // One person there. After losing sight for a while they have to look right, or the camera would pick up
            // whoever walked into the gap.
            if people[known[0]].appearance! <= limit { return .take(nearest, sure: true) }
            return continuous ? .take(nearest, sure: false) : .wait
        }
        // Nothing to tell them apart by (too small, or nothing learned yet): the nearest.
        return .take(nearest, sure: false)
    }
}
