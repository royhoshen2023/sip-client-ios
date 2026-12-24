# Deploying SipPhone

There are three ways to get the app onto iPhones. Pick the first one that fits.

| Way | Who can install | Apple review | How long it lasts |
|---|---|---|---|
| 1. Run from Xcode | Your own devices, plugged in | No | 1 year (paid account) |
| 2. TestFlight, internal testers | Up to 100 people in your App Store Connect team | No | 90 days per build |
| 2b. TestFlight, external testers | Up to 10,000 people with a link | Light "beta review" | 90 days per build |
| 3. App Store | Everyone | Full App Review | Permanent |

For a phone app that talks to your own MikoPBX, **TestFlight** is usually the right choice.

## Before the first upload (once)

1. **Bump the version** in `project.yml`:
   - `MARKETING_VERSION`: the version people see (1.0, 1.1, …).
   - `CURRENT_PROJECT_VERSION`: must go up for **every** upload (1, 2, 3, …).

   Then run `./xcodegen/bin/xcodegen generate`.
2. **Create the app record.** In [App Store Connect](https://appstoreconnect.apple.com) → **Apps** → **+** → **New App**:
   - Platform: iOS.
   - Name: anything not taken (for example "SipPhone for MikoPBX").
   - Bundle ID: `com.royhoshen2023.sipphone` (pick it from the list).
   - SKU: any text, for example `sipphone`.
3. **Push (VoIP calls while the app is closed).** Release builds get **production** push tokens. The app announces `pn-provider=apns` and the MikoPBX module sends to production automatically (through the relay, or to `api.push.apple.com` with its own key). The same `.p8` key works for development and production, so nothing changes on the PBX.
   - **Push relay:** App Store users' PBXs send pushes through the relay you run (`push-relay/`, at `https://push.hkb57.link`), which holds the `.p8`. Keep it running: if it's down, their phones only ring while the app is open. Setup and updates: [push-relay/README.md](push-relay/README.md).

## Upload a build (every release)

1. In Xcode, choose **Any iOS Device (arm64)** as the run destination (top bar), not a simulator or your phone.
2. **Product → Archive**. When it finishes, the Organizer window opens.
3. Select the archive → **Distribute App** → **App Store Connect** → **Upload**. Keep the defaults (automatic signing).
4. Wait 5–30 minutes for "Processing" to finish in App Store Connect → your app → **TestFlight**.
5. **Export compliance (encryption):** besides iOS's own HTTPS, the app contains linphone's own implementations of published, standard encryption (TLS for SIP, SRTP/ZRTP for media). In App Store Connect that's **"Standard encryption algorithms instead of, or in addition to, using or accessing the encryption within Apple's operating system"**, and **"available in France?" → No**. With France excluded, Apple asks for no documentation, so `project.yml` sets `ITSAppUsesNonExemptEncryption: false` and builds from 45 on skip the question. Builds uploaded before that need the answers once, by hand.
   - **France:** the only document Apple would ask for is the French encryption declaration, filed with ANSSI (France's cybersecurity agency), and it's needed only to sell in France. Keep France unticked in Availability unless that's done. Then upload ANSSI's acknowledgment as App Encryption Documentation, and put the code Apple returns in `ITSEncryptionExportComplianceCode`.
   - **US:** Apple notes that apps in this situation may have to file a year-end self-classification report with the US Bureau of Industry and Security (BIS). Check BIS's "Annual Self Classification Report" page.

### TestFlight, internal testers (no review)

1. App Store Connect → **Users and Access** → add each person (role: Developer, Marketing or similar).
2. Your app → **TestFlight** → **Internal Testing** → **+** → create a group, add those people, add the build.
3. They install **TestFlight** from the App Store, accept the email invite, and tap **Install**.

### TestFlight, external testers (link)

1. Your app → **TestFlight** → **External Testing** → **+** → create a group and add the build.
2. Fill in **Test Information**: a contact email, and **sign-in details for the reviewer**. Give them a SIP extension on a PBX they can reach from the internet, or explain that the app needs the tester's own MikoPBX.
3. After the beta review (usually under a day), enable the **public link** and share it.

## App Store (public)

Extra things App Review checks for this app:

- **A working test account.** In **App Review Information**, give a SIP server, extension and password reachable from the internet. Without one, the app is usually rejected because the reviewer can't make a call.
- **CarPlay.** Reviewers try it; the review notes in `design/app-store/listing.md` explain how. It needs the
  CarPlay communication entitlement on the App ID, which Apple granted and `project.yml` signs every build with.
  CarPlay's rules require VoIP calling apps to support Siri call requests (`INStartCallIntent`), so the app keeps
  that support, but the listing doesn't advertise Siri: it doesn't work in every Siri language and region.
- **VoIP push rules.** Every VoIP push must show a call. The app and module already do this; don't reuse VoIP pushes for anything else.
- **Licence.** The app is GPLv3 (see `LICENSE`) because linphone-sdk is. Keep this repository public so every user can get the source, and link it as the app's **Support URL** or in the description. The FSF considers Apple's App Store terms to conflict with the GPL; only linphone's copyright holder (Belledonne Communications) can object, so ask them for a written OK before a public release, or buy their commercial licence instead.
- **Availability:** untick **China mainland** (Apple doesn't allow CallKit apps there) and **France** (needs the encryption declaration above).
- **Store listing:** screenshots (6.9" and 6.5" iPhone), a description, a support URL, a privacy policy URL, and the privacy "nutrition label". The app collects no data; it only talks to the user's own PBX.

Then: your app → **App Store** tab → fill in the version page → choose the build → **Add for Review** → **Submit**.

## Private distribution to a company

If the app is only for one organisation's staff, an **Unlisted App** (request it from Apple after a normal review) or **Custom App** via Apple Business Manager keeps it out of search. Both still go through App Review.

## Automating it (optional)

Xcode Cloud can archive and upload to TestFlight on every push to `main`: `ci_scripts/ci_post_clone.sh` already generates the project. In the workflow, set the environment variable `DEVELOPMENT_TEAM` to your Team ID and add a **TestFlight Internal Testing** post-action.
