import Foundation
import Intents

/// Siri calling ("Hey Siri, call 203 with SipPhone", "call Reception with SipPhone"), redial from the
/// Phone app's Recents, and the same in CarPlay. All of them arrive as an INStartCallIntent: Siri asks
/// this handler to resolve the spoken contact to an extension, then the app is handed a user activity
/// carrying the intent and places the call through the normal CallKit path (SipManager.dial).
final class CallIntentHandler: NSObject, INStartCallIntentHandling {
    static let shared = CallIntentHandler()

    // MARK: - Resolve

    func resolveContacts(for intent: INStartCallIntent,
                         with completion: @escaping ([INStartCallContactResolutionResult]) -> Void) {
        let people = intent.contacts ?? []
        // The extension list is main-thread state.
        DispatchQueue.main.async {
            guard !people.isEmpty else { completion([.needsValue()]); return }
            completion(people.map(Self.resolve))
        }
    }

    func resolveCallCapability(for intent: INStartCallIntent,
                               with completion: @escaping (INStartCallCallCapabilityResolutionResult) -> Void) {
        if intent.callCapability == .videoCall {
            completion(.unsupported(forReason: .videoCallUnsupported))
        } else {
            completion(.success(with: .audioCall))
        }
    }

    // MARK: - Confirm and handle

    func confirm(intent: INStartCallIntent, completion: @escaping (INStartCallIntentResponse) -> Void) {
        DispatchQueue.main.async {
            let ready = SipManager.shared.settings.isComplete
            completion(INStartCallIntentResponse(code: ready ? .ready : .failureAppConfigurationRequired, userActivity: nil))
        }
    }

    /// The call itself is placed by the app, which receives the intent as a user activity
    /// (see `dial(from:)`), so it goes through CallKit like any other call.
    func handle(intent: INStartCallIntent, completion: @escaping (INStartCallIntentResponse) -> Void) {
        completion(INStartCallIntentResponse(code: .continueInApp, userActivity: nil))
    }

    // MARK: - Placing the call

    /// Places the call an INStartCallIntent user activity asks for (from Siri, the Phone app's Recents
    /// or CarPlay). Returns false if the activity carries no number. Called on the main thread.
    @discardableResult
    static func dial(from activity: NSUserActivity) -> Bool {
        guard let intent = activity.interaction?.intent as? INStartCallIntent,
              let person = intent.contacts?.first else {
            appLog("SipPhone: call request from Siri or Recents without a contact, ignoring it")
            return false
        }
        var target = (person.personHandle?.value ?? "").filter { !$0.isWhitespace }   // "050 123 4567"
        if target.isEmpty {
            let matches = match(person)
            if matches.count == 1 { target = matches[0].number }
        }
        guard !target.isEmpty else {
            appLog("SipPhone: Siri or Recents asked to call \"\(person.displayName)\", which isn't an extension")
            return false
        }
        // iOS can hand the same request to more than one place (the app, the phone's window and
        // the CarPlay scene); call once.
        if let last = lastRequest, last.target == target, Date().timeIntervalSince(last.at) < 5 { return true }
        lastRequest = (target, Date())
        appLog("SipPhone: Siri or Recents asked to call \(target)")
        DispatchQueue.main.async { SipManager.shared.dial(target) }
        return true
    }

    private static var lastRequest: (target: String, at: Date)?

    /// Tells Siri about a call the user placed, so it can suggest that extension later.
    static func donate(number: String, name: String) {
        let intent = INStartCallIntent(callRecordFilter: nil, callRecordToCallBack: nil, audioRoute: .unknown,
                                       destinationType: .normal, contacts: [person(number: number, name: name)],
                                       callCapability: .audioCall)
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .outgoing
        interaction.donate { error in
            if let error { appLog("SipPhone: Siri donation failed: \(error.localizedDescription)") }
        }
    }

    /// Asks once for Siri access, so "call 203 with SipPhone" works without a prompt in the car.
    static func requestSiriAccessIfNeeded() {
        guard INPreferences.siriAuthorizationStatus() == .notDetermined else { return }
        INPreferences.requestSiriAuthorization { status in
            appLog("SipPhone: Siri access \(status == .authorized ? "allowed" : "not allowed")")
        }
    }

    /// Extension names Siri should recognise when spoken ("call Reception with SipPhone").
    static func updateVocabulary(names: [String]) {
        let unique = NSOrderedSet(array: names.filter { !$0.isEmpty })
        INVocabulary.shared().setVocabularyStrings(unique, of: .contactName)
    }

    // MARK: - Matching a spoken contact to an extension

    private static func resolve(_ person: INPerson) -> INStartCallContactResolutionResult {
        let handle = person.personHandle?.value?.trimmingCharacters(in: .whitespaces) ?? ""
        // A number or SIP address (also what the Phone app's Recents passes back): call it as is.
        if !handle.isEmpty, isDialable(handle) {
            let number = handle.filter { !$0.isWhitespace }
            return .success(with: Self.person(number: number, name: PresenceManager.shared.name(for: number)))
        }
        let matches = match(person)
        switch matches.count {
        case 1: return .success(with: Self.person(number: matches[0].number, name: matches[0].name))
        case 2...10: return .disambiguation(with: matches.map { Self.person(number: $0.number, name: $0.name) })
        default: return .unsupported(forReason: .noContactFound)
        }
    }

    /// Extensions whose number or name fits what was said: exact matches first, then partial ones.
    private static func match(_ person: INPerson) -> [WatchedExtension] {
        let list = PresenceManager.shared.watched.filter { !$0.isDisabled }
        var spoken = person.displayName.trimmingCharacters(in: .whitespaces)
        if spoken.isEmpty, let components = person.nameComponents {
            spoken = PersonNameComponentsFormatter().string(from: components)
        }
        if spoken.isEmpty { spoken = person.personHandle?.value ?? "" }
        guard !spoken.isEmpty else { return [] }

        let digits = spoken.filter(\.isNumber)
        if !digits.isEmpty, digits.count == spoken.filter({ !$0.isWhitespace }).count {
            return list.filter { $0.number == digits }.isEmpty
                ? [WatchedExtension(number: digits, name: "", pbxStatus: nil)]
                : list.filter { $0.number == digits }
        }
        let exact = list.filter { $0.name.compare(spoken, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        if !exact.isEmpty { return exact }
        return list.filter { $0.name.range(of: spoken, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    private static func isDialable(_ value: String) -> Bool {
        if value.hasPrefix("sip:") || value.hasPrefix("sips:") || value.contains("@") { return true }
        let allowed = CharacterSet(charactersIn: "0123456789+*# ")
        return value.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private static func person(number: String, name: String) -> INPerson {
        INPerson(personHandle: INPersonHandle(value: number, type: .unknown), nameComponents: nil,
                 displayName: name.isEmpty ? number : name, image: nil, contactIdentifier: nil,
                 customIdentifier: number)
    }
}
