import SwiftUI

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
