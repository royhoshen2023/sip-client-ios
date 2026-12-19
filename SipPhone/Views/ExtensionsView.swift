import SwiftUI

/// Lists every MikoPBX extension with its live registration status. Tap a row to call it.
struct ExtensionsView: View {
    @EnvironmentObject var sip: SipManager
    @ObservedObject private var store = ExtensionsStore.shared
    @State private var search = ""
    @State private var showSettings = false

    private var filtered: [ExtensionStatus] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return store.extensions }
        return store.extensions.filter {
            $0.number.localizedCaseInsensitiveContains(q) || $0.name.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.settings.isComplete {
                    list
                } else {
                    setupPrompt
                }
            }
            .navigationTitle("Extensions")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("MikoPBX connection")
                }
            }
            .sheet(isPresented: $showSettings) {
                PbxApiSettingsView(initial: store.settings, suggestedHost: sip.settings.domain) {
                    store.update($0)
                }
            }
            // Auto-refresh every 10 s while the tab is visible; restarts when settings change.
            .task(id: store.settings) {
                while !Task.isCancelled {
                    await store.refresh()
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                }
            }
        }
    }

    private var list: some View {
        List {
            if let error = store.errorText {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red).font(.footnote)
                }
            }
            Section {
                ForEach(filtered) { ext in
                    ExtensionRow(ext: ext, isMe: ext.number == sip.settings.username,
                                 canCall: sip.isRegistered && ext.number != sip.settings.username) {
                        sip.dial(ext.number)
                    }
                }
            } header: {
                if !store.extensions.isEmpty {
                    Text("\(store.onlineCount) of \(store.extensions.count) online")
                }
            } footer: {
                if let updated = store.lastUpdated {
                    Text("Updated \(updated.formatted(date: .omitted, time: .standard))")
                } else if store.isLoading {
                    Text("Loading…")
                }
            }
        }
        .searchable(text: $search, prompt: "Number or name")
        .refreshable { await store.refresh() }
        .overlay {
            if store.isLoading && store.extensions.isEmpty && store.errorText == nil { ProgressView() }
        }
    }

    private var setupPrompt: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.3").font(.system(size: 48)).foregroundStyle(.secondary)
            Text("Connect to MikoPBX").font(.title2).bold()
            Text("See every extension and whether it's online. You need the MikoPBX address and an API key.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Set up") { showSettings = true }.buttonStyle(.borderedProminent)
        }
        .padding(32)
    }
}

private struct ExtensionRow: View {
    let ext: ExtensionStatus
    let isMe: Bool
    let canCall: Bool
    let call: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(color).frame(width: 12, height: 12)
                .accessibilityLabel(ext.state.rawValue)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(ext.number).font(.headline).monospacedDigit()
                    Text(ext.name.isEmpty ? "—" : ext.name).lineLimit(1)
                    if isMe { Text("You").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.15)).clipShape(Capsule()) }
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let rtt = ext.rtt, ext.state == .available {
                Text("\(Int(rtt.rounded())) ms").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            if canCall {
                Button(action: call) {
                    Image(systemName: "phone.fill").foregroundStyle(.green)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Call \(ext.number)")
            }
        }
        .opacity(ext.state == .disabled ? 0.5 : 1)
    }

    private var color: Color {
        switch ext.state {
        case .available: return .green
        case .unavailable: return .gray
        case .disabled: return .red
        case .unknown: return .orange
        }
    }

    private var detail: String {
        switch ext.state {
        case .available:
            let agents = Set(ext.devices.map(\.userAgent).filter { !$0.isEmpty })
            let devices = ext.devices.count == 1 ? "1 device" : "\(ext.devices.count) devices"
            return agents.isEmpty ? "Online · \(devices)" : "Online · \(agents.sorted().joined(separator: ", "))"
        case .unavailable: return "Offline"
        case .disabled: return "Disabled"
        case .unknown: return "Status unknown"
        }
    }
}

/// MikoPBX address and API key.
struct PbxApiSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PbxApiSettings
    let suggestedHost: String
    let onSave: (PbxApiSettings) -> Void

    init(initial: PbxApiSettings, suggestedHost: String, onSave: @escaping (PbxApiSettings) -> Void) {
        var d = initial
        // Default to the SIP server's host: MikoPBX serves SIP and its web interface on the same machine.
        if d.baseURL.isEmpty, let host = suggestedHost.split(separator: ":").first, !host.isEmpty {
            d.baseURL = "https://\(host)"
        }
        _draft = State(initialValue: d)
        self.suggestedHost = suggestedHost
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://192.168.1.10", text: $draft.baseURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("API key", text: $draft.apiKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Toggle("Accept self-signed certificate", isOn: $draft.allowSelfSigned)
                } header: {
                    Text("MikoPBX web interface")
                } footer: {
                    Text("Create the key in MikoPBX under API keys. Turn off full permissions and give it read access to SIP only. Optionally restrict it to your network.")
                }
            }
            .navigationTitle("MikoPBX")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(draft); dismiss() }.disabled(!draft.isComplete)
                }
            }
        }
    }
}
