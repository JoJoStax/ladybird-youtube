# LadyBird-webApp

A **lightweight, shared-runtime alternative to Electron** built on the independent [Ladybird](https://ladybird.org) browser engine and a zero-dependency Rust core.

Instead of bundling 50 copies of Chromium and Node across separate desktop and mobile apps, **LadyBird-webApp** runs **one shared Ladybird engine runtime** while keeping every web app **strictly isolated** as its own standalone app.

## Shared Start Point (All Hardware & OS Targets)

Every app (`youtube`, `discord`, or any new `UI/WebApps/apps/<name>/app.toml`) builds through **one universal entry point**:

```sh
./tools/lb-build.sh <app> [target] [--stage-only]
```

Supported targets: `host` (auto-detected), `android-arm64`, `linux-x64`, `linux-arm64`, `macos-arm64`, `windows-x64`.

```sh
# Auto-detect your machine and generate the unified bundle
./tools/lb-build.sh youtube host --stage-only

# Build platform packages
./tools/lb-build.sh youtube linux-x64        # Linux AppImage (uses tools/build-youtube-appimage.sh)
./tools/lb-build.sh discord android-arm64    # Android APK (uses tools/convert-vedalia.sh)
./tools/lb-build.sh discord windows-x64 --stage-only
./tools/lb-build.sh youtube macos-arm64 --stage-only
```

Every run validates `app.toml`, builds `UI/WebApps` (`lb-webapp-builder`), emits a unified bundle under `dist/<app>/<target>/` (`engine-config.json`, `filters.txt`, `dnr-rules.json`, `isolation.txt`, `targets.txt`, `app.toml`, `build-info.txt`, plus `<app>.desktop` on Linux), and dispatches to the target packager.

## Project Goals

- **Better Electron replacement:** Ship ultra-light web apps closer to native Rust without duplicating Chromium/V8/Node per app.
- **Shared runtime, isolated apps:** One shared engine installation and read-only asset pool (`runtime/` + `engine.sock`), paired with strict per-app identity, storage profile, cookies, cache, permissions, URL allowlist, and single-instance window lock.
- **Config-driven multi-platform builder:** Define each app once in `UI/WebApps/apps/<name>/app.toml` with simple feature, battery/RAM, isolation, plugin, and filter toggles.
- **Native CMake + C-ABI integration:** Drop `UI/WebApps/` into upstream Ladybird via `add_subdirectory(WebApps)` (`CMakeLists.txt` + `include/ladybird_webapps.h`) to compile on any machine.
- **Battery & RAM-first design:** Event-driven scheduling, capped HTTP disk cache (`192 MiB` instead of `5 GiB`), idle tab discard, stripped unused assets (`pdfjs`, `about-pages`, Monaco), and deferred helper boosts.
- **Clean branch layout:** Shared platform core on `main`; app-specific builds/adapters on dedicated branches (`youtube`, `discord`, etc.).

## Web Apps & Features

| Web App | Status | Branch / Config | Highlights & Features |
| --- | --- | --- | --- |
| **YouTube** | Active (`v0.4.5.1-yt4`, Android `arm64-v8a` + Linux AppImage script) | [`youtube`](https://github.com/JoJoStax/LadyBird-webApp/tree/youtube) · [`app.toml`](UI/WebApps/apps/youtube/app.toml) · [APK](https://github.com/JoJoStax/LadyBird-webApp/raw/ce0d59c/Ladybird-YouTube-v0.4.5.1-yt4-arm64-v8a.apk) | Native + cosmetic adblock, `/youtubei/v1/player` JSON ad stripping, Premium prompt blocking, background playback & PiP, Hide Shorts, PC-to-mobile adapter, Material 3 floating pill & dynamic-color icon, SponsorBlock & Return YouTube Dislike (beta). Linux `x86_64` AppImage builder: `tools/build-youtube-appimage.sh`. |
| **Discord** | Active (`v0.4.5.1-dc14`, Android `arm64-v8a`) | [`discord`](https://github.com/JoJoStax/LadyBird-webApp/tree/discord) · [`app.toml`](UI/WebApps/apps/discord/app.toml) · [APK](https://github.com/JoJoStax/LadyBird-webApp/raw/8c44d4b/Ladybird-Discord-v0.4.5.1-dc14-arm64-v8a.apk) | Discord web paired with **Vencord Web** (`convert-vencord.sh`, `292 KB` stripped XPI), WebRTC enabled for voice/video calls, dynamic top bar, always-visible bottom user/mic/headphones/settings bar, full desktop UI above `900px`, JS/Wasm JIT enabled (`compile-threads=1`), `192 MiB` cache cap. |

## Branch Layout

| Branch | Purpose |
| --- | --- |
| **`main`** | **Core platform & universal entrypoint** — `tools/lb-build.sh`, `tools/convert-vedalia.sh`, `UI/WebApps/` Rust core + `CMakeLists.txt` + `include/ladybird_webapps.h`, `apps/{youtube,discord}/app.toml`, and docs. |
| **`youtube`** | **YouTube app branch** — Android APK (`v0.4.5.1-yt4`), `LadyBirdYoutube.svg`, and `tools/build-youtube-appimage.sh`. |
| **`discord`** | **Discord + Vencord app branch** — Android APK (`v0.4.5.1-dc14`) and `tools/convert-vencord.sh`. |

## Quickstart (`UI/WebApps`)

```sh
cd UI/WebApps
cargo test
cargo run -- list
cargo run -- emit-engine-config discord
cargo run -- emit-dnr discord
cargo run -- emit-filters youtube
cargo run -- isolation discord
cargo run -- desktop-entry discord
cargo run -- targets youtube
```

See [`UI/WebApps/docs/MULTIPLATFORM_ENGINE_GUIDE.md`](UI/WebApps/docs/MULTIPLATFORM_ENGINE_GUIDE.md) for CMake cross-compilation and upstream Ladybird engine optimization hotspots.

See [`UI/WebApps/docs/FUTURE_HARDWARE_PLAN.md`](UI/WebApps/docs/FUTURE_HARDWARE_PLAN.md) for the **niche hardware architecture diagram** (3DS, PS Vita, Switch, Pi), `LibWeb`/`LibJS` bottleneck optimizations, and **dynamic forced compilation** to unknown hardware endpoints.
