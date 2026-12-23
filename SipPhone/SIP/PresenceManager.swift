import Foundation
import linphonesw
import Intents

/// An extension on the PBX, shown on the Extensions tab.
struct WatchedExtension: Codable, Identifiable, Hashable {
    var number: String
    var name: String
    var pbxStatus: String?   // status in the PBX's list: Available / Unavailable / Disabled / Unknown
    var id: String { number }
}

extension WatchedExtension {
    var isDisabled: Bool { pbxStatus == "Disabled" }

    /// Live SIP presence when we have it, otherwise the status from the PBX's list.
    func shownState(live: ExtensionPresence?) -> ExtensionPresence? {
        if let live, live != .waiting { return live }
        switch pbxStatus {
        case "Available": return .available
        case "Unavailable": return .offline
        default: return live
        }
    }

    /// The status line shown for the extension on the phone and in CarPlay.
    func statusText(live: ExtensionPresence?) -> String {
        if isDisabled { return "Disabled" }
        switch shownState(live: live) {
        case nil, .waiting?: return "Checking…"
        case .available?: return "Free"
        case .ringing?: return "Ringing"
        case .onCall?: return "On a call"
        case .onHold?: return "On hold"
        case .offline?: return "Offline"
        case .notFound?: return "Not reachable"
        case .failed(let why)?: return why
        }
    }
}

/// Live state of an extension, from the PBX's SIP presence (the same "BLF" status desk phones show).
enum ExtensionPresence: Equatable {
    case waiting      // subscribed, no NOTIFY yet
    case available    // registered and idle ("Ready")
    case ringing
    case onCall
    case onHold
    case offline      // not registered ("Unavailable")
    case notFound     // PBX answered 404: no such extension
    case failed(String)
}

/// Watches extensions by sending SIP SUBSCRIBE (Event: presence) for each one through the
/// registered account. Asterisk-based PBXs such as MikoPBX answer with PIDF NOTIFYs built
/// from their extension hints, so no API key or extra PBX setup is needed.
final class PresenceManager: ObservableObject {
    static let shared = PresenceManager()

    @Published private(set) var watched: [WatchedExtension] = PresenceManager.loadWatched()
    @Published private(set) var presence: [String: ExtensionPresence] = [:]
    @Published private(set) var isActive = false   // SIP account registered, subscriptions running
    @Published private(set) var directoryError: String?
    @Published private(set) var isLoadingDirectory = false
    @Published private(set) var directoryLoadedAt: Date?

    private weak var core: Core?
    private var delegates: [CoreDelegate] = []
    private var subscriptions: [String: Event] = [:]
    private static let expires = 600
    private static let maxWatched = 500

    private init() {}

    func attach(core: Core) {
        guard self.core == nil else { return }
        self.core = core
        // One stub per callback, so argument order in CoreDelegateStub's initializer doesn't matter.
        let registration = CoreDelegateStub(onAccountRegistrationStateChanged: { [weak self] _, _, state, _ in
            self?.registrationChanged(state)
        })
        let subscriptionState = CoreDelegateStub(onSubscriptionStateChanged: { [weak self] _, event, state in
            self?.subscriptionChanged(event, state)
        })
        let notify = CoreDelegateStub(onNotifyReceived: { [weak self] _, event, _, body in
            self?.notifyReceived(event, body?.utf8Text)
        })
        delegates = [registration, subscriptionState, notify]
        delegates.forEach { core.addDelegate(delegate: $0) }
    }

    /// The PBX's name for an extension number, or "" if it isn't in the list.
    func name(for number: String) -> String {
        watched.first { $0.number == number }?.name ?? ""
    }

    // MARK: - Extension list from the PBX

    /// Loads all extensions from MikoPBX (needs the SipPhone push module) and watches each one.
    @MainActor
    func refreshDirectory() async {
        let settings = SipManager.shared.settings
        // Only while signed in: after Unregister the saved password must not bring the list back.
        guard settings.isComplete, isActive, !isLoadingDirectory else { return }
        isLoadingDirectory = true
        defer { isLoadingDirectory = false }
        do {
            let entries = try await ExtensionDirectoryClient.shared.fetch(settings)
            guard isActive else { return }   // signed out while loading
            applyDirectory(entries)
            directoryError = nil
            directoryLoadedAt = Date()
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            directoryError = error.localizedDescription
            appLog("SipPhone: loading the extension list failed: \(error)")
        }
    }

    /// Called when the account is removed (unregister, or before registering again). linphone doesn't
    /// always report a removed account as signed out, so status subscriptions are stopped here directly;
    /// otherwise they keep retrying without credentials and every extension shows "Error 401".
    /// With `clearList`, the extension list and the remembered PBX web address are forgotten too.
    func accountRemoved(clearList: Bool) {
        DispatchQueue.main.async { [self] in
            isActive = false
            unsubscribeAll()
            guard clearList else { return }
            setWatched([])
            directoryError = nil
            directoryLoadedAt = nil
            ExtensionDirectoryClient.shared.forgetWorkingAddress()
        }
    }

    private func applyDirectory(_ entries: [DirectoryEntry]) {
        let list = entries.prefix(Self.maxWatched).map {
            WatchedExtension(number: $0.number, name: $0.name, pbxStatus: $0.status)
        }
        let numbers = Set(list.map(\.number))
        watched.map(\.number).filter { !numbers.contains($0) }.forEach(unsubscribe)
        setWatched(Array(list))
        subscribeAll()
        CallIntentHandler.updateVocabulary(names: list.map(\.name))
    }

    private func setWatched(_ list: [WatchedExtension]) {
        watched = list
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: "presence.watched")
        }
    }

    /// The extension list as last saved. Safe from any thread (also used by the Siri handler).
    static func loadWatched() -> [WatchedExtension] {
        UserDefaults.standard.data(forKey: "presence.watched")
            .flatMap { try? JSONDecoder().decode([WatchedExtension].self, from: $0) } ?? []
    }

    // MARK: - Subscriptions

    private func registrationChanged(_ state: RegistrationState) {
        DispatchQueue.main.async {
            switch state {
            case .Ok:
                let wasActive = self.isActive
                self.isActive = true
                self.subscribeAll()
                if !wasActive { Task { await self.refreshDirectory() } }
            case .Cleared, .Failed, .None:
                self.isActive = false
                self.unsubscribeAll()
            default: break
            }
        }
    }

    private func subscribeAll() {
        guard isActive else { return }
        watched.forEach { subscribe($0.number) }
    }

    private func unsubscribeAll() {
        Array(subscriptions.keys).forEach(unsubscribe)
        presence = [:]
    }

    private func subscribe(_ number: String) {
        guard let core, isActive, subscriptions[number] == nil else { return }
        let domain = SipManager.shared.settings.domain
        guard let address = try? Factory.Instance.createAddress(addr: "sip:\(number)@\(domain)") else {
            presence[number] = .failed("Invalid address"); return
        }
        do {
            let event = try core.createSubscribe(resource: address, event: "presence", expires: Self.expires)
            event.addCustomHeader(name: "Accept", value: "application/pidf+xml")
            try event.sendSubscribe(body: nil)
            subscriptions[number] = event
            presence[number] = .waiting
        } catch {
            presence[number] = .failed("Couldn't subscribe")
            appLog("SipPhone: presence subscribe to \(number) failed: \(error)")
        }
    }

    private func unsubscribe(_ number: String) {
        if let event = subscriptions.removeValue(forKey: number) { try? event.terminate() }
        presence[number] = nil
    }

    private func number(for event: Event) -> String? {
        subscriptions.first(where: { $0.value === event })?.key ?? event.resource?.username
    }

    private func subscriptionChanged(_ event: Event, _ state: SubscriptionState) {
        DispatchQueue.main.async {
            guard let number = self.number(for: event), self.subscriptions[number] != nil else { return }
            switch state {
            case .Error:
                self.subscriptions[number] = nil
                let code = event.errorInfo?.protocolCode ?? 0
                appLog("SipPhone: presence subscription for \(number) failed with \(code)")
                if code == 404 {
                    self.presence[number] = .notFound
                } else if code == 401 || code == 407 || !self.isActive {
                    // No credentials (signed out): not an extension problem, and retrying can't help.
                    self.presence[number] = nil
                } else {
                    self.presence[number] = .failed(code > 0 ? "Error \(code)" : "No answer")
                    self.retryLater(number)
                }
            case .Terminated:
                // The PBX ended the subscription (e.g. after a reload): subscribe again shortly.
                self.subscriptions[number] = nil
                self.retryLater(number)
            default: break
            }
        }
    }

    private func retryLater(_ number: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.watched.contains(where: { $0.number == number }) else { return }
            self.subscribe(number)
        }
    }

    private func notifyReceived(_ event: Event, _ body: String?) {
        DispatchQueue.main.async {
            guard let number = self.number(for: event), self.subscriptions[number] != nil else { return }
            if let body, !body.isEmpty {
                self.presence[number] = Self.parsePidf(body)
            }
        }
    }

    /// Asterisk's PIDF bodies carry `<basic>open|closed</basic>` and a `<note>` of
    /// Ready / Ringing / On the phone / On hold / Unavailable.
    static func parsePidf(_ xml: String) -> ExtensionPresence {
        func firstMatch(_ pattern: String) -> String? {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
                  let m = re.firstMatch(in: xml, range: NSMakeRange(0, (xml as NSString).length)),
                  m.range(at: 1).location != NSNotFound else { return nil }
            // NSString APIs here: linphonesw defines its own `Range` type that shadows Swift's.
            return (xml as NSString).substring(with: m.range(at: 1))
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let note = firstMatch(#"<(?:\w+:)?note[^>]*>(.*?)</(?:\w+:)?note>"#) ?? ""
        let basic = firstMatch(#"<(?:\w+:)?basic[^>]*>(.*?)</(?:\w+:)?basic>"#) ?? ""

        if note.contains("ring") { return .ringing }
        if note.contains("hold") { return .onHold }
        if note.contains("phone") || note.contains("busy") || xml.lowercased().contains("on-the-phone") { return .onCall }
        if note.contains("unavailable") || note.contains("offline") || basic == "closed" { return .offline }
        if note.contains("ready") || basic == "open" { return .available }
        return .waiting
    }
}
