# Multiplatform Upstream Ladybird Integration Guide

`UI/WebApps/` is a **zero-dependency, pure-`std` Rust core** with a stable C-ABI (`include/ladybird_webapps.h`) and CMake integration (`CMakeLists.txt`). The same `apps/<name>/app.toml` manifest drives builds on **Linux, macOS, Windows, and Android**.

## 1. Standalone Build (Any Machine with Rust + CMake)

```bash
cd UI/WebApps
cargo test
cargo build --release

# Or via CMake (produces libladybird_webapps.a/.lib + lb-webapp-builder)
cmake -B build -S .
cmake --build build
```

Cross-compiling for any target triple:

```bash
rustup target add aarch64-linux-android   # or x86_64-pc-windows-msvc, aarch64-apple-darwin, aarch64-unknown-linux-gnu
cmake -B build-target -S . -DLADYBIRD_WEBAPPS_CARGO_TARGET=<triple>
cmake --build build-target
```

## 2. Plugging into Upstream Ladybird (`LadybirdBrowser/ladybird` or `kleops9/ladybird-android`)

1. Copy `UI/WebApps/` into `<ladybird-src>/UI/WebApps/`.
2. Add one line in `<ladybird-src>/UI/CMakeLists.txt`:
   ```cmake
   add_subdirectory(WebApps)
   ```
3. Link any C++ UI shell (`UI/Qt`, `UI/AppKit`, `UI/Windows`, `UI/Android`) against `ladybird_webapps` and `#include <ladybird_webapps.h>`.
4. Generate per-app configs during packaging:
   ```bash
   ./target/release/lb-webapp-builder emit-engine-config discord
   ./target/release/lb-webapp-builder emit-dnr discord
   ./target/release/lb-webapp-builder emit-filters youtube
   ./target/release/lb-webapp-builder isolation discord
   ./target/release/lb-webapp-builder desktop-entry discord
   ```

## 3. Shared Engine Hotspots (Apply Once, Benefit All Platforms)

| Area | Upstream File | Multiplatform Optimization |
|---|---|---|
| **JS JIT RAM & VA** | `Libraries/LibJS/Rust/src/jit_options.rs`, `compile_queue.rs` | Tune `compile-threads=1`, `SPARE_SNAPSHOTS`, `SPARE_RESULTS`, and `SPARE_CODE_BYTES` to cut startup RSS spikes on mobile & desktop. |
| **HTTP Cache & Budgets** | `Libraries/LibWebView/Rust/src/settings/config_variables.rs` | Lower default `network.http_cache.maximum_size_mb` (currently `5120` MiB / 5 GiB) and wire `emit-engine-config` JSON defaults. |
| **Zero-Reload Ad/JSON Filter** | `Libraries/LibWebView/Rust/src/web_extensions/response_filters.rs` | Use `webRequest.filterResponseData` on the Hub side to strip payloads (e.g. YouTube `/youtubei/v1/player` ads) before page parse instead of JS `window.fetch` monkey-patching. |
| **On-Demand Android Helpers** | `Libraries/LibWebView/IsolatedProcessesAndroid.cpp` | Request isolated launchers on demand in `take_live_launcher()` so single-tab Android apps can run with `SPARE = 0` (~10–15 MB PSS saved). |
| **Per-App Asset Trimming** | `tools/convert-vedalia.sh` | Strip `ladybird/pdfjs/` (~1.5 MB) and desktop `ladybird/about-pages/` (~0.5 MB unpacked) for dedicated single-app shells. |
