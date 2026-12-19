import SwiftUI

struct ContentView: View {
    @EnvironmentObject var sip: SipManager
    @ObservedObject private var history = CallHistory.shared

    var body: some View {
        if sip.phase == .idle {
            TabView {
                DialerView().tabItem { Label("Keypad", systemImage: "circle.grid.3x3.fill") }
                RecentsView()
                    .tabItem { Label("Recents", systemImage: "clock.fill") }
                    .badge(history.unseenMissed)
                ExtensionsView().tabItem { Label("Extensions", systemImage: "person.3.fill") }
                AccountView().tabItem { Label("Account", systemImage: "person.crop.circle") }
            }
        } else {
            InCallView()
        }
    }
}

struct AccountView: View {
    @EnvironmentObject var sip: SipManager

    var body: some View {
        NavigationStack {
            Form {
                Section("Status") {
                    HStack {
                        Circle().fill(sip.isRegistered ? .green : .gray).frame(width: 10, height: 10)
                        Text(sip.registrationText)
                    }
                }
                Section("SIP account") {
                    TextField("Username / extension", text: $sip.settings.username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $sip.settings.password)
                    TextField("Server (PBX host or IP[:port])", text: $sip.settings.domain)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Display name (optional)", text: $sip.settings.displayName)
                    TextField("PBX web address (optional)", text: Binding(
                        get: { sip.settings.webAddress ?? "" },
                        set: { sip.settings.webAddress = $0.isEmpty ? nil : $0 }))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL)
                    Picker("Transport", selection: $sip.settings.transport) {
                        ForEach(SipTransport.allCases) { Text($0.rawValue).tag($0) }
                    }
                }
                Section {
                    Button("Save & register") { sip.register() }
                        .disabled(!sip.settings.isComplete)
                    Button("Unregister", role: .destructive) { sip.unregister() }
                }
            }
            .navigationTitle("Account")
        }
    }
}

struct DialerView: View {
    @EnvironmentObject var sip: SipManager
    @State private var number = ""
    private let keys = ["1","2","3","4","5","6","7","8","9","*","0","#"]

    var body: some View {
        VStack(spacing: 20) {
            Text(sip.registrationText).font(.footnote).foregroundStyle(.secondary).padding(.top)
            if let error = sip.lastCallError {
                Label("Last call failed: \(error)", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.red)
            }
            TextField("Extension, sip:uri or IP", text: $number)
                .font(.title).multilineTextAlignment(.center)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(.horizontal)
            KeypadGrid(keys: keys) { number.append($0) }
            HStack(spacing: 40) {
                Button { sip.dial(number) } label: {
                    Image(systemName: "phone.fill").font(.title)
                        .frame(width: 72, height: 72).background(.green).foregroundStyle(.white).clipShape(Circle())
                }
                .disabled(number.isEmpty)
                Button { if !number.isEmpty { number.removeLast() } } label: {
                    Image(systemName: "delete.left").font(.title2)
                }
                .disabled(number.isEmpty)
            }
            Spacer()
        }
    }
}

struct InCallView: View {
    @EnvironmentObject var sip: SipManager
    @State private var showKeypad = false

    var status: String {
        switch sip.phase {
        case .incoming: return "Incoming call"
        case .outgoing: return "Calling…"
        case .active: return "Connected"
        case .ended: return "Call ended"
        case .idle: return ""
        }
    }

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Text(sip.remoteParty).font(.largeTitle).bold()
            Text(status).foregroundStyle(.secondary)
            if let problem = sip.lastCallError {
                Text(problem).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
            Spacer()
            if showKeypad {
                KeypadGrid(keys: ["1","2","3","4","5","6","7","8","9","*","0","#"]) { sip.sendDTMF(Character($0)) }
            } else if sip.phase == .active {
                HStack(spacing: 36) {
                    RoundButton(icon: sip.isMuted ? "mic.slash.fill" : "mic.fill", active: sip.isMuted) { sip.setMuted(!sip.isMuted) }
                    RoundButton(icon: "circle.grid.3x3.fill", active: false) { showKeypad = true }
                    RoundButton(icon: "speaker.wave.3.fill", active: sip.isSpeakerOn) { sip.toggleSpeaker() }
                }
            }
            if showKeypad { Button("Hide keypad") { showKeypad = false } }
            HStack(spacing: 80) {
                if sip.phase == .incoming {
                    RoundButton(icon: "phone.fill", tint: .green) { sip.answer() }
                }
                RoundButton(icon: "phone.down.fill", tint: .red) { sip.hangUp() }
            }
            .padding(.bottom, 40)
        }
        .padding()
    }
}

struct KeypadGrid: View {
    let keys: [String]
    let onTap: (String) -> Void
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(80)), count: 3), spacing: 16) {
            ForEach(keys, id: \.self) { key in
                Button { onTap(key) } label: {
                    Text(key).font(.title).frame(width: 72, height: 72)
                        .background(Color(.secondarySystemBackground)).clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct RoundButton: View {
    let icon: String
    var active = false
    var tint: Color? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.title2)
                .frame(width: 72, height: 72)
                .background(tint ?? (active ? Color.white : Color(.secondarySystemBackground)))
                .foregroundStyle(tint != nil ? .white : (active ? .black : .primary))
                .clipShape(Circle())
        }
    }
}
