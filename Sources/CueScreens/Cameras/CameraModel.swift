import Foundation

// PTZ cameras that Screens controls over ONVIF (a public standard, onvif.org). This file holds what the library
// keeps about each camera in show.json; the camera's login is never kept here (`CameraLogin`, in the Keychain).
// The fields follow the camera settings of our own Churchfront Video fork (`PTZCamera` in
// churchfront-video, branch onvif/all-together, Sources/CueATEM/PTZ.swift; Apache-2.0 like this app), cut down to
// ONVIF only and to what Screens needs: Screens has no switcher, so a camera is linked to the video input that
// shows it on the screens instead of an ATEM input.

/// One PTZ camera Screens can move. Added and given its address by the operator in Settings, Video inputs.
struct Camera: Codable, Hashable, Identifiable {
    var id = UUID()
    var name = "Camera"
    /// The camera's address on the network, as the operator typed it ("192.168.1.20"). Screens never searches the
    /// network for cameras; it only talks to an address a person typed in.
    var host = ""
    /// The camera's ONVIF port (8080 on Tenveo cameras, 80 on many others).
    var port = Camera.defaultPort
    /// The video input that shows this camera on the screens: a video input source's path (`MediaRef.path`), such
    /// as "camera:<device id>" for a capture card input or "ndi:<source>". Only the fallback for telling when the
    /// camera is on air (`CameraOnAir`): the input its switch macro plays counts first, and this one only when it has
    /// no switch macro or the macro plays no live source. Also what a switch puts up when there is no switch macro.
    /// Nil until the operator picks one.
    var inputID: String?
    /// The macro that puts this camera on air ("Camera 1"). Nil: put its video input on the video input layer.
    var switchMacroID: UUID?
    /// The camera's small picture stream, for the Cameras tab's picture. Nil: `defaultPictureStream`.
    var pictureStream: String?
    /// How long a preset recall is given before switching to this camera, in seconds.
    var travelSeconds = Camera.defaultTravel
    /// How fast the joystick and arrow keys move it, 0.05 to 1.
    var speed = Camera.defaultSpeed
    /// The camera hangs upside down: Screens turns its picture (the Cameras tabs, preset pictures, stills for
    /// Claude, what Follow a person looks at) the right way up. Only that picture stream is turned: the camera's video
    /// input, the media layer, Stream, Stream NDI and every screen show the input as it comes (the camera flips its
    /// own HDMI picture). Nothing on the camera itself changes. Moves are sent
    /// as they are: a camera hung upside down reverses its own pan and tilt (Camera 2 does, as tried on the camera),
    /// so they already go the way the turned picture looks; turning them round here as well sent them backwards.
    var upsideDown = false

    static let defaultPort = 8080
    static let defaultTravel = 1.0
    static let defaultSpeed = 0.4
    static let travelRange = 0.0...10.0
    static let speedRange = 0.05...1.0

    init(id: UUID = UUID(), name: String = "Camera", host: String = "", port: Int = Camera.defaultPort, inputID: String? = nil,
         switchMacroID: UUID? = nil, pictureStream: String? = nil, travelSeconds: Double = Camera.defaultTravel, speed: Double = Camera.defaultSpeed,
         upsideDown: Bool = false) {
        self.id = id; self.name = name; self.host = host; self.port = port; self.inputID = inputID
        self.switchMacroID = switchMacroID; self.pictureStream = pictureStream; self.travelSeconds = travelSeconds; self.speed = speed
        self.upsideDown = upsideDown
        settle()
        tidyTyped()
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: NameKey.self)
        id = c.lenient(UUID.self, "id") ?? UUID()
        name = c.lenient(String.self, "name") ?? "Camera"
        host = c.lenient(String.self, "host") ?? ""
        port = c.lenient(Int.self, "port") ?? Self.defaultPort
        inputID = c.lenient(String.self, "inputID")
        switchMacroID = c.lenient(UUID.self, "switchMacroID")
        pictureStream = c.lenient(String.self, "pictureStream")
        travelSeconds = c.lenient(Double.self, "travelSeconds") ?? Self.defaultTravel
        speed = c.lenient(Double.self, "speed") ?? Self.defaultSpeed
        upsideDown = c.lenient(Bool.self, "upsideDown") ?? false
        settle()
        tidyTyped()
    }

    /// Keeps every number in its range (a port, a travel time or speed outside what the camera can use) and an
    /// empty input or stream as none. Runs after every change to the show, so it leaves typed words alone.
    mutating func settle() {
        if !(1...65535).contains(port) { port = Self.defaultPort }
        if inputID?.trimmingCharacters(in: .whitespaces).isEmpty == true { inputID = nil }
        pictureStream = pictureStream?.trimmingCharacters(in: .whitespacesAndNewlines)
        if pictureStream?.isEmpty == true { pictureStream = nil }
        travelSeconds = travelSeconds.isFinite ? min(max(travelSeconds, Self.travelRange.lowerBound), Self.travelRange.upperBound) : Self.defaultTravel
        speed = speed.isFinite ? min(max(speed, Self.speedRange.lowerBound), Self.speedRange.upperBound) : Self.defaultSpeed
    }

    /// The typed words as they are kept: a name with no spaces around it (never blank) and a clean address. Run
    /// when a typed field is finished, and on loading.
    mutating func tidyTyped() {
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "Camera" }
        host = Self.cleanHost(host)
    }

    /// An address as typed, without spaces or a scheme or path pasted with it ("http://192.168.1.20:8080/" is
    /// "192.168.1.20"; the port is its own field).
    static func cleanHost(_ s: String) -> String {
        var h = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
        if let slash = h.firstIndex(of: "/") { h = String(h[..<slash]) }
        if let at = h.lastIndex(of: "@") { h = String(h[h.index(after: at)...]) }      // never keep a login typed into the address
        // A port typed after the address ("host:8080"); an IPv6 address in brackets keeps its colons.
        if !h.hasPrefix("["), h.filter({ $0 == ":" }).count == 1, let colon = h.firstIndex(of: ":") { h = String(h[..<colon]) }
        return h
    }

    /// The small RTSP stream Tenveo cameras send (720p, 15 frames a second), which costs little to show.
    var defaultPictureStream: String { host.isEmpty ? "" : "rtsp://\(host):554/live/av1" }
    /// Where the Cameras tab takes this camera's picture from.
    var pictureURL: URL? { URL(string: pictureStream ?? defaultPictureStream) }

    /// Whether the operator has given it an address.
    var hasAddress: Bool { !host.isEmpty }
}

/// Settings for camera control as a whole. A new library has it off and no cameras.
struct CameraSettings: Codable, Hashable {
    /// Camera control is on: the Cameras tabs, camera actions and the camera tools work. Only the operator turns
    /// it on, in Settings, Video inputs (`ObjectTools` refuses it from the connector).
    var enabled = false
    /// Practice: nothing is sent to any camera. Every camera command, from any route, is logged and shown as what
    /// would have been sent instead (`CameraPractice`); switching to a camera still happens. Only the operator turns
    /// it on or off, in Edit > Cameras (`ObjectTools` keeps the connector's hands off it).
    var practice = false

    init(enabled: Bool = false, practice: Bool = false) { self.enabled = enabled; self.practice = practice }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: NameKey.self)
        enabled = c.lenient(Bool.self, "enabled") ?? false
        practice = c.lenient(Bool.self, "practice") ?? false
    }
}

extension ShowConfig {
    func camera(_ id: UUID?) -> Camera? { id.flatMap { i in cameras.first { $0.id == i } } }

    /// A camera by id or name (any case), for the connector and command words.
    func camera(named ref: String) -> Camera? {
        let r = ref.trimmingCharacters(in: .whitespaces)
        if let u = UUID(uuidString: r), let c = cameras.first(where: { $0.id == u }) { return c }
        return cameras.first { $0.name.caseInsensitiveCompare(r) == .orderedSame }
    }

    /// A name for a new camera: Camera 1, Camera 2, and so on, the first not taken.
    var nextCameraName: String {
        let taken = Set(cameras.map { $0.name.lowercased() })
        var n = cameras.count + 1
        for i in 1...(cameras.count + 1) where !taken.contains("camera \(i)") { n = i; break }
        return "Camera \(n)"
    }

    /// Adds a camera with the next free name, linked to the macro named after it when there is one (the
    /// "Camera 1" macro that a church already uses to put Camera 1 on air).
    @discardableResult
    mutating func addCamera(host: String = "", port: Int = Camera.defaultPort) -> Camera {
        let name = nextCameraName
        let macro = macros.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        let c = Camera(name: name, host: host, port: port, switchMacroID: macro?.id)
        cameras.append(c)
        return c
    }

    /// Keeps the cameras' links valid: a switch macro that has been deleted is unlinked, and two cameras never
    /// share one video input (each camera has its own, so the second one's link is dropped).
    mutating func settleCameras() {
        let macroIDs = Set(macros.map(\.id))
        var inputs = Set<String>()
        for i in cameras.indices {
            cameras[i].settle()
            if let m = cameras[i].switchMacroID, !macroIDs.contains(m) { cameras[i].switchMacroID = nil }
            if let input = cameras[i].inputID, !inputs.insert(input).inserted { cameras[i].inputID = nil }
        }
        settleCameraPresets()
    }
}
