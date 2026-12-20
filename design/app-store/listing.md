# App Store listing

## Name (30 max)
Simple Sip Phone

## Subtitle (30 max)
PBX extension on your iPhone

## Support URL
https://github.com/royhoshen2023/sip-client-ios

## Privacy Policy URL
https://github.com/royhoshen2023/sip-client-ios/blob/main/PRIVACY.md

## App Privacy (the "nutrition label")
Answer **"No, we do not collect data from this app."** The developer receives nothing; the app only
talks to the user's own PBX and to Apple's push service (see PRIVACY.md).

## Marketing URL (optional)
https://github.com/royhoshen2023/sip-client-ios

## Promotional text (170 max)
Your office extension in your pocket. Answer PBX calls from the Lock Screen, see who's free or on a call, and never miss a call, even when the app is closed.

## Description (4000 max)
Simple Sip Phone turns your iPhone into a desk phone for your office PBX. Sign in with your extension and SIP password, and calls to your extension ring on your iPhone just like regular phone calls.

RINGS LIKE A REAL PHONE
• Incoming calls use the iPhone's own call screen: answer from the Lock Screen, with AirPods or other Bluetooth headsets, or in CarPlay
• Calls appear in the Phone app's Recents
• With the free SipPhone module for MikoPBX installed on your PBX, your iPhone rings even when the app is closed

SEE WHO'S AVAILABLE
• The Extensions tab lists every extension on your PBX automatically
• Live status for each one: free, ringing, on a call, on hold or offline
• Search by number or name, and tap to call

A FAMILIAR KEYPAD
• Dial extensions, outside numbers, SIP addresses or IP phones directly
• Send tones during a call, for example to open a door station or use voice menus
• Mute and speaker controls

NEVER MISS A CALL
• Recents shows every call with its direction, length and outcome
• Missed calls show a notification and a badge on the app icon, with a Call back button
• Filter to missed calls, tap to call back, swipe to delete

SIMPLE SETUP
• Enter your extension, password and PBX address, and you're registered
• UDP, TCP and TLS transports
• Built for MikoPBX, and works with other standard SIP PBXs for calling

PRIVATE BY DESIGN
• The app only talks to your own PBX
• No account, no ads, no tracking
• Your password is stored in the iPhone's Keychain

Requirements: a SIP extension on a PBX you can reach from your iPhone (on your network, or from the internet if your PBX allows it). The extension list and ringing while the app is closed need the free SipPhone module on MikoPBX.

OPEN SOURCE
Simple Sip Phone is free software under the GNU GPL v3. The full source code, the MikoPBX module and build instructions are at github.com/royhoshen2023/sip-client-ios

## Keywords (100 max, comma-separated, no spaces needed)
sip,voip,pbx,softphone,extension,office phone,desk phone,business calls,intercom,blf,sip phone

## What's New (first version)
First release: answer calls from the Lock Screen, see every extension's live status, a familiar keypad, and a call log with missed-call alerts.

## App Review Information

**Sign-in required:** Yes

- **User name:** `[TEST EXTENSION, e.g. 290]`
- **Password:** `[SIP PASSWORD OF THAT EXTENSION]`

**Notes** (paste into the Notes box; replace everything in [brackets]):

```
Simple Sip Phone is a SIP softphone for a company's own phone system (PBX). It has no account with us: users sign in with the extension and SIP password their PBX administrator gives them. We have set up a test PBX reachable from the internet for review.

HOW TO SIGN IN
1. Open the app and allow Microphone and Notifications when asked.
2. Go to the Account tab and enter:
   - Username / extension: [290]
   - Password: [SIP PASSWORD]
   - Server: [pbx.example.com or public IP]
   - Transport: UDP
3. Tap "Save & register". The status changes to "Registered".

THINGS TO TRY
- Extensions tab: lists every extension on the test PBX with live status (free, ringing, on a call, offline).
- Outgoing call: on the Keypad, dial [ECHO EXTENSION] (echo test: you hear your own voice) or [IVR EXTENSION] (a voice menu; press digits to test in-call tones). Hang up with the red button.
- Incoming call: dial [CALLBACK EXTENSION] and hang up. About 10 seconds later the PBX calls you back. The call rings on the iOS call screen; it also rings with the app closed or the iPhone locked.
- Recents tab: shows the calls you made and received. Let a callback ring without answering to see a missed-call notification and badge.

ABOUT THE PERMISSIONS AND BACKGROUND MODES
- Microphone: used only during calls.
- Voice over IP background mode and PushKit: the PBX sends a VoIP push when someone calls, and every push is reported to CallKit as an incoming call immediately, as Apple requires.
- Audio background mode: keeps call audio running when the screen locks during a call.
- Camera usage text: required by Apple's checks because the bundled calling library (linphone-sdk) contains video code. The app only makes audio calls and never requests the camera.
- Local network: to reach a PBX or IP phones on the user's own network.

The app collects no data; it only connects to the PBX the user enters and to Apple's push service. Source code (GPLv3): https://github.com/royhoshen2023/sip-client-ios

Contact for review questions: [YOUR NAME], [EMAIL], [PHONE]
```

### Preparing the test PBX (before submitting)

1. **Reachable from the internet.** App Review is in the US, so the PBX's SIP port (UDP 5060) and
   RTP audio ports must be forwarded to it, and MikoPBX's external address must be your **real
   public IP or a DNS-only hostname** (not a Cloudflare-proxied one, or hang-ups fail). Allow
   the reviewer's traffic in MikoPBX's firewall (SIP and WEB).
2. **A locked-down test extension.** Create a new extension for review with a long random
   password, and give it **no access to outside lines** (MikoPBX → outgoing routes / call
   restrictions), so the account can't be used for toll fraud. Disable or delete it after review.
3. **Something to call:**
   - An **echo test or voice menu (IVR)** extension the reviewer can dial.
   - A **callback number** so they can receive a call, for example a MikoPBX dialplan application
     that hangs up and calls the caller back after ~10 seconds. If you can't set one up, replace
     that line in the notes with "Incoming calls: please contact us at [phone/email] during review and
     we will call your test extension."
4. **Push module installed** (ModuleSipPhonePush with your APNs key), so ringing with the app
   closed works for the reviewer.
5. Test all of it yourself from **mobile data** (not your Wi-Fi) before submitting.

