import AVFoundation
import SwiftUI

/// Settings, Video Inputs: each camera's picture size and frame rate. The best each camera has (up to
/// 1080p60) unless the operator picks another.
struct CameraSettings: View {
    @State private var cameras: [AVCaptureDevice] = []

    var body: some View {
        Form {
            Section {
                if cameras.isEmpty {
                    Text("No cameras or capture devices found on this Mac.").foregroundStyle(.secondary)
                }
                let names = CameraFeed.names(cameras.map { ($0.uniqueID, $0.localizedName) })
                ForEach(cameras, id: \.uniqueID) { d in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(names[d.uniqueID] ?? d.localizedName).font(Signal.sans(13, .semibold))
                        CameraFormatPicker(deviceID: d.uniqueID)
                    }
                    .padding(.vertical, 4)
                }
                HStack {
                    Button("Look again") { cameras = CameraFeed.devices() }
                    Spacer()
                }
            } header: { Text("Cameras and capture cards") } footer: {
                Text("Each camera runs at the best it offers, up to 1920 × 1080 at 60 frames a second, unless you pick its size and rate here. Two cameras with the same name are numbered in the order this Mac lists them. A change takes effect at once, also on a camera that's live. Kept on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { cameras = CameraFeed.devices() }
    }
}

/// One camera's size and rate: "Best" or a size, then the rates it runs at in that size.
struct CameraFormatPicker: View {
    var deviceID: String
    @State private var options: [CameraFormatOption] = []
    @State private var choice: CameraFormatChoice?
    @State private var running: String?

    private static func sizeKey(_ w: Int, _ h: Int) -> String { "\(w)x\(h)" }

    var body: some View {
        let best = CameraFormats.pick(options, choice: nil).map { options[$0.index] }
        let bestRate = CameraFormats.pick(options, choice: nil)?.fps
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Picker("Size", selection: Binding(get: { choice.map { Self.sizeKey($0.width, $0.height) } ?? "" }, set: { key in
                    guard let s = CameraFormats.sizes(options).first(where: { Self.sizeKey($0.width, $0.height) == key }) else { return save(nil) }
                    let rates = CameraFormats.rates(options, width: s.width, height: s.height)
                    let fps = rates.first { $0 <= CameraFormats.maxFps + 0.01 } ?? rates.first ?? 30
                    save(CameraFormatChoice(width: s.width, height: s.height, fps: fps))
                })) {
                    Text(best.map { "Best (\($0.width) × \($0.height))" } ?? "Best").tag("")
                    ForEach(CameraFormats.sizes(options), id: \.width) { s in
                        Text("\(s.width) × \(s.height)").tag(Self.sizeKey(s.width, s.height))
                    }
                }
                .fixedSize()
                Picker("Rate", selection: Binding(get: { choice?.fps ?? -1 }, set: { fps in
                    guard var c = choice else { return }
                    c.fps = fps
                    save(c)
                })) {
                    if let c = choice {
                        ForEach(CameraFormats.rates(options, width: c.width, height: c.height), id: \.self) { Text(CameraFormats.rateText($0)).tag($0) }
                    } else {
                        Text(bestRate.map { "Best (\(CameraFormats.rateText($0)))" } ?? "Best").tag(-1.0)
                    }
                }
                .fixedSize()
                .disabled(choice == nil)
            }
            Text(running.map { "Running at \($0)" } ?? "Not running now")
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
        }
        .onAppear { load() }
        .onChange(of: deviceID) { load() }
    }

    private func load() {
        options = CameraFeed.devices().first { $0.uniqueID == deviceID }.map(CameraFormats.options) ?? []
        choice = CameraFormats.choice(for: deviceID)
        refreshRunning()
    }

    private func refreshRunning() {
        running = CameraCaptures.existing(deviceID).flatMap { $0.holders > 0 ? $0.format : nil }
    }

    private func save(_ c: CameraFormatChoice?) {
        choice = c
        CameraFormats.set(c, for: deviceID)
        // The camera takes it on its own queue; read back what it runs at a moment later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { refreshRunning() }
    }
}

/// Which of an input's channels go into the recording and the stream: a stereo pair or one or two mono
/// channels, from any of the device's channels. Saved with the device.
struct AudioChannelPicker: View {
    var deviceID: String
    var b = Broadcast.shared
    @State private var count = 2

    var body: some View {
        let p = b.channels(for: deviceID)
        let all = Array(1...max(1, count))
        VStack(alignment: .leading, spacing: 6) {
            if count > 1 {
                Picker("", selection: Binding(get: { p.mode }, set: { m in
                    var n = p
                    n.mode = m
                    n.right = m == .pair ? min(p.left + 1, count) : 0
                    if m == .pair && n.right == n.left && n.left > 1 { n.left -= 1; n.right = n.left + 1 }
                    save(n)
                })) {
                    Text("Stereo pair").tag(AudioChannelPick.Mode.pair)
                    Text("Mono").tag(AudioChannelPick.Mode.mono)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(spacing: 8) {
                if p.mode == .pair {
                    Picker("Left", selection: Binding(get: { p.left }, set: { l in
                        var n = p
                        // A neighbouring pair moves together (13 and 14 to 15 and 16).
                        if p.right == p.left + 1 { n.right = min(l + 1, count) }
                        n.left = l
                        save(n)
                    })) { ForEach(all, id: \.self) { Text("\($0)").tag($0) } }.fixedSize()
                    Picker("Right", selection: Binding(get: { p.right }, set: { r in var n = p; n.right = r; save(n) })) {
                        ForEach(all, id: \.self) { Text("\($0)").tag($0) }
                    }.fixedSize()
                } else {
                    Picker("Channel", selection: Binding(get: { p.left }, set: { l in var n = p; n.left = l; save(n) })) {
                        ForEach(all, id: \.self) { Text("\($0)").tag($0) }
                    }.fixedSize()
                    if count > 1 {
                        Picker("and", selection: Binding(get: { p.right }, set: { r in var n = p; n.right = r; save(n) })) {
                            Text("None").tag(0)
                            ForEach(all, id: \.self) { Text("\($0)").tag($0) }
                        }.fixedSize()
                    }
                }
            }
            Text(p.text + " of \(count). " + (p.mode == .mono ? "Mixed into the middle." : "Left and right as chosen."))
                .font(Signal.sans(11)).foregroundStyle(Signal.inkSubtle)
        }
        .disabled(b.recording || b.streaming)
        .onAppear { count = Broadcast.channelCount(deviceID) }
        .onChange(of: deviceID) { count = Broadcast.channelCount(deviceID) }
    }

    private func save(_ p: AudioChannelPick) {
        b.channelPicks[deviceID] = p.fitted(to: count)
    }
}
