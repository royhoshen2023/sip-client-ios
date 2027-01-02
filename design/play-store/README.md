# Google Play assets

`listing.md` holds the store texts and the answers for Play Console's forms: App access, content rating,
Data safety, and the foreground-service and full-screen declarations.

| File | Size (px) | Play Console field |
|---|---|---|
| `icon-512.png` | 512 × 512 | App icon. A full square: Play rounds the corners. |
| `feature-graphic.png` | 1024 × 500 | Feature graphic |
| `screenshots/1-keypad.png` … `7-recordings.png` | 1080 × 1920 | Phone screenshots, in order |

The screenshots frame the app's own screens with made-up names. They come from the store previews in
`android/app/src/debug/kotlin/com/royhoshen2023/sipphone/ui/StorePreviews.kt`, rendered into `src/screens/`.
The icon and the feature graphic come from `design/AppIcon.svg`.

To rebuild after the app's look changes, render the previews from `android/app`, with the Android CLI:

```bash
android --no-metrics preview render --output=/tmp/store --fqn=com.royhoshen2023.sipphone.ui.StorePreviewsKt.StoreKeypad
```

Do the same for `StoreIncoming`, `StoreInCall`, `StoreRecents`, `StoreAccount`, `StoreExtensions` and
`StoreRecordings`. Copy the renders to `src/screens/` as `1-keypad.png`, `2-incoming.png`, `3-in-call.png`,
`4-recents.png`, `5-account.png`, `6-extensions.png` and `7-recordings.png`.
Then make the images and check them against Play's limits (needs Playwright with Chromium):

```bash
cd design/play-store/src && python3 gen.py && node shoot.js && python3 check.py
```

`check.py` also checks the texts' lengths, and that the release notes match the newest version in
`android/CHANGELOG.md`.
