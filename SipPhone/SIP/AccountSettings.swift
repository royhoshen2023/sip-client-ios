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

    /// Ports tried for the PBX web interface when no web address is entered.
    static let defaultWebPorts = [4443, 443]

    /// Where to look for the PBX web interface, in order. A web address typed in the Account tab is used
    /// alone; otherwise https://<SIP host>:4443, then https://<SIP host> (443, MikoPBX's default).
    var webBaseCandidates: [URL] {
        var typed = (webAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty {
            if !typed.contains("://") { typed = "https://" + typed }
            while typed.hasSuffix("/") { typed.removeLast() }
            return URL(string: typed).map { [$0] } ?? []
        }
        guard let host = domain.split(separator: ":").first, !host.isEmpty else { return [] }
        return Self.defaultWebPorts.compactMap { port in
            URL(string: port == 443 ? "https://\(host)" : "https://\(host):\(port)")
        }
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
