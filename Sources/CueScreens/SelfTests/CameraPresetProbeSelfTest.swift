// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit
import CoreVideo

/// A supervised check of presets on one real camera, for an agreed session, through the same path the Cameras tab
/// uses (CameraLinks, CameraPresetActions, CameraStill):
///
///     CUESCREENS_ALLOW_REAL_CAMERAS=1 CUESCREENS_CAMERAPRESETPROBETEST=<report.json>
///     CUESCREENS_CAMERAPRESETPROBE_HOST=<address> CUESCREENS_CAMERAPRESETPROBE_LOGIN=<file: user, then password>
///     CUESCREENS_CAMERAPRESETPROBE_DIR=<folder for pictures> [CUESCREENS_CAMERAPRESETPROBE_SLOT=50]
///     [CUESCREENS_CAMERAPRESETPROBE_RECALL=1,2,3] [CUESCREENS_CAMERAPRESETPROBE_NAME=camera1]
///
/// It saves the camera's current view into the spare slot (only when the camera doesn't have it), checks the list
/// read back, recalls each named preset the camera has, timing how long the picture keeps changing and keeping a
/// still of where it ends up, goes back to the spare slot after each (so the camera ends where it started), and
/// deletes the spare slot, checking it is gone. It never writes to or deletes any other slot.
extension BugfixSelfTest {
    @MainActor static func cameraPresetProbeRunIfAsked() {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["CUESCREENS_CAMERAPRESETPROBETEST"] else { return }
        Task { @MainActor in
            var r: [String: Any] = [:]
            var steps: [String] = []
            let start = Date()
            func step(_ s: String) { steps.append(String(format: "%7.2f  ", Date().timeIntervalSince(start)) + s) }
            defer {
                r["steps"] = steps
                if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
                CameraLinks.shared.shutDown { NSApp.terminate(nil) }
            }
            guard let host = env["CUESCREENS_CAMERAPRESETPROBE_HOST"], !host.isEmpty,
                  let loginText = env["CUESCREENS_CAMERAPRESETPROBE_LOGIN"].flatMap({ try? String(contentsOfFile: $0, encoding: .utf8) }),
                  let dir = env["CUESCREENS_CAMERAPRESETPROBE_DIR"] else {
                r["error"] = "Needs CUESCREENS_CAMERAPRESETPROBE_HOST, _LOGIN and _DIR."; return
            }
            let lines = loginText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard lines.count >= 2 else { r["error"] = "The login file needs the user and the password on two lines."; return }
            guard CameraAddressGuard.allows(host: host) else { r["error"] = CameraAddressGuard.refusal(host: host); return }
            let spare = Int(env["CUESCREENS_CAMERAPRESETPROBE_SLOT"] ?? "") ?? 50
            let recalls = (env["CUESCREENS_CAMERAPRESETPROBE_RECALL"] ?? "1,2,3").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            let label = env["CUESCREENS_CAMERAPRESETPROBE_NAME"] ?? host
            let folder = URL(fileURLWithPath: dir)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

            let store = Store.shared, links = CameraLinks.shared, actions = CameraPresetActions.shared
            let cam = Camera(name: "Probe camera", host: host)
            CameraLogin.save(cam.id, user: lines[0], password: lines[1])
            store.editShow { s in s.cameras = [cam]; s.cameraSettings.enabled = true; s.cameraPresets = [] }
            links.sync()
            let online = await presetWait(10) { actions.onCamera(cam.id)?.isEmpty == false }
            guard online, let before = actions.onCamera(cam.id) else {
                r["error"] = "Didn't connect: \(links.status[cam.id]?.problem ?? "no answer")"; return
            }
            r["presetsBefore"] = before.keys.sorted()
            step("connected; presets \(before.keys.sorted())")
            guard before[spare] == nil else { r["error"] = "Slot \(spare) is already on the camera; nothing was moved."; return }

            // Keep the picture open throughout, for timing and stills.
            guard let url = CameraStill.streamURL(cam) else { r["error"] = "No stream address."; return }
            let hub = RTSPFeedHub.shared
            hub.retain(url, login: CameraStill.login(cam.id))
            defer { hub.release(url) }
            let feed = hub.feed(url)
            let live = await presetWait(10) { feed.live }
            step(live ? "picture live" : "picture not live: \(feed.status.text)")

            /// Recalls `slot` and watches the picture: the time from the recall until it last changed noticeably
            /// (it must then stay still for a second), up to 15 s. Nil when there is no picture.
            func recallTimed(_ slot: PresetSlot) async -> Double? {
                let t0 = Date()
                let res = await actions.recall(cam.id, slot: slot)
                step("recall \(slot): \((try? res.get()) ?? "failed: \(res)")")
                guard live else { await presetWait(4) { false }; return nil }
                var last: [UInt8]? = feed.latest(after: .max).flatMap { thumb($0.0) }
                var lastChange = Date()
                var frame: UInt64 = 0
                while Date().timeIntervalSince(t0) < 15 {
                    try? await Task.sleep(nanoseconds: 66_000_000)
                    guard let (pb, n) = feed.latest(after: frame) else { continue }
                    frame = n
                    guard let now = thumb(pb) else { continue }
                    if let l = last, difference(l, now) > 2.5 { lastChange = Date() }
                    last = now
                    if Date().timeIntervalSince(lastChange) > 1.0, Date().timeIntervalSince(t0) > 4 { break }
                }
                let t = lastChange.timeIntervalSince(t0)
                step(String(format: "recall %d settled after %.1f s", slot, t))
                return t
            }

            // Save the current view into the spare slot: checked by reading back, with its picture.
            let saved = await actions.save(cam.id, slot: spare, name: "Screens test", replacing: false)
            step("save \(spare): \((try? saved.get()) ?? "failed: \(saved)")")
            r["spareSaved"] = (try? saved.get()) != nil && actions.onCamera(cam.id)?[spare] != nil
            if let p = store.show.cameraPreset(cam.id, slot: spare)?.picture.flatMap({ CameraPresetPictures.url($0) }) {
                try? FileManager.default.copyItem(at: p, to: folder.appendingPathComponent("\(label)-start-picture-taken-on-save.jpg"))
                r["pictureOnSave"] = true
            } else { r["pictureOnSave"] = false }
            guard (try? saved.get()) != nil else { return }

            var times: [String: Any] = [:]
            for n in recalls where before[n] != nil {
                let there = await recallTimed(n)
                if case .success(let img) = await CameraStill.take(cam), let jpeg = CameraStill.jpeg(img, width: 1280) {
                    try? jpeg.write(to: folder.appendingPathComponent("\(label)-preset-\(n).jpg"))
                }
                let back = await recallTimed(spare)
                times["\(spare)->\(n)"] = there.map { (($0 * 10).rounded() / 10) as Any } ?? NSNull()
                times["\(n)->\(spare)"] = back.map { (($0 * 10).rounded() / 10) as Any } ?? NSNull()
            }
            r["travelSeconds"] = times
            // The camera is back at the spare slot, which is where it started. Picture of that, then delete the slot.
            if case .success(let img) = await CameraStill.take(cam), let jpeg = CameraStill.jpeg(img, width: 1280) {
                try? jpeg.write(to: folder.appendingPathComponent("\(label)-end.jpg"))
            }
            let del = await actions.delete(cam.id, slot: spare)
            step("delete \(spare): \((try? del.get()) ?? "failed: \(del)")")
            await actions.refresh(cam.id)
            let after = actions.onCamera(cam.id) ?? [:]
            r["spareGone"] = after[spare] == nil
            r["presetsAfter"] = after.keys.sorted()
            r["presetsUnchanged"] = Set(after.keys) == Set(before.keys)
        }
    }

    /// A 32×18 grey copy of a picture, for telling whether it is still changing.
    nonisolated static func thumb(_ pb: CVPixelBuffer) -> [UInt8]? {
        guard let img = RTSPFeed.image(pb) else { return nil }
        let w = 32, h = 18
        var px = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return px
    }

    /// The average difference between two grey copies, 0 to 255.
    nonisolated static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        var sum = 0
        for i in a.indices { sum += abs(Int(a[i]) - Int(b[i])) }
        return Double(sum) / Double(a.count)
    }
}
#endif
