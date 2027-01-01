# LadyBird-webApp

A **lightweight, shared-runtime alternative to Electron** built on the independent [Ladybird](https://ladybird.org) browser engine and a zero-dependency Rust core.

Instead of bundling 50 copies of Chromium and Node across separate desktop and mobile apps, **LadyBird-webApp** runs **one shared Ladybird engine runtime** while keeping every web app **strictly isolated** as its own standalone app.

## Project Goals

- **Better Electron replacement:** Ship ultra-light web apps closer to native Rust without duplicating Chromium/V8/Node per app.
- **Shared runtime, isolated apps:** One shared engine installation and read-only asset pool (`runtime/` + `engine.sock`), paired with strict per-app identity, storage profile, cookies, cache, permissions, URL allowlist, and single-instance window lock.
- **Config-driven multi-platform builder:** Define each app once in `UI/WebApps/apps/<name>/app.toml` with simple feature, battery, isolation, plugin, and filter toggles, targeting `android-arm64`, `linux-x64`, `linux-arm64`, `macos-arm64`, and `windows-x64`.
- **Battery-first design:** Event-driven scheduling instead of aggressive JS polling, optional audio-only background mode, autoplay preview blocking, and zero unnecessary background scripts.
- **Gradual migration to native Ladybird Rust:** Move logic out of Kotlin/platform shells into Rust (URL guard, isolation, config, DNR CSP rules, C-ABI FFI, and eventually native `LibWebView/Rust` `response_filters` and `declarative_net_request` hooks for reload-free request/response patching).
- **Clean branch layout:** Keep the shared platform core and engine discoveries on `main`, and publish app-specific builds/adapters on dedicated branches (`youtube`, `discord`, etc.).

## Web Apps & Features

| Web App | Status | Branch / Config | Highlights & Features |
| --- | --- | --- | --- |
| **YouTube** | Active (`v0.4.5.1-yt1`, Android `arm64-v8a`) | [`youtube`](https://github.com/JoJoStax/LadyBird-webApp/tree/youtube) · [`app.toml`](UI/WebApps/apps/youtube/app.toml) · [APK](https://github.com/JoJoStax/LadyBird-webApp/raw/f97b9ee/Ladybird-YouTube-v0.4.5.1-yt1-arm64-v8a.apk) | Native + cosmetic adblock, proactive `/youtubei/v1/player` JSON ad stripping, Premium prompt blocking/auto-dismiss, battery-friendly event-driven scheduling (1200ms fallback, `setTimeout` SponsorBlock), background playback & PiP, Hide Shorts, PC-to-mobile responsive adapter with hidden top bar & forced fullscreen button, Material 3 floating pill (hold-to-drag, edge-docking, search with predictive suggestions, Cast menu, dynamic color), SponsorBlock & Return YouTube Dislike (beta, off by default). Strips unused `webrtc`, `camera`, and `screen` helpers. |
| **Discord** | In Progress (Vencord web setup) | [`discord`](https://github.com/JoJoStax/LadyBird-webApp/tree/discord) · [`app.toml`](UI/WebApps/apps/discord/app.toml) | Discord web paired with **Vencord Web** (`convert-vencord.sh` adapts official MV3 `extension-chrome.zip` → Ladybird `.xpi`), desktop UA profile (`https://discord.com/app`), strict allowlist (including `raw.githubusercontent.com` for themes), DNR CSP header stripping (`strip_csp = true`), `MAIN`-world `document_start` script injection, isolated profile/cookies/cache on `shared_engine_daemon`, **`webrtc = true`** kept enabled for voice/video/screen share (`strip_unused_helpers = []`). |

## Branch Layout

| Branch | Purpose |
| --- | --- |
| **`main`** | **Core platform & engine discoveries** — `UI/WebApps/` Rust core (`ladybird_webapps`), isolation model, battery policy, plugins/DNR module, `lb-webapp-builder` CLI, app configs (`apps/youtube`, `apps/discord`), [`ENGINE_COMPATIBILITY.md`](UI/WebApps/docs/ENGINE_COMPATIBILITY.md), and converter tooling (`tools/`). |
| **`youtube`** | **YouTube app branch** — compiled Android APK (`Ladybird-YouTube-v0.4.5.1-yt1-arm64-v8a.apk`) and YouTube-specific release notes. |
| **`discord`** | **Discord + Vencord app branch** — `tools/convert-vencord.sh` MV3-to-Ladybird `.xpi` adapter and Discord+Vencord setup guide. |

## Per-App Isolation (Without 50 Instances of Chrome)

Every `app.toml` declares an `[isolation]` section:

- **`runtime_mode`:**
  - `shared_engine_daemon` *(default)* — one shared Ladybird engine daemon (`engine.sock`) serves lightweight isolated app windows.
  - `shared_host_process` — lowest RAM: app windows share one host process with strict storage partitioning.
  - `dedicated_process` — strongest OS process boundary per app while still sharing read-only engine binaries and assets on disk.
- **Per-app boundaries:** Reverse-DNS identity (`org.ladybird.webapp.<id>` or `app_id_override`), separate `profile/` (cookies, localStorage, IndexedDB, permissions), separate `cache/`, single-instance lock file (`<id>.lock`), and strict `UrlGuard`.
- **Shared read-only pool:** Single `runtime/` directory for engine libraries, ICU data, CA certs, fonts, and shader caches.

## Quickstart (`UI/WebApps`)

```sh
cd UI/WebApps
cargo test
cargo run -- list
cargo run -- validate discord
cargo run -- emit-dnr discord
cargo run -- isolation discord
cargo run -- desktop-entry discord
cargo run -- emit-filters youtube
cargo run -- targets youtube
cargo run -- check-url youtube https://m.youtube.com/watch?v=123
```

## Repo Contents (`main`)

- `UI/WebApps/` — standalone zero-dependency Rust crate (`edition = "2021"`, `rlib`/`staticlib`/`cdylib`), `lb-webapp-builder` CLI, and null-checked C-ABI FFI (`src/ffi.rs`).
- `UI/WebApps/docs/ENGINE_COMPATIBILITY.md` — verified Ladybird Rust WebExtension findings (`MAIN` world, DNR `modifyHeaders`, `service_worker` → `scripts`, `response_filters`).
- `tools/convert-vedalia.sh` — reusable Android release converter that reads `UI/Android/version.properties`, strips unreferenced helper `.so` files (after `readelf -d` verification), verifies signatures, and prints `aapt2` metadata.
