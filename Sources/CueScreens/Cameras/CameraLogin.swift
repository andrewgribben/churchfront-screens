import Foundation

// A camera's ONVIF login, one per camera, kept in this Mac's Keychain. Adapted from our own Churchfront Video
// fork's `ONVIFLogin` and `KeychainLogin` (churchfront-video, branch onvif/all-together,
// Sources/CueATEM/CameraLogin.swift; Apache-2.0 like this app). Here it goes through the app's `Keychain`, so a test
// copy keeps to its own entries and never reads the installed app's logins.

/// A camera's login: never in show.json, never in a backup, never shown to Claude, typed only by a person in
/// Settings, Video inputs. The engine reads it with `load` when it connects.
enum CameraLogin {
    struct Credential: Hashable, Sendable {
        let user: String
        let password: String
    }

    /// Posted, with the camera's id as the object, when its login is saved or removed, so its link reconnects
    /// with the new one.
    static let changed = Notification.Name("CueScreensCameraLoginChanged")

    static func account(_ camera: UUID) -> String { "camera-onvif-login." + camera.uuidString }

    /// The saved login, or nil. Only the camera engine calls this; nothing reports what it returns.
    static func load(_ camera: UUID) -> Credential? {
        guard let s = Keychain.get(account(camera)),
              let d = try? JSONDecoder().decode([String: String].self, from: Data(s.utf8)),
              let user = d["user"], let password = d["password"],
              !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !password.isEmpty else { return nil }
        return Credential(user: user, password: password)
    }

    /// Why a login can't be saved, in the operator's words; nil when it can.
    static func problem(user: String, password: String) -> String? {
        if user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Type the camera's user name." }
        if password.isEmpty { return "Type the camera's password. If the camera has none, set one in the camera's own web page first." }
        return nil
    }

    /// Saves (or replaces) the login exactly as typed, spaces included. Returns why it wasn't saved, or nil.
    /// Kept as JSON, so the Keychain's tidying of the ends of what it stores never changes a user name or password.
    @discardableResult
    static func save(_ camera: UUID, user: String, password: String) -> String? {
        if let why = problem(user: user, password: password) { return why }
        guard let data = try? JSONEncoder().encode(["user": user, "password": password]),
              let text = String(data: data, encoding: .utf8) else { return "The login couldn't be saved." }
        Keychain.set(account(camera), text)
        NotificationCenter.default.post(name: changed, object: camera)
        return nil
    }

    static func clear(_ camera: UUID) {
        Keychain.set(account(camera), "")
        NotificationCenter.default.post(name: changed, object: camera)
    }

    /// Whether a login is saved, without opening it, so macOS never asks for the Mac's password to answer.
    static func isSaved(_ camera: UUID) -> Bool { Keychain.exists(account(camera)) }
}
