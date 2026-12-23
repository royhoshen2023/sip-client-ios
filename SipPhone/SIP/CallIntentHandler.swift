import Foundation
import Intents

/// Siri calling ("Hey Siri, call 203 with SipPhone", "call Reception with SipPhone"), redial from the
/// Phone app's Recents, and the same in CarPlay. All of them arrive as an INStartCallIntent: Siri asks
/// this handler to resolve the spoken contact to an extension, then the app is handed a user activity
/// carrying the intent and places the call through the normal CallKit path (SipManager.dial).
///
/// Siri calls the handler on its own queue, often while iOS is still launching the app for it, and gives
/// up if the answer is slow. So the handler answers at once from saved data only (the account and the
/// extension list in UserDefaults), never waiting for the main thread or the SIP engine.
final class CallIntentHandler: NSObject, INStartCallIntentHandling {
    static let shared = CallIntentHandler()

    // MARK: - Resolve

    func resolveContacts(for intent: INStartCallIntent,
                         with completion: @escaping ([INStartCallContactResolutionResult]) -> Void) {
        let people = intent.contacts ?? []
        if people.isEmpty {
            // "Call back" / "redial" name a call record instead of a contact.
            appLog("SipPhone: Siri call without a contact (call record: \(intent.callRecordToCallBack != nil))")
            completion([intent.callRecordToCallBack == nil ? .needsValue() : .notRequired()])
            return
        }
        guard people.count == 1 else {
            appLog("SipPhone: Siri asked for a call with \(people.count) people, unsupported")
            completion(people.map { _ in .unsupported(forReason: .multipleContactsUnsupported) })
            return
        }
        completion([Self.resolve(people[0])])
    }

    func resolveCallCapability(for intent: INStartCallIntent,
                               with completion: @escaping (INStartCallCallCapabilityResolutionResult) -> Void) {
        if intent.callCapability == .videoCall {
            completion(.unsupported(forReason: .videoCallUnsupported))
        } else {
            completion(.success(with: .audioCall))
        }
    }

    // MARK: - Handle

    /// The call itself is placed by the app, which receives the intent as a user activity
    /// (see `dial(from:)`), so it goes through CallKit like any other call.
    func handle(intent: INStartCallIntent, completion: @escaping (INStartCallIntentResponse) -> Void) {
        guard AccountSettings.savedAccountIsComplete else {
            appLog("SipPhone: Siri call refused: no SIP account set up")
            completion(INStartCallIntentResponse(code: .failureAppConfigurationRequired, userActivity: nil))
            return
        }
        guard let target = Self.target(of: intent) else {
            appLog("SipPhone: Siri call refused: no number to call")
            completion(INStartCallIntentResponse(code: .failureContactNotSupportedByApp, userActivity: nil))
            return
        }
        appLog("SipPhone: Siri call to \(target) accepted, handing it to the app")
        let activity = NSUserActivity(activityType: NSStringFromClass(INStartCallIntent.self))
        completion(INStartCallIntentResponse(code: .continueInApp, userActivity: activity))
    }

    // MARK: - Placing the call

    /// Places the call an INStartCallIntent user activity asks for (from Siri, the Phone app's Recents
    /// or CarPlay). Returns false if the activity carries no number. Called on the main thread.
    @discardableResult
    static func dial(from activity: NSUserActivity) -> Bool {
        guard let intent = activity.interaction?.intent as? INStartCallIntent else {
            appLog("SipPhone: call request from Siri or Recents without an intent, ignoring it")
            return false
        }
        guard let target = target(of: intent) else {
            let who = (intent.contacts?.first ?? intent.callRecordToCallBack?.participants?.first)?.displayName ?? "nobody"
            appLog("SipPhone: Siri or Recents asked to call \"\(who)\", which isn't a number or an extension")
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

    /// The number (or SIP address) an intent asks to call: its contact, or the call it wants to call back.
    private static func target(of intent: INStartCallIntent) -> String? {
        guard let person = intent.contacts?.first ?? intent.callRecordToCallBack?.participants?.first else { return nil }
        if let number = dialable(person.personHandle?.value) ?? dialable(person.displayName) { return number }
        let matches = match(person)
        return matches.count == 1 ? matches[0].number : nil
    }

    private static func resolve(_ person: INPerson) -> INStartCallContactResolutionResult {
        let directory = PresenceManager.loadWatched()
        // A number or SIP address (a spoken number, a contact's phone number, or what the Phone app's
        // Recents passes back): call it as is.
        if let number = dialable(person.personHandle?.value) ?? dialable(person.displayName) {
            let name = directory.first { $0.number == number }?.name ?? ""
            appLog("SipPhone: Siri contact \"\(person.displayName)\" is \(number)")
            return .success(with: Self.person(number: number, name: name))
        }
        let matches = match(person, in: directory)
        appLog("SipPhone: Siri contact \"\(person.displayName)\" matches \(matches.map(\.number))")
        switch matches.count {
        case 1: return .success(with: Self.person(number: matches[0].number, name: matches[0].name))
        case 2...10: return .disambiguation(with: matches.map { Self.person(number: $0.number, name: $0.name) })
        default: return .unsupported(forReason: .noContactFound)
        }
    }

    /// Extensions whose name fits what was said: exact matches first, then partial ones.
    private static func match(_ person: INPerson,
                              in directory: [WatchedExtension] = PresenceManager.loadWatched()) -> [WatchedExtension] {
        let list = directory.filter { !$0.isDisabled }
        var spoken = person.displayName.trimmingCharacters(in: .whitespaces)
        if spoken.isEmpty, let components = person.nameComponents {
            spoken = PersonNameComponentsFormatter().string(from: components)
        }
        guard !spoken.isEmpty else { return [] }
        let exact = list.filter { $0.name.compare(spoken, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        if !exact.isEmpty { return exact }
        return list.filter { $0.name.range(of: spoken, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// A value that can be dialled as is: a SIP address, or a number once spaces, dashes, dots and
    /// brackets are removed ("050-123 4567" → "0501234567"). Nil for names and anything else.
    private static func dialable(_ value: String?) -> String? {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.hasPrefix("sip:") || raw.hasPrefix("sips:") { return raw }
        let separators: Set<Character> = [" ", "-", ".", "(", ")", "\u{00A0}"]
        let number = raw.filter { !separators.contains($0) }
        let allowed = Set("0123456789+*#")
        guard !number.isEmpty, number.contains(where: \.isNumber), number.allSatisfy({ allowed.contains($0) }) else { return nil }
        return number
    }

    /// How a call target goes back to Siri: numbers as phone numbers (what Siri expects from a calling
    /// app), SIP addresses as they are.
    private static func person(number: String, name: String) -> INPerson {
        let type: INPersonHandleType = number.hasPrefix("sip") ? .unknown : .phoneNumber
        return INPerson(personHandle: INPersonHandle(value: number, type: type), nameComponents: nil,
                        displayName: name.isEmpty ? number : name, image: nil, contactIdentifier: nil,
                        customIdentifier: number)
    }
}
