import Foundation
import Darwin

/// Which camera addresses this copy of the app may talk to. The installed app may reach any camera a person typed
/// in. A test copy (its own bundle id, `swift run`, or a self-test run: see `TestCopy`) talks only to cameras on
/// this Mac, so trying something in a copy can never move a real camera, unless CUESCREENS_ALLOW_REAL_CAMERAS=1
/// is set for an agreed session with real cameras and someone watching them.
///
/// It needs only the host, so camera control, the camera's picture and anything else that opens a connection to a
/// camera can all ask it.
enum CameraAddressGuard {
    static let allowRealCamerasKey = "CUESCREENS_ALLOW_REAL_CAMERAS"

    /// Whether this copy may open a connection to `host`.
    static func allows(host: String) -> Bool {
        allows(host: host, testCopy: TestCopy.isTestCopy, environment: ProcessInfo.processInfo.environment)
    }

    static func allows(host: String, testCopy: Bool, environment: [String: String]) -> Bool {
        let h = NetAccess.normal(host)
        guard !h.isEmpty else { return false }
        guard testCopy, environment[allowRealCamerasKey] != "1" else { return true }
        return isLoopbackLiteral(h) || NetAccess.isThisMac(h)
    }

    /// "localhost", or a loopback address written as numbers (127.x.x.x, ::1). A name that only starts with
    /// "127." (127.0.0.1.example.net) is someone else's computer, so it doesn't count.
    static func isLoopbackLiteral(_ host: String) -> Bool {
        let h = NetAccess.normal(host)
        if h == "localhost" { return true }
        var v4 = in_addr()
        if inet_pton(AF_INET, h, &v4) == 1 { return UInt32(bigEndian: v4.s_addr) >> 24 == 127 }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, h, &v6) == 1 {
            return withUnsafeBytes(of: &v6) { b in b.prefix(15).allSatisfy { $0 == 0 } && b[15] == 1 }
        }
        return false
    }

    /// What a refused address is told, in words an operator can act on.
    static func refusal(host: String) -> String {
        "This is a test copy of \(AppIdentity.name): it talks only to cameras on this Mac, so \(host) was not contacted."
    }
}
