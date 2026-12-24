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
[the module's README](mikopbx-module/ModuleSipPhonePush/README.md) for setup.

## Push relay

Apple only delivers pushes for the App Store app when they're signed with the developer's APNs key
(`.p8`), so a PBX owner can't sign them. `push-relay/` is a small Docker service the developer runs
(at `https://push.hkb57.link`, behind a Cloudflare Tunnel) that holds the key and passes pushes from
any MikoPBX with the module on to Apple. It's the module's default (1.5.0 and later).

- The PBX encrypts the caller's number and name, the call type, call id and send time with
  AES-256-GCM, under a key derived from the extension's SIP password (HKDF-SHA256, info
  `SipPhone push v1`). The relay and Cloudflare see only the push token and call id.
- The app (`PushContent` in `SIP/PushKitManager.swift`) decrypts with its own password. It ends at once,
  without ringing, any push that doesn't decrypt, whose clear type or call id differ from the encrypted
  ones, or whose send time is more than 10 minutes off.
- The relay is open to any PBX, limited per push token and per PBX address, and only serves SipPhone's
  topic. Setup, API and settings: [push-relay/README.md](push-relay/README.md).
- A PBX can still send with its own key (the module's "own key" mode), for anyone who builds the app
  with their own Apple account. Those pushes are in clear, as before.

## Extensions tab (live status)

The **Extensions** tab lists **every extension on the PBX** with its status: **free, ringing, on a call, on hold,
offline or disabled**. Tap the phone button to call one, pull down to reload, or search by number or name.

- **The list** comes from the MikoPBX push module (`GET /pbxcore/api/sipphone/extensions`). The app signs in
  with its own extension number and SIP password, so no API key is needed. It reloads when the tab opens and every 5 minutes.
- **Live status** comes from SIP presence: the app sends a `SUBSCRIBE` (`Event: presence`) for each extension, and
  the PBX pushes changes immediately.
- The app finds the PBX web interface by itself on the SIP server's host: it tries `https://<SIP host>` (port 443),
  then `https://<SIP host>:4443`, and remembers the one that works. The web interface must be on one of these
  ports. Self-signed certificates are accepted for that host only.
- The MikoPBX firewall must allow the **WEB** service from the phone's network.

## CarPlay and Siri

- **CarPlay**: SipPhone shows up on the car's screen with a **Recents** tab and an **Extensions** tab (with live
  status). Tap a row to call. The call then runs on the car's own call screen through CallKit, like incoming calls.
  Settings stay on the iPhone. Code: `CarPlay/CarPlaySceneDelegate.swift`.
- **Siri**: "Hey Siri, call 203 with SipPhone" or "call Reception with SipPhone". Spoken names are matched against
  the extension list. Tapping a SipPhone call in the Phone app's Recents also calls back through SipPhone. Code:
  `SIP/CallIntentHandler.swift`. Siri's example phrases are in `Resources/en.lproj/AppIntentVocabulary.plist`;
  App Store Connect rejects uploads without them (ITMS-90626).
- **The CarPlay entitlement**: `com.apple.developer.carplay-communication`, granted by Apple for this app's App ID
  (CarPlay communication app). It's set in `entitlements.properties` in `project.yml`. If you build under your own
  App ID, request it at [developer.apple.com/carplay](https://developer.apple.com/carplay/) (Communication category),
  or remove the key to build without CarPlay.
- **Testing CarPlay**:
  - **Xcode 27**: connect the iPhone by USB, select it in **Device Hub**, then choose **Device → CarPlay Simulator**.
    iPhone simulators have no CarPlay in Xcode 27.
  - **Xcode 26 and earlier**: run the app in an iPhone simulator, then in the Simulator app's menu bar choose
    **I/O → External Displays → CarPlay**.

## Deploying

See [DEPLOY.md](DEPLOY.md) for TestFlight and App Store. The app icon's source is `design/AppIcon.svg`.

## Files

- `SIP/SipManager.swift`: linphone core, registration, dialing, mute, speaker and DTMF (for example door-open codes on intercoms)
- `SIP/CallKitManager.swift`: CallKit provider. It maps SIP call states to CallKit and handles answer, end, mute and DTMF from the system UI, including "answered before the INVITE arrived" after a push
- `SIP/AccountSettings.swift`: settings, with the password stored in the Keychain
- `Views/ContentView.swift`: account form, keypad and in-call screen
- `App/MissedCallNotifier.swift`: missed-call notifications (banner, app-icon badge, "Call back")
- `SIP/CallHistory.swift`, `Views/RecentsView.swift`: the Recents tab (call log saved on the device; missed calls show a badge)
- `SIP/ExtensionDirectory.swift`: downloads the extension list from MikoPBX
- `SIP/PresenceManager.swift`, `Views/ExtensionsView.swift`: the Extensions tab (list plus SIP presence subscriptions)
- `SIP/PushKitManager.swift`: receives VoIP pushes and hands them to CallKit
- `SIP/CallIntentHandler.swift`: Siri calling and redial from the Phone app's Recents
- `Resources/en.lproj/AppIntentVocabulary.plist`: Siri's example phrases (required for upload)
- `CarPlay/CarPlaySceneDelegate.swift`: the CarPlay screens (Recents and Extensions)
- `mikopbx-module/`: the MikoPBX push module and `build.sh` to package it
- `push-relay/`: the push relay (Go, Docker, Cloudflare Tunnel)

## Notes

- Apple requires every VoIP push to produce a `reportNewIncomingCall`. Don't use VoIP pushes for anything else.
- Optional: add a call icon (`iconTemplateImageData`) and a custom ringtone in `CallKitManager`.

## Privacy

See [PRIVACY.md](PRIVACY.md). The app sends nothing to the developer: only to your own PBX and Apple's push service.
The push relay only passes on encrypted call notifications from the PBX and keeps nothing.

## License

Simple Sip Phone (the iOS app) and the MikoPBX module in `mikopbx-module/` are free software:
you can redistribute them and/or modify them under the terms of the
[GNU General Public License](LICENSE) as published by the Free Software Foundation, either
version 3 of the License, or (at your option) any later version.

They are distributed in the hope that they will be useful, but WITHOUT ANY WARRANTY; without
even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
[GNU General Public License](LICENSE) for more details.

Copyright © 2026 royhoshen2023 and contributors.

### Building and installing your own version

Everything needed to build the app is in this repository. To install a modified version on
your own iPhone you need a Mac with Xcode and an Apple ID (a free one works): follow
[Build](#build), change the bundle ID in `Config/Local.xcconfig`, and run it from Xcode.

### Third-party components

| Component | License | Used for |
|---|---|---|
| [linphone-sdk](https://gitlab.linphone.org/BC/public/linphone-sdk) © Belledonne Communications | GPLv3 (commercial licence also available from Belledonne) | SIP calling and audio |
| [Material Icons](https://github.com/google/material-design-icons) "call" glyph © Google | Apache License 2.0 | App icon and call-screen icon artwork (`design/`) |
| MikoPBX ModuleTemplate logo © MIKO LLC | GPLv3 | Module logo (`mikopbx-module/.../logo.svg`) |

The app is built on linphone-sdk, which is GPLv3, so the app as distributed is GPLv3 too.
Anyone who gets the app from the App Store or TestFlight can get its complete source here.

