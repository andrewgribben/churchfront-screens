import Foundation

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
        return NetAccess.isLoopback(h) || NetAccess.isThisMac(h)
    }

    /// What a refused address is told, in words an operator can act on.
    static func refusal(host: String) -> String {
        "This is a test copy of \(AppIdentity.name): it talks only to cameras on this Mac, so \(host) was not contacted."
    }
}
