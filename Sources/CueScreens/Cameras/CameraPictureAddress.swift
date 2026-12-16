import Foundation

/// The address of a camera's small stream, which the Cameras tabs show. Tenveo PTZ cameras send
/// 1280×720 at 15 pictures a second at `/live/av1` on the RTSP port (554), which costs little to
/// decode. A camera can be given another address instead.
enum CameraPictureAddress {
    static let defaultPath = "/live/av1"

    /// The address to open: the one typed for the camera, else the small stream on its host. Nil
    /// when there is neither. A login typed into the address is taken out (logins come from the
    /// Keychain only).
    static func url(host: String, typed: String? = nil) -> String? {
        if let typed = typed?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty {
            return withoutLogin(typed)
        }
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty else { return nil }
        let bracketed = h.contains(":") && !h.hasPrefix("[") ? "[\(h)]" : h
        return "rtsp://\(bracketed):554\(defaultPath)"
    }

    /// The address without any "user:password@" in it.
    static func withoutLogin(_ address: String) -> String {
        guard var c = URLComponents(string: address), c.user != nil || c.password != nil else { return address }
        c.user = nil
        c.password = nil
        return c.string ?? address
    }
}
