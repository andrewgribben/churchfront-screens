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
        guard let s = Keychain.get(account(camera)), let nl = s.firstIndex(of: "\n") else { return nil }
        let user = String(s[..<nl])
        guard !user.isEmpty else { return nil }
        return Credential(user: user, password: String(s[s.index(after: nl)...]))
    }

    /// Saves (or replaces) the login. A blank user name clears it.
    static func save(_ camera: UUID, user: String, password: String) {
        let u = user.trimmingCharacters(in: .whitespacesAndNewlines)
        // The user name can't hold a line break: it ends where the password starts.
        guard !u.isEmpty, !u.contains("\n") else { clear(camera); return }
        Keychain.set(account(camera), "\(u)\n\(password)")
        NotificationCenter.default.post(name: changed, object: camera)
    }

    static func clear(_ camera: UUID) {
        Keychain.set(account(camera), "")
        NotificationCenter.default.post(name: changed, object: camera)
    }

    /// Whether a login is saved, without opening it, so macOS never asks for the Mac's password to answer.
    static func isSaved(_ camera: UUID) -> Bool { Keychain.exists(account(camera)) }
}
