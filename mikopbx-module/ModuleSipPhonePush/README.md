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
   until the phone registers again (at most the configured number of seconds, default 20).
4. MikoPBX then dials the extension as usual, now reaching the woken app. The app has already shown
   the iOS call screen when the push arrived and attaches the call to it.

**Push relay (v1.5.0):** Apple only accepts pushes for the App Store app when they're signed with the
app developer's key, so by default the module sends them through the **SipPhone push relay**
(`https://push.hkb57.link`, source in `push-relay/` of the app's repository), and no Apple key is
needed on the PBX. Before a push leaves the PBX, the caller's number and name are encrypted
(AES-256-GCM) with a key derived from the extension's SIP password, which only this PBX and the phone
know. The relay and Cloudflare in front of it see only the phone's push token, the call id and the
time, and the app ignores pushes that don't decrypt. If you build the app yourself with your own Apple
account, choose **This PBX, with my own Apple APNs key** instead, and the PBX sends straight to Apple
as before. Modules upgraded from 1.4 that already have a key stored keep using it.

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
- With the relay (default): MikoPBX must reach `push.hkb57.link` on port 443 (outgoing).
- With your own key: MikoPBX must reach `api.push.apple.com` and `api.sandbox.push.apple.com` on port
  443, and you need the **APNs auth key** of the Apple Developer team that built your copy of the app:
  in **Certificates, Identifiers & Profiles → Keys**, add a key with **Apple Push Notifications service
  (APNs)** enabled and download the `.p8` file (you can download it only once).

## Install

1. Build the zip (or use the one attached to the release):
   ```bash
   ./mikopbx-module/build.sh
   ```
2. In MikoPBX open **Modules → Install from file** and upload `ModuleSipPhonePush.zip`, then enable it.
3. Open the module's page. **Send pushes via** is already **SipPhone push relay**: nothing to enter.
   (Only with your own build of the app: choose your own key, enter your **Team ID** and the key's
   **Key ID**, and paste the contents of the `.p8` file.) Save.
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
- `Push relay refused push … push relay unreachable` (or a curl error): the PBX can't reach the relay
  over HTTPS. `diagnose.php` shows **Relay reachable**.
- `Push relay refused push … TooManyRequests`: the relay's limit per phone or per PBX was hit.
- `… has no SIP password to encrypt the push with`: the extension has no SIP password set.
- `APNs refused push … BadDeviceToken` (or `Push relay refused push … BadDeviceToken`): the build type
  and APNs environment don't match. Xcode builds use the sandbox; TestFlight and App Store builds use
  production. The app tells the module which.
- `APNs key error`: the Team ID, Key ID or `.p8` contents are wrong.
- `libcurl has no HTTP/2 support`: the PBX's curl can't talk to APNs.
