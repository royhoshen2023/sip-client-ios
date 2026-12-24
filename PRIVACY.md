# Privacy Policy: Simple Sip Phone

_Effective 24 December 2026_

Simple Sip Phone is a phone app for your own office phone system (PBX). It is built so that
**the developer never receives your calls, contacts or account details**: there is no account
with us, no analytics, no advertising and no tracking. The only service the developer runs is
an optional push relay that passes incoming-call notifications from your PBX to Apple. Who is
calling is encrypted before it leaves your PBX, so the relay can't read it (see below).

## What stays on your iPhone

The app stores these on your device only:

- **Your SIP account settings:** extension number, PBX address and transport. Your **SIP password** is kept in the iPhone's Keychain.
- **Your call history** (Recents): number, name, time, length and outcome of each call.
- **The extension list** last downloaded from your PBX, so the Extensions tab opens quickly.

Deleting the app removes all of this. You can also clear your call history in the app
(Recents → Clear).

## What the app sends, and to whom

The app only connects to the PBX you enter, plus Apple's services described below.

**To your PBX** (run by you or your organisation, not by us):

- Your extension number and password, to sign in (SIP registration, and HTTPS sign-in to fetch
  the extension list).
- Your calls: the audio, the numbers you call and the numbers that call you.
- Requests for other extensions' status (busy, free and so on).
- Your iPhone's **push token**, so the PBX can wake the app for incoming calls.

Whoever runs the PBX may keep logs or recordings of calls under their own policies.
Ask your PBX administrator about those.

**Through the SipPhone push relay** (run by the developer; only if your PBX's push module sends
through it, which is its default):

- When someone calls you, your PBX sends the relay your iPhone's push token, whether it's a call
  or a cancelled call, and a call ID. The caller's number and name, your extension and the time
  are encrypted by your PBX with a key made from your extension's SIP password, which only your PBX
  and your iPhone know. The relay and Cloudflare, which carries the connection to it, can't read them.
- The relay passes the notification to Apple and keeps nothing. Its log has one line per
  notification: the first 8 characters of the push token, call or cancel, Apple's answer and the
  time it took. Cloudflare and the relay also see your PBX's internet address, which the relay uses
  only to limit how many notifications one PBX can send.
- The app shows a notification only if it decrypts with your SIP password. Others are ignored.

**To Apple:**

- **Push notifications for incoming calls.** If your PBX has the SipPhone push module, it sends
  a notification through Apple Push Notification service when someone calls you, either through
  the relay above or directly with its own Apple key. The notification contains the call ID and
  the caller's number and name, your extension and the time (encrypted, when sent through the
  relay). Apple delivers it to your iPhone under [Apple's privacy policy](https://www.apple.com/legal/privacy/).
- **iOS calling features.** Calls appear in the Phone app's Recents and on the iOS call screen,
  as with any CallKit app. iOS may sync Recents across your devices through iCloud if you
  have that turned on.
- **Siri and CarPlay.** When you ask Siri to call with SipPhone, Apple processes your request
  under [Apple's privacy policy](https://www.apple.com/legal/privacy/). The app gives Siri the
  names from your PBX's extension list, so it can recognise them, and tells iOS which extensions
  you call, so Siri can suggest them. This stays within iOS on your device. CarPlay shows the same Recents and
  extension list as the app.
- **Crash reports and TestFlight feedback**, only if you choose to share them with developers
  in your iPhone's settings or in TestFlight.

The app contains no third-party analytics, advertising or tracking code. The calling engine
(linphone-sdk) runs inside the app and connects only to your PBX.

## Permissions the app asks for

| Permission | Why |
|---|---|
| Microphone | To talk on calls. Used only while a call is in progress. |
| Notifications | To tell you about missed calls. |
| Local network | To reach a PBX or IP phone on your network. |
| Siri | To place calls when you ask Siri ("call 203 with SipPhone"), also in CarPlay. |

The app's settings also contain a camera explanation, because the calling engine includes
video-call code that Apple's checks require it to declare. The app makes audio calls only and
never asks for or uses the camera.

## Children

The app is a business phone tool. It is not directed at children and collects nothing from anyone.

## Changes

If this policy changes, the new version will be published at this address with a new
effective date. The full history of changes is visible in this repository.

## Contact

Questions about this policy: open an issue at
https://github.com/royhoshen2023/sip-client-ios/issues

The app is open source (GPLv3), so you can check everything above in the code:
https://github.com/royhoshen2023/sip-client-ios
