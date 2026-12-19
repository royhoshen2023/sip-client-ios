import SwiftUI

/// Live status of chosen extensions via SIP presence (BLF). Tap the phone button to call.
struct ExtensionsView: View {
    @EnvironmentObject var sip: SipManager
    @ObservedObject private var presence = PresenceManager.shared
    @State private var showAdd = false
    @State private var renaming: WatchedExtension?
    @State private var newName = ""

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
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add extensions")
                }
                if !presence.watched.isEmpty {
                    ToolbarItem(placement: .navigationBarLeading) { EditButton() }
                }
            }
            .sheet(isPresented: $showAdd) { AddExtensionsView() }
            .alert("Name", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") { if let r = renaming { presence.rename(r.number, to: newName) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Extension \(renaming?.number ?? "")")
            }
        }
    }

    private var list: some View {
        List {
            if !presence.isActive {
                Section {
                    Label("Register your SIP account to see live status.", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            Section {
                ForEach(presence.watched) { ext in
                    ExtensionRow(ext: ext,
                                 state: presence.isActive ? presence.presence[ext.number] : nil,
                                 isMe: ext.number == sip.settings.username,
                                 canCall: sip.isRegistered && ext.number != sip.settings.username) {
                        sip.dial(ext.number)
                    }
                    .contextMenu {
                        Button("Rename") { newName = ext.name; renaming = ext }
                        Button("Remove", role: .destructive) { presence.remove([ext.number]) }
                    }
                }
                .onDelete { offsets in presence.remove(offsets.map { presence.watched[$0].number }) }
            } header: {
                if presence.isActive { Text(summary) }
            }
        }
    }

    private var summary: String {
        let states = presence.watched.compactMap { presence.presence[$0.number] }
        let free = states.filter { $0 == .available }.count
        let busy = states.filter { $0 == .onCall || $0 == .ringing || $0 == .onHold }.count
        let off = states.filter { $0 == .offline }.count
        return "\(free) free · \(busy) busy · \(off) offline"
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.3").font(.system(size: 48)).foregroundStyle(.secondary)
            Text("Watch extensions").font(.title2).bold()
            Text("Add the extensions you want to follow. You'll see if each one is free, ringing, on a call or offline, live from the PBX.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Add extensions") { showAdd = true }.buttonStyle(.borderedProminent)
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
            if canCall {
                Button(action: call) { Image(systemName: "phone.fill").foregroundStyle(.green) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Call \(ext.number)")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var label: String {
        switch state {
        case nil: return "—"
        case .waiting?: return "Checking…"
        case .available?: return "Free"
        case .ringing?: return "Ringing"
        case .onCall?: return "On a call"
        case .onHold?: return "On hold"
        case .offline?: return "Offline"
        case .notFound?: return "No such extension"
        case .failed(let why)?: return why
        }
    }

    private var color: Color {
        switch state {
        case .available?: return .green
        case .ringing?: return .orange
        case .onCall?, .onHold?: return .red
        case .offline?: return .gray
        case .notFound?, .failed?: return .yellow
        case .waiting?, nil: return .gray.opacity(0.4)
        }
    }
}

private struct AddExtensionsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var numbers = ""
    @State private var name = ""

    private var parsed: [String] { PresenceManager.parseNumbers(numbers) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. 201  or  201, 205  or  200-220", text: $numbers)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if parsed.count <= 1 {
                        TextField("Name (optional)", text: $name)
                    }
                } footer: {
                    if parsed.count > 1 { Text("Adds \(parsed.count) extensions.") }
                }
            }
            .navigationTitle("Add extensions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        PresenceManager.shared.add(numbers, name: name.trimmingCharacters(in: .whitespaces))
                        dismiss()
                    }
                    .disabled(parsed.isEmpty)
                }
            }
        }
    }
}
