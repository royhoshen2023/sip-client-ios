# App Store assets

## Screenshots

| Folder | Size (px) | App Store Connect slot |
|---|---|---|
| `screenshots/6.9-inch` | 1320 × 2868 | iPhone 6.9" display (required) |
| `screenshots/6.5-inch` | 1284 × 2778 | iPhone 6.5" display |

Upload them in order (1 to 5) on the version page → **Previews and Screenshots**.
Apple scales the 6.9" set down for smaller iPhones, so the 6.5" set is optional.

The screens are drawn in HTML to match the app's layout, with made-up extension names
(no real data). If the app's look changes, edit `src/gen.py` / `src/style.css` and rebuild:

```bash
cd design/app-store/src && python3 gen.py && node shoot.js   # needs Playwright with Chromium
```

To use real captures instead: run the app in the iPhone 16 Pro Max simulator (6.9"),
press ⌘S to save a screenshot, and upload those.

## App icon

`SipPhone/Resources/Assets.xcassets/AppIcon.appiconset` holds the light, dark and tinted
versions (iOS 18 Home Screen styles). Sources: `design/AppIcon*.svg`.
App Store Connect takes the store icon from the uploaded build, so there is nothing extra to upload.
