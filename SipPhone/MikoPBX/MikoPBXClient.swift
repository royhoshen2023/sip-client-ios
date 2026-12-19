import Foundation

/// Connection to the MikoPBX REST API (v3), used for the Extensions tab.
/// Auth: a MikoPBX API key sent as `Authorization: Bearer <key>`. A key with only
/// `{"/api/v3/sip": "read"}` permission is enough.
struct PbxApiSettings: Codable, Equatable {
    var baseURL = ""            // e.g. https://192.168.1.10 (the MikoPBX web interface address)
    var allowSelfSigned = true  // MikoPBX ships with a self-signed HTTPS certificate
    var apiKey = ""             // not encoded; stored in the Keychain

    private enum CodingKeys: String, CodingKey { case baseURL, allowSelfSigned }

    var isComplete: Bool { normalizedBaseURL != nil && !apiKey.isEmpty }

    /// `192.168.1.10` → `https://192.168.1.10`, trailing slashes removed.
    var normalizedBaseURL: URL? {
        var s = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "https://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        return URL(string: s)
    }

    private static let defaultsKey = "miko.api"
    private static let keychainAccount = "miko.apikey"

    static func load() -> PbxApiSettings {
        var s = UserDefaults.standard.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode(PbxApiSettings.self, from: $0) } ?? PbxApiSettings()
        s.apiKey = Keychain.read(keychainAccount) ?? ""
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
        Keychain.write(apiKey, for: Self.keychainAccount)
    }
}

/// One extension as returned by `GET /pbxcore/api/v3/sip:getStatuses`.
struct ExtensionStatus: Identifiable, Decodable, Hashable {
    enum State: String {
        case available = "Available", unavailable = "Unavailable", disabled = "Disabled", unknown = "Unknown"
    }

    struct Device: Decodable, Hashable {
        let ip: String
        let port: String
        let userAgent: String
        let rtt: Double?

        private enum CodingKeys: String, CodingKey { case ip, port, user_agent, rtt }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ip = c.lossyString(.ip)
            port = c.lossyString(.port)
            userAgent = c.lossyString(.user_agent)
            rtt = c.lossyDouble(.rtt)
        }
    }

    let number: String
    let name: String
    let state: State
    let devices: [Device]
    let rtt: Double?   // best round-trip time in ms, nil if unknown

    var id: String { number }

    private enum CodingKeys: String, CodingKey { case number = "extension", callerid, status, devices, rtt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        number = c.lossyString(.number)
        name = c.lossyString(.callerid)
        state = State(rawValue: c.lossyString(.status)) ?? .unknown
        devices = (try? c.decode([Device].self, forKey: .devices)) ?? []
        rtt = c.lossyDouble(.rtt)
    }
}

enum MikoPBXError: LocalizedError {
    case notConfigured, unauthorized, http(Int, String?), server(String), badResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Enter the MikoPBX address and API key."
        case .unauthorized: return "MikoPBX rejected the API key, or the key has no read access to SIP (/api/v3/sip)."
        case .http(let code, let msg): return "MikoPBX returned HTTP \(code)" + (msg.map { ": \($0)" } ?? "")
        case .server(let msg): return "MikoPBX error: \(msg)"
        case .badResponse: return "Unexpected response from MikoPBX."
        }
    }
}

final class MikoPBXClient: NSObject, URLSessionDelegate {
    private let lock = NSLock()
    private var trustedHost: String?   // host whose self-signed certificate we accept
    private lazy var session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)

    func fetchExtensionStatuses(_ settings: PbxApiSettings) async throws -> [ExtensionStatus] {
        guard settings.isComplete, let base = settings.normalizedBaseURL,
              let url = URL(string: base.absoluteString + "/pbxcore/api/v3/sip:getStatuses") else {
            throw MikoPBXError.notConfigured
        }
        lock.withLock { trustedHost = settings.allowSelfSigned ? base.host : nil }

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let envelope = try? JSONDecoder().decode(Envelope.self, from: data)

        if code == 401 || code == 403 { throw MikoPBXError.unauthorized }
        guard (200..<300).contains(code) else { throw MikoPBXError.http(code, envelope?.errorText) }
        guard let envelope else { throw MikoPBXError.badResponse }
        guard envelope.result else { throw MikoPBXError.server(envelope.errorText ?? "request failed") }

        return envelope.extensions.sorted {
            $0.number.compare($1.number, options: .numeric) == .orderedAscending
        }
    }

    // Accept MikoPBX's self-signed certificate, only for the configured host.
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        let host = lock.withLock { trustedHost }
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let host, space.host == host, let trust = space.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    /// `{"result": bool, "data": {...} | [...], "messages": {...}}`
    private struct Envelope: Decodable {
        let result: Bool
        let extensions: [ExtensionStatus]
        let errorText: String?

        private enum CodingKeys: String, CodingKey { case result, data, messages }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            result = (try? c.decode(Bool.self, forKey: .result)) ?? false
            // PHP sends the status map as an object keyed by extension number, or as a list.
            if let map = try? c.decode([String: ExtensionStatus].self, forKey: .data) {
                extensions = Array(map.values)
            } else {
                extensions = (try? c.decode([ExtensionStatus].self, forKey: .data)) ?? []
            }
            let messages = try? c.decode([String: [String]].self, forKey: .messages)
            errorText = messages?["error"]?.joined(separator: "; ")
        }
    }
}

private extension KeyedDecodingContainer {
    func lossyString(_ key: Key) -> String {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let i = try? decode(Int.self, forKey: key) { return String(i) }
        if let d = try? decode(Double.self, forKey: key) { return String(d) }
        return ""
    }

    func lossyDouble(_ key: Key) -> Double? {
        if let d = try? decode(Double.self, forKey: key) { return d }
        if let s = try? decode(String.self, forKey: key) { return Double(s) }
        return nil
    }
}
