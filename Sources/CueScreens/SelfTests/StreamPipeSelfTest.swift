// Development self-tests: compiled into debug builds only, never into a release.
#if DEBUG
import CoreVideo
import Darwin
import Foundation

/// Frames sent to an ffmpeg that has already gone, part of the bugfix suite. Before the fix the first write
/// raised SIGPIPE, which ended the app (and this suite) mid-stream.
extension BugfixSelfTest {
    static func streamPipeGone(_ check: (String, Bool) -> Void) async {
        var old = sigaction()
        sigaction(SIGPIPE, nil, &old)
        // The handler union holds SIG_IGN (1) when the signal is ignored.
        check("streamPipe.appIgnoresSIGPIPE", unsafeBitCast(old.__sigaction_u, to: Int.self) == 1)

        // /usr/bin/true stands in for an ffmpeg that exits at once, closing its end of the pipe.
        var failed = false
        guard let streamer = try? Streamer(ffmpeg: "/usr/bin/true", targets: ["rtmp://127.0.0.1:9/test"],
                                           audioDevice: nil, onFail: { _ in failed = true }) else {
            check("streamPipe.started", false); return
        }
        try? await Task.sleep(nanoseconds: 500_000_000)       // it has exited by now
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_32BGRA, nil, &pb)
        guard let pb else { check("streamPipe.frame", false); return }
        for _ in 0..<5 { streamer.deliver(pb); try? await Task.sleep(nanoseconds: 50_000_000) }
        try? await Task.sleep(nanoseconds: 500_000_000)
        streamer.stop()
        // Reaching here means the writes to the closed pipe failed quietly instead of ending the app.
        check("streamPipe.writesAfterExitSurvive", true)
        check("streamPipe.cleanExitNotAFailure", !failed)
    }
}
#endif
