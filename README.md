# SipPhone

An iOS SIP softphone (SwiftUI + [linphone-sdk](https://gitlab.linphone.org/BC/public/linphone-sdk-swift-ios)) that
registers with a SIP server or calls an IP phone directly. Incoming calls show the **native iOS call screen
through CallKit**: full-screen on the lock screen, a banner on the Home Screen, plus the Dynamic Island,
Bluetooth headsets, CarPlay and Recents.

## Build

You need a Mac with Xcode 15 or later and a real iPhone (CallKit and VoIP push don't work in the Simulator).

```bash
brew install xcodegen
```
```bash
cd SipPhone && xcodegen generate && open SipPhone.xcodeproj
```

1. Create `Config/Local.xcconfig` (it isn't committed) with your Apple team ID, which you can see in
   Xcode under Settings → Accounts:
   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ```
   If Xcode says the bundle identifier is taken, also add `PRODUCT_BUNDLE_IDENTIFIER = com.yourname.sipphone`.
2. Run `xcodegen generate`, open the project and run it on the iPhone.
3. The first time, on the iPhone turn on **Settings → Privacy & Security → Developer Mode** (it restarts), and
   trust your Apple ID under **Settings → General → VPN & Device Management**.
4. In the app, open **Account**, enter your extension, password and server, then tap **Save & register**.

Push Notifications (needed to ring while the app is closed) are off by default, because free Apple accounts
can't sign apps that use them. With a paid developer account, re-enable the entitlement in `project.yml`.

## How calls reach the phone

| Situation | What happens |
|---|---|
| App in the foreground, or recently backgrounded | linphone keeps the SIP connection open. The INVITE arrives, the app reports it to CallKit, and the native ring screen appears. |
| App suspended or killed | iOS doesn't let apps keep sockets open in the background, so the call **has to** arrive as a **VoIP push (PushKit)**. iOS wakes the app, CallKit rings, and the SIP INVITE follows. |

For the second case you need a **push-capable SIP proxy** between the IP phone or PBX and the iPhone:

- **Flexisip** (open source, from Belledonne/Linphone). It's the easiest option, because linphone-sdk already sends
  its push token in the REGISTER request (`pushNotificationAllowed` is on in `SipManager.register()`).
  Configure Flexisip with your APNs VoIP certificate or key.
- Or an Asterisk/FreePBX/3CX setup that has its own push support. You'd need to change how the push token is sent.

Calling an IP phone directly (dial `192.168.1.50` or `sip:100@192.168.1.50`) works for outgoing calls on the LAN.
For the IP phone to call the iPhone reliably, both should register with a PBX or proxy as described above.

## MikoPBX: Extensions tab

The **Extensions** tab lists every extension on a MikoPBX server, shows whether it's online, its devices and
round-trip time, and lets you call it with one tap. It refreshes every 10 seconds while open.

It reads `GET /pbxcore/api/v3/sip:getStatuses` from the MikoPBX REST API, so it needs an API key:

1. In the MikoPBX admin interface, open **API keys** and add a key.
2. Turn off **full permissions** and give it **read** access to **SIP** only (`/api/v3/sip`). Optionally restrict
   it to your network.
3. In the app, open the Extensions tab, tap **Set up**, enter the MikoPBX address (for example
   `https://192.168.1.10`) and the key. Keep **Accept self-signed certificate** on unless your PBX has a real
   certificate.

## Files

- `SIP/SipManager.swift`: linphone core, registration, dialing, mute, speaker and DTMF (for example door-open codes on intercoms)
- `SIP/CallKitManager.swift`: CallKit provider. It maps SIP call states to CallKit and handles answer, end, mute and DTMF from the system UI, including "answered before the INVITE arrived" after a push
- `SIP/AccountSettings.swift`: settings, with the password stored in the Keychain
- `Views/ContentView.swift`: account form, keypad and in-call screen
- `Views/ExtensionsView.swift`, `MikoPBX/`: the MikoPBX Extensions tab and its REST API client

## Notes

- linphone-sdk is **GPLv3**. For a closed-source App Store release, buy a commercial licence or switch to
  another stack (for example PJSIP, which uses GPL or a commercial licence too).
- Apple requires every VoIP push to produce a `reportNewIncomingCall`. Don't use VoIP pushes for anything else.
- Optional: add a call icon (`iconTemplateImageData`) and a custom ringtone in `CallKitManager`.
