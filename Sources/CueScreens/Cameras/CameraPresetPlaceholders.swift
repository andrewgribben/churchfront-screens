import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

// Stand-ins for the presets piece, which replaces this whole file: the Cameras tab hosts the presets list, the save
// button and the preset inspector under these names, and camera_snapshot takes its still through CameraStill. Until
// then the list shows the camera's own presets read only, saving says where it will come from, and a still is the
// newest picture of the camera's small stream.

/// The lower half of Edit > Cameras: the picked camera's presets.
@MainActor
struct CameraPresetsList: View {
    var cameraID: UUID
    @Binding var selection: PresetSlot?
    var links = CameraLinks.shared

    init(cameraID: UUID, selection: Binding<PresetSlot?>) {
        self.cameraID = cameraID
        _selection = selection
    }

    var body: some View {
        let presets = links.status[cameraID]?.presets ?? [:]
        VStack(alignment: .leading, spacing: 8) {
            Text("Presets on the camera · \(presets.count)").font(Signal.sans(13, .semibold)).foregroundStyle(Signal.inkMuted)
            if presets.isEmpty {
                Text("None read from the camera yet.").font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle)
            } else {
                Text(presets.keys.sorted().map { "\($0)" }.joined(separator: "  ·  "))
                    .font(Signal.sans(12)).foregroundStyle(Signal.inkSubtle).fixedSize(horizontal: false, vertical: true)
            }
            Text("Saving and recalling presets comes in the next update.").font(Signal.caption).foregroundStyle(Signal.inkSubtle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The button in the controls box that saves where the camera points as a preset. Outlined while it does nothing,
/// since a greyed filled button reads as the main action and is hard to read.
@MainActor
struct CameraPresetSaveButton: View {
    var cameraID: UUID
    init(cameraID: UUID) { self.cameraID = cameraID }
    var body: some View {
        Button("Save this position as a preset…") {}
            .buttonStyle(.signalSecondary)
            .disabled(true)
            .help("Saving presets comes in the next update")
    }
}

/// The right column while a preset is picked.
@MainActor
struct CameraPresetInspector: View {
    var cameraID: UUID
    @Binding var slot: PresetSlot?
    init(cameraID: UUID, slot: Binding<PresetSlot?>) {
        self.cameraID = cameraID
        _slot = slot
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorTitle(eyebrow: "Preset", title: slot.map { "Preset \($0)" } ?? "Preset")
            Button("Back to the camera") { slot = nil }.buttonStyle(.signalLink)
        }
    }
}

/// A still picture from a camera's small stream.
@MainActor
enum CameraStill {
    static func take(_ c: Camera) async -> Result<CGImage, CameraProblem> {
        guard let url = CameraPictureAddress.url(host: c.host, typed: c.pictureStream) else {
            return .failure(CameraProblem("\(c.name) has no address, so there is no picture."))
        }
        let hub = RTSPFeedHub.shared
        let login: () -> RTSPLogin? = { CameraLogin.load(c.id).map { RTSPLogin(user: $0.user, password: $0.password) } }
        hub.retain(url, login: login)
        defer { hub.release(url) }
        let feed = hub.feed(url)
        let until = Date().addingTimeInterval(8)
        while Date() < until {
            if let img = feed.liveImage { return .success(img) }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        if case .offline(let why) = feed.status { return .failure(CameraProblem("No picture from \(c.name): \(why)")) }
        return .failure(CameraProblem("No picture from \(c.name) within 8 seconds."))
    }

    static func takeJPEG(_ c: Camera, width: Int) async -> Result<Data, CameraProblem> {
        switch await take(c) {
        case .failure(let p): return .failure(p)
        case .success(let img):
            guard let d = jpeg(img, width: width) else { return .failure(CameraProblem("The picture couldn't be made into a JPEG.")) }
            return .success(d)
        }
    }

    static func jpeg(_ img: CGImage, width: Int) -> Data? {
        let w = max(16, min(width, img.width)), h = max(9, Int((Double(img.height) * Double(w) / Double(max(1, img.width))).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
