import Foundation
import CoreServices

/// Sends Text Ask Claude's replies. The real one asks Messages to send (Apple's documented scripting dictionary:
/// `send` to a chat or a participant); a test copy never has it, so no test can send a real message.
protocol TextSending: Sendable {
    func send(_ text: String, to handle: String, chat: String) async throws
}

struct TextSendProblem: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// Messages on this Mac, through an Apple event. The words and the address go in as arguments, never into the
/// script's source, so nothing in a reply can run as script. Runs in a helper (osascript) off the main thread with a
/// time limit: Messages being slow or stuck never freezes the screens.
struct MessagesSender: TextSending {
    static let script = """
        on run argv
            set theText to item 1 of argv
            set theHandle to item 2 of argv
            set theChat to item 3 of argv
            tell application "Messages"
                if theChat is not "" then
                    try
                        send theText to chat id theChat
                        return "sent"
                    end try
                end if
                set theAccount to 1st account whose service type = iMessage
                send theText to participant theHandle of theAccount
            end tell
            return "sent"
        end run
        """

    func send(_ text: String, to handle: String, chat: String) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-e", Self.script, "--", text, handle, chat]
                let err = Pipe()
                p.standardError = err
                p.standardOutput = Pipe()
                do { try p.run() } catch { done.resume(throwing: TextSendProblem(message: "Couldn't ask Messages to send.")); return }
                let limit = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: limit)
                p.waitUntilExit()
                limit.cancel()
                if p.terminationStatus == 0 { done.resume(); return }
                let said = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                let why = said.contains("-1743") ? "Screens isn't allowed to control Messages (System Settings, Privacy & Security, Automation)."
                    : p.terminationReason == .uncaughtSignal ? "Messages didn't answer in time."
                    : "Messages couldn't send the reply."
                done.resume(throwing: TextSendProblem(message: why))
            }
        }
    }
}

/// Replies written to a file, one JSON object a line, in place of sending: test copies and self-tests.
final class TextOutbox: TextSending, @unchecked Sendable {
    let file: URL?
    private let lock = NSLock()
    private var kept: [(to: String, text: String)] = []
    init(file: URL? = nil) { self.file = file }

    var sent: [(to: String, text: String)] { lock.withLock { kept } }

    func send(_ text: String, to handle: String, chat: String) async throws {
        lock.withLock {
            kept.append((handle, text))
            guard let file else { return }
            let line = (try? JSONSerialization.data(withJSONObject: ["to": handle, "text": text, "at": ISO8601DateFormatter().string(from: Date())], options: [.sortedKeys])) ?? Data()
            if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(line + Data("\n".utf8)); try? h.close() }
            else { try? (line + Data("\n".utf8)).write(to: file) }
        }
    }
}

/// What macOS has allowed: reading the Messages database (Full Disk Access; there is no smaller permission that
/// covers ~/Library/Messages) and controlling Messages to send (Automation).
enum TextPermissions {
    enum State: Equatable { case allowed, denied, notAsked, unknown }

    /// Full Disk Access, found by trying to open the database for reading. Nothing is read from it.
    static func database(path: String) -> State {
        do { _ = try MessagesDatabase(path: path); return .allowed }
        catch MessagesDatabase.Failure.noAccess { return .denied }
        catch { return .unknown }
    }

    /// Automation for Messages, asked of macOS without showing its prompt (`ask` false) or, from the operator's
    /// button, showing it. Unknown while Messages isn't running: macOS only answers for a running app.
    static func automation(ask: Bool = false) -> State {
        var target = AEAddressDesc()
        let id = "com.apple.MobileSMS"
        let made = id.withCString { AECreateDesc(typeApplicationBundleID, $0, id.utf8.count, &target) }
        guard made == noErr else { return .unknown }
        defer { AEDisposeDesc(&target) }
        switch AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, ask) {
        case noErr: return .allowed
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return .unknown
        }
    }
}
