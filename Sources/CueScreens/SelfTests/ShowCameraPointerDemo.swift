// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import AppKit

/// CUESCREENS_PICTUREPOINTER=<dir>: for trying Show > Cameras' picture drag and scroll on a test copy without taking
/// the Mac's own pointer. Every fifth of a second it looks for <dir>/go.txt, runs its lines as pointer events sent
/// through the app's own event queue to the first camera picture on screen (so the picture's real gesture and scroll
/// handling get them), writes what happened to <dir>/done.txt and removes go.txt. Lines:
///   press <dx> <dy>       button down in the picture's middle, then moved by dx, dy points (kept down)
///   move <dx> <dy>        moved to dx, dy from the middle, button still down
///   release               button up where it is
///   drag <dx> <dy> <s>    press, move out over a third of a second, hold for s seconds (renewing), release
///   wheel <ticks> <dir>   mouse-wheel ticks over the picture, a tenth of a second apart (dir 1 is up)
///   wait <s>
@MainActor
enum ShowCameraPointerDemo {
    static func runIfAsked() {
        guard let path = ProcessInfo.processInfo.environment["CUESCREENS_PICTUREPOINTER"] else { return }
        let dir = URL(fileURLWithPath: path)
        Task { @MainActor in
            while true {
                try? await Task.sleep(nanoseconds: 200_000_000)
                let go = dir.appendingPathComponent("go.txt")
                guard let text = try? String(contentsOf: go, encoding: .utf8) else { continue }
                try? FileManager.default.removeItem(at: go)
                var log: [String] = []
                // A hidden app's windows take no pointer events: shown (without coming forward) for the run, then
                // hidden again.
                let wasHidden = NSApp.isHidden
                if wasHidden { NSApp.unhideWithoutActivation(); try? await Task.sleep(nanoseconds: 500_000_000) }
                log.append("hidden before: \(wasHidden)")
                await run(text, &log)
                if wasHidden { NSApp.hide(nil) }
                try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("done.txt"), atomically: true, encoding: .utf8)
            }
        }
    }

    private static func anchor() -> CameraPictureAnchorView? {
        func find(_ v: NSView) -> CameraPictureAnchorView? {
            if let a = v as? CameraPictureAnchorView, a.window != nil, !a.visibleRect.isEmpty { return a }
            for s in v.subviews { if let f = find(s) { return f } }
            return nil
        }
        return NSApp.windows.lazy.compactMap { $0.contentView.flatMap(find) }.first
    }

    private static func run(_ text: String, _ log: inout [String]) async {
        guard let a = anchor(), let w = a.window else { log.append("no camera picture on screen"); return }
        let r = a.convert(a.bounds, to: nil)
        let middle = NSPoint(x: r.midX, y: r.midY)
        var at = middle
        func sleep(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(max(0, s) * 1_000_000_000)) }
        // Points on the picture are measured down from its top; the window's are up from its bottom.
        func point(_ dx: Double, _ dy: Double) -> NSPoint { NSPoint(x: middle.x + dx, y: middle.y - dy) }
        func mouse(_ type: NSEvent.EventType, _ p: NSPoint) {
            at = p
            guard let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            else { return }
            // Straight to the window: the app may not be active, and a click into an inactive app only activates it.
            w.sendEvent(e)
        }
        func state(_ what: String) {
            let d = a.drive
            let id = d?.cameraID
            log.append(String(format: "%.2f %@: dragging %@, moving %@, pressed %@, cancelled %@, may move %@, key %@, current %@", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000), what,
                              String(d?.dragging ?? false), String(d?.moving ?? false), String(d?.origin != nil), String(d?.cancelled ?? false),
                              String(id.map(CameraPictureClickLayer.canMoveNow) ?? false), String(w.isKeyWindow), String(describing: NSApp.currentEvent?.type)))
        }
        for line in text.split(separator: "\n") {
            let p = line.split(separator: " ").map(String.init)
            guard let cmd = p.first else { continue }
            let n = p.dropFirst().compactMap(Double.init)
            switch cmd {
            case "press":
                mouse(.leftMouseDown, middle)
                await sleep(0.05)
                mouse(.leftMouseDragged, point(n.first ?? 0, n.dropFirst().first ?? 0))
                state("pressed")
            case "move":
                mouse(.leftMouseDragged, point(n.first ?? 0, n.dropFirst().first ?? 0))
                state("moved")
            case "release":
                mouse(.leftMouseUp, at)
                await sleep(0.05)
                state("released")
            case "drag":
                let dx = n.first ?? 0, dy = n.dropFirst().first ?? 0, hold = n.dropFirst(2).first ?? 0.5
                mouse(.leftMouseDown, middle)
                for i in 1...10 { await sleep(0.033); mouse(.leftMouseDragged, point(dx * Double(i) / 10, dy * Double(i) / 10)) }
                state("dragging")
                let end = Date().addingTimeInterval(hold)
                while Date() < end { await sleep(0.1); mouse(.leftMouseDragged, point(dx, dy)) }
                mouse(.leftMouseUp, at)
                await sleep(0.05)
                state("released")
            case "wheel":
                // A scroll event made here can't name its window, so the ticks go to the picture's scroll handling
                // as ticks over it (the routing itself is covered by the CAMERAS checks).
                let ticks = Int(n.first ?? 1), dir = n.dropFirst().first ?? 1
                for _ in 0..<ticks {
                    _ = a.drive?.take(.init(kind: .wheel, over: true, dy: dir, precise: false))
                    await sleep(0.1)
                }
                state("wheeled")
            case "wait":
                await sleep(n.first ?? 1)
                state("waited")
            default:
                log.append("unknown: \(line)")
            }
        }
    }
}
#endif
