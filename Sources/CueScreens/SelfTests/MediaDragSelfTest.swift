// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit
import CoreTransferable
import Foundation

/// The drag data of a media bin item, part of the bugfix suite. Before the fix, asking a media bin
/// tile's drag for a file URL trapped in CoreTransferable and ended the app (and this suite).
extension BugfixSelfTest {
    static func mediaDrag(_ check: (String, Bool) -> Void) async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("media-drag-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let video = dir.appendingPathComponent("Walk In.mov")
        try? Data([0]).write(to: video)

        // A media bin tile hands out its file when a drop target asks for a URL.
        let tile = SlideCommand(title: "Walk In.mov", media: MediaRef(path: video.path, kind: .video))
        check("mediaDrag.tileGivesFileURL", await load(URL.self, from: tile)?.path == video.path)
        // A command with no file turns the request down instead of trapping.
        let action = SlideCommand(title: "Clear all", actions: [.clearAll])
        check("mediaDrag.actionGivesNoURL", await load(URL.self, from: action) == nil)
        check("mediaDrag.actionGivesNoText", await load(String.self, from: action) == nil)
        // The command itself still comes through whole, as before.
        check("mediaDrag.tileGivesCommand", await load(SlideCommand.self, from: tile)?.media?.path == video.path)
    }

    private static func load<T: Transferable, S: Transferable>(_ type: T.Type, from item: S) async -> T? {
        let provider = NSItemProvider()
        provider.register(item)
        return await withCheckedContinuation { (k: CheckedContinuation<T?, Never>) in
            _ = provider.loadTransferable(type: type) { r in
                if case .success(let v) = r { k.resume(returning: v) } else { k.resume(returning: nil) }
            }
        }
    }
}
#endif
