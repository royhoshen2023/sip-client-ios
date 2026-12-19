import SwiftUI

/// Recent calls: tap a call to call back, swipe to delete.
struct RecentsView: View {
    @EnvironmentObject var sip: SipManager
    @ObservedObject private var history = CallHistory.shared
    @ObservedObject private var presence = PresenceManager.shared
    @State private var missedOnly = false
    @State private var confirmClear = false

    private var shown: [CallRecord] {
        missedOnly ? history.records.filter(\.isMissed) : history.records
    }

    var body: some View {
        NavigationStack {
            Group {
                if shown.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "clock").font(.system(size: 48)).foregroundStyle(.secondary)
                        Text(missedOnly ? "No missed calls" : "No recent calls").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(shown) { record in
                            Button { sip.dial(record.number) } label: {
                                RecentRow(record: record, name: name(for: record))
                            }
                            .buttonStyle(.plain)
                            .disabled(!sip.isRegistered)
                        }
                        .onDelete { offsets in
                            history.delete(Set(offsets.map { shown[$0].id }))
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Recents")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: $missedOnly) {
                        Text("All").tag(false)
                        Text("Missed").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Clear") { confirmClear = true }
                        .disabled(history.records.isEmpty)
                }
            }
            .confirmationDialog("Clear all recent calls?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear all", role: .destructive) { history.clear() }
            }
            .onAppear { history.markMissedSeen() }
        }
    }

    /// The name the PBX's extension list has for this number, if the call itself carried none.
    private func name(for record: CallRecord) -> String {
        if !record.name.isEmpty, record.name != record.number { return record.name }
        return presence.watched.first { $0.number == record.number }?.name ?? ""
    }
}

private struct RecentRow: View {
    let record: CallRecord
    let name: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(record.isMissed ? .red : .secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(name.isEmpty ? record.number : name)
                    .font(.headline)
                    .foregroundStyle(record.isMissed ? .red : .primary)
                    .lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(when).font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Calls back")
    }

    private var icon: String {
        switch (record.direction, record.outcome) {
        case (.incoming, .missed): return "phone.arrow.down.left.fill"
        case (.incoming, _): return "phone.arrow.down.left"
        case (.outgoing, _): return "phone.arrow.up.right"
        }
    }

    private var detail: String {
        var parts: [String] = []
        if !name.isEmpty { parts.append(record.number) }
        switch record.outcome {
        case .answered: parts.append(Self.duration(record.duration))
        case .missed: parts.append("Missed")
        case .declined: parts.append("Declined")
        case .cancelled: parts.append(record.direction == .outgoing ? "No answer" : "Cancelled")
        case .failed: parts.append("Failed")
        case .answeredElsewhere: parts.append("Answered elsewhere")
        }
        return parts.joined(separator: " · ")
    }

    private var when: String {
        let cal = Calendar.current
        if cal.isDateInToday(record.date) { return record.date.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInYesterday(record.date) { return "Yesterday" }
        if let days = cal.dateComponents([.day], from: record.date, to: Date()).day, days < 7 {
            return record.date.formatted(.dateTime.weekday(.wide))
        }
        return record.date.formatted(date: .numeric, time: .omitted)
    }

    private static func duration(_ seconds: Int) -> String {
        seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
