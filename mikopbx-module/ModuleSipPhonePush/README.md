# ModuleSipPhonePush for MikoPBX

Wakes the **SipPhone** iOS app with an Apple VoIP push when its extension is called, so calls ring on the
lock screen and Home Screen even when the app is closed.

## How it works

1. The app registers with MikoPBX and puts its push token in the REGISTER Contact (RFC 8599:
   `pn-provider`, `pn-prid`, `pn-param`). Asterisk keeps that Contact.
2. Every minute the module remembers those tokens, so they survive after a suspended app's
   registration expires.
3. When an extension is dialed (`[internal-users]`, just before MikoPBX's busy check and Dial), the
   module sends a VoIP push to each of its devices with a token, plays ringing to the caller and waits
   until the phone registers again (at most the configured number of seconds, default 10).
4. MikoPBX then dials the extension as usual, now reaching the woken app. The app has already shown
   the iOS call screen when the push arrived and attaches the call to it.

**Staying online in the background (v1.3.0):** iOS suspends the app shortly after it leaves the
screen, so it can't answer Asterisk's qualify OPTIONS, and MikoPBX would mark the extension offline
and drop its contact. For extensions that registered from the app, the module turns qualify off
(`qualify_frequency = 0`, `remove_unavailable = no`), so the extension stays online (BLF idle) until
its registration expires, and calls still wake the phone with a push. The module checks every minute
that Asterisk uses these settings and reloads PJSIP if not (at most once an hour).

Extensions without the app are not affected: no token, no push, no wait. Extensions already on a
call or ringing are not pushed.

## Extension list for the app

The module also adds `GET /pbxcore/api/sipphone/extensions`, which the app's **Extensions** tab uses to list all
extensions. It needs no API key. The caller signs in with HTTP Basic auth using its **own extension number and SIP
password**, and disabled extensions are refused. Failed sign-ins are logged like web-interface failures, so
fail2ban blocks brute-force attempts. Each entry returns `number`, `name` and `status` (Available, Unavailable or Disabled).

## Requirements

- MikoPBX 2024.1 or later, reachable by the iPhone (Wi-Fi or internet).
- MikoPBX must be able to reach Apple: `api.push.apple.com` and `api.sandbox.push.apple.com` on
  port 443 (outgoing).
- A paid Apple Developer account and an **APNs auth key**: in the Apple Developer site, open
  **Certificates, Identifiers & Profiles → Keys**, add a key with **Apple Push Notifications service
  (APNs)** enabled and download the `.p8` file (you can download it only once).

## Install

1. Build the zip (or use the one attached to the release):
   ```bash
   ./mikopbx-module/build.sh
   ```
2. In MikoPBX open **Modules → Install from file** and upload `ModuleSipPhonePush.zip`, then enable it.
3. Open the module's page and enter your **Team ID**, the key's **Key ID**, and paste the contents of the
   `.p8` file. Save.
4. Open the SipPhone app on the iPhone and register. Within a minute the device appears under
   **Devices with push enabled**.

## Troubleshooting

Over SSH, the diagnostics script shows what the module sees and can send a test push:

```
cd /storage/usbdisk1/mikopbx/custom_modules/ModuleSipPhonePush
php -f bin/diagnose.php 201          # overview + extension 201's registrations
php -f bin/diagnose.php 201 push     # test push: the iPhone should ring for ~25 s
php -f bin/diagnose.php 201 reload   # regenerate pjsip.conf and show 201's qualify settings
```

**HTTP/2:** APNs only accepts HTTP/2. If PHP's libcurl can't do it (common on MikoPBX), the module
uses the bundled `bin/apns-send-amd64` / `apns-send-arm64` helper (Go, static; source in
`mikopbx-module/apns-helper`, rebuild with its `build.sh`).


MikoPBX's system log (**System → System logs**, file `messages`) has lines tagged `ModuleSipPhonePush`:
- `APNs rejected push … BadDeviceToken`: the build type and APNs environment don't match. Xcode builds
  use the sandbox; TestFlight and App Store builds use production. The app tells the module which.
- `APNs key error`: the Team ID, Key ID or `.p8` contents are wrong.
- `libcurl has no HTTP/2 support`: the PBX's curl can't talk to APNs.
