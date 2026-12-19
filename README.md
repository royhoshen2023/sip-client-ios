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

Push Notifications (needed to ring while the app is closed) are on, which needs a **paid** Apple Developer
account. With a free account, remove the `entitlements` block from `project.yml` to build.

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

## Ringing while the app is closed (MikoPBX push module)

`mikopbx-module/ModuleSipPhonePush` is a MikoPBX module that wakes the app with an Apple VoIP push
when its extension is called. The app sends its push token to the PBX in its registration, shows the
iOS call screen as soon as the push arrives, and attaches the SIP call to it when it comes in. See
[the module's README](mikopbx-module/ModuleSipPhonePush/README.md) for setup. It needs a paid Apple
Developer account and an APNs auth key (`.p8`).

## Extensions tab (live status)

The **Extensions** tab shows whether chosen extensions are **free, ringing, on a call, on hold or offline**,
live, the way desk phones show colleagues' status (BLF). Tap the phone button to call one.

It needs no API key and no PBX setup: the app sends a SIP `SUBSCRIBE` (`Event: presence`) for each extension
through your registered account, and the PBX answers with status updates. This works with MikoPBX and other
Asterisk-based PBXs. SIP can't list a PBX's extensions, so add the ones you want with **+**: one number, a list
(`201, 205`) or a range (`200-220`). An extension that doesn't exist shows "No such extension".

## Files

- `SIP/SipManager.swift`: linphone core, registration, dialing, mute, speaker and DTMF (for example door-open codes on intercoms)
- `SIP/CallKitManager.swift`: CallKit provider. It maps SIP call states to CallKit and handles answer, end, mute and DTMF from the system UI, including "answered before the INVITE arrived" after a push
- `SIP/AccountSettings.swift`: settings, with the password stored in the Keychain
- `Views/ContentView.swift`: account form, keypad and in-call screen
- `SIP/PresenceManager.swift`, `Views/ExtensionsView.swift`: the Extensions tab (SIP presence subscriptions)
- `SIP/PushKitManager.swift`: receives VoIP pushes and hands them to CallKit
- `mikopbx-module/`: the MikoPBX push module and `build.sh` to package it

## Notes

- linphone-sdk is **GPLv3**. For a closed-source App Store release, buy a commercial licence or switch to
  another stack (for example PJSIP, which uses GPL or a commercial licence too).
- Apple requires every VoIP push to produce a `reportNewIncomingCall`. Don't use VoIP pushes for anything else.
- Optional: add a call icon (`iconTemplateImageData`) and a custom ringtone in `CallKitManager`.
