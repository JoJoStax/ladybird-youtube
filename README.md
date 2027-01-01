# LadyBird-webApp

A **lighter, shared-runtime alternative to Electron** built on the independent [Ladybird](https://ladybird.org) browser engine and a zero-dependency Rust core.

Instead of shipping 50 copies of Chromium and Node across your apps, **LadyBird-webApp** runs **one shared Ladybird runtime** while keeping every web app **strictly isolated** with its own OS app identity, storage profile, cookies, cache, permissions, URL allowlist, and single-instance window lock.

## Branch Layout

| Branch | Purpose |
| --- | --- |
| **`main`** | **Core platform** — `UI/WebApps/` Rust core (`ladybird_webapps`), isolation model, battery policy, `lb-webapp-builder` CLI, app configs (`apps/youtube`, `apps/discord`), and converter tooling (`tools/`). |
| **`youtube`** | **YouTube app branch** — compiled Android APK (`Ladybird-YouTube-v0.4.5.1-yt1-arm64-v8a.apk`) and YouTube-specific release docs. |

Future apps (such as `discord`) plug in cleanly via a new `UI/WebApps/apps/<name>/app.toml` on `main` plus an optional dedicated branch for compiled app binaries.

## Per-App Isolation (Without 50 Instances of Chrome)

Every `app.toml` defines an `[isolation]` section:

- **`runtime_mode`:**
  - `shared_engine_daemon` *(default)* — one shared Ladybird engine daemon (`engine.sock`) serves lightweight isolated app windows.
  - `shared_host_process` — lowest RAM: app windows share one host process with strict storage partitioning.
  - `dedicated_process` — strongest OS process boundary per app while still sharing read-only engine binaries and assets on disk.
- **Per-app boundaries:** separate reverse-DNS identity (`org.ladybird.webapp.<id>` or `app_id_override`), separate `profile/` (cookies, localStorage, IndexedDB, permissions), separate `cache/`, single-instance lock file (`<id>.lock`), and strict `UrlGuard`.
- **Shared read-only pool:** single `runtime/` directory for engine libs, ICU data, CA certs, fonts, and shader caches.

## Quickstart (`UI/WebApps`)

```sh
cd UI/WebApps
cargo test
cargo run -- list
cargo run -- validate youtube
cargo run -- isolation youtube
cargo run -- isolation discord
cargo run -- desktop-entry discord
cargo run -- emit-filters youtube
cargo run -- targets youtube
cargo run -- check-url youtube https://m.youtube.com/watch?v=123
```

## Repo Contents (`main`)

- `UI/WebApps/` — standalone zero-dependency Rust crate (`edition = "2021"`, `rlib`/`staticlib`/`cdylib`) + `lb-webapp-builder` CLI and C-ABI FFI (`src/ffi.rs`).
- `tools/convert-vedalia.sh` — reusable Android release converter that reads `UI/Android/version.properties`, strips unreferenced helper `.so` files (after `readelf -d` verification), verifies signatures, and prints `aapt2` metadata.
