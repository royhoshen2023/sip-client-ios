import Foundation
import AVFAudio
import linphonesw
import os

private let appLogger = Logger(subsystem: "com.royhoshen2023.sipphone", category: "SipPhone")

/// Logs a line that shows in full in the Mac Console app (NSLog text appears there as <private>).
func appLog(_ message: String) {
    appLogger.notice("\(message, privacy: .public)")
}

/// Writes a one-line summary of each call-related SIP message linphone sends or receives to the app log,
/// e.g. "SipPhone: SIP sent to [udp://1.2.3.4:5060] 1342 bytes: SIP/2.0 200 OK (INVITE)".
/// Shows whether an answer (200 OK) left the phone and whether the PBX's ACK came back.
final class SipTraceLogger: LoggingServiceDelegate {
    private static let traced: Set<String> = ["INVITE", "ACK", "BYE", "CANCEL", "REGISTER", "UPDATE", "PRACK"]

    func onLogMessageWritten(logService: LoggingService, domain: String, level: LogLevel, message: String) {
        // belle-sip: "channel [..]: message sent to [udp://host:port], size: [N] bytes\n<SIP message>"
        //            "channel [..]: received [N] new bytes from [udp://host:port]:\n<SIP message>"
        let direction: String
        if message.contains("]: message sent to [") { direction = "sent to" }
        else if message.contains("]: received [") && message.contains(" new bytes from [") { direction = "received from" }
        else { return }

        // SIP lines end in CRLF, which Swift treats as one Character, so split on scalars.
        let lines = message.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count > 1 else { return }
        let startLine = lines[1]
        let cseq = lines.first { $0.lowercased().hasPrefix("cseq:") }?
            .split(separator: " ").last.map(String.init) ?? ""
        guard Self.traced.contains(cseq.uppercased()) else { return }   // skip presence, OPTIONS, keep-alives

        let peer = lines[0].components(separatedBy: "[").first { $0.contains("://") }?
            .components(separatedBy: "]").first ?? "?"
        let size = message.range(of: #"\[(\d+)\]( new)? bytes"#, options: .regularExpression)
            .map { String(message[$0]).filter(\.isNumber) } ?? "?"
        let summary = startLine.hasPrefix("SIP/2.0") ? "\(startLine) (\(cseq))" : startLine
        appLog("SipPhone: SIP \(direction) [\(peer)] \(size) bytes: \(summary)")
    }
}

enum CallPhase: Equatable {
    case idle, incoming, outgoing, active, ended
}

/// Owns the linphone SIP core: registration, placing / receiving calls, and in-call controls.
/// The UI and CallKit both drive calls through this object.
final class SipManager: ObservableObject {
    static let shared = SipManager()

    @Published private(set) var registrationText = "Not registered"
    @Published private(set) var isRegistered = false
    @Published private(set) var phase: CallPhase = .idle
    @Published private(set) var remoteParty = ""
    @Published private(set) var isMuted = false
    @Published private(set) var isSpeakerOn = false
    /// Why the last call failed (SIP status code and reason), shown on the keypad screen.
    @Published private(set) var lastCallError: String?
    @Published var settings = AccountSettings.load()

    private(set) var core: Core!
    private var coreDelegate: CoreDelegate!
    private(set) lazy var callKit = CallKitManager(sip: self)
    private var pushKit: PushKitManager?
    private var pushToken: String?
    private var started = false
    private let sipTrace = SipTraceLogger()
    /// Held for the app's lifetime. linphone writes log lines from several threads, and its Swift
    /// wrapper creates and frees a LoggingService object for each line when none is alive. Two
    /// threads doing that at once free it under each other, which froze the app at hang-up.
    private let loggingService = LoggingService.Instance

    private init() {}

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true

        // Message level includes every SIP message; SipTraceLogger copies a summary of the call ones
        // into the app log, which the Console app shows (TestFlight builds included).
        loggingService.logLevel = .Message
        loggingService.addDelegate(delegate: sipTrace)
        core = try! Factory.Instance.createCore(configPath: "", factoryConfigPath: "", systemContext: nil)

        // CallKit owns the audio session; linphone only (de)activates it when told to.
        core.callkitEnabled = CallKitManager.isAvailable   // false in the Simulator: linphone rings and manages audio itself
        // Lets linphone receive VoIP pushes (PushKit) and send the token to the registrar
        // in the REGISTER Contact header (needs a push-capable proxy such as Flexisip).
        core.pushNotificationEnabled = false   // PushKitManager owns PushKit
        core.ringDuringIncomingEarlyMedia = false
        // Use IPv4. Many PBXs (e.g. 3CX) only recognise IPv4 LAN subnets and treat
        // IPv6 sources as WAN, rejecting the REGISTER.
        core.ipv6Enabled = false
        // End a call whose other side vanished without a BYE (lost network, crashed phone).
        core.nortpTimeout = 30
        // Keep the NAT mapping to the PBX open so it can reach the app (BYE, CANCEL, re-INVITE) mid-call.
        core.keepAliveEnabled = true
        configureAudioCodecs()

        coreDelegate = CoreDelegateStub(
            onCallStateChanged: { [weak self] _, call, state, message in
                self?.handle(call: call, state: state, message: message)
            },
            onAccountRegistrationStateChanged: { [weak self] _, _, state, message in
                self?.handleRegistration(state: state, message: message)
            }
        )
        core.addDelegate(delegate: coreDelegate)
        PresenceManager.shared.attach(core: core)   // extension status for the Extensions tab

        _ = callKit // create the CXProvider early so pushes can be reported immediately
        if CallKitManager.isAvailable { pushKit = PushKitManager(sip: self) }
        try? core.start()

        if settings.isComplete { register() }
    }

    /// Use the codecs PBXs and desk phones speak natively: G.722 (HD voice), then G.711 (PCMA/PCMU).
    /// Opus is turned off: Asterisk/MikoPBX has to convert it for every other phone, and its Opus decoder
    /// rejects some of linphone's packets ("Codec opus returned invalid number of samples"), which
    /// drops audio.
    private func configureAudioCodecs() {
        let preferred = ["G722", "PCMA", "PCMU"]
        var ordered: [PayloadType] = []
        var rest: [PayloadType] = []
        for pt in core.audioPayloadTypes {
            let mime = pt.mimeType.uppercased()
            if preferred.contains(mime) {
                _ = pt.enable(enabled: true)
                ordered.append(pt)
            } else {
                // telephone-event (DTMF) is kept; everything else (Opus, Speex, iLBC, ...) is off.
                _ = pt.enable(enabled: mime == "TELEPHONE-EVENT")
                rest.append(pt)
            }
        }
        ordered.sort { (preferred.firstIndex(of: $0.mimeType.uppercased()) ?? 99) < (preferred.firstIndex(of: $1.mimeType.uppercased()) ?? 99) }
        core.audioPayloadTypes = ordered + rest
        appLog("SipPhone: audio codecs: \(ordered.map { $0.mimeType }.joined(separator: ", "))")
    }

    // MARK: - Registration

    func register() {
        settings.save()
        guard settings.isComplete else { return }
        unregister(removeOnly: true)

        // Another extension or PBX: the old extension list doesn't belong to it.
        let identity = "\(settings.username)@\(settings.domain)".lowercased()
        let lastIdentityKey = "sip.lastRegisteredIdentity"
        if let last = UserDefaults.standard.string(forKey: lastIdentityKey), last != identity {
            PresenceManager.shared.accountRemoved(clearList: true)
        }
        UserDefaults.standard.set(identity, forKey: lastIdentityKey)

        do {
            let s = settings
            let host = s.domain.split(separator: ":").first.map(String.init) ?? s.domain
            let auth = try Factory.Instance.createAuthInfo(username: s.username, userid: "", passwd: s.password,
                                                           ha1: "", realm: "", domain: host)
            let params = try core.createAccountParams()

            let identity = try Factory.Instance.createAddress(addr: "sip:\(s.username)@\(s.domain)")
            try params.setIdentityaddress(newValue: identity)

            let server = try Factory.Instance.createAddress(addr: "sip:\(s.domain)")
            try server.setTransport(newValue: s.transport.linphone)
            try params.setServeraddress(newValue: server)

            params.registerEnabled = true
            // Send every request through the PBX, including BYE/CANCEL inside a call. Otherwise linphone
            // sends them to the address in the PBX's Contact header, which is often an external/NAT address
            // the phone can't reach, so hanging up never reaches the other side.
            params.outboundProxyEnabled = true
            // Pushes are handled by PushKitManager, not by linphone.
            params.pushNotificationAllowed = false
            params.remotePushNotificationAllowed = false
            // RFC 8599 push parameters for the PBX push module (see mikopbx-module/).
            params.contactUriParameters = pushContactParameters ?? ""

            let account = try core.createAccount(params: params)
            core.addAuthInfo(info: auth)
            try core.addAccount(account: account)
            core.defaultAccount = account
        } catch {
            registrationText = "Config error: \(error.localizedDescription)"
        }
    }

    func unregister(removeOnly: Bool = false) {
        // Stop status subscriptions before the credentials go; Unregister also forgets the extension list.
        PresenceManager.shared.accountRemoved(clearList: !removeOnly)
        for account in core.accountList {
            if !removeOnly, let p = account.params?.clone() {
                p.registerEnabled = false
                account.params = p
            }
            core.removeAccount(account: account)
        }
        core.clearAllAuthInfo()
        if !removeOnly {
            isRegistered = false; registrationText = "Not registered"
        }
    }

    private func handleRegistration(state: RegistrationState, message: String) {
        DispatchQueue.main.async {
            self.isRegistered = state == .Ok
            switch state {
            case .Ok: self.registrationText = "Registered"
            case .Progress, .Refreshing: self.registrationText = "Registering…"
            case .Failed: self.registrationText = "Failed: \(message)"
            case .Cleared, .None: self.registrationText = "Not registered"
            @unknown default: self.registrationText = message
            }
        }
    }

    // MARK: - Push

    /// `pn-provider=apns.dev;pn-prid=<token>:voip;pn-param=<TEAM>.<bundle id>.voip`, or nil without a token.
    private var pushContactParameters: String? {
        guard let token = pushToken, let bundle = Bundle.main.bundleIdentifier else { return nil }
        let team = (Bundle.main.object(forInfoDictionaryKey: "SipPhoneTeamID") as? String) ?? ""
        #if DEBUG
        let provider = "apns.dev"   // Xcode builds get sandbox APNs tokens
        #else
        let provider = "apns"
        #endif
        let param = team.isEmpty ? "\(bundle).voip" : "\(team).\(bundle).voip"
        return "pn-provider=\(provider);pn-prid=\(token):voip;pn-param=\(param)"
    }

    /// Called by PushKitManager when iOS gives (or revokes) the VoIP push token.
    func setPushToken(_ token: String?) {
        guard token != pushToken else { return }
        pushToken = token
        appLog("SipPhone: VoIP push token \(token == nil ? "removed" : "received")")
        // Re-register with the new Contact parameters so the PBX learns the token.
        guard let account = core.defaultAccount, let params = account.params?.clone() else { return }
        params.contactUriParameters = pushContactParameters ?? ""
        account.params = params
    }

    /// A VoIP push arrived: register right away so the PBX sees the app is awake and dials it.
    func wakeForPush() {
        // Force a fresh REGISTER even if linphone thinks it is still registered: while the app was
        // suspended the PBX may have dropped the contact, and it waits for this REGISTER before dialing.
        appLog("SipPhone: push woke the app, re-registering (account state: \(core.defaultAccount?.state ?? .None))")
        core.refreshRegisters()
    }

    // MARK: - Calls

    var currentCall: Call? { core.currentCall ?? core.calls.first }

    /// Dial a number/extension through the registrar, or a full SIP URI / IP address
    /// (e.g. `sip:100@192.168.1.50` or just `192.168.1.50`) to call an IP phone directly.
    func dial(_ target: String) {
        let t = target.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        let uri: String
        if t.hasPrefix("sip:") || t.hasPrefix("sips:") { uri = t }
        else if t.contains("@") { uri = "sip:\(t)" }
        else if t.contains(".") || t.contains(":") { uri = "sip:\(t)" }        // bare IP/host
        else if settings.isComplete { uri = "sip:\(t)@\(settings.domain)" }
        else { return }
        callKit.requestStartCall(handle: uri)
    }

    /// Called from CallKit's CXStartCallAction.
    func performOutgoingCall(to uri: String) -> Call? {
        guard let address = try? Factory.Instance.createAddress(addr: uri),
              let params = try? core.createCallParams(call: nil) else { return nil }
        params.mediaEncryption = .None
        return core.inviteAddressWithParams(addr: address, params: params)
    }

    func answer() { callKit.requestAnswer() }

    private static func describe(_ code: Int) -> String {
        switch code {
        case 403: return "Forbidden"
        case 404: return "Not found (user isn't signed in)"
        case 408: return "Timed out"
        case 480: return "Unavailable (user offline)"
        case 486: return "Busy"
        case 487: return "Cancelled"
        case 488: return "Incompatible audio settings"
        case 603: return "Declined"
        default: return "Call failed"
        }
    }

    func reportProblem(_ text: String) {
        DispatchQueue.main.async { self.lastCallError = text }
    }
    func hangUp() { callKit.requestEnd() }

    func setMuted(_ muted: Bool) { callKit.requestMute(muted) }

    /// Applied from CallKit's CXSetMutedCallAction (also fires when muting from the system UI).
    func applyMute(_ muted: Bool) {
        core.micEnabled = !muted
        DispatchQueue.main.async { self.isMuted = muted }
    }

    func toggleSpeaker() {
        let on = !isSpeakerOn
        try? AVAudioSession.sharedInstance().overrideOutputAudioPort(on ? .speaker : .none)
        isSpeakerOn = on
    }

    /// Send DTMF, e.g. the door-open code on an intercom / door station.
    func sendDTMF(_ digit: Character) {
        guard let c = digit.asciiValue else { return }
        try? currentCall?.sendDtmf(dtmf: CChar(bitPattern: c))
    }

    /// Back to the keypad once no call is still going (calls that have ended don't count).
    private func returnToIdleIfNoCalls() {
        let live = core.calls.contains { ![.End, .Released, .Error].contains($0.state) }
        guard !live, phase == .ended || phase == .active || phase == .outgoing || phase == .incoming else { return }
        phase = .idle; isMuted = false; isSpeakerOn = false
    }

    private func handle(call: Call, state: Call.State, message: String) {
        let remote = call.remoteAddress?.displayName ?? call.remoteAddress?.username
            ?? call.remoteAddress?.asStringUriOnly() ?? "Unknown"

        appLog("SipPhone: call state -> \(state) (\(message)) dir=\(call.dir) reason=\(call.reason) id=\(call.callLog?.callId ?? "-")")
        callKit.callStateChanged(call: call, state: state, remote: remote)
        if state == .Released { CallHistory.shared.add(from: call) }

        DispatchQueue.main.async {
            switch state {
            case .PushIncomingReceived, .IncomingReceived:
                if self.phase != .incoming { self.lastCallError = nil }
                self.phase = .incoming; self.remoteParty = remote
                if state == .IncomingReceived, !CallKitManager.isAvailable {
                    MissedCallNotifier.shared.notifyIncoming(from: remote)
                }
            case .OutgoingInit:
                self.lastCallError = nil
                self.phase = .outgoing; self.remoteParty = remote
            case .OutgoingProgress, .OutgoingRinging:
                self.phase = .outgoing; self.remoteParty = remote
            case .Connected, .StreamsRunning:
                self.phase = .active
                MissedCallNotifier.shared.clearIncoming()
            case .End, .Error:
                self.phase = .ended
                MissedCallNotifier.shared.clearIncoming()
                if let info = call.errorInfo, info.protocolCode >= 300 {
                    let phrase = (info.phrase ?? "").isEmpty ? Self.describe(info.protocolCode) : info.phrase!
                    self.lastCallError = "\(info.protocolCode) \(phrase)"
                } else if state == .Error {
                    self.lastCallError = message.isEmpty ? "Call failed" : message
                }
                appLog("SipPhone call ended: state=\(state) message=\(message) error=\(self.lastCallError ?? "-")")
                // Close the call screen shortly after, even if linphone's Released event comes late or never.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.returnToIdleIfNoCalls() }
            case .Released:
                self.returnToIdleIfNoCalls()
            default: break
            }
        }
    }
}

private extension SipTransport {
    var linphone: TransportType {
        switch self { case .udp: return .Udp; case .tcp: return .Tcp; case .tls: return .Tls }
    }
}
