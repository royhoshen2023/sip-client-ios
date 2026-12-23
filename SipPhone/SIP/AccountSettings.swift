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
    var transport: SipTransport = .udp
    var password = ""        // not encoded; loaded from Keychain

    private enum CodingKeys: String, CodingKey { case username, domain, transport }

    var isComplete: Bool { !username.isEmpty && !domain.isEmpty }

    /// Ports tried for the PBX web interface: 443 (MikoPBX's default HTTPS port), then 4443.
    static let webPorts = [443, 4443]

    /// Where to look for the PBX web interface, in order: https://<SIP host>, then https://<SIP host>:4443.
    /// The one that answers is remembered and tried first next time.
    var webBaseCandidates: [URL] {
        guard let host = domain.split(separator: ":").first, !host.isEmpty else { return [] }
        return Self.webPorts.compactMap { port in
            URL(string: port == 443 ? "https://\(host)" : "https://\(host):\(port)")
        }
    }

    private static let defaultsKey = "sip.account"
    private static let keychainAccount = "sip.password"

    /// Whether an account is saved, read straight from UserDefaults: safe from any thread and without the
    /// Keychain (used by the Siri handler, which must answer at once).
    static var savedAccountIsComplete: Bool {
        UserDefaults.standard.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode(AccountSettings.self, from: $0) }?.isComplete ?? false
    }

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
