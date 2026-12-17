import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// A still picture from a camera's small RTSP stream: the picture kept with a preset when it is saved, and what
// camera_snapshot hands Claude. The way it waits for the next picture and makes a small JPEG follows `Snapshots`
// in our own Churchfront Video fork (churchfront-video, branch onvif/all-together, Sources/CueVideo/Snapshots.swift;
// Apache-2.0 like this app), without its colour measuring and Canon pictures.

@MainActor
enum CameraStill {
    /// How long to wait for a picture when the stream wasn't open yet (it has to connect first).
    static var timeout: TimeInterval = 6

    /// The camera's login for its stream, from the Keychain.
    static func login(_ camera: UUID) -> () -> RTSPLogin? {
        { CameraLogin.load(camera).map { RTSPLogin(user: $0.user, password: $0.password) } }
    }

    /// The stream address the Cameras tabs show for a camera, or nil when it has no address.
    static func streamURL(_ c: Camera) -> String? { CameraPictureAddress.url(host: c.host, typed: c.pictureStream) }

    /// A picture from the camera's stream taken after this call, so it shows where the camera points now. Opens the
    /// stream for the moment if nothing shows it, and closes it again.
    static func take(_ c: Camera) async -> Result<CGImage, CameraProblem> {
        guard let url = streamURL(c) else { return .failure(CameraProblem("\(c.name) has no address, so there is no picture.")) }
        let hub = RTSPFeedHub.shared
        hub.retain(url, login: login(c.id))
        defer { hub.release(url) }
        let feed = hub.feed(url)
        // Only a picture decoded after now: one from before could show where the camera was.
        let before = feed.latest(after: .max)?.1 ?? 0
        let until = Date().addingTimeInterval(timeout)
        while Date() < until {
            if feed.live, let (pb, n) = feed.latest(after: before), n != before, let img = RTSPFeed.image(pb) {
                return .success(img)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if case .offline(let why) = feed.status { return .failure(CameraProblem("No picture from \(c.name): \(why)")) }
        return .failure(CameraProblem("No picture from \(c.name) within \(Int(timeout)) seconds."))
    }

    /// The picture turned half round, for a camera that hangs upside down, so a still shows what the Cameras tabs
    /// show.
    static func turned(_ img: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.translateBy(x: CGFloat(img.width), y: CGFloat(img.height))
        ctx.rotate(by: .pi)
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    /// The picture as it is kept: turned for a camera that hangs upside down only when asked to be right way up.
    static func kept(_ img: CGImage, _ c: Camera, rightWayUp: Bool) -> CGImage {
        rightWayUp && c.upsideDown ? (turned(img) ?? img) : img
    }

    /// The picture as a JPEG `width` pixels wide.
    static func jpeg(_ img: CGImage, width: Int) -> Data? {
        let w = max(16, min(width, img.width))
        let h = max(9, Int(Double(w) * Double(img.height) / Double(max(1, img.width))))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// A still as a small JPEG, for a preset's picture (320 wide) or Claude (640 wide). `rightWayUp` turns it for
    /// a camera that hangs upside down; a preset's picture is kept as the camera sent it and turned when shown, so
    /// switching Upside down later turns old pictures too.
    static func takeJPEG(_ c: Camera, width: Int, rightWayUp: Bool) async -> Result<Data, CameraProblem> {
        switch await take(c) {
        case .failure(let p): return .failure(p)
        case .success(let raw):
            let img = kept(raw, c, rightWayUp: rightWayUp)
            guard let d = jpeg(img, width: width) else { return .failure(CameraProblem("The picture from \(c.name) couldn't be kept.")) }
            return .success(d)
        }
    }
}
