# SipPhone for Android

The Android version of Simple Sip Phone: Kotlin, Jetpack Compose (Material 3) and the same SIP library as
the iPhone app, [linphone-sdk](https://gitlab.linphone.org/BC/public/linphone-sdk) 5.5. It follows the
iPhone app's rules and wording; each Kotlin file names the Swift file it mirrors, so the two stay in step.

**Status: 0.2.0, in testing.** It isn't on Google Play yet: a closed test comes first.

| Works now | Still to come |
|---|---|
| Account, registration, "Failed: Forbidden" explained, no retries after a wrong password | Google Play closed test, then release |
| Keypad, Redial, outgoing and incoming calls | Android Auto in Play builds, once Google takes calling apps for cars out of beta |
| Ringing after the app was closed: pushes through Firebase, with module 1.13.0 and the relay (see below) | |
| Android's call system: Bluetooth headsets, watches and cars can answer and hang up | |
| Call notification: Answer and Decline, full screen on a locked phone, then Hang up | |
| Mute, speaker or Bluetooth, hold, keypad tones (door codes) | |
| Recents, missed-call notifications with Call back | |
| Extensions with live status; the PBX's names on the Keypad, in Recents and on calls (module 1.1.0+) | |
| Do Not Disturb, the moon on the Keypad (module 1.9.0+) | |
| Recordings of your own calls, if the PBX's administrator allows it (module 1.7.0+) | |
| Android Auto: Recents and Extensions on the car's screen, in test builds (see below) | |
| Setup links from the MikoPBX module, Share log and help for phones that stop closed apps (Account tab) | |

## Install a test build

Test builds are called **SipPhone Dev** (`com.royhoshen2023.sipphone.dev`), so they sit next to the Google Play
app later instead of replacing it. Each build is signed with the same debug key (`app/debug.keystore`), so a
newer one installs over an older one. It needs Android 9 or later.

1. Get `app-debug.apk`: from a push to `main` under **Actions → Android → the run → Artifacts** (a zip with
   the APK inside), or build it yourself (below).
2. Open it on the phone. Android asks to allow installing apps from that source (your browser or file manager):
   allow it, then install.
3. Open SipPhone Dev, allow the microphone and notifications, and enter your account on the Account tab, or open
   a setup link.

Until the app is on Google Play, a setup link opens the website's setup page first; its **Open in Simple Sip
Phone** button then opens the app. Opening such links straight in the app needs the website to vouch for the
app's signing key (`.well-known/assetlinks.json`), and that will be the Play key only: the debug key is public,
and a setup link carries the extension's SIP password.

## Android Auto

Test builds show SipPhone on the car's screen, as CarPlay does on the iPhone: a Recents tab and an Extensions
tab with live status. Tap a row to call; the car shows its own call screen, and its buttons answer and hang
up. Account settings stay on the phone.

Google takes calling apps for cars on Google Play's **internal and closed testing tracks only**, while the
category is in beta, and rejects them in open testing and production. So the car code (`app/src/car/`) and
the Car App Library are in debug builds always, and in a release build only when it's built with the switch:

```bash
./gradlew -PandroidAuto=true bundleRelease
```

The tag workflow's Play build doesn't pass it, so the app on Play has none of it. A bundle built with the
switch is for a closed test only; Google's page on calling apps for cars also has an early-access form
(https://forms.gle/VsXEdDEBidxw8q8u8).

**Trying it.** Android Auto shows apps that don't come from Google Play only with its developer settings:

1. On the phone, open Android Auto's settings (Settings → Connected devices → Connection preferences →
   Android Auto, on most phones), tap **Version** ten times, and allow developer settings.
2. In the ⋮ menu, open **Developer settings** and turn on **Unknown sources**.
3. Connect the phone to the car. SipPhone Dev is in the car's app list.

Without a car, use Google's **Desktop Head Unit** on the computer: in Android Studio's SDK Manager, SDK Tools,
install **Android Auto Desktop Head Unit Emulator**. On the phone, in Android Auto's ⋮ menu, choose **Start
head unit server**. Then, with the phone connected over USB:

```bash
adb forward tcp:5277 tcp:5277
```

```bash
$ANDROID_HOME/extras/google/auto/desktop-head-unit
```

Test builds accept any car host, the Desktop Head Unit too; release builds only Google's
(`app/src/car/res/values/car_hosts.xml`).

## Build

You need JDK 21 and the Android SDK (Android Studio has both). From this folder:

```bash
./gradlew testDebugUnitTest assembleDebug
```

The APK is `app/build/outputs/apk/debug/app-debug.apk`. It rings after being closed only if
`app/google-services.json` is there (next section); without it, it builds and works the same otherwise, and
the Account tab says calls ring only while the app is running. Android Studio opens this folder as a project, too.
The screens have previews with made-up details in `app/src/debug/.../ui/Previews.kt`, which Android Studio
shows, or the Android CLI renders without a phone (`android preview list` and `android preview render`, run
from `app/`).

## Release (Google Play)

Play builds come from the **Android release** workflow (`.github/workflows/android-release.yml`). Push a tag
`android-v<versionName>-<versionCode>`, such as `android-v0.1.0-6`. The workflow builds the App Bundle, signs it
with the upload key and attaches it to a draft GitHub release; you upload it in Play Console. Before tagging:

1. Raise `versionCode` in `app/build.gradle.kts` (Play refuses a build number it has seen), and `versionName`
   for a new version.
2. Add a `## 0.1.0 (6)` section to `CHANGELOG.md`: the release notes, also for Play's "What's new".

**The upload key**, made once. With Play App Signing, Google keeps the key that signs the app for phones; you
sign what you upload with your own upload key. Make it on your computer, outside the repository:

```bash
mkdir -p ~/Keys
```

```bash
keytool -genkeypair -v -keystore ~/Keys/sipphone-upload.jks -alias upload -keyalg RSA -keysize 4096 -validity 10000 -storetype PKCS12 -dname "CN=Simple Sip Phone"
```

keytool asks for a password. It's the key's password too. Keep a copy of the `.jks` and its password somewhere
safe, such as a password manager. If the key is lost, Play can reset it, but that takes days.

Then add four repository secrets in GitHub → Settings → Secrets and variables → Actions → New repository secret:

| Secret | Value |
|---|---|
| `SIPPHONE_UPLOAD_KEYSTORE` | the `.jks` in base64. On a Mac, `base64 -i ~/Keys/sipphone-upload.jks \| pbcopy` copies it |
| `SIPPHONE_UPLOAD_STOREPASSWORD` | the password |
| `SIPPHONE_UPLOAD_KEYALIAS` | `upload` |
| `SIPPHONE_UPLOAD_KEYPASSWORD` | the same password |

For a signed build on your computer, put the same details in `upload.properties` in this folder. Git ignores it.

```properties
storeFile=/Users/you/Keys/sipphone-upload.jks
storePassword=the password
keyAlias=upload
keyPassword=the password
```

Then `./gradlew bundleRelease`. Without the key, the release build is left unsigned, which is enough to check it.

**After the first upload**, Play Console → Test and release → App integrity → App signing shows the **app
signing key**. Two of its fingerprints go elsewhere:

- The SHA-1 goes into the Firebase API key's Android restriction, with `com.royhoshen2023.sipphone`, if the key is
  restricted.
- The SHA-256 goes into `website/well-known/assetlinks.json`, so setup links open the app.

## Pushes (ringing after the app was closed)

When the app is closed (swiped away, or stopped by Android), nothing of it runs to answer the PBX. As on the
iPhone, the PBX wakes it with a push: the MikoPBX module (1.13.0 or later) sends it through the SipPhone push
relay, which passes it to Google's Firebase Cloud Messaging (FCM), which starts the app. The caller's details
in it are encrypted with the extension's SIP password, so the relay, Firebase and Google can't read them.

- **Registration:** with a push token, the REGISTER's Contact carries `pn-provider=fcm;pn-prid=<token>;pn-param=<Firebase project id>`
  and asks for 7 days, so the extension stays online while the app runs in the background (the module allows
  it). Once Android closes the app, its connection to the PBX closes and Asterisk drops the registration with
  it: MikoPBX shows the extension offline, but the module keeps the token, so calls still wake the app.
- **A call's push** (`push/PushService.kt`, `push/PushContent.kt`): the app decrypts it, shows the call ringing at
  once and registers again; the PBX waits for that REGISTER and then sends the INVITE, which joins the call on
  screen. Answer or Decline before the INVITE is applied when it comes (Decline turns it away as busy); no
  INVITE within 25 seconds, or a "cancel" push because the caller hung up, ends it.
- **Firebase's settings** come from `app/google-services.json` (Firebase project `simple-sip-phone`), which
  `app/build.gradle.kts` reads itself (no Google Gradle plugin). It lists both apps, `com.royhoshen2023.sipphone`
  and `com.royhoshen2023.sipphone.dev`. The file isn't secret (Firebase says so), but its API key should only
  work for these apps: in [Google Cloud console](https://console.cloud.google.com/apis/credentials?project=simple-sip-phone)
  → **APIs & Services → Credentials** → the Android key Firebase made → **Application restrictions: Android apps**,
  add `com.royhoshen2023.sipphone.dev` with the debug key's SHA-1
  `E9:FB:0B:89:AC:E6:95:F8:4A:AA:A0:DB:51:C9:82:CC:C3:76:96:9C`, and, before the Play release,
  `com.royhoshen2023.sipphone` with the Play app signing key's SHA-1 (Play Console → Test and release → App
  integrity). An app missing there gets no push token. Firebase itself doesn't need the SHA-1s.
- **Full-screen calls:** Android 14 and later ring an app's call on the whole screen of a locked phone only if
  Settings allows it (**Allow full screen notifications**), and a sideloaded app starts without it. The app
  asks once at first launch and lists it in the Account tab until it's allowed. Before the Play release,
  declare it in Play Console (**App content → Full-screen intent**: the app makes and receives calls), so Play
  grants it on install.
- **The relay** sends to FCM with a Firebase service-account key that stays on the relay's server, never in
  this repository: see [push-relay/README.md](../push-relay/README.md).
- A phone without Google Play services can't receive pushes, and Android delivers none to an app that was
  force-stopped in Settings until it's opened again. Some phone makers also stop apps that were swiped away.

## How it works

- **Calls in Android's call system.** Each call is added to it with Jetpack Core-Telecom (`telecom/CallController.kt`),
  as CallKit does on the iPhone. linphone plays the sound and picks the audio device; the call system learns
  the call's state, and its requests (answer from a watch, hold for a phone call, hang up from the car) go to
  linphone.
- **A foreground service during calls** (`telecom/CallService.kt`): Android keeps an app's network and
  microphone going only with one. Its notification is the call's: Answer and Decline, full screen on a locked
  phone, then Hang up. Answer opens the call screen and answers there, because Android lets an app use the
  microphone only while it's on screen or already in a call.
- **Ringing:** the service plays the phone's own ringtone, from the push on for a call a push announced, and
  vibrates as the phone does for calls. No ringtone in silent and vibrate modes, nor under Do Not Disturb unless
  it lets calls from anyone through.
- **Recents** (`history/`): the app's own list of calls, as on the iPhone, in a file on the phone (at most 500).
  Android's call system isn't asked to log them (Core-Telecom 1.1 doesn't set `EXTRA_LOG_SELF_MANAGED_CALLS`),
  so the Phone app's own history shouldn't list them.
- **Missed calls** (`notify/MissedCalls.kt`): one notification each, with Call back. Call back opens the app and
  dials once the account is registered; after 15 s without a registration it leaves the number on the keypad.
  Opening Recents clears them and the tab's badge.
- **The password** is encrypted with a key kept in the phone's Android Keystore. Nothing is backed up.
- **Rejected password:** as on the iPhone (see the main README's Notes), with the same hash of the credentials.
- **The PBX's web interface** (`pbx/PbxClient.kt`): the extension list, Do Not Disturb and recordings come from
  the Simple Sip Phone module's app API, `https://<PBX>/pbxcore/api/sipphone/…`, then port 4443, with the SIP
  extension and password (HTTP Basic), as on the iPhone. Nothing is sent while the PBX is known to reject the
  password. A certificate the phone trusts is used as usual. Any other, such as MikoPBX's own self-signed one,
  is remembered the first time for that address, and a different one later is refused with a message;
  Save & register forgets it.
- **Live status** (`pbx/Presence.kt`): one SIP SUBSCRIBE for presence per extension, at most 500, only while
  the app is on screen or the car shows it. Unlike an iPhone app, an Android app keeps running in the
  background, and the PBX's updates would wake it all day.

## Files

All under `app/src/main/kotlin/com/royhoshen2023/sipphone/`:

- `sip/SipManager.kt`: linphone core, registration, dialing, mute, audio route, hold and DTMF (`SipManager.swift`)
- `sip/AccountSettings.kt`: the account, with the password encrypted (`AccountSettings.swift`)
- `sip/RegistrationProblem.kt`: refused network (403), rejected password (401) and its hash (`RegistrationProblem.swift`)
- `sip/SetupLink.kt`: setup links (`SetupLink.swift`)
- `sip/DialTarget.kt`: what a typed number or address calls
- `sip/AppLog.kt`: the log, and the lines kept for Share log
- `telecom/CallController.kt`: the calls in Android's call system (`CallKitManager.swift`)
- `telecom/CallService.kt`: the foreground service, the ringtone, the call notification and its buttons
- `push/PushService.kt`: Firebase pushes and the push token (`PushKitManager.swift`)
- `push/PushContent.kt`: opening a push's encrypted box (`PushContent` in `PushKitManager.swift`)
- `push/PushRegistration.kt`: the push parameters in the REGISTER (`SipManager.pushContactParameters`)
- `history/CallRecord.kt`, `history/CallHistory.kt`: a call's entry and its outcome; the saved list (`CallHistory.swift`)
- `notify/MissedCalls.kt`: missed-call notifications (`MissedCallNotifier.swift`)
- `MainActivity.kt`, `CallActivity.kt`: the tabs; the call screen over the lock screen
- `AppNavigation.kt`: a tab or keypad number asked for from a notification
- `pbx/PbxClient.kt`, `pbx/PbxStorage.kt`: the PBX's web interface, and the address and certificate it
  remembers (`ExtensionDirectory.swift`)
- `pbx/Presence.kt`, `pbx/ExtensionStatus.kt`: the extension list and live status (`PresenceManager.swift`)
- `pbx/DoNotDisturb.kt`: Do Not Disturb (`DoNotDisturb.swift`)
- `pbx/Recordings.kt`, `pbx/RecordingPlayer.kt`: the recordings list and player (`Recordings.swift`)
- `ui/`: the Keypad, Recents, Extensions, Recordings, Account and call screens, the setup link sheet, the
  background help, the theme, and the icons

Android Auto, in test builds only, under `app/src/car/`: `car/SipPhoneCarAppService.kt` and `car/CarLists.kt`
(`CarPlaySceneDelegate.swift`), with its own manifest and resources.

Unit tests (`app/src/test/`) check setup links against the module's own encoding, pushes against a box made by
the module's own `PushSender::seal`, the push parameters, the dialing rules, the rejected-password hash, call
outcomes and the Recents texts, and the background help's makers. They also check the PBX client against
local HTTPS servers with test certificates (ports, errors, certificate memory), the presence and status
rules, Do Not Disturb's answers, the recordings list's paging and texts, and, in `app/src/testDebug/`, the
car's lists.
