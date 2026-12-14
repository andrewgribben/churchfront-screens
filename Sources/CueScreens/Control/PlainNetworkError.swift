import Foundation
import Network

/// A network failure in words an operator can act on, in place of the system's own text
/// ("The operation couldn't be completed. (Network.NWError error 48 - Address already in use)").
enum PlainNetworkError {
    /// One sentence for `error`, naming the port when there is one: "Port 57134 is in use by another app."
    nonisolated static func describe(_ error: Error, port: Int? = nil) -> String {
        let code: Int32?
        if let nw = error as? NWError {
            switch nw {
            case .posix(let c): code = c.rawValue
            case .dns: return "That computer's name can't be found on the network. Check the address."
            case .tls: return "The secure connection couldn't be set up."
            @unknown default: code = nil
            }
        } else if let p = error as? POSIXError {
            code = p.code.rawValue
        } else {
            code = Int32(exactly: (error as NSError).domain == NSPOSIXErrorDomain ? (error as NSError).code : -1)
        }
        let onPort = port.map { "Port \($0)" } ?? "The port"
        switch code {
        case EADDRINUSE: return "\(onPort) is in use by another app. Choose another port, or quit the app using it."
        case EACCES, EPERM: return "\(onPort) can't be used: macOS didn't allow it. Choose a port above 1024."
        case EADDRNOTAVAIL: return "This Mac doesn't have that network address."
        case ECONNREFUSED: return "The other computer refused the connection. Check that its app is running and listening."
        case ETIMEDOUT: return "The other computer didn't answer in time."
        case EHOSTUNREACH, EHOSTDOWN: return "The other computer can't be reached. Check that it's on and on the same network."
        case ENETDOWN, ENETUNREACH: return "This Mac isn't connected to a network."
        case ECONNRESET, EPIPE: return "The connection was closed by the other computer."
        default: return "The network connection failed."
        }
    }
}
