import Foundation
import PushKit

/// Receives Apple VoIP pushes sent by the MikoPBX SipPhone push module (mikopbx-module/).
/// Payload: {"aps": {}, "type": "call" or "cancel", "caller": "...", "callerName": "...", "extension": "...", "callId": "..."}
final class PushKitManager: NSObject, PKPushRegistryDelegate {
    private let registry = PKPushRegistry(queue: .main)
    private unowned let sip: SipManager

    init(sip: SipManager) {
        self.sip = sip
        super.init()
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
    }

    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        sip.setPushToken(token)
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        sip.setPushToken(nil)
    }

    func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload,
                      for type: PKPushType, completion: @escaping () -> Void) {
        guard type == .voIP else { completion(); return }
        let data = payload.dictionaryPayload
        let caller = (data["caller"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown"
        let callerName = (data["callerName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? caller

        let callId = data["callId"] as? String

        if (data["type"] as? String) == "cancel" {
            // The caller hung up while the phone was waking up: stop ringing.
            sip.callKit.reportCancelledPush(pushCallId: callId, completion: completion)
            return
        }

        // Report to CallKit first (iOS requirement), then register so the PBX dials us.
        sip.callKit.reportPushedCall(caller: caller, callerName: callerName, pushCallId: callId, completion: completion)
        sip.wakeForPush()
    }
}
