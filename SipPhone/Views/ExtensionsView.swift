import SwiftUI

/// Every extension on the PBX with its live status. The list comes from MikoPBX (SipPhone push
/// module); live status comes from SIP presence. Tap the phone button to call.
struct ExtensionsView: View {
    @EnvironmentObject var sip: SipManager
    @ObservedObject private var presence = PresenceManager.shared
    @State private var search = ""

    private var filtered: [WatchedExtension] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return presence.watched }
        return presence.watched.filter {
            $0.number.localizedCaseInsensitiveContains(q) || $0.name.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if presence.watched.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .navigationTitle("Extensions")
            // Load when the tab opens, then every 5 minutes while it's visible.
            .task {
                while !Task.isCancelled {
                    await presence.refreshDirectory()
                    try? await Task.sleep(nanoseconds: 300_000_000_000)
                }
            }
        }
    }

    private var list: some View {
        List {
            if let error = presence.directoryError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
                }
            }
            if !presence.isActive {
                Section {
                    Label("Register your SIP account to see live status.", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            Section {
                ForEach(filtered) { ext in
                    ExtensionRow(ext: ext,
                                 state: presence.isActive ? presence.presence[ext.number] : nil,
                                 isMe: ext.number == sip.settings.username,
                                 canCall: sip.isRegistered && ext.number != sip.settings.username) {
                        sip.dial(ext.number)
                    }
                }
            } header: {
                Text(summary)
            }
        }
        .searchable(text: $search, prompt: "Number or name")
        .refreshable { await presence.refreshDirectory() }
    }

    private var summary: String {
        let states = presence.watched.map { ExtensionRow.effectiveState(for: $0, live: presence.presence[$0.number]) }
        let free = states.filter { $0 == .available }.count
        let busy = states.filter { $0 == .onCall || $0 == .ringing || $0 == .onHold }.count
        return "\(presence.watched.count) extensions · \(free) free · \(busy) busy"
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 16) {
            if presence.isLoadingDirectory {
                ProgressView()
                Text("Loading extensions…").foregroundStyle(.secondary)
            } else if !presence.isActive {
                Image(systemName: "person.3").font(.system(size: 48)).foregroundStyle(.secondary)
                Text("Register your SIP account in the Account tab to see your PBX's extensions.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
            } else {
                Image(systemName: "person.3").font(.system(size: 48)).foregroundStyle(.secondary)
                Text(presence.directoryError ?? "No extensions yet.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button("Try again") { Task { await presence.refreshDirectory() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!sip.settings.isComplete)
            }
        }
        .padding(32)
    }
}

private struct ExtensionRow: View {
    let ext: WatchedExtension
    let state: ExtensionPresence?
    let isMe: Bool
    let canCall: Bool
    let call: () -> Void

    /// Live SIP presence when we have it, otherwise the status from the PBX's list.
    static func effectiveState(for ext: WatchedExtension, live: ExtensionPresence?) -> ExtensionPresence? {
        if let live, live != .waiting { return live }
        switch ext.pbxStatus {
        case "Available": return .available
        case "Unavailable": return .offline
        default: return live
        }
    }

    private var isDisabled: Bool { ext.pbxStatus == "Disabled" }
    private var shown: ExtensionPresence? { Self.effectiveState(for: ext, live: state) }

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(color).frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(ext.number).font(.headline).monospacedDigit()
                    if !ext.name.isEmpty { Text(ext.name).lineLimit(1) }
                    if isMe {
                        Text("You").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15)).clipShape(Capsule())
                    }
                }
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if canCall && !isDisabled {
                Button(action: call) { Image(systemName: "phone.fill").foregroundStyle(.green) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Call \(ext.number)")
            }
        }
        .opacity(isDisabled ? 0.5 : 1)
        .accessibilityElement(children: .combine)
    }

    private var label: String {
        if isDisabled { return "Disabled" }
        switch shown {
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

    private var color: Color {
        if isDisabled { return .gray.opacity(0.4) }
        switch shown {
        case .available?: return .green
        case .ringing?: return .orange
        case .onCall?, .onHold?: return .red
        case .offline?: return .gray
        case .notFound?, .failed?: return .yellow
        case .waiting?, nil: return .gray.opacity(0.4)
        }
    }
}
