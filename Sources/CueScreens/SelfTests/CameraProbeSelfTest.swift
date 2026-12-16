// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation
import AppKit

/// A supervised check of one real camera, for an agreed session with someone watching it:
///
///     CUESCREENS_ALLOW_REAL_CAMERAS=1 CUESCREENS_CAMERAPROBETEST=<report.json>
///     CUESCREENS_CAMERAPROBE_HOST=<address> CUESCREENS_CAMERAPROBE_LOGIN=<file: user, then password, on two lines>
///     [CUESCREENS_CAMERAPROBE_MOVE=1 CUESCREENS_CAMERAPROBE_SLOT=200 CUESCREENS_CAMERAPROBE_RECALL=<team preset>]
///
/// Without MOVE it only reads: who made the camera, its clock, presets and focus mode. With MOVE it saves the
/// current view into the spare slot (only if that slot is free), nudges the camera and stops it, puts it back by
/// recalling the spare slot, optionally recalls one existing preset and comes back (for timing against the
/// camera's picture), and removes the spare slot. It never writes to a slot that was already on the camera.
/// Every step is stamped with the time, so it can be lined up with a recording of the picture.
extension BugfixSelfTest {
    @MainActor static func cameraProbeRunIfAsked() {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["CUESCREENS_CAMERAPROBETEST"] else { return }
        Task { @MainActor in
            var r: [String: Any] = [:]
            var steps: [[String: Any]] = []
            func step(_ what: String, _ detail: Any = "") {
                steps.append(["t": Date().timeIntervalSince1970, "step": what, "detail": "\(detail)"])
            }
            defer {
                r["steps"] = steps
                if let d = try? JSONSerialization.data(withJSONObject: r, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
                NSApp.terminate(nil)
            }
            guard let host = env["CUESCREENS_CAMERAPROBE_HOST"], !host.isEmpty,
                  let loginText = env["CUESCREENS_CAMERAPROBE_LOGIN"].flatMap({ try? String(contentsOfFile: $0, encoding: .utf8) }) else {
                r["error"] = "Needs CUESCREENS_CAMERAPROBE_HOST and CUESCREENS_CAMERAPROBE_LOGIN."; return
            }
            let lines = loginText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard lines.count >= 2 else { r["error"] = "The login file needs the user and the password on two lines."; return }
            let login = ONVIFCredential(user: lines[0], password: lines[1])
            guard CameraAddressGuard.allows(host: host) else { r["error"] = CameraAddressGuard.refusal(host: host); return }

            // Reading only.
            let client = ONVIFClient(host: host, port: 8080, credential: login)
            do {
                let info = try await client.connect()
                r["model"] = "\(info.manufacturer) \(info.model)"; r["firmware"] = info.firmware
                let profiles = try await client.profiles()
                r["profiles"] = profiles.map { "\($0.token) ptz=\($0.ptzConfiguration ?? "-") source=\($0.videoSource ?? "-")" }
                if let n = try? await client.nodes().first { r["maxPresets"] = n.maxPresets; r["homeSupported"] = n.homeSupported }
                if let p = profiles.first(where: { $0.ptzConfiguration != nil }) {
                    r["presets"] = try await client.presets(profile: p.token).map { "\($0.token)=\($0.name)" }
                    if let s = try? await client.status(profile: p.token) { r["status"] = "\(s)" }
                    if let v = p.videoSource { r["autoFocus"] = (try? await client.autoFocusIsOn(videoSource: v)).map { "\($0 as Any)" } ?? "unknown" }
                }
                step("read")
            } catch { r["error"] = "\(error)"; return }

            guard env["CUESCREENS_CAMERAPROBE_MOVE"] == "1" else { return }
            let slot = Int(env["CUESCREENS_CAMERAPROBE_SLOT"] ?? "") ?? 200
            let link = ONVIFLink(host: host, login: { login })
            link.start()
            await probeWait(5) { link.isOnline && !link.presets.isEmpty }
            guard link.isOnline else { r["error"] = "The link didn't connect."; return }
            guard link.presets[slot] == nil else { r["error"] = "Slot \(slot) is already on the camera; nothing was moved."; link.stop(); return }
            let before = link.presets

            var saved: Result<Int, CameraProblem>?
            link.savePreset(slot, name: "Screens test", replacing: false) { saved = $0 }
            await probeWait(6) { saved != nil }
            step("saved spare slot", saved.map { "\($0)" } ?? "no answer")
            r["savedSpareSlot"] = { if case .success = saved { return true } else { return false } }()
            guard case .success = saved else { link.stop(); return }

            step("pan right 0.3"); link.drive(pan: 0.55, tilt: 0)   // 0.55 squared ≈ 0.3
            await probeWait(0.8) { false }
            link.stopMoving(); step("stop")
            await probeWait(1.5) { false }
            step("zoom in 0.3"); link.zoom(0.3)
            await probeWait(0.6) { false }
            link.stopMoving(); step("stop")
            await probeWait(2) { false }

            var back: CameraProblem?? = .none
            step("recall spare slot"); link.recall(slot) { back = .some($0) }
            await probeWait(3) { back != nil }
            step("recall spare slot answered", (back ?? nil)?.description ?? "ok")
            await probeWait(6) { false }

            if let n = Int(env["CUESCREENS_CAMERAPROBE_RECALL"] ?? ""), before[n] != nil {
                var went: CameraProblem?? = .none
                step("recall \(n)"); link.recall(n) { went = .some($0) }
                await probeWait(3) { went != nil }
                step("recall \(n) answered", (went ?? nil)?.description ?? "ok")
                await probeWait(10) { false }
                back = .none
                step("recall spare slot"); link.recall(slot) { back = .some($0) }
                await probeWait(3) { back != nil }
                step("recall spare slot answered", (back ?? nil)?.description ?? "ok")
                await probeWait(10) { false }
            }

            var removed: CameraProblem?? = .none
            link.deletePreset(slot) { removed = .some($0) }
            await probeWait(6) { removed != nil }
            step("removed spare slot", (removed ?? nil)?.description ?? "ok")
            r["removedSpareSlot"] = removed == .some(nil)
            r["presetsUnchanged"] = link.presets == before
            link.stop()
            await probeWait(1) { false }
        }
    }

    private static func probeWait(_ seconds: Double, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { try? await Task.sleep(nanoseconds: 20_000_000) }
    }
}
#endif
