import Foundation

/// Every place the library's macros and slide actions send to off this Mac (HTTP addresses and TCP, UDP, OSC
/// and RossTalk host:ports). Used to ask the operator before Claude adds a new one (AssistantTools.run).
enum OutboundAudit {
    /// Each presentation's destinations as last worked out, with the presentation they were worked out from. The
    /// audit runs before and after every change Claude makes (each call of a batch too), and reading the whole
    /// library each time held the main thread for seconds on a large library: with a thousand presentations a batch
    /// of edits froze the app. A presentation that hasn't changed since is not read again.
    @MainActor private static var known: [UUID: (from: Presentation, sends: Set<String>)] = [:]
    /// How many presentations have been read in full, for the self-test that checks an unchanged one isn't read twice.
    @MainActor private(set) static var read = 0

    @MainActor
    static func destinations(_ store: Store) -> Set<String> {
        var found = Set<String>()
        if let d = try? JSONEncoder().encode(store.show), let o = try? JSONSerialization.jsonObject(with: d) { found.formUnion(sends(in: o)) }
        var live = Set<UUID>()
        for p in store.presentations {
            live.insert(p.id)
            if let k = known[p.id], k.from == p { found.formUnion(k.sends); continue }
            let s = sends(of: p)
            read += 1
            known[p.id] = (p, s)
            found.formUnion(s)
        }
        if known.count > live.count { known = known.filter { live.contains($0.key) } }
        found.remove("")
        return found
    }

    /// Works the library's presentations out ahead of the first change, off the main thread, so that one doesn't
    /// wait either. Called once the library is open.
    @MainActor
    static func warm(_ store: Store) {
        let all = store.presentations
        Task.detached(priority: .utility) {
            let worked = all.map { ($0, sends(of: $0)) }
            await MainActor.run {
                for (p, s) in worked where known[p.id] == nil { known[p.id] = (p, s) }
            }
        }
    }

    nonisolated static func sends(of p: Presentation) -> Set<String> {
        guard let d = try? JSONEncoder().encode(p), let o = try? JSONSerialization.jsonObject(with: d) else { return [] }
        return sends(in: o)
    }

    /// An action is stored as {"case": {its values}}. Anything shaped like that is decoded as an Action and
    /// asked where it sends, so every kind of action is covered, including ones added later.
    nonisolated static func sends(in root: Any) -> Set<String> {
        var found = Set<String>()
        let dec = JSONDecoder()
        func walk(_ v: Any) {
            if let d = v as? [String: Any] {
                if d.count == 1, d.values.first is [String: Any],
                   let data = try? JSONSerialization.data(withJSONObject: d),
                   let a = try? dec.decode(Action.self, from: data), let dest = a.destination {
                    found.insert(dest)
                }
                for x in d.values { walk(x) }
            } else if let a = v as? [Any] {
                for x in a { walk(x) }
            }
        }
        walk(root)
        return found
    }
}

extension Action {
    /// Where this action sends off this Mac, or nil when it stays here. No default case: a new action
    /// has to say whether it sends anywhere before the app builds.
    var destination: String? {
        switch self {
        case .http(_, let url, _): return url.trimmingCharacters(in: .whitespaces)
        case .sendTCP(let h, let p, _): return "TCP \(h):\(p)"
        case .sendUDP(let h, let p, _): return "UDP \(h):\(p)"
        case .sendOSC(let h, let p, _, _): return "OSC \(h):\(p)"
        case .sendRossTalk(let h, let p, _): return "RossTalk \(h):\(p)"
        // MIDI goes to a port set up on this Mac (a network MIDI session is one the operator made in Audio MIDI Setup).
        case .sendMIDI: return nil
        // Going live sends the screen to the stream's destinations: Claude adding one needs the operator's yes.
        case .stream(let on): return on == false ? nil : "the live stream"
        case .record: return nil
        // A PTZ camera the operator added in Settings, Video inputs, at the address they typed: not a new place.
        case .cameraPreset, .cameraStop: return nil
        case .next, .previous, .nextItem, .previousItem, .triggerSlide, .triggerPlaylistItem, .triggerGroup,
             .clearAll, .clear, .clearToLogo, .setLook, .setStageLayout, .macro, .toggleProp, .showMessage,
             .hideMessage, .stageMessage, .hideStageMessage, .startTimer, .stopTimer, .resetTimer, .playMedia,
             .playVideoInput, .canvasMedia, .spanCanvas, .playAudioPlaylist, .nextTrack, .stopAudio, .pauseMedia, .resumeMedia,
             .wait, .showMode:
            return nil
        }
    }
}
