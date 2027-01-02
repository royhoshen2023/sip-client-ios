# Privacy Policy: Simple Sip Phone

_Effective 2 January 2027_

Simple Sip Phone is a phone app for your own office phone system (PBX), for iPhone and Android. It is
built so that **the developer never receives your calls, contacts or account details**: app users have
no account with us, and there are no analytics, no advertising and no tracking. The only service the
developer runs is an optional push relay that passes incoming-call notifications from your PBX to Apple
or Google. Who is calling is encrypted before it leaves your PBX, so the relay can't read it. PBXs that
use the relay register with it, with their administrator's email address (see below).

This policy covers both apps. Where they differ, it says so.

## What stays on your phone

The app stores these on your device only:

- **Your SIP account settings:** extension number, PBX address and transport. Your **SIP password** is
  kept in the iPhone's Keychain, or on Android encrypted with a key kept in the phone's Android Keystore.
  The Android app's data isn't included in Android's backups.
  If your administrator sends you a **setup link**, it holds these same details, password included. Tapping it
  hands them straight to the app on your phone; the app doesn't send the link anywhere. Like any message with a
  password in it, delete it once you're set up.
- **Your call history** (Recents): number, name, time, length and outcome of each call.
- **The extension list** last downloaded from your PBX, so the Extensions tab opens quickly.
- **Call recordings you play** in the Recordings tab, kept in the app's cache so they play again
  at once. The phone may remove them when it needs space; signing out (Account → Unregister) deletes them.
- **Your PBX's web certificate** (Android app): if it isn't one the phone trusts, as MikoPBX's own isn't,
  the app remembers it the first time and refuses a different one later. Signing in again forgets it.
- **A log of what the app did recently** (Android app), including its messages with your PBX but not your
  password. It's kept in memory only, until the app closes. It leaves the phone only if you share it
  (Account → Share log), and then only to whoever you choose.

Deleting the app removes all of this. You can also clear your call history in the app
(Recents → Clear).

## What the app sends, and to whom

The app only connects to the PBX you enter, plus the Apple or Google services described below.

**To your PBX** (run by you or your organisation, not by us):

- Your extension number, and proof that you know its password, to sign in (SIP registration). The app
  also signs in to the PBX's web interface over HTTPS, with your extension and its password, to fetch the
  extension list and the recordings of your calls, and for Do Not Disturb.
- Your calls: the audio, the numbers you call and the numbers that call you.
- Requests for other extensions' status (busy, free and so on), and your Do Not Disturb setting
  when you change it (the PBX keeps it and shows it to colleagues as busy).
- Your phone's **push token** (from Apple, or from Google's Firebase on Android), so the PBX can wake the
  app for incoming calls.

Calls and registration use UDP or TCP, as you choose in the app. Neither is encrypted, so use them on
networks you trust, or over a VPN.

Whoever runs the PBX may keep logs or recordings of calls under their own policies.
Ask your PBX administrator about those. If the administrator allows it, the app's Recordings tab
downloads the PBX's recordings of the calls you made or answered, straight from your PBX.

**Through the SipPhone push relay** (run by the developer; only if your PBX's push module sends
through it, which is its default):

- When someone calls you, your PBX sends the relay your phone's push token, whether it's a call
  or a cancelled call, and a call ID. The caller's number and name, your extension and the time
  are encrypted by your PBX with a key made from your extension's SIP password, which only your PBX
  and your phone know. The relay and Cloudflare, which carries the connection to it, can't read them.
- The relay passes the notification to Apple (iPhone) or Google (Android). Its log has one line per
  notification: Apple or Google, the first 8 characters of the push token, the PBX's account number,
  call or cancel, their answer and the time it took. Cloudflare and the relay also see your PBX's
  internet address, which the relay uses only to limit how many notifications one PBX can send.
- The app shows a notification only if it decrypts with your SIP password. Others are ignored.

**PBX accounts with the push relay.** The relay serves PBXs whose administrator registers them, on the
push module's page. The account belongs to the PBX, not to the app's users. For each account the relay
keeps:

- The email address the administrator entered, and the PBX's name from its settings. The address is used
  only to confirm it, with an emailed link, to say when the PBX has more phones than its plan, and to say
  when the PBX's plan is about to end. It isn't shared, and nothing else is sent to it. The emails go
  through an email delivery service.
- The account's plan, the date its plan ends if it has one, its key as a one-way hash (SHA-256), and when
  it last sent a notification. The relay's operator may add a note to the account, such as how it was paid.
- How many notifications the PBX sent each day, and how many of them were delivered or refused, kept for
  90 days. These are numbers only: no phone, push token or time of a call is in them.
- For each phone the PBX sends notifications to, a one-way hash (SHA-256) of the phone's push token, with
  the dates of its first and last notification, to count the PBX's phones toward its plan. The relay
  can't turn the hash back into the token, and it knows nothing else about the phone or its user. A
  phone's hash is deleted 90 days after its last notification, or at once when Apple or Google says the
  token no longer works (the app was removed, for example).

The administrator can delete the account at any time, with **Remove registration** on the module's page;
everything above goes with it, except that the relay's nightly backup copies, kept to recover from a
failure, still hold it for up to 14 days. An account that sends no notification for a year is deleted, unless its plan
runs past that. Unused confirmation links are deleted after 30 days. The relay's operator manages the
accounts in an admin panel that only the operator can sign in to. Notifications from PBXs that
haven't registered are counted too, per day, with no account and nothing about the PBX.

**To Apple** (iPhone app):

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

**To Google** (Android app):

- **Firebase Cloud Messaging**, Google's push service, included in the app. So that your PBX can wake the
  app for calls, it gets a push token from Google when it starts. For that, the app's Firebase library
  sends Google an installation ID it makes for this copy of the app, and Google Play services on your phone
  does the rest. Calls to your extension then arrive as notifications through the relay above, with the
  caller's details encrypted. Google handles this under
  [Google's privacy policy](https://policies.google.com/privacy) and
  [Firebase's privacy terms](https://firebase.google.com/support/privacy). The app uses no other Firebase
  service: no Analytics, no Crashlytics.
- **Android's call system.** Calls are added to Android's call system, so headsets, watches and cars can
  answer and hang up, and a phone call can put yours on hold. The app doesn't ask Android to add them to
  the Phone app's call history.
- **Android Auto** (test versions of the app). In the car, Google's Android Auto app on your phone shows
  the app's Recents and extension list on the car's screen, and the calls you make from them, as with any
  Android Auto app. Google handles this under [Google's privacy policy](https://policies.google.com/privacy).
- **Google Play.** If you installed the app from Google Play, Google handles that under its own policies.
  If you allowed your phone to share usage and diagnostics with Google, Google Play may pass crash reports
  for the app to the developer, without your name.

The app contains no third-party analytics, advertising or tracking code. The calling engine
(linphone-sdk) runs inside the app and connects only to your PBX. The Android app's only other code
that connects anywhere is Firebase Cloud Messaging, above.

## Permissions the app asks for

| Permission | Why |
|---|---|
| Microphone | To talk on calls. Used only while a call is in progress. |
| Notifications | To tell you about missed calls. On Android, also to ring and show the call you're in. |
| Local network | To reach a PBX or IP phone on your network. |
| Siri (iPhone) | To place calls when you ask Siri ("call 203 with SipPhone"), also in CarPlay. |
| Nearby devices (Android) | To use Bluetooth headsets and car kits for calls. The app doesn't look for other devices. |
| Full-screen notifications (Android) | To ring on the whole screen when the phone is locked. |
| Make and manage its own calls (Android) | To add its calls to Android's call system. It gives no access to your other calls or the Phone app's call history. |

The iPhone app's settings also contain a camera explanation, because the calling engine includes
video-call code that Apple's checks require it to declare. The app makes audio calls only and
never asks for or uses the camera, on either phone.

## This website

The Simple Sip Phone website uses no cookies, analytics or tracking, and loads nothing from
other sites. If a setup link opens its setup page (because the app isn't installed yet), the
account details in the link, everything after the `#`, stay in your browser: browsers never
send that part of a link to the website, and the page never shows the password. It is hosted on GitHub Pages: GitHub, as the host, may log visitors' IP addresses
for security, under the [GitHub Privacy Statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).

## Children

The app is a business phone tool. It is not directed at children and collects nothing from anyone.

## Changes

If this policy changes, the new version will be published at this address with a new
effective date. The full history of changes is visible in this repository.

## Contact

Questions about this policy: open an issue at
https://github.com/royhoshen2023/simple-sip-phone/issues

The app is open source (GPLv3), so you can check everything above in the code:
https://github.com/royhoshen2023/simple-sip-phone
