# Ladybird WebApps (`ladybird_webapps`)

A standalone, zero-dependency Rust core (`edition = "2021"`, pure `std`) for **LadyBird-webApp** — a config-driven, shared-runtime web app platform on the Ladybird engine designed as a lighter alternative to Electron.

Instead of bundling 50 copies of Chromium and Node, every app shares **one** Ladybird engine runtime and read-only asset pool while remaining strictly isolated as its own standalone app.

## Layout

```
UI/WebApps/
├── Cargo.toml
├── CMakeLists.txt          # Cross-platform CMake integration (standalone or UI/CMakeLists.txt)
├── README.md
├── include/
│   └── ladybird_webapps.h  # Stable C-ABI header matching src/ffi.rs
├── docs/
│   ├── ENGINE_COMPATIBILITY.md
│   └── MULTIPLATFORM_ENGINE_GUIDE.md
├── apps/
│   ├── youtube/
│   │   └── app.toml
│   └── discord/
│       └── app.toml
└── src/
    ├── lib.rs       # Module exports & unit tests
    ├── main.rs      # CLI: lb-webapp-builder
    ├── config.rs    # Strict TOML-subset parser for app.toml
    ├── guard.rs     # Pure-Rust URL allowlist guard
    ├── battery.rs   # Battery & RAM policy model + EngineSettings JSON emitter
    ├── isolation.rs # Shared-engine, isolated-app model & .desktop launcher generator
    ├── plugins.rs   # [plugins] policy, DNR CSP-stripping generator & MV3 compat checker
    ├── builder.rs   # Multi-app discovery, filter/script generation, target matrix
    └── ffi.rs       # Minimal null-checked C-ABI surface for Android JNI / desktop shells
```

## Per-App Isolation Without 50 Copies of Chrome

Each app declares an `[isolation]` section in `app.toml`:

- **`runtime_mode`:**
  - `shared_engine_daemon` *(default)* — one shared Ladybird engine daemon (`engine.sock`) serves lightweight isolated app windows.
  - `shared_host_process` — lowest RAM: app windows share one host process with strict storage partitioning.
  - `dedicated_process` — strongest OS process boundary per app while still sharing read-only engine libraries/assets on disk.
- **Per-app boundaries:** separate reverse-DNS identity (`org.ladybird.webapp.<id>` or `app_id_override`), separate `profile/` (cookies, IndexedDB, localStorage, permissions), separate `cache/`, single-instance lock file (`<id>.lock`), and strict `UrlGuard`.
- **Shared pool:** single read-only `runtime/` directory for engine binaries, ICU data, CA certs, fonts, and shader caches.

## CLI Usage

```sh
cd UI/WebApps
cargo run -- list
cargo run -- validate youtube
cargo run -- validate discord
cargo run -- emit-engine-config discord
cargo run -- emit-dnr discord
cargo run -- isolation youtube
cargo run -- isolation discord
cargo run -- desktop-entry discord
cargo run -- emit-filters youtube
cargo run -- targets discord
cargo run -- check-url youtube https://m.youtube.com/watch?v=123
```

See [docs/MULTIPLATFORM_ENGINE_GUIDE.md](docs/MULTIPLATFORM_ENGINE_GUIDE.md) for CMake cross-compilation and upstream Ladybird engine optimization hotspots.

## Adding a New App

1. Create `UI/WebApps/apps/<name>/app.toml` with `[app]`, `[features]`, `[battery]`, `[isolation]`, `[plugins]`, `[filters]`, and `[targets]`.
2. Run `cargo run -- validate <name>` and `cargo test`.

## Running Tests

```sh
cd UI/WebApps
cargo test
```
