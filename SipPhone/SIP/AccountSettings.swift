import Foundation
import Security

enum SipTransport: String, CaseIterable, Identifiable, Codable {
    case udp = "UDP", tcp = "TCP", tls = "TLS"
    var id: String { rawValue }
}

/// SIP account settings. Non-secret fields go in UserDefaults, the password in the Keychain.
struct AccountSettings: Codable, Equatable {
    var username = ""
    var domain = ""          // PBX / registrar host or IP, optionally with :port
    var displayName = ""
    var transport: SipTransport = .udp
    var webAddress: String?  // MikoPBX web interface, if not https://<SIP server host>
    var password = ""        // not encoded; loaded from Keychain

    private enum CodingKeys: String, CodingKey { case username, domain, displayName, transport, webAddress }

    var isComplete: Bool { !username.isEmpty && !domain.isEmpty }

    /// Base URL of the PBX web interface: the web address if set, otherwise https://<SIP host>.
    var webBaseURL: URL? {
        var s = (webAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty {
            guard let host = domain.split(separator: ":").first, !host.isEmpty else { return nil }
            s = "https://\(host)"
        } else if !s.contains("://") {
            s = "https://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        return URL(string: s)
    }

    private static let defaultsKey = "sip.account"
    private static let keychainAccount = "sip.password"

    static func load() -> AccountSettings {
        var s = UserDefaults.standard.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode(AccountSettings.self, from: $0) } ?? AccountSettings()
        s.password = Keychain.read(keychainAccount) ?? ""
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
        Keychain.write(password, for: Self.keychainAccount)
    }
}

enum Keychain {
    private static let service = Bundle.main.bundleIdentifier ?? "SipPhone"

    static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, for account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        // Readable after first unlock so a VoIP push can register while the phone is locked.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
