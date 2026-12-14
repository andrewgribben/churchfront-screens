// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import Foundation

/// Recordings started in the same second, part of the bugfix suite. Both used one file name, and the
/// second failed with "Cannot Save".
extension BugfixSelfTest {
    static func recordingNames(_ check: (String, Bool) -> Void) async {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("recording-names-\(UUID().uuidString)")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let name = "Stream 2026-01-04 10.30.00"
        check("recName.free", Broadcast.recordingURL(in: dir, name: name).lastPathComponent == name + ".mov")
        try? Data([0]).write(to: dir.appendingPathComponent(name + ".mov"))
        check("recName.taken", Broadcast.recordingURL(in: dir, name: name).lastPathComponent == name + " 2.mov")
        try? Data([0]).write(to: dir.appendingPathComponent(name + " 2.mov"))
        check("recName.takenTwice", Broadcast.recordingURL(in: dir, name: name).lastPathComponent == name + " 3.mov")

        // Through the Record tab's start and stop: two recordings back to back are two files, both finished.
        let b = Broadcast.shared
        guard !b.recording, !b.streaming else { check("recName.idle", false); return }
        var urls: [URL] = []
        for _ in 0..<2 {
            do { try b.startRecording() } catch { check("recName.started", false); return }
            if let u = b.recordingURL { urls.append(u) }
            b.stopRecording()
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)     // the writers finish
        check("recName.backToBackDistinct", urls.count == 2 && urls[0] != urls[1])
        check("recName.backToBackBothSaved", urls.count == 2 && urls.allSatisfy { fm.fileExists(atPath: $0.path) })
        for u in urls { try? fm.removeItem(at: u) }
    }
}
#endif
