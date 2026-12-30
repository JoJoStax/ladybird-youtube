# Ladybird YouTube (Android, arm64-v8a)

Lightweight, YouTube-only adblocking Android build of the independent [Ladybird](https://ladybird.org) browser engine, customized from [`kleops9/ladybird-android`](https://github.com/kleops9/ladybird-android) (Vedalia `0.4.5.1`).

## Download

- **Direct APK download:** [Ladybird-YouTube-arm64-v8a.apk](https://github.com/JoJoStax/ladybird-youtube/raw/main/Ladybird-YouTube-arm64-v8a.apk) (~90 MB, `arm64-v8a`, Android 11+)

## Install Notes

1. Download `Ladybird-YouTube-arm64-v8a.apk` on a 64-bit ARM (`arm64-v8a`) Android 11+ device.
2. Open the APK file to install it (Android will prompt you once to allow "Install unknown apps" for your browser or file manager).
3. Installs alongside other browsers under package ID `org.serenityos.ladybird.youtube.debug`.

## Features

All toggles live in the floating **Home / Reload / Settings** pill and are enabled by default:

- **YouTube-only shell:** Launches directly into `https://m.youtube.com` with no address bar, tab switcher, or new tab page. Non-YouTube links open externally.
- **Native + cosmetic adblock:** Enables Ladybird's built-in content blocker with YouTube ad filter rules plus a bundled MV3 WebExtension (`document_start`) to hide mobile ad renderers, click skip buttons, and fast-forward unskippable video ads.
- **Background / screen-off playback:** Overrides Page Visibility API signals paired with Ladybird's foreground `MediaPlaybackService`.
- **Picture-in-Picture (PiP):** Enters PiP when leaving the app during video playback.
- **SponsorBlock:** Auto-skips `sponsor`, `selfpromo`, `interaction`, `intro`, and `outro` segments via `sponsor.ajay.app`.
- **Return YouTube Dislike:** Shows dislike counts via `returnyoutubedislikeapi.com`.
- **Hide Shorts:** Hides Shorts shelves, pivot tab, and feed items via CSS.

> **Note:** Like upstream Ladybird and Vedalia, this is alpha software and has not yet been tested end-to-end on a physical Android device.
