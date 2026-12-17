import SwiftUI
import AppKit
import CoreVideo

// The live picture of a camera in the Cameras tabs. Adapted from our Churchfront Video fork
// (Apache-2.0): Sources/CueVideo/CameraPicture.swift on the branch onvif/all-together (the
// RTSPVideo layer view and the picture's status), without its tracking outline and NDI and
// Canon sources.

/// A camera's live picture from its RTSP stream, with the stream's state on it: Connecting, a
/// small "1280×720 · 15 fps" while live, or Offline with the reason while it reconnects. The
/// stream is opened while the view is on screen and closed when nothing shows it.
struct CameraPictureView: View {
    let url: String
    /// What to call the camera while it connects ("Connecting to Camera 1").
    let name: String
    /// A small tile: shorter status text.
    var compact = false
    /// Whether the live picture's size and rate show on it (a thumbnail too small for them leaves them off).
    var showsLiveSize = true
    /// The camera hangs upside down: the picture is turned half round so it shows the right way up.
    var upsideDown = false
    @ObservedObject private var feed: RTSPFeed
    private let login: (() -> RTSPLogin?)?

    init(url: String, name: String, compact: Bool = false, showsLiveSize: Bool = true, upsideDown: Bool = false,
         login: (() -> RTSPLogin?)? = nil) {
        self.url = url
        self.name = name
        self.compact = compact
        self.showsLiveSize = showsLiveSize
        self.upsideDown = upsideDown
        self.login = login
        feed = RTSPFeedHub.shared.feed(url, login: login)
    }

    var body: some View {
        ZStack {
            Signal.surfaceSunken
            RTSPVideo(feed: feed).rotationEffect(.degrees(upsideDown ? 180 : 0))
            if case .offline(let why) = feed.status {
                CameraPictureOffline(why: why, compact: compact)
            } else if !feed.live {
                VStack(spacing: 4) {
                    ProgressView().controlSize(.small)
                    Text(feed.size == nil ? "Connecting to \(name)" : "Picture stopped")
                        .font(Signal.caption).foregroundStyle(Signal.inkMuted)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Color.black.opacity(0.6)))
            }
            if showsLiveSize, let text = feed.status.liveText {
                HStack(spacing: 4) {
                    Circle().fill(Signal.success).frame(width: 6, height: 6)
                    Text(text).font(Signal.mono(compact ? 10 : 11)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                }
                .padding(.horizontal, 6).frame(height: compact ? 16 : 20)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .padding(compact ? 4 : 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .topTrailing : .bottomTrailing)
            }
        }
        .aspectRatio(feed.size.map { $0.width / max(1, $0.height) } ?? 16 / 9, contentMode: .fit)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name) picture: \(feed.status.text)")
        .onAppear { RTSPFeedHub.shared.retain(url, login: login) }
        .onDisappear { RTSPFeedHub.shared.release(url) }
        // The same view given another address (the camera's address edited while its picture is shown): close the
        // old stream and open the new one, so neither is left behind.
        .onChange(of: url) { old, new in
            RTSPFeedHub.shared.release(old)
            RTSPFeedHub.shared.retain(new, login: login)
        }
    }
}

/// A stream that has dropped: says so plainly, with the reason, while it reconnects.
private struct CameraPictureOffline: View {
    let why: String
    let compact: Bool

    var body: some View {
        VStack(spacing: compact ? 2 : 4) {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: compact ? 10 : 13, weight: .bold))
                Text("Offline").font(Signal.sans(compact ? 12 : 15, .semibold))
            }
            .foregroundStyle(Signal.warning)
            Text(why).font(Signal.sans(compact ? 10 : 12)).foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center).lineLimit(compact ? 2 : 3).minimumScaleFactor(0.8)
            if !compact {
                Text("Reconnecting on its own").font(Signal.caption).foregroundStyle(Signal.inkMuted)
            }
        }
        .padding(compact ? 6 : 10)
        .background(RoundedRectangle(cornerRadius: Signal.rMD).fill(Color.black.opacity(0.75)))
        .padding(compact ? 4 : 10)
    }
}

/// Shows an RTSP stream's newest decoded picture at every screen refresh, straight from the
/// decoder's IOSurface: no copies and no conversion on the processor.
struct RTSPVideo: NSViewRepresentable {
    let feed: RTSPFeed

    final class LayerView: NSView {
        var feed: RTSPFeed
        private var shown: UInt64 = 0
        /// The picture on screen, held so the decoder doesn't reuse its memory while shown.
        private var holding: CVPixelBuffer?
        private var link: CADisplayLink?

        init(feed: RTSPFeed) {
            self.feed = feed
            super.init(frame: .zero)
            wantsLayer = true
            layer?.contentsGravity = .resizeAspect
            layer?.backgroundColor = NSColor.clear.cgColor
        }
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            link?.invalidate(); link = nil
            guard window != nil else { holding = nil; layer?.contents = nil; return }
            let l = displayLink(target: self, selector: #selector(step))
            l.add(to: .main, forMode: .common)
            link = l
        }

        @objc private func step() {
            guard let (pb, n) = feed.latest(after: shown) else { return }
            shown = n
            holding = pb
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.contents = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue()
            CATransaction.commit()
        }

        deinit { link?.invalidate() }
    }

    func makeNSView(context: Context) -> LayerView { LayerView(feed: feed) }
    func updateNSView(_ v: LayerView, context: Context) { v.feed = feed }
}
