import CryptoKit
import Foundation
import PushKit

/// Receives Apple VoIP pushes sent by the MikoPBX SipPhone push module (mikopbx-module/).
/// Payload through the SipPhone push relay: {"aps": {}, "v": 1, "type": "call" or "cancel", "callId": "...", "enc": "..."}
/// From a PBX with its own APNs key: {"aps": {}, "type": ..., "caller": "...", "callerName": "...", "extension": "...", "callId": "..."}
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

        let push: PushContent
        switch PushContent.read(payload.dictionaryPayload, password: sip.settings.password) {
        case .success(let content):
            push = content
        case .failure(let problem):
            // Not from this phone's PBX (or unreadable): iOS still wants a reported call, so end it at once.
            appLog("SipPhone: dropped a push because \(problem)")
            sip.callKit.reportRejectedPush(completion: completion)
            return
        }

        if push.type == "cancel" {
            // The caller hung up while the phone was waking up: stop ringing.
            sip.callKit.reportCancelledPush(pushCallId: push.callId, completion: completion)
            return
        }

        // Report to CallKit first (iOS requirement), then register so the PBX dials us.
        sip.callKit.reportPushedCall(caller: push.caller, callerName: push.callerName,
                                     pushCallId: push.callId, completion: completion)
        sip.wakeForPush()
    }
}

/// What a call push says. Through the SipPhone push relay the PBX encrypts the caller details,
/// type, call id and send time (AES-256-GCM, key = HKDF-SHA256 of this extension's SIP password,
/// info "SipPhone push v1"; see push-relay/README.md), so the relay can't read or forge them.
/// A PBX with its own APNs key sends them in clear.
struct PushContent {
    let type: String          // "call" or "cancel"
    let caller: String
    let callerName: String
    let callId: String?

    /// How far the PBX's send time may be from the phone's clock.
    static let maxClockDifference: TimeInterval = 10 * 60

    enum Problem: Error, CustomStringConvertible {
        case noPassword, undecryptable, stale(TimeInterval), mismatch

        var description: String {
            switch self {
            case .noPassword: return "no SIP password is saved to decrypt it"
            case .undecryptable: return "it doesn't decrypt with this phone's SIP password"
            case .stale(let seconds):
                let side = seconds < 0 ? "behind" : "ahead of"
                return "its send time is \(Int(abs(seconds) / 60)) min \(side) the phone's clock (check the PBX's time)"
            case .mismatch: return "its type or call id doesn't match the encrypted ones"
            }
        }
    }

    static func read(_ data: [AnyHashable: Any], password: String, now: Date = Date()) -> Result<PushContent, Problem> {
        let outerType = data["type"] as? String
        let outerId = data["callId"] as? String
        guard let enc = data["enc"] as? String else {
            let caller = nonEmpty(data["caller"]) ?? "Unknown"
            return .success(PushContent(type: outerType == "cancel" ? "cancel" : "call", caller: caller,
                                        callerName: nonEmpty(data["callerName"]) ?? caller, callId: outerId))
        }
        guard !password.isEmpty else { return .failure(.noPassword) }
        guard let box = Data(base64Encoded: enc), let fields = open(box, password: password) else {
            return .failure(.undecryptable)
        }
        let sentAt = (fields["sentAt"] as? NSNumber)?.doubleValue ?? 0
        let difference = sentAt - now.timeIntervalSince1970
        guard abs(difference) <= maxClockDifference else { return .failure(.stale(difference)) }
        // The relay passes type and call id in clear too; it must not be able to change them.
        guard let type = fields["type"] as? String, type == outerType, type == "call" || type == "cancel",
              let callId = fields["callId"] as? String, callId == outerId else {
            return .failure(.mismatch)
        }
        let caller = nonEmpty(fields["caller"]) ?? "Unknown"
        return .success(PushContent(type: type, caller: caller,
                                    callerName: nonEmpty(fields["callerName"]) ?? caller, callId: callId))
    }

    /// Opens nonce (12 bytes) || ciphertext || tag (16 bytes) and parses the JSON inside.
    static func open(_ box: Data, password: String) -> [String: Any]? {
        let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(password.utf8)),
                                         info: Data("SipPhone push v1".utf8), outputByteCount: 32)
        guard let sealed = try? AES.GCM.SealedBox(combined: box),
              let plain = try? AES.GCM.open(sealed, using: key) else { return nil }
        return (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any]
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }
}
