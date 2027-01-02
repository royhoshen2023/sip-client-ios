# Google Play listing

The texts and answers for Play Console, in the order the console asks for them. Real review-account details
and the contact email go only into Play Console, never into this file. `src/check.py` checks the texts fit
Play's limits.

## Main store listing (Grow users → Store presence → Main store listing)

### App name (30 max)
Simple Sip Phone

### Short description (80 max)
Your office PBX extension on your Android phone. Rings even when it's closed.

### Full description (4000 max)
Simple Sip Phone turns your Android phone into a desk phone for your office PBX. Sign in with your extension and SIP password, and calls to your extension ring on your phone just like regular phone calls.

RINGS LIKE A REAL PHONE
• Incoming calls ring on the whole screen, even when the phone is locked
• Answer and hang up from Bluetooth headsets, watches and cars
• With the free Simple Sip Phone module for MikoPBX (1.13 or later) on your PBX, your phone rings even when the app is closed

A FAMILIAR KEYPAD
• Dial extensions, outside numbers, SIP addresses or IP phones directly
• Send tones during a call, for example to open a door station or use voice menus
• Mute, speaker, Bluetooth and hold
• Tap the call button with nothing typed to redial the last number

YOUR WHOLE OFFICE
• Extensions lists everyone on your PBX with live status: free, ringing, on a call or Do Not Disturb
• Search by number or name, and tap to call
• The keypad shows who an extension is as you type it
• Do Not Disturb sends your calls to your busy forwarding, and shows colleagues you're busy
• Listen to recordings of your calls, if your PBX administrator allows it

NEVER MISS A CALL
• Recents shows every call with its direction, length and outcome
• Missed calls show a notification with a Call back button, and a badge on the Recents tab
• Filter to missed calls, tap to call back, long-press to delete

SIMPLE SETUP
• Enter your extension, password and PBX address, and you're registered
• Or open the setup link your PBX administrator sends you: the Simple Sip Phone module for MikoPBX makes one for each extension
• UDP and TCP transports
• Built for MikoPBX, and works with other standard SIP PBXs for calling

PRIVATE BY DESIGN
• The app talks only to your own PBX, and to Google's push service so your PBX can wake it for calls
• Your PBX encrypts the caller's name and number in each push, and only your phone can read them
• No account, no ads, no tracking
• Your password is encrypted with a key kept in the phone's Android Keystore

Requirements: Android 9 or later, and a SIP extension on a PBX you can reach from your phone (on your network, or from the internet if your PBX allows it). Ringing while the app is closed, Extensions, Do Not Disturb and Recordings need the free Simple Sip Phone module on MikoPBX.

Setup guide, the MikoPBX module and help: www.simplesipphone.app

OPEN SOURCE
Simple Sip Phone is free software under the GNU GPL v3. The full source code, the MikoPBX module and build instructions are at github.com/royhoshen2023/simple-sip-phone

### Graphics
| Field | File |
|---|---|
| App icon (512 × 512) | `icon-512.png` |
| Feature graphic (1024 × 500) | `feature-graphic.png` |
| Phone screenshots (in this order) | `screenshots/1-keypad.png` … `screenshots/7-recordings.png` (1080 × 1920) |
| Tablet and Chromebook screenshots | leave empty |
| Video | leave empty |

## Store settings (Grow users → Store presence → Store settings)

- **App category:** App, **Business**. Tags are optional.
- **Contact email:** required, and Play shows it on the listing. Enter the address you want public in Play
  Console. It isn't kept in this repository.
- **Website:** https://www.simplesipphone.app/
- **Phone:** leave empty.

## App content (Policy and programs → App content)

**Privacy policy:** https://www.simplesipphone.app/privacy/

**Ads:** No, my app doesn't contain ads.

**App access:** All or some functionality is restricted. Add one set of instructions:

- Name: `Test PBX extension`
- Username: the review extension's number (as for App Review)
- Password: its SIP password
- Any other information: paste the text below, with the details in [brackets] filled in Play Console only.

```
Simple Sip Phone is a SIP softphone for a company's own phone system (PBX). It has no account with us: users sign in with the extension and SIP password their PBX administrator gives them. We have set up a test PBX reachable from the internet for review.

1. Open the app and allow the microphone, notifications and nearby devices when asked. Then tap "Open settings" and turn on full-screen notifications, so calls ring on a locked phone.
2. On the Account tab enter the username and password above, Server: [pbx.example.com or public IP], Transport: [UDP or TCP]. Tap "Save & register": the status reads "Registered".
3. Keypad: dial [ECHO EXTENSION] (echo test: you hear your own voice) or [IVR EXTENSION] (a voice menu: press digits to test in-call tones).
4. Incoming calls: please write to [EMAIL] during review and we'll call the test extension, also with the app closed.
5. Recents lists the calls; an unanswered call shows a missed-call notification with Call back.

Source code (GPLv3): https://github.com/royhoshen2023/simple-sip-phone
```

**Content rating:** fill the questionnaire with the email you want the rating authority to use. Category: the
one for communication or social apps (the app lets people talk to each other). Answers: no violence, sexual
content, bad language, drugs, gambling or purchases; **users can interact** (voice calls with other people on
the PBX): yes; shares the user's location: no. Expect a low rating with "Users interact".

**Target audience and content:** 18 and over. Not designed for children.

**News app:** No. **Government app:** No. **Financial features:** none. **Health:** none.

**Advertising ID:** No, the app doesn't use it. Its permissions don't include `AD_ID`.

### Data safety

My reading of Play's form. It declares what the app sends off the phone, which is more than Apple's label
counts. Check each answer against the explanation Play Console shows next to it before you submit.

- **Does your app collect or share any of the required user data types?** Yes.
- **Is all of the user data collected by your app encrypted in transit?** No. Registration and call audio go
  to the user's own PBX over UDP or TCP, which MikoPBX doesn't encrypt. Firebase's traffic to Google is
  encrypted.
- **Account creation:** the app doesn't let users create an account. The PBX's administrator makes the
  extension, so there is no account with us to delete.
- **Data deletion:** the app's data is on the phone, and uninstalling deletes it. The push relay keeps a
  SHA-256 hash of the phone's push token, to count the PBX's phones toward its relay plan. It deletes it
  90 days after the last push, or once Google says the token no longer works (after the app is
  uninstalled). So "Device or other IDs" below stays declared as collected.

Data types. All are **collected, not shared**, **required**, and for **App functionality** only:

| Category → type | What it is | Processed ephemerally? |
|---|---|---|
| Device or other IDs | The Firebase installation ID and push token. Google's Firebase SDK makes them; the token also goes to the user's PBX in the registration, so the PBX can wake the app for calls. | No |
| Personal info → User IDs | The extension (SIP username), sent to the user's PBX to sign in. | No |
| Audio → Voice or sound recordings | Call audio, streamed to the PBX during a call. The app records nothing. The PBX may record calls, as its administrator decides; the Recordings tab plays those of the user's own calls, downloaded from the PBX. | Yes |
| App activity → Other actions | The numbers the user calls and the calls they answer, in the SIP messages to the PBX. | Yes |

Not collected:

- **Share log:** it goes only where the user sends it, through Android's share sheet.
- **Recents:** stays on the phone.
- **The extension list and downloaded recordings:** they come from the user's PBX and stay on the phone (the
  recordings in the app's cache, deleted at sign-out).
- **The password:** it goes only to the user's PBX: as a digest the PBX checks when registering, and over
  HTTPS to the PBX's web interface for the extension list, Do Not Disturb and recordings.
- **Shared with third parties:** nothing. Google delivers pushes as a service provider, and calls go to the
  PBX the user chose.

### Foreground service permissions

Play Console lists the types it found in the bundle: **phoneCall** and **microphone**. Use these descriptions:

- **phoneCall:** Simple Sip Phone is a VoIP calling app for the user's company phone system (SIP PBX). While a
  call rings or is in progress, it runs a foreground service of type phoneCall, with the call registered in
  Android's call system through Jetpack Core-Telecom (MANAGE_OWN_CALLS). This keeps the call connected with the
  screen off or another app open, and lets the user answer, hang up and control it from the notification, the
  lock screen, Bluetooth devices and watches. The service stops when the call ends.
- **microphone:** During a call, the same service also has the microphone type, so the user's voice keeps
  reaching the other side with the screen off or another app open. The microphone is used only in calls the
  user makes or answers, and the app never records.

**The video** Play asks for: film a phone screen, 30 to 60 seconds, and upload it to YouTube as **Unlisted**.
Then paste the link.

1. Make a call from the Keypad.
2. Show the call's notification, press the Home button and lock the phone: the call keeps going.
3. Unlock and hang up from the notification.
4. Close the app (swipe it away in recent apps) and call the extension from another phone. It rings on the
   whole screen; answer it.

### Full-screen intent

Yes, the app uses full-screen intents. Its core function is **calling**: it shows incoming calls on the whole
screen of a locked phone, as the phone app does. With this declared, Play grants the permission on install, so
testers don't need the Settings step.

## Testing (Test and release → Testing)

**Release notes** (500 max):
```
Extensions, Recordings and Do Not Disturb, as in the iPhone app. They need the Simple Sip Phone module on MikoPBX.

• Extensions: everyone on your PBX with live status. Tap to call.
• The keypad shows the name and status of the extension you type.
• Do Not Disturb: the keypad's moon sends your calls to your busy forwarding.
• Recordings: listen to your recorded calls, if your PBX administrator allows it.
• Names from your PBX in Recents, missed-call notifications and calls.
```

**Feedback URL or email** (closed test): https://github.com/royhoshen2023/simple-sip-phone/issues
