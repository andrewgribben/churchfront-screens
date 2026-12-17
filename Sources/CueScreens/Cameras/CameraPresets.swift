import Foundation

// What Screens keeps about a camera's presets. The presets themselves are the camera's own numbered slots (0 to 127
// on the church's cameras), the same slots the joystick's buttons save and recall: preset 2 here is button 2 on the
// joystick. The camera can't keep a long name or a picture, and can't say how long it takes to get somewhere, so
// Screens keeps those beside the slot number. Every preset is kept for every service.

/// Screens' notes on one camera preset slot: its name, the picture taken when it was saved, and how long a recall
/// is given before switching. Kept in show.json (`ShowConfig.cameraPresets`), one per camera and slot.
struct CameraPreset: Codable, Hashable, Identifiable {
    var id = UUID()
    var cameraID: UUID
    /// The camera's preset slot, the joystick's number.
    var slot: PresetSlot
    /// The name the team knows it by ("Piano"). Empty: none yet (shown as "Preset 2").
    var name = ""
    /// How long a recall is given before switching to the camera, in seconds. Nil: the camera's own time.
    var travelSeconds: Double?
    /// The picture taken when it was saved: a file in the library, relative to its folder ("Camera presets/...").
    var picture: String?
    /// When Screens last saved the camera's position into this slot. Nil for a preset saved on the joystick.
    var savedAt: Date?

    static let nameLimit = 60

    init(id: UUID = UUID(), cameraID: UUID, slot: PresetSlot, name: String = "", travelSeconds: Double? = nil, picture: String? = nil, savedAt: Date? = nil) {
        self.id = id; self.cameraID = cameraID; self.slot = slot; self.name = name
        self.travelSeconds = travelSeconds; self.picture = picture; self.savedAt = savedAt
        settle()
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: NameKey.self)
        id = c.lenient(UUID.self, "id") ?? UUID()
        guard let cam = c.lenient(UUID.self, "cameraID"), let s = c.lenient(Int.self, "slot") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "A camera preset needs a camera and a slot."))
        }
        cameraID = cam
        slot = s
        name = c.lenient(String.self, "name") ?? ""
        travelSeconds = c.lenient(Double.self, "travelSeconds")
        picture = c.lenient(String.self, "picture")
        savedAt = c.lenient(Date.self, "savedAt")
        settle()
    }

    /// A name without spaces around it and not too long; a travel time in the camera's range; a picture path that
    /// stays inside the library's preset pictures folder.
    mutating func settle() {
        name = Self.cleanName(name)
        if let t = travelSeconds {
            travelSeconds = t.isFinite ? min(max(t, Camera.travelRange.lowerBound), Camera.travelRange.upperBound) : nil
        }
        if let p = picture, !CameraPresetPictures.isOurs(p) { picture = nil }
    }

    static func cleanName(_ s: String) -> String {
        let one = s.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return String(one.prefix(nameLimit))
    }

    /// "Piano", or "Preset 2" when it has no name.
    var shownName: String { name.isEmpty ? "Preset \(slot)" : name }
}

/// Which slots to offer for a new preset: the joystick's dialpad (0 to 9) first, then the next free slot above.
enum CameraPresetSlots {
    static let all = 0...ONVIFLink.maxSlot
    static let dialpad = 0...9

    /// The first free slot: 0 to 9 first, then 10 upward. Nil when every slot is in use.
    static func suggested(used: Set<PresetSlot>) -> PresetSlot? {
        dialpad.first { !used.contains($0) } ?? all.first { !used.contains($0) }
    }

    /// A slot number as typed ("2", " 12 "), or nil when it isn't one the cameras keep.
    static func parse(_ s: String) -> PresetSlot? {
        guard let n = Int(s.trimmingCharacters(in: .whitespaces)), all.contains(n) else { return nil }
        return n
    }
}

/// One row of a camera's preset list: a slot the camera lists, or one Screens has notes on, or both.
struct CameraPresetRow: Identifiable, Hashable {
    var slot: PresetSlot
    /// Screens' notes on it, if any.
    var preset: CameraPreset?
    /// The name the camera itself gives it (the joystick saves the number as the name).
    var cameraName: String?
    /// Whether the camera listed it when last read. Nil: not read yet.
    var onCamera: Bool?

    var id: PresetSlot { slot }

    /// Screens' name, else a name the camera gave it that is more than its number, else "Preset 2".
    var name: String {
        if let n = preset?.name, !n.isEmpty { return n }
        if let c = cameraName?.trimmingCharacters(in: .whitespaces), !c.isEmpty, c != String(slot), Int(c) == nil { return c }
        return "Preset \(slot)"
    }

    var hasOwnName: Bool { name != "Preset \(slot)" }

    /// What a preset button and list row say: its own name, else just its number ("2"), with no "Preset" in front.
    var label: String { hasOwnName ? name : "\(slot)" }
}

extension ShowConfig {
    /// Screens' notes on a camera's presets, by slot.
    func cameraPresets(_ camera: UUID) -> [CameraPreset] {
        cameraPresets.filter { $0.cameraID == camera }.sorted { $0.slot < $1.slot }
    }

    func cameraPreset(_ camera: UUID, slot: PresetSlot) -> CameraPreset? {
        cameraPresets.first { $0.cameraID == camera && $0.slot == slot }
    }

    /// The rows of a camera's preset list, by slot number: every slot the camera listed (`onCamera`, nil while not
    /// read yet), and every slot Screens has notes on.
    func cameraPresetRows(_ camera: UUID, onCamera: [PresetSlot: String]?) -> [CameraPresetRow] {
        var rows: [PresetSlot: CameraPresetRow] = [:]
        for (slot, name) in onCamera ?? [:] { rows[slot] = CameraPresetRow(slot: slot, cameraName: name, onCamera: true) }
        for p in cameraPresets(camera) {
            var r = rows[p.slot] ?? CameraPresetRow(slot: p.slot, onCamera: onCamera == nil ? nil : false)
            r.preset = p
            rows[p.slot] = r
        }
        return rows.values.sorted { $0.slot < $1.slot }
    }

    /// Changes Screens' notes on one slot, making them if there are none yet.
    mutating func editCameraPreset(_ camera: UUID, slot: PresetSlot, _ body: (inout CameraPreset) -> Void) {
        if let i = cameraPresets.firstIndex(where: { $0.cameraID == camera && $0.slot == slot }) {
            body(&cameraPresets[i])
            cameraPresets[i].settle()
        } else {
            var p = CameraPreset(cameraID: camera, slot: slot)
            body(&p)
            p.settle()
            cameraPresets.append(p)
        }
    }

    /// A camera preset by slot number ("2") or name (any case), as Claude or a command names it.
    func cameraPresetSlot(_ camera: UUID, _ ref: String, onCamera: [PresetSlot: String]?) -> PresetSlot? {
        let r = ref.trimmingCharacters(in: .whitespaces)
        if let n = CameraPresetSlots.parse(r) { return n }
        let lower = r.lowercased().replacingOccurrences(of: "preset ", with: "")
        if let n = CameraPresetSlots.parse(lower) { return n }
        return cameraPresetRows(camera, onCamera: onCamera).first { $0.name.caseInsensitiveCompare(r) == .orderedSame }?.slot
    }

    /// Keeps the notes tidy: one per camera and slot, only for cameras that are still there, only for slots the
    /// cameras keep.
    mutating func settleCameraPresets() {
        let cams = Set(cameras.map(\.id))
        var seen = Set<String>()
        cameraPresets = cameraPresets.filter { p in
            cams.contains(p.cameraID) && CameraPresetSlots.all.contains(p.slot) && seen.insert("\(p.cameraID)/\(p.slot)").inserted
        }
    }
}

/// The small pictures taken when a preset is saved, kept in the library's "Camera presets" folder.
enum CameraPresetPictures {
    static let folder = "Camera presets"

    /// A stored picture path is one of ours: inside the folder, with no way out of it.
    static func isOurs(_ path: String) -> Bool {
        path.hasPrefix(folder + "/") && !path.contains("..") && !path.contains("//") && path.hasSuffix(".jpg")
    }

    static func url(_ path: String, root: URL = Store.shared.root) -> URL? {
        isOurs(path) ? root.appendingPathComponent(path) : nil
    }

    /// Writes a new picture for a camera's slot and returns its path. A new file each time, so a picture on screen
    /// never shows half of an old one.
    static func write(_ jpeg: Data, camera: UUID, slot: PresetSlot, root: URL = Store.shared.root) -> String? {
        let rel = "\(folder)/\(camera.uuidString)/\(slot)-\(UUID().uuidString.prefix(8)).jpg"
        let url = root.appendingPathComponent(rel)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try jpeg.write(to: url, options: .atomic)
            return rel
        } catch { return nil }
    }

    /// Removes the pictures nothing in the library refers to: those of presets saved over or deleted, and every
    /// picture of a camera that was removed. Run once at launch, when no undo step can bring an old one back (while
    /// the app runs, Undo and Take back may put back notes that show an older picture, so none is deleted then).
    @discardableResult
    static func sweep(_ show: ShowConfig, root: URL = Store.shared.root) -> Int {
        let fm = FileManager.default
        let base = root.appendingPathComponent(folder)
        guard let cams = try? fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) else { return 0 }
        let kept = Set(show.cameraPresets.compactMap(\.picture))
        let cameras = Set(show.cameras.map(\.id.uuidString))
        var removed = 0
        for dir in cams {
            guard cameras.contains(dir.lastPathComponent) else {
                if (try? fm.removeItem(at: dir)) != nil { removed += 1 }
                continue
            }
            for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                let rel = "\(folder)/\(dir.lastPathComponent)/\(f.lastPathComponent)"
                if !kept.contains(rel), (try? fm.removeItem(at: f)) != nil { removed += 1 }
            }
        }
        return removed
    }

    static func remove(_ path: String?, root: URL = Store.shared.root) {
        guard let path, let url = url(path, root: root) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
