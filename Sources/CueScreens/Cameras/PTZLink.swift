// Adapted from the PTZLink protocol in Churchfront Video (our own fork,
// /Volumes/External/Development/churchfront-video, branch onvif/all-together, Sources/CueATEM/PTZ.swift),
// Apache-2.0 like this app. Only what an ONVIF camera does is kept here: Canon, VISCA, exposure and the switcher
// were left behind. When the shared Churchfront Kit ships its camera package, it replaces the copy behind this seam.

import Foundation

/// The camera's own preset slots use the joystick's numbers: preset 2 in Screens is the camera preset that button 2
/// on the joystick saves and recalls, and the other way round.
typealias PresetSlot = Int

/// Why a camera request didn't work, in words an operator can act on.
struct CameraProblem: Error, Equatable, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

/// One camera connection. Callbacks and `done` blocks run on the link's queue (the main queue unless a test gives
/// another). Another controller (the joystick, the camera's web page) may drive the same camera at the same time:
/// a link never holds a camera for itself.
///
/// Names of presets are kept by Screens, not here: ONVIF can't rename a preset without saving the camera's current
/// position over it, so the link never renames.
protocol PTZLink: AnyObject {
    /// True while the camera answers, false when it stops (checked every few seconds). Called on changes.
    var onState: ((Bool) -> Void)? { get set }
    /// The camera's presets by slot, with the camera's own name for each, every time they are read.
    var onPresets: (([PresetSlot: String]) -> Void)? { get set }
    /// Who made the camera and its model, once connected.
    var onModel: ((String) -> Void)? { get set }
    /// Why the last connection attempt failed (nil once connected).
    var onProblem: ((CameraProblem?) -> Void)? { get set }

    var isOnline: Bool { get }
    /// The presets as last read from the camera.
    var presets: [PresetSlot: String] { get }

    /// Connects, and keeps reconnecting until `stop`.
    func start()
    /// Leaves the camera still and disconnects.
    func stop()
    /// Leaves the camera still and disconnects, then calls `done` once the stops have been sent (after any move
    /// still on its way), so quitting can wait for them.
    func stop(then done: (() -> Void)?)

    /// Pan and tilt speeds from -1 to 1 (right and up positive), with a curve for fine control near the middle.
    /// A move lasts only a couple of seconds unless renewed, so a camera that stops hearing from the app stops.
    func drive(pan: Double, tilt: Double)
    /// Pan and tilt in hundredths of a degree a second, signed: for following a person.
    func driveRaw(pan: Int, tilt: Int)
    /// Zoom speed from -1 (out) to 1 (in); 0 stops zooming.
    func zoom(_ speed: Double)
    /// Focus speed from -1 (near) to 1 (far); 0 stops. Turns autofocus off while pulling focus by hand.
    func focus(_ speed: Double)
    /// Stops every movement now (pan, tilt, zoom and focus), and makes sure the stop gets through.
    func stopMoving()
    func home()
    func autoFocus(_ on: Bool)
    /// Focuses once: a camera on manual focus gets autofocus for a moment, then goes back to manual.
    func focusOnce()
    /// Reads whether the camera is on autofocus: `done` gets true or false, or nil when it can't be read.
    func readAutoFocus(_ done: @escaping (Bool?) -> Void)

    /// Goes to a preset. `done` gets nil once the camera has taken the request (not when it has arrived:
    /// these cameras can't say).
    func recall(_ slot: PresetSlot, _ done: ((CameraProblem?) -> Void)?)
    /// Reads the camera's presets again.
    func readPresets(_ done: ((Result<[PresetSlot: String], CameraProblem>) -> Void)?)
    /// Saves where the camera points now as preset `slot` (any slot). A slot already in use is written over only
    /// when `replacing` is set (a person agreed). The camera's list is read back afterwards, and the save counts
    /// only if the camera lists it.
    func savePreset(_ slot: PresetSlot, name: String, replacing: Bool, _ done: @escaping (Result<PresetSlot, CameraProblem>) -> Void)
    /// Removes preset `slot` from the camera, then reads the list back to check it went.
    func deletePreset(_ slot: PresetSlot, _ done: @escaping (CameraProblem?) -> Void)
}

extension PTZLink {
    /// A link that can't read its focus mode says so.
    func readAutoFocus(_ done: @escaping (Bool?) -> Void) { done(nil) }
}
