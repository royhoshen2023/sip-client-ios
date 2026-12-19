import Foundation
import CallKit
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
    private static let inviteWait: TimeInterval = 25

    init(sip: SipManager) {
        self.sip = sip
        let config = CXProviderConfiguration()
        config.supportsVideo = false
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic, .phoneNumber]
        config.includesCallsInRecents = true
        // config.iconTemplateImageData = UIImage(named: "CallKitIcon")?.pngData()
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
                if state == .IncomingReceived, let answer = pendingAnswer {
                    accept(call); answer.fulfill(); pendingAnswer = nil
                }
            case .OutgoingRinging:
                if let id = callUUID { provider.reportOutgoingCall(with: id, startedConnectingAt: Date()) }
            case .Connected:
                if call.dir == .Outgoing, let id = callUUID {
                    provider.reportOutgoingCall(with: id, connectedAt: Date())
                }
            case .End, .Error, .Released:
                guard let id = callUUID else { return }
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

    private func reportIncoming(call: Call, remote: String) {
        let callId = call.callLog?.callId ?? ""
        if callUUID != nil, sipCallId == callId { return } // already reported

        if let until = declineNextInviteUntil, until > Date() {
            // The user already declined this call on the push screen.
            declineNextInviteUntil = nil
            try? call.decline(reason: .Declined)
            return
        }

        if awaitingInvite, let id = callUUID {
            // The INVITE for the call we showed from a push: attach it to that CallKit call.
            NSLog("SipPhone: INVITE matched to pushed call")
            awaitingInvite = false
            pushTimeout?.cancel()
            sipCallId = callId
            let update = CXCallUpdate()
            update.remoteHandle = CXHandle(type: .generic, value: remote)
            update.localizedCallerName = remote
            provider.reportCall(with: id, updated: update)
            return
        }

        let id = UUID()
        callUUID = id
        sipCallId = callId

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: remote)
        update.localizedCallerName = remote
        update.hasVideo = false
        update.supportsDTMF = true
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false

        // iOS requires this to be called for every VoIP push, or it stops delivering them.
        NSLog("SipPhone: reporting incoming call from \(remote) to CallKit")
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
            NSLog("SipPhone: CallKit refused the incoming call: \(why) [\(error)]")
            self.callUUID = nil   // no system call screen for this call
            if code == .filteredByBlockList {
                try? call.decline(reason: .Declined)
                self.reset()
            } else {
                // Keep the call alive and let the in-app screen ring instead.
                self.sip.reportProblem("CallKit: \(why) – answer in the app")
            }
        }
    }

    private func reset() {
        callUUID = nil; sipCallId = nil; pendingAnswer = nil
        awaitingInvite = false
        pushTimeout?.cancel(); pushTimeout = nil
    }

    // MARK: - VoIP push → CallKit

    /// Must be called from PushKit's incoming-push callback: iOS requires every VoIP push
    /// to be reported as a call immediately, or it stops delivering pushes to the app.
    func reportPushedCall(caller: String, callerName: String, completion: @escaping () -> Void) {
        let id = UUID()
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: caller)
        update.localizedCallerName = callerName
        update.hasVideo = false
        update.supportsDTMF = true
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false

        guard callUUID == nil else {
            // Already on a call: report the push and end it straight away, as iOS requires.
            provider.reportNewIncomingCall(with: id, update: update) { [weak self] _ in
                self?.provider.reportCall(with: id, endedAt: nil, reason: .unanswered)
                completion()
            }
            return
        }

        NSLog("SipPhone: VoIP push for a call from \(caller), waiting for the INVITE")
        callUUID = id
        sipCallId = nil
        awaitingInvite = true
        provider.reportNewIncomingCall(with: id, update: update) { [weak self] error in
            if let error {
                NSLog("SipPhone: CallKit refused the pushed call: \(error)")
                self?.reset()
            }
            completion()
        }

        // If no INVITE arrives (caller hung up while the phone was waking), stop ringing.
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.awaitingInvite, self.callUUID == id else { return }
            NSLog("SipPhone: no INVITE after push, ending the call screen")
            self.provider.reportCall(with: id, endedAt: Date(), reason: .unanswered)
            self.reset()
        }
        pushTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.inviteWait, execute: timeout)
    }

    private func accept(_ call: Call) {
        sip.core.configureAudioSession()
        try? call.accept()
    }

    // MARK: - App UI → CallKit (all actions go through the system so it stays in sync)

    func requestStartCall(handle: String) {
        guard Self.isAvailable else { _ = sip.performOutgoingCall(to: handle); return }
        let id = UUID()
        let action = CXStartCallAction(call: id, handle: CXHandle(type: .generic, value: handle))
        NSLog("SipPhone: requesting CallKit outgoing call to \(handle)")
        controller.request(CXTransaction(action: action)) { error in
            if let error { NSLog("SipPhone: CallKit refused the outgoing call: \(error)") }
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
        NSLog("SipPhone: hang-up tapped in the app")
        guard Self.isAvailable, let id = callUUID else {
            try? sip.core.terminateAllCalls(); return
        }
        controller.request(CXTransaction(action: CXEndCallAction(call: id))) { _ in }
    }

    func requestMute(_ muted: Bool) {
        guard Self.isAvailable, let id = callUUID else { sip.applyMute(muted); return }
        controller.request(CXTransaction(action: CXSetMutedCallAction(call: id, muted: muted))) { _ in }
    }

    // MARK: - CXProviderDelegate

    func providerDidReset(_ provider: CXProvider) {
        NSLog("SipPhone: CallKit provider reset - ending all calls")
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
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        // With push, the user can tap "Accept" before the SIP INVITE has arrived.
        if let call = sip.currentCall, call.state == .IncomingReceived || call.state == .IncomingEarlyMedia {
            accept(call)
            action.fulfill()
        } else {
            pendingAnswer = action
        }
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        NSLog("SipPhone: CallKit asked to end the call (hang-up button, lock screen or headset)")
        if awaitingInvite {
            // Declined on the push screen before the INVITE arrived: reject it when it comes.
            declineNextInviteUntil = Date().addingTimeInterval(Self.inviteWait)
            pendingAnswer?.fail()
            reset()
            action.fulfill()
            return
        }
        if let call = sip.currentCall {
            if call.state == .IncomingReceived || call.state == .PushIncomingReceived {
                try? call.decline(reason: .Declined)
            } else {
                try? call.terminate()
            }
        }
        action.fulfill()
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
