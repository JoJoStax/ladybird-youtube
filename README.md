# LadyBird-webApp — YouTube (`youtube` branch)

This branch holds the **YouTube-specific Android build** (`v0.4.5.1-yt1`) of [**LadyBird-webApp**](https://github.com/JoJoStax/LadyBird-webApp).

The shared multi-app Rust core (`UI/WebApps/`), per-app isolation model, battery policies, and builder CLI live on the [`main`](https://github.com/JoJoStax/LadyBird-webApp/tree/main) branch.

## Download

- **APK (`v0.4.5.1-yt1`, `versionCode 40050101`):** [Ladybird-YouTube-v0.4.5.1-yt1-arm64-v8a.apk](https://github.com/JoJoStax/LadyBird-webApp/raw/youtube/Ladybird-YouTube-v0.4.5.1-yt1-arm64-v8a.apk) (~85.5 MB, `arm64-v8a`, Android 11+)

## Install Notes

1. Download `Ladybird-YouTube-v0.4.5.1-yt1-arm64-v8a.apk` on an `arm64-v8a` Android 11+ device.
2. Open the APK file to install (upgrades cleanly over prior builds of `org.serenityos.ladybird.youtube.debug`).

## YouTube Highlights

- **YouTube-only shell:** Launches directly into YouTube with URL allowlist enforcement; external links open in the default browser.
- **Native + cosmetic adblock:** Ladybird content blocker rules, proactive `/youtubei/v1/player` JSON ad-key stripping (`adPlacements`, `playerAds`, `adSlots`, `adBreakHeartbeatParams`), and YouTube Premium prompt blocking/auto-dismissal.
- **Battery-friendly scheduling:** Event-driven adblock checks (1200ms fallback, paused when hidden off `/watch`) and exact `setTimeout` SponsorBlock scheduling.
- **PC-to-mobile responsive adapter:** Proportional CSS `zoom` scaling, hidden top bar / `#frosted-glass` overlay, touch-scrollable category chip bar, and forced fullscreen button on small screens.
- **Background playback & PiP:** Foreground `MediaPlaybackService` + Page Visibility override + Picture-in-Picture support.
- **Material 3 floating pill:** Hold-to-drag, edge-docking, full expanded grid menu (Home, Search with predictive suggestions, Subscriptions, Library, History, Reload, Cast, Settings), and optional Material You color matching.

## Reusable Converter Tool (`tools/convert-vedalia.sh`)

```bash
./tools/convert-vedalia.sh \
  --tag v0.4.5.1 \
  --plugins-dir ./my-plugins
```

Reads `UI/Android/version.properties` to name the APK `Ladybird-YouTube-v${VERSION_NAME}-arm64-v8a.apk`, runs a `readelf -d` safety check before stripping unreferenced helper binaries (`libladybird-webrtc.so`, `libladybird-camera.so`, `libladybird-screen.so`), verifies the APK signature, and prints `aapt2` package metadata.

> **Note:** Like upstream Ladybird and Vedalia, this is alpha software.
