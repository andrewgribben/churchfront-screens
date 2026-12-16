import Foundation
import Security

/// Whether this process is the installed app or a copy made to try something. Only the installed app's bundle id,
/// run without a CUESCREENS_*TEST (or CUESCREENS_SNAPSHOT) setting, is the real app. Anything else (a copy built with
/// its own bundle id, `swift run`, the self-tests) is a test copy: it never reads the real keychain entries and
/// streams only to this Mac.
enum TestCopy {
    static let productionBundleID = "com.churchfront.cuescreens"
    static let isTestCopy = isTestCopy(bundleID: Bundle.main.bundleIdentifier, environment: ProcessInfo.processInfo.environment)

    /// A test copy that is an app of its own (built with BUNDLE_ID), which an operator could mistake for the real
    /// one: its window title and top bar say what it is. Self-test runs (no bundle) don't show it.
    static let isMarked = isTestCopy && Bundle.main.bundleIdentifier != nil
    static let mainWindowTitle = isMarked ? "\(AppIdentity.name) (TEST COPY, streams only to this Mac)" : AppIdentity.name

    static func isTestCopy(bundleID: String?, environment: [String: String]) -> Bool {
        if environment.keys.contains(where: { ($0.hasPrefix("CUESCREENS_") && $0.hasSuffix("TEST")) || $0 == "CUESCREENS_SNAPSHOT" }) { return true }
        return bundleID != productionBundleID
    }
}

/// API keys live in the login keychain, never in the library or show.json.
enum Keychain {
    /// Every copy but the installed app keeps to its own entries and never reads this Mac's real keys: a test copy
    /// that could read the saved stream key could go live to the church's real destination. A self-test run (a
    /// debug build reading them also waits on a keychain prompt, which stopped the suite on a Mac with keys saved)
    /// and a copy built with another bundle id are both test copies (`TestCopy`).
    static let isTest = TestCopy.isTestCopy
    static let productionService = TestCopy.productionBundleID
    static let testService = "com.churchfront.cuescreens.selftest"
    static let service = service(testCopy: isTest)
    static func service(testCopy: Bool) -> String { testCopy ? testService : productionService }

    #if DEBUG
    /// A headless test copy (CUESCREENS_*TEST, CUESCREENS_SNAPSHOT) keeps keys in memory: it never reads the
    /// operator's login keychain (a fresh debug build waits there on a keychain prompt nobody is at the Mac to
    /// answer) and never writes over the running app's keys.
    nonisolated(unsafe) private static var testKeys: [String: String]? = {
        let env = ProcessInfo.processInfo.environment.keys
        return env.contains { ($0.hasPrefix("CUESCREENS_") && $0.hasSuffix("TEST")) || $0 == "CUESCREENS_SNAPSHOT" } ? [:] : nil
    }()
    #endif

    static func get(_ account: String) -> String? {
        #if DEBUG
        if let keys = testKeys { return keys[account].flatMap { $0.isEmpty ? nil : $0 } }
        #endif
        if let s = read(account, service: service) { return s }
        if isTest { return nil }
        // Saved before the rename: copy it under the new name, once (the old entry stays,
        // and a key cleared later doesn't come back from it).
        let flag = "keychainMigrated." + account
        guard !UserDefaults.standard.bool(forKey: flag) else { return nil }
        UserDefaults.standard.set(true, forKey: flag)
        guard let s = Migration.oldBundleIDs.lazy.compactMap({ read(account, service: $0) }).first else { return nil }
        set(account, s)
        return s
    }

    private static func read(_ account: String, service: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data, let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }

    /// Whether an entry is saved, asking the Keychain only for its attributes and never for what is in it, so macOS
    /// never asks for the Mac's password to answer (a rebuilt app reading a secret makes it ask).
    static func exists(_ account: String) -> Bool {
        #if DEBUG
        if let keys = testKeys { return !(keys[account] ?? "").isEmpty }
        #endif
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess
    }

    static func set(_ account: String, _ value: String) {
        #if DEBUG
        if testKeys != nil { testKeys![account] = value.trimmingCharacters(in: .whitespacesAndNewlines); return }
        #endif
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(v.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static let anthropic = "anthropic-api-key"
    static let webRemote = "web-remote-password"
    static let openAI = "openai-api-key"
}

/// Assistant preferences that are not secrets.
enum AssistantPrefs {
    static var claudeModel: String {
        get { UserDefaults.standard.string(forKey: "claudeModel") ?? "claude-opus-5-5" }
        set { UserDefaults.standard.set(newValue, forKey: "claudeModel") }
    }
    /// Ask Claude's model, its own setting (Settings, Connections): Sonnet, quick for short edits. The app's other
    /// uses of Claude keep `claudeModel`.
    static let askModelDefault = "claude-sonnet-5-5"
    static var askModel: String {
        get {
            let saved = UserDefaults.standard.string(forKey: "askClaudeModel")?.trimmingCharacters(in: .whitespaces) ?? ""
            return saved.isEmpty ? askModelDefault : saved
        }
        set { UserDefaults.standard.set(newValue, forKey: "askClaudeModel") }
    }
    static var effort: String {
        get { UserDefaults.standard.string(forKey: "claudeEffort") ?? "medium" }
        set { UserDefaults.standard.set(newValue, forKey: "claudeEffort") }
    }
    static var imageModel: String {
        // OpenAI retired gpt-image-1 on; a library still set to it gets the current model.
        get {
            let saved = UserDefaults.standard.string(forKey: "imageModel")?.trimmingCharacters(in: .whitespaces) ?? ""
            return saved.isEmpty || saved == "gpt-image-1" ? "gpt-image-2.6-sunburst" : saved
        }
        set { UserDefaults.standard.set(newValue, forKey: "imageModel") }
    }
}
