import Foundation
import CallKit
import UIKit
import AVFAudio
import linphonesw

/// Bridges SIP calls to CallKit, so incoming calls ring with the native iOS call screen
/// (lock screen, Home Screen banner, Dynamic Island, CarPlay, Bluetooth headsets) and
/// can be answered without opening the app.
final class CallKitManager: NSObject, CXProviderDelegate {
    /// The Simulator can't show the system call UI, and CallKit there ends calls right away.
    /// In the Simulator calls are handled entirely inside the app instead.
    static let isAvailable: Bool = {
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }()

    private let provider: CXProvider
    private let controller = CXCallController()
    private unowned let sip: SipManager

    /// The single call we track (maximumCallGroups = 1).
    private var callUUID: UUID?
    private var sipCallId: String?
    private var pendingAnswer: CXAnswerCallAction?   // user answered before the INVITE arrived (push case)

    // Push flow: a VoIP push is reported to CallKit at once; the SIP INVITE follows a moment later
    // and is matched to that CallKit call instead of being reported again.
    private var awaitingInvite = false
    private var declineNextInviteUntil: Date?        // user declined on the push screen before the INVITE
    private var pushTimeout: DispatchWorkItem?
    private var pushCallId: String?                  // the PBX's id for the pushed call, to match a "cancel" push
    private var pushCaller: (number: String, name: String)?   // for the call log if the INVITE never comes
    private static let inviteWait: TimeInterval = 25

    init(sip: SipManager) {
        self.sip = sip
        let config = CXProviderConfiguration()
        config.supportsVideo = false
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic, .phoneNumber]
        config.includesCallsInRecents = true
        config.iconTemplateImageData = UIImage(named: "CallKitIcon")?.pngData()   // shown on the iOS call screen
        // config.ringtoneSound = "ringtone.caf"
        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: .main)
    }

    // MARK: - SIP → CallKit

    func callStateChanged(call: Call, state: Call.State, remote: String) {
        guard Self.isAvailable else { return }
        DispatchQueue.main.async { [self] in
            switch state {
            case .PushIncomingReceived, .IncomingReceived:
                reportIncoming(call: call, remote: remote)
                // The user tapped Accept on the push screen before this INVITE arrived: answer it now,
                // but only if it is the call matched to that screen.
                if state == .IncomingReceived, let answer = pendingAnswer,
                   let tracked = sipCallId, !tracked.isEmpty, call.callLog?.callId == tracked {
                    pendingAnswer = nil
                    appLog("SipPhone: INVITE arrived after Accept, answering it now")
                    if accept(call) { answer.fulfill() } else { answer.fail() }
                }
            case .OutgoingProgress:
                if callUUID != nil, (sipCallId ?? "").isEmpty { sipCallId = call.callLog?.callId }
            case .OutgoingRinging:
                if let id = callUUID { provider.reportOutgoingCall(with: id, startedConnectingAt: Date()) }
            case .Connected:
                if call.dir == .Outgoing, let id = callUUID {
                    provider.reportOutgoingCall(with: id, connectedAt: Date())
                }
            case .End, .Error, .Released:
                // Ignore other calls (for example a second caller we turned away as busy).
                guard let id = callUUID, isTracked(call) else { return }
                appLog("SipPhone: SIP call ended (\(state)), closing the call screen")
                let reason: CXCallEndedReason
                switch call.callLog?.status {
                case .Missed?: reason = .unanswered
                case .Declined?: reason = .declinedElsewhere
                case .AcceptedElsewhere?: reason = .answeredElsewhere
                default: reason = state == .Error ? .failed : .remoteEnded
                }
                provider.reportCall(with: id, endedAt: Date(), reason: reason)
                reset()
            default: break
            }
        }
    }

    /// Whether this SIP call is the one shown in CallKit.
    private func isTracked(_ call: Call) -> Bool {
        guard let tracked = sipCallId, !tracked.isEmpty else { return true }
        return call.callLog?.callId == tracked
    }

    /// The SIP call behind the CallKit call, if it still exists.
    private var trackedCall: Call? {
        let calls = sip.core.calls
        if let tracked = sipCallId, !tracked.isEmpty,
           let match = calls.first(where: { $0.callLog?.callId == tracked }) { return match }
        return calls.count == 1 ? calls.first : sip.currentCall
    }

    /// The value CallKit keeps for a call and hands back when it's redialled from the Phone app's
    /// Recents or by Siri: the extension number, not the caller's display name.
    private static func handleValue(for call: Call, fallback: String) -> String {
        if let number = call.remoteAddress?.username, !number.isEmpty { return number }
        return fallback
    }

    private func reportIncoming(call: Call, remote: String) {
        let callId = call.callLog?.callId ?? ""
        if callUUID != nil, sipCallId == callId { return } // already reported

        if callUUID != nil, !awaitingInvite {
            // Already on a call (one call at a time): turn the new caller away without touching the current one.
            appLog("SipPhone: second incoming call while busy, declining it")
            try? call.decline(reason: .Busy)
            return
        }

        if let until = declineNextInviteUntil, until > Date() {
            // The user already declined this call on the push screen.
            appLog("SipPhone: INVITE for a call declined on the push screen, rejecting it (603)")
            declineNextInviteUntil = nil
            try? call.decline(reason: .Declined)
            return
        }

        if awaitingInvite, let id = callUUID {
            // The INVITE for the call we showed from a push: attach it to that CallKit call.
            appLog("SipPhone: INVITE matched to pushed call")
            awaitingInvite = false
            pushTimeout?.cancel()
            sipCallId = callId
            let update = CXCallUpdate()
            update.remoteHandle = CXHandle(type: .generic, value: Self.handleValue(for: call, fallback: remote))
            update.localizedCallerName = remote
            provider.reportCall(with: id, updated: update)
            return
        }

        let id = UUID()
        callUUID = id
        sipCallId = callId

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: Self.handleValue(for: call, fallback: remote))
        update.localizedCallerName = remote
        update.hasVideo = false
        update.supportsDTMF = true
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false

        // iOS requires this to be called for every VoIP push, or it stops delivering them.
        appLog("SipPhone: reporting incoming call from \(remote) to CallKit")
        provider.reportNewIncomingCall(with: id, update: update) { [weak self] error in
            guard let self, let error else { return }
            let code = (error as? CXErrorCodeIncomingCallError)?.code
            let why: String
            switch code {
            case .filteredByDoNotDisturb?: why = "Do Not Disturb / Focus is on"
            case .filteredByBlockList?: why = "caller is blocked"
            case .callUUIDAlreadyExists?: why = "duplicate call"
            case .unentitled?: why = "app isn't allowed to report calls (check VoIP background mode)"
            default: why = error.localizedDescription
            }
            appLog("SipPhone: CallKit refused the incoming call: \(why) [\(error)]")
            self.callUUID = nil   // no system call screen for this call
            if code == .filteredByBlockList {
                try? call.decline(reason: .Declined)
                self.reset()
            } else {
                // Keep the call alive and let the in-app screen ring instead.
                self.sip.reportProblem("CallKit: \(why) – answer in the app")
                DispatchQueue.main.async { MissedCallNotifier.shared.notifyIncoming(from: remote) }
            }
        }
    }

    private func reset() {
        callUUID = nil; sipCallId = nil; pendingAnswer = nil; pushCallId = nil; pushCaller = nil
        awaitingInvite = false
        pushTimeout?.cancel(); pushTimeout = nil
    }

    // MARK: - VoIP push → CallKit

    /// Must be called from PushKit's incoming-push callback: iOS requires every VoIP push
    /// to be reported as a call immediately, or it stops delivering pushes to the app.
    func reportPushedCall(caller: String, callerName: String, pushCallId: String?, completion: @escaping () -> Void) {
        let id = UUID()
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: caller)
        update.localizedCallerName = callerName
        update.hasVideo = false
        update.supportsDTMF = true
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false

        if let current = callUUID, let pushCallId, !pushCallId.isEmpty, pushCallId == self.pushCallId {
            // The same call pushed again (the PBX knows more than one token for this phone).
            // Report it under the UUID already on screen: CallKit answers "already exists",
            // which satisfies iOS without a second call screen.
            appLog("SipPhone: duplicate push for the call already on screen, ignoring it")
            provider.reportNewIncomingCall(with: current, update: update) { _ in completion() }
            return
        }

        guard callUUID == nil else {
            // Already on a call: report the push and end it straight away, as iOS requires.
            provider.reportNewIncomingCall(with: id, update: update) { [weak self] _ in
                self?.provider.reportCall(with: id, endedAt: nil, reason: .unanswered)
                completion()
            }
            return
        }

        appLog("SipPhone: VoIP push for a call from \(caller), waiting for the INVITE (SIP calls: \(sipCallsSummary))")
        callUUID = id
        sipCallId = nil
        self.pushCallId = pushCallId
        pushCaller = (caller, callerName)
        awaitingInvite = true
        provider.reportNewIncomingCall(with: id, update: update) { [weak self] error in
            if let error {
                appLog("SipPhone: CallKit refused the pushed call: \(error)")
                self?.reset()
            }
            completion()
        }

        // If no INVITE arrives (caller hung up while the phone was waking), stop ringing.
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.awaitingInvite, self.callUUID == id else { return }
            appLog("SipPhone: no INVITE after push, ending the call screen")
            if let c = self.pushCaller { CallHistory.shared.addMissedPush(number: c.number, name: c.name) }
            self.provider.reportCall(with: id, endedAt: Date(), reason: .unanswered)
            self.reset()
        }
        pushTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.inviteWait, execute: timeout)
    }

    /// The PBX sends a "cancel" push when the caller hangs up before the phone could take the call.
    /// iOS still requires a CallKit report for every VoIP push, so the call is reported and ended at once.
    /// A push that isn't from this phone's PBX (it didn't decrypt). iOS requires every VoIP push to
    /// be reported as a call, so report one and end it at once: no ring, no call history entry.
    func reportRejectedPush(completion: @escaping () -> Void) {
        if let id = callUUID {
            // A call is on screen: reporting its UUID again satisfies the rule and leaves it alone.
            provider.reportNewIncomingCall(with: id, update: CXCallUpdate()) { _ in completion() }
            return
        }
        let id = UUID()
        provider.reportNewIncomingCall(with: id, update: CXCallUpdate()) { [weak self] _ in
            self?.provider.reportCall(with: id, endedAt: Date(), reason: .failed)
            completion()
        }
    }

    func reportCancelledPush(pushCallId: String?, completion: @escaping () -> Void) {
        if awaitingInvite, let id = callUUID, pushCallId == nil || pushCallId == self.pushCallId {
            appLog("SipPhone: caller hung up before the INVITE arrived, ending the call screen")
            if let c = pushCaller { CallHistory.shared.addMissedPush(number: c.number, name: c.name) }
            // Same UUID: CallKit answers "already exists", which satisfies the rule without a second ring.
            provider.reportNewIncomingCall(with: id, update: CXCallUpdate()) { [weak self] _ in
                self?.provider.reportCall(with: id, endedAt: Date(), reason: .remoteEnded)
                self?.reset()
                completion()
            }
            return
        }
        if let id = callUUID, let pushCallId, pushCallId == self.pushCallId {
            // The INVITE already arrived: the PBX's SIP CANCEL ends this call, so leave it alone.
            provider.reportNewIncomingCall(with: id, update: CXCallUpdate()) { _ in completion() }
            return
        }
        let id = UUID()
        let update = CXCallUpdate()
        update.localizedCallerName = "Missed call"
        provider.reportNewIncomingCall(with: id, update: update) { [weak self] _ in
            self?.provider.reportCall(with: id, endedAt: Date(), reason: .remoteEnded)
            completion()
        }
    }

    /// Answers the SIP call (linphone sends 200 OK). Returns false if linphone refused.
    @discardableResult
    private func accept(_ call: Call) -> Bool {
        sip.core.configureAudioSession()
        do {
            try call.accept()
            appLog("SipPhone: answered SIP call \(call.callLog?.callId ?? "-") (200 OK queued)")
            return true
        } catch {
            appLog("SipPhone: accepting the call failed: \(error)")
            return false
        }
    }

    /// One line describing every SIP call linphone holds, for the log.
    private var sipCallsSummary: String {
        let calls = sip.core.calls
        guard !calls.isEmpty else { return "none" }
        return calls.map { "\($0.state) \($0.callLog?.callId ?? "-")" }.joined(separator: "; ")
    }

    // MARK: - App UI → CallKit (all actions go through the system so it stays in sync)

    func requestStartCall(handle: String) {
        guard Self.isAvailable else { _ = sip.performOutgoingCall(to: handle); return }
        let id = UUID()
        let action = CXStartCallAction(call: id, handle: CXHandle(type: .generic, value: handle))
        appLog("SipPhone: requesting CallKit outgoing call to \(handle)")
        controller.request(CXTransaction(action: action)) { error in
            if let error { appLog("SipPhone: CallKit refused the outgoing call: \(error)") }
        }
    }

    func requestAnswer() {
        guard Self.isAvailable, let id = callUUID else {
            // Call isn't in CallKit (it refused it): answer directly.
            if let call = sip.currentCall { accept(call) }
            return
        }
        controller.request(CXTransaction(action: CXAnswerCallAction(call: id))) { _ in }
    }

    func requestEnd() {
        appLog("SipPhone: hang-up tapped in the app")
        guard Self.isAvailable, let id = callUUID else {
            try? sip.core.terminateAllCalls(); return
        }
        controller.request(CXTransaction(action: CXEndCallAction(call: id))) { [weak self] error in
            guard let error else { return }
            // CallKit didn't know the call: hang up the SIP side directly.
            appLog("SipPhone: CallKit refused the hang-up (\(error)), ending the SIP call directly")
            DispatchQueue.main.async {
                try? self?.sip.core.terminateAllCalls()
                self?.provider.reportCall(with: id, endedAt: Date(), reason: .remoteEnded)
                self?.reset()
            }
        }
    }

    func requestMute(_ muted: Bool) {
        guard Self.isAvailable, let id = callUUID else { sip.applyMute(muted); return }
        controller.request(CXTransaction(action: CXSetMutedCallAction(call: id, muted: muted))) { _ in }
    }

    // MARK: - CXProviderDelegate

    func providerDidReset(_ provider: CXProvider) {
        appLog("SipPhone: CallKit provider reset - ending all calls")
        try? sip.core.terminateAllCalls()
        reset()
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        guard let call = sip.performOutgoingCall(to: action.handle.value) else { action.fail(); return }
        callUUID = action.callUUID
        sipCallId = call.callLog?.callId
        sip.core.configureAudioSession()
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: nil)
        action.fulfill()
        // For calls through the PBX, show the extension's name rather than the SIP address on the call
        // screen and in the Phone app's Recents, and keep the plain number there so a redial from
        // Recents or Siri dials it again. (Direct calls to an IP phone keep their full address.)
        let pbxHost = sip.settings.domain.split(separator: ":").first.map(String.init) ?? ""
        if let number = call.remoteAddress?.username, !number.isEmpty,
           call.remoteAddress?.domain == pbxHost {
            let update = CXCallUpdate()
            update.remoteHandle = CXHandle(type: .generic, value: number)
            let name = PresenceManager.shared.name(for: number)
            update.localizedCallerName = name.isEmpty ? number : name
            provider.reportCall(with: action.callUUID, updated: update)
        }
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        guard action.callUUID == callUUID else {
            appLog("SipPhone: answer for a call screen we no longer track, ignoring it")
            action.fail()
            return
        }
        appLog("SipPhone: CallKit answer (tracking \(sipCallId ?? "no INVITE yet"); SIP calls: \(sipCallsSummary))")
        // With push, the user can tap "Accept" before the SIP INVITE has arrived: answer when it comes.
        if awaitingInvite {
            appLog("SipPhone: Accept before the INVITE, answering when it arrives")
            pendingAnswer = action
            return
        }
        // Answer the SIP call matched to this call screen, not just the first call linphone lists:
        // answering the wrong one left the real call ringing on the PBX until hang-up declined it.
        guard let call = trackedCall, call.state == .IncomingReceived || call.state == .IncomingEarlyMedia else {
            appLog("SipPhone: no ringing SIP call to answer, ending the call screen")
            action.fail()
            if let id = callUUID { provider.reportCall(with: id, endedAt: Date(), reason: .failed) }
            reset()
            return
        }
        if accept(call) { action.fulfill() } else { action.fail() }
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        // Only the tracked call may hang up the SIP call. iOS also ends other call screens,
        // for example an extra screen from a duplicate push when the real call is answered.
        guard action.callUUID == callUUID else {
            appLog("SipPhone: CallKit ended an untracked call screen, leaving the SIP call alone")
            action.fulfill()
            return
        }
        appLog("SipPhone: CallKit asked to end the call (hang-up button, lock screen or headset)")
        if awaitingInvite {
            // Declined on the push screen before the INVITE arrived: reject it when it comes.
            declineNextInviteUntil = Date().addingTimeInterval(Self.inviteWait)
            pendingAnswer?.fail()
            reset()
            action.fulfill()
            return
        }
        endSipCall()
        action.fulfill()
        reset()
    }

    /// Hangs up the SIP call so the other side ends too (BYE, CANCEL or a decline, as the state needs).
    /// If the call is somehow still there a moment later, every call is terminated.
    private func endSipCall() {
        guard let call = trackedCall else {
            try? sip.core.terminateAllCalls()
            return
        }
        switch call.state {
        case .End, .Released, .Error:
            return
        case .IncomingReceived, .PushIncomingReceived, .IncomingEarlyMedia:
            do { try call.decline(reason: .Declined) } catch { try? call.terminate() }
        default:
            do { try call.terminate() } catch {
                appLog("SipPhone: terminating the call failed (\(error)), ending all calls")
                try? sip.core.terminateAllCalls()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard ![.End, .Released, .Error].contains(call.state) else { return }
            appLog("SipPhone: call still up 3 s after hang-up, terminating it again")
            try? call.terminate()
        }
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        sip.applyMute(action.isMuted)
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXPlayDTMFCallAction) {
        action.digits.forEach { sip.sendDTMF($0) }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        sip.core.activateAudioSession(activated: true)
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        sip.core.activateAudioSession(activated: false)
    }
}
