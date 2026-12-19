import Foundation
import linphonesw

/// One finished call in the Recents tab.
struct CallRecord: Codable, Identifiable, Hashable {
    enum Direction: String, Codable { case incoming, outgoing }
    enum Outcome: String, Codable {
        case answered, missed, declined, cancelled, failed, answeredElsewhere
    }

    var id = UUID()
    var callId: String
    var number: String
    var name: String
    var direction: Direction
    var outcome: Outcome
    var date: Date
    var duration: Int          // seconds talked (0 when not answered)

    var isMissed: Bool { direction == .incoming && outcome == .missed }
    var displayName: String { name.isEmpty || name == number ? number : name }
}

/// The app's call history, saved to a file so it survives restarts. Newest first, at most 500 calls.
final class CallHistory: ObservableObject {
    static let shared = CallHistory()

    @Published private(set) var records: [CallRecord] = []
    /// Missed calls newer than this count towards the tab badge.
    @Published private(set) var missedSeenAt: Date

    private static let maxRecords = 500
    private static let seenKey = "recents.missedSeenAt"
    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("call-history.json")
    }()

    private init() {
        missedSeenAt = UserDefaults.standard.object(forKey: Self.seenKey) as? Date ?? .distantPast
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([CallRecord].self, from: data) {
            records = saved
        }
    }

    var unseenMissed: Int { records.filter { $0.isMissed && $0.date > missedSeenAt }.count }

    func markMissedSeen() {
        missedSeenAt = Date()
        UserDefaults.standard.set(missedSeenAt, forKey: Self.seenKey)
        MissedCallNotifier.shared.clearMissed()
    }

    /// Records a SIP call once it has finished (called on the Released state).
    func add(from call: Call) {
        guard let log = call.callLog else { return }
        let callId = call.callLog?.callId ?? ""
        let incoming = log.dir == .Incoming
        let outcome: CallRecord.Outcome
        switch log.status {
        case .Success: outcome = .answered
        case .Declined, .DeclinedElsewhere:
            // A caller we turned away automatically because we were busy counts as missed.
            outcome = incoming ? (call.reason == .Busy ? .missed : .declined) : .failed
        case .AcceptedElsewhere: outcome = .answeredElsewhere
        case .Missed, .Aborted, .EarlyAborted: outcome = incoming ? .missed : .cancelled
        @unknown default: outcome = .failed
        }
        let address = incoming ? log.fromAddress : log.toAddress
        let number = address?.username ?? address?.asStringUriOnly() ?? "Unknown"
        let start = log.startDate > 0 ? Date(timeIntervalSince1970: TimeInterval(log.startDate)) : Date()
        add(CallRecord(callId: callId, number: number, name: address?.displayName ?? "",
                       direction: incoming ? .incoming : .outgoing, outcome: outcome,
                       date: start, duration: outcome == .answered ? log.duration : 0))
    }

    /// A pushed call whose SIP INVITE never arrived (the caller hung up while the phone woke up).
    func addMissedPush(number: String, name: String) {
        add(CallRecord(callId: "", number: number, name: name, direction: .incoming,
                       outcome: .missed, date: Date(), duration: 0))
    }

    func delete(_ ids: Set<UUID>) {
        records.removeAll { ids.contains($0.id) }
        save()
    }

    func clear() {
        records = []
        save()
    }

    private func add(_ record: CallRecord) {
        DispatchQueue.main.async { [self] in
            if !record.callId.isEmpty, records.contains(where: { $0.callId == record.callId }) { return }
            records.insert(record, at: 0)
            if records.count > Self.maxRecords { records.removeLast(records.count - Self.maxRecords) }
            save()
            if record.isMissed {
                let name = record.name.isEmpty || record.name == record.number
                    ? PresenceManager.shared.watched.first { $0.number == record.number }?.name ?? ""
                    : record.name
                MissedCallNotifier.shared.notifyMissed(record, name: name, unseen: unseenMissed)
            }
        }
    }

    private func save() {
        let snapshot = records
        let url = fileURL
        DispatchQueue.global(qos: .utility).async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }
}
