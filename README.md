# SipPhone

An iOS SIP softphone (SwiftUI + [linphone-sdk](https://gitlab.linphone.org/BC/public/linphone-sdk-swift-ios)) that
registers with a SIP server or calls an IP phone directly. Incoming calls show the **native iOS call screen
through CallKit**: full-screen on the lock screen, a banner on the Home Screen, plus the Dynamic Island,
Bluetooth headsets, CarPlay and Recents.

[![Download on the App Store](website/assets/badges/app-store-black.svg)](https://apps.apple.com/app/simple-sip-phone/id6849597540)

**Simple Sip Phone** is free on the [App Store](https://apps.apple.com/app/simple-sip-phone/id6849597540).
Website, setup guide and help: [www.simplesipphone.app](https://www.simplesipphone.app).

An **Android version** is being built in [`android/`](android/README.md): test builds only so far.

## Build

You need a Mac with Xcode 15 or later and a real iPhone (CallKit and VoIP push don't work in the Simulator).

```bash
brew install xcodegen
```
```bash
xcodegen generate && open SipPhone.xcodeproj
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

After each `git pull`, run `xcodegen generate` again: the Xcode project isn't in git. The version, build
number, settings and the SipPhone scheme all come from `project.yml`.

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
iOS call screen as soon as the push arrives, and attaches the SIP call to it when it comes in. Download
it from the [latest release](https://github.com/royhoshen2023/simple-sip-phone/releases/latest) and see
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
do not disturb, offline or disabled**. Tap the phone button to call one, pull down to reload, or search by number or name.

- **The list** comes from the MikoPBX push module (`GET /pbxcore/api/sipphone/extensions`). The app signs in
  with its own extension number and SIP password, so no API key is needed. It reloads when the tab opens and every 5 minutes.
- **Live status** comes from SIP presence: the app sends a `SUBSCRIBE` (`Event: presence`) for each extension, and
  the PBX pushes changes immediately.
- **iPhones with SipPhone** show as free while a push can wake them (module 1.8.0 or later), also when their
  registration has run out.
- **Do not disturb** (purple) is shown for extensions that turned it on in the app (module 1.9.2 or later): the list
  says so, and live presence shows them busy.
- The app finds the PBX web interface by itself on the SIP server's host: it tries `https://<SIP host>` (port 443),
  then `https://<SIP host>:4443`, and remembers the one that works. The web interface must be on one of these
  ports. Self-signed certificates are accepted for that host only.
- The MikoPBX firewall must allow the **WEB** service from the phone's network.

## Recordings tab

The **Recordings** tab lists the PBX's recordings of the calls this extension made or answered, newest first. Tap
one to listen; drag the slider to jump. Needs the Simple Sip Phone module 1.7.0 or later, with **Let app users play
recordings of their own calls** turned on in its settings (off by default), and call recording on in MikoPBX. With
module 1.10.0 or later the administrator can allow it for all extensions or only some (**Which extensions**).

- The list comes from `GET /pbxcore/api/sipphone/recordings`, signed in like the extension list. An extension only
  gets calls it took part in: the called party of the recorded leg, or the caller from its own SIP channel.
- Tapping one downloads it from `GET /pbxcore/api/sipphone/recordings/play?id=…` as MP3 (the module converts
  MikoPBX's WebM/Opus recordings, which iOS can't play), then plays it. A 5-minute call is about 1.2 MB.
  Downloaded recordings stay in the app's cache until iOS clears it or the user signs out.

## Do Not Disturb

The **moon button** at the top of the Keypad turns Do Not Disturb on or off for the signed-in extension; while it's
on, the Keypad's status reads **Do Not Disturb** in purple. Needs the Simple Sip Phone module 1.9.2 or later
(without it the button is hidden). The state lives on the PBX (`GET`/`POST /pbxcore/api/sipphone/dnd`), so it holds
while the app is closed, and the app reloads it when it opens or registers.

While it's on, the PBX sends no push and treats calls to the extension as busy: they go to the extension's **"on
busy" call forwarding** in MikoPBX (for example voicemail), or the caller hears busy; queues pass it over. Desk
phones' BLF shows the extension busy, and colleagues' apps show "Do not disturb". Details: the module's README.

## Setup links

The Simple Sip Phone module (1.11.0 or later) makes a link that sets up the app for an extension: the admin sends
it by Messages, WhatsApp or email, or shows it as a QR code. Tapping it (SipPhone 0.0.7 or later) opens the app with
a **Set up** sheet showing the extension, server and transport; **Set up** saves the account and registers, then
shows the Account tab. A link without a password fills in the rest for the user to type it.

```
https://www.simplesipphone.app/setup/#v=1&s=<server>&u=<extension>&p=<SIP password>&t=udp|tcp&n=<name>
```

- It's a universal link: `applinks:www.simplesipphone.app` in the entitlements, and the website's
  `website/well-known/apple-app-site-association` names this app (team and bundle ID) for `/setup/`. iOS reads that
  file when the app is installed, so with your own build, change the team and bundle ID there too.
- Without the app, the link opens the website's setup page, with the App Store badge and the account's details
  (never the password). Its **Open in Simple Sip Phone** button uses `simplesipphone://setup#...`, the app's URL scheme.
- The part after `#` never reaches a web server. The password then lives only in the Keychain, like a typed one.
- Parsing: `SipPhone/SIP/SetupLink.swift`; the sheet: `SipPhone/Views/SetupLinkView.swift`. A link opened during a
  call waits until the call ends.

## CarPlay and Siri

- **CarPlay**: SipPhone shows up on the car's screen with a **Recents** tab and an **Extensions** tab (with live
  status). Tap a row to call. The call then runs on the car's own call screen through CallKit, like incoming calls.
  Settings stay on the iPhone. Code: `CarPlay/CarPlaySceneDelegate.swift`.
- **Focus (Driving)**: iOS often turns on the Driving Focus with CarPlay, and a Focus can stop a caller from ringing
  (CallKit refuses the call with `filteredByDoNotDisturb`). Since 0.0.8 the app then turns the call away as busy
  (486), so MikoPBX applies the extension's "on busy" forwarding or voicemail, Recents shows a missed call, and the
  Keypad says which setting to change. (0.0.7 and earlier rang inside the app and posted a "tap to answer" banner,
  which CarPlay showed but couldn't answer.) To take calls in the car, allow calls from Everyone in the Focus.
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

- `SIP/SipManager.swift`: linphone core, registration, dialing, mute, speaker, hold and DTMF (for example door-open codes on intercoms)
- `SIP/CallKitManager.swift`: CallKit provider. It maps SIP call states to CallKit and handles answer, end, mute, hold and DTMF from the system UI, including "answered before the INVITE arrived" after a push
- `SIP/AccountSettings.swift`: settings, with the password stored in the Keychain
- `SIP/RegistrationProblem.swift`: what the Account tab says about a refused network (403) or a rejected password
  (401), and the hash of a rejected password the app doesn't try again by itself
- `Views/ContentView.swift`: account form, keypad and in-call screen
- `App/MissedCallNotifier.swift`: missed-call notifications (banner, app-icon badge, "Call back")
- `SIP/CallHistory.swift`, `Views/RecentsView.swift`: the Recents tab (call log saved on the device; missed calls show a badge)
- `SIP/ExtensionDirectory.swift`: downloads the extension list from MikoPBX
- `SIP/PresenceManager.swift`, `Views/ExtensionsView.swift`: the Extensions tab (list plus SIP presence subscriptions)
- `SIP/Recordings.swift`, `Views/RecordingsView.swift`: the Recordings tab (list, download and player)
- `SIP/DoNotDisturb.swift`: Do Not Disturb (the Keypad's moon button), kept on the PBX by the module
- `SIP/PushKitManager.swift`: receives VoIP pushes and hands them to CallKit
- `SIP/CallIntentHandler.swift`: Siri calling and redial from the Phone app's Recents
- `Resources/en.lproj/AppIntentVocabulary.plist`: Siri's example phrases (required for upload)
- `CarPlay/CarPlaySceneDelegate.swift`: the CarPlay screens (Recents and Extensions)
- `mikopbx-module/`: the MikoPBX push module and `build.sh` to package it
- `push-relay/`: the push relay (Go, Docker, Cloudflare Tunnel)
- `website/`: the Simple Sip Phone website, published on GitHub Pages (see `website/README.md`)
- `android/`: the Android app (Kotlin, Jetpack Compose), see `android/README.md`

## Notes

- **A rejected password stops the app trying.** When the PBX answers 401 even after linphone sent the password,
  the app removes the account (forgetting the password first, so the unREGISTER isn't signed with it), says
  "Failed: wrong password", and keeps a hash of those credentials. It doesn't try them again by itself: not
  linphone's retry every minute, not on opening, relaunching or a push, not for the module's API. Each try
  would be another failed sign-in, and a few make MikoPBX's intrusion protection (fail2ban) ban the phone's
  address, after which every REGISTER gets 403 Forbidden. Save & register or a setup link tries again. During a
  call it waits until the call ends.
- Apple requires every VoIP push to produce a `reportNewIncomingCall`. Don't use VoIP pushes for anything else.
- Optional: add a call icon (`iconTemplateImageData`) and a custom ringtone in `CallKitManager`.

## Privacy

See [PRIVACY.md](PRIVACY.md). The app sends nothing to the developer: only to your own PBX and Apple's push service.
The push relay only passes on encrypted call notifications from the PBX. It keeps each registered PBX's
email address and, to count its phones, a hash of each phone's push token.

## License

Simple Sip Phone (the iOS app, and the Android app in `android/`) and the MikoPBX module in `mikopbx-module/` are free software:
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
| [AndroidX](https://developer.android.com/jetpack/androidx) (Jetpack Compose, Core-Telecom, Material 3, the Car App Library) © The Android Open Source Project | Apache License 2.0 | The Android app's screens and calls, and Android Auto in test builds |
| [Kotlin](https://kotlinlang.org) standard library and coroutines © JetBrains | Apache License 2.0 | The Android app |
| [Material Icons](https://github.com/google/material-design-icons) © Google | Apache License 2.0 | The Android app's icons (`android/.../ui/icons/`, and `android/app/src/car/res/drawable/` for Android Auto) |
| [Firebase Cloud Messaging](https://github.com/firebase/firebase-android-sdk) © Google | Apache License 2.0; it brings Google Play services libraries, which are under Google's [Android SDK licence](https://developer.android.com/studio/terms) | Pushes that wake the Android app for calls |
| [JSON-java](https://github.com/stleary/JSON-java) (org.json) | Public domain | The Android app's unit tests only |

The app is built on linphone-sdk, which is GPLv3, so the app as distributed is GPLv3 too.
Anyone who gets the app from the App Store or TestFlight can get its complete source here.

