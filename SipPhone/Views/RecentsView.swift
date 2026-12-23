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
                                RecentRow(record: record, name: record.knownName)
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

    private var icon: String { record.iconName }
    private var detail: String { record.detailText(name: name) }
    private var when: String { record.whenText }
}
