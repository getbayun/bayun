# Bayun logo

One cat in two versions (ADR-0056):

- **engraving**: 96 px and up. App icon, stores, README, start screen, empty screens.
- **simple**: below 96 px. Favicon, app bar. The `mono` variant is for notifications and themed icons.

| File | Use |
|---|---|
| `svg/engraving-*.svg` | engraving: rounded, square, no background |
| `svg/simple-*.svg` | simplified and single-colour versions |
| `svg/logo-*.svg` | simplified cat with the wordmark |
| `svg/logo-engraving-*.svg` | engraving with the wordmark |
| `png/` | the same marks as PNG |
| `android/res` | adaptive, single-colour and notification icons; copy to `android/app/src/main/res` |
| `apps/client/android/app/src/dev/res` | the icons of Bayun Dev (ADR-0094): the same cat on `#EDB53A`, with a dark strip and "DEV" in Sofia Sans Condensed |
| `ios/AppIcon-1024.png` | one size for Xcode, no transparency |
| `web/` | favicon, PWA and apple-touch-icon |

The SVG files are the source for now. The scripts that draw them will be added once they meet ADR-0062.

The engraving without a background has cream whiskers, so don't use it on white.

Colours: background `#8FB5A6`, fur `#0B1F1C`, light `#F4F1E6`, bookmark `#D43A26`, eyes `#EDB53A`, wordmark `#0E2F2B` or `#F6FAF7`.

Alternative text: use "Bayun" when the logo stands alone, and empty alternative text when the name is next to it.

The wordmark was made with Sofia Sans Condensed (SIL OFL 1.1).
