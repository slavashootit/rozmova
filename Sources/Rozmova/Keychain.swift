import Foundation
import Security

/// API keys in the login keychain, written and read through Apple's `/usr/bin/security`.
///
/// Rozmova has no Apple Team ID, so a keychain item made by the app itself is tied to that exact
/// build and macOS asks for the keychain password again after every update. An item made by
/// `security` is tied to that tool, which does not change. The key stays encrypted in the
/// keychain; the cost is that another program running as the same person could ask the same tool
/// for it.
enum Keychain {
    static let groqKey = "groq-api-key"
    static let claudeKey = "claude-api-key"
    static let xaiKey = "xai-api-key"
    static let openAIKey = "openai-api-key"
    static let customAIKey = "custom-ai-api-key"
    /// Items made through `security`. Variables only so a check can use throwaway names.
    static var service = "com.slava.rozmova.keys"
    /// Items the app made itself, up to 0.15.0.
    static var legacyService = "com.slava.rozmova"

    /// Writes spawn a process, so they leave the main thread; reads wait for them.
    private static let writes = DispatchQueue(label: "com.slava.rozmova.keychain")

    /// Not for the main thread: a key saved by an older version raises one last password window.
    static func get(_ account: String) -> String? {
        writes.sync {}
        if has(service, account) { return read(account) }
        guard let old = legacy(account) else { return nil }
        // Copied, not moved: going back to the older version keeps working.
        write(old, account)
        return old
    }

    /// Whether a key is saved. Looks at attributes only, so macOS shows no password window.
    static func exists(_ account: String) -> Bool {
        has(service, account) || has(legacyService, account)
    }

    /// Empty or nil removes the key.
    static func set(_ value: String?, for account: String) {
        writes.async {
            // Otherwise the old copy would bring a removed or replaced key back. Through the tool:
            // a newer build is not allowed to delete an item that an older one made.
            _ = security(["delete-generic-password", "-s", legacyService, "-a", account])
            if let value, !value.isEmpty {
                write(value, account)
            } else {
                _ = security(["delete-generic-password", "-s", service, "-a", account])
            }
        }
    }

    /// For checks: returns once every `set` before it has finished.
    static func waitForWrites() {
        writes.sync {}
    }

    private static func read(_ account: String) -> String? {
        let result = security(["find-generic-password", "-s", service, "-a", account, "-w"])
        guard result.status == 0 else { return nil }
        let value = result.output.trimmingCharacters(in: .newlines)
        return value.isEmpty ? nil : value
    }

    private static func write(_ value: String, _ account: String) {
        // Sent on standard input, never as an argument other programs could list; hex needs no quoting.
        let hex = value.utf8.map { String(format: "%02x", $0) }.joined()
        let result = security(["-i"], input: "add-generic-password -U -s \(service) -a \(account) -X \(hex)\n")
        if result.status != 0 || read(account) != value {
            Log.info("Keychain save failed for \(account): \(result.status)")
        }
    }

    private static func security(_ arguments: [String], input: String? = nil) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = arguments
        let output = Pipe()
        let stdin = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = stdin
        do {
            try process.run()
        } catch {
            Log.info("Cannot run security: \(error.localizedDescription)")
            return (-1, "")
        }
        if let input {
            stdin.fileHandleForWriting.write(Data(input.utf8))
        }
        try? stdin.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    private static func has(_ service: String, _ account: String) -> Bool {
        var query = query(service, account)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess
    }

    private static func legacy(_ account: String) -> String? {
        var query = query(legacyService, account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func query(_ service: String, _ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
