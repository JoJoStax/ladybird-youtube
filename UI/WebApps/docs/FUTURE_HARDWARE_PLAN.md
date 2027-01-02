# Future Plan: Niche Hardware & Dynamic Forced Compilation

This document captures the long-term roadmap for running **LadyBird-webApp** across every class of hardware — from desktops and phones down to constrained devices like **PS Vita**, **Nintendo 3DS**, **Wii U**, **Switch**, and **unknown/custom hardware endpoints**.

## 1. Three-Tier Architecture Diagram

```mermaid
flowchart TB
    CFG["Shared Config Core<br/>UI/WebApps/apps/&lt;app&gt;/app.toml<br/>(lb-webapp-builder + ladybird_webapps.h)"]

    CFG --> PROBE["Dynamic Target Resolver &amp; Forced Compile<br/>(--target auto | --force-target &lt;triple&gt;)<br/>Probes arch · pointer width · RAM · OS ABI · toolchain"]

    PROBE --> M1
    PROBE --> M3
    PROBE --> M2

    subgraph M1["Method 1: Full Ladybird Engine (2-16+ GB RAM)"]
        direction TB
        M1_HW["Linux x64/ARM64 · macOS · Windows<br/>Android · Steam Deck · Pi 4/5 · Switchroot"]
        M1_ENG["Multi-Process Ladybird<br/>UI + Hub + RequestServer + ImageDecoder<br/>+ WebContent (LibWeb / LibJS / JIT)"]
        M1_OUT["Full Web Compatibility<br/>YouTube · Discord + Vencord · WebRTC"]
        M1_HW --> M1_ENG --> M1_OUT
    end

    subgraph M3["Method 3: Bottleneck-Cut LibWeb/LibJS (256-1024 MB RAM)"]
        direction TB
        M3_A["Cut Multi-Process IPC<br/>Single-process mode (no Hub/Spare pool)"]
        M3_B["Cut Engine Weight<br/>Strip LibWasm, WebGL, pdfjs, JIT pools<br/>(interpreter-only + aggressive GC)"]
        M3_C["Optional Split-Render (Opera Mini style)<br/>Host runs real LibWeb/LibJS;<br/>Vita / N3DS draws compact tiles + sends input"]
        M3_A --> M3_B --> M3_C
    end

    subgraph M2["Method 2: Thin Native Client (32-512 MB RAM)"]
        direction TB
        M2_HW["Nintendo 3DS · PS Vita<br/>Wii U · PSP · Switch (Horizon OS)"]
        M2_ENG["No Browser Engine (5-20 MB RAM)<br/>Native C/Rust UI + URL Guard &amp; Filters"]
        M2_API["Direct APIs<br/>YouTube: Invidious / Piped / streams<br/>Discord: REST + WebSocket Gateway"]
        M2_HW --> M2_ENG --> M2_API
    end
```

## 2. Hardware Reality Check

| Tier | Example Hardware | RAM | Realistic Approach |
| --- | --- | --- | --- |
| **Method 1 (`ladybird`)** | Steam Deck (`linux-x64`), Raspberry Pi 4/5 (`linux-arm64`), Switchroot Linux/Android (`arm64`), PinePhone / postmarketOS (`linux-arm64`), Android TV / e-ink tablets (`android-arm64`), mini-PCs (`linux-x64`) | 2–16+ GB | Run full **Ladybird engine** directly via `tools/lb-build.sh` with tuned RAM/cache budgets. |
| **Method 3 (`lite-engine` / `split-render`)** | Low-RAM ARM SBCs (512 MB–1 GB), older Android phones, **PS Vita** (split-render), **New 3DS** (split-render) | 256–1024 MB | Single-process stripped `LibWeb`/`LibJS`, or remote host running real `LibWeb`/`LibJS` streaming compact tiles + input. |
| **Method 2 (`thin-native`)** | **Nintendo 3DS** (64–96 MB usable; N3DS ~124–178 MB, ARM11 268/804 MHz), **PS Vita** (~256–350 MB usable, Cortex-A9), **Wii U**, **PSP**, **Switch (Horizon OS)** | 32–512 MB | **No LibWeb/LibJS.** Native C/Rust UI talking directly to APIs, reusing `app.toml` (`id`, `allowed_hosts`, `filters`, `battery`, `isolation`). |

> Baseline reference: our stripped Android `arm64-v8a` Ladybird APKs are **~81–85 MB** of native binaries alone before loading heavy JS SPAs like Discord or YouTube.

## 3. Bottlenecks Blocking `LibWeb` / `LibJS` (and Method 3 Fixes)

| Bottleneck | Why It Blocks 3DS / Vita | Method 3 Optimization |
| --- | --- | --- |
| **Multi-process IPC** | Spawning `UI + Hub + RequestServer + ImageDecoder + WebContent + Spare` duplicates libraries and IPC buffers across 5–6 processes. | **Single-process build** (no Zygote, no spare pool, shared allocator). Cuts base overhead dramatically. |
| **JS/Wasm JIT & VA space** | `LibJS` JIT reserves huge virtual address space (`64 GiB`/thread) plus `SPARE_SNAPSHOTS`/`SPARE_RESULTS` buffers; 32-bit `armv6k`/`armv7` can't map it. | **Interpreter-only build** (`no-JIT`), drop `LibWasm`, tune GC heap caps & aggressive collection. |
| **Unused engine subsystems** | Full `LibWeb` ships WebGL, WebRTC, PDF viewer, SVG/canvas extras, and desktop `about-pages`. | **Compile-time feature stripping** per `app.toml` (`--no-webgl`, `--no-webrtc`, `--no-wasm`, `--no-pdfjs`). |
| **Heavy SPA JS & DOM RAM** | Modern Discord/YouTube React bundles need 150–400+ MB just to hydrate in `LibWeb`/`LibJS`. | **Split-Render Proxy (fallback):** A lightweight host/server runs real `LibWeb`/`LibJS` (+ Vencord/adblock) and streams compressed frames/display lists + touch/key events to a **~5–15 MB** thin client. |

## 4. Dynamic / Forced Compilation to Unknown Hardware Endpoints

Goal: **never block a build just because a device isn't in a hardcoded target list.**

### Planned CLI interface (`tools/lb-build.sh`)

```sh
# Auto-probe the current machine/endpoint and pick the best tier
./tools/lb-build.sh <app> auto

# Force-compile to ANY arbitrary Rust/CMake triple, even if unknown
./tools/lb-build.sh <app> --force-target <rust-triple> \
  [--tier ladybird|lite-engine|split-render|thin-native] \
  [--ram-mb <MB>] \
  [--no-jit] [--no-wasm] [--no-webgl] [--no-webrtc]
```

### How Dynamic Target Resolution Will Work
1. **Endpoint probe (best-effort):**
   - CPU architecture & pointer width (`32-bit` vs `64-bit`, endianness, SIMD extensions).
   - OS / libc ABI (`glibc`, `musl`, `bionic`, `newlib`, bare-metal/SDK).
   - Available RAM (or explicit `--ram-mb` override when cross-compiling).
   - Available compilers/SDKs (`cargo`, `cmake`, `clang`/`gcc`, NDK, `vitasdk`, `devkitARM`).
2. **Automatic tier selection:**
   - `>= 1536 MB` RAM & `64-bit` → **`ladybird`** (Method 1)
   - `256–1535 MB` RAM or `32-bit` with OS → **`lite-engine`** or **`split-render`** (Method 3)
   - `< 256 MB` RAM or console homebrew ABI → **`thin-native`** (Method 2)
3. **Forced compile fallback (for unknown devices):**
   - Always builds the zero-dependency Rust core (`UI/WebApps`) for `--target <rust-triple>` via `CMakeLists.txt` (`-DLADYBIRD_WEBAPPS_CARGO_TARGET=<triple>`).
   - Always emits the unified platform-agnostic config bundle (`engine-config.json`, `filters.txt`, `dnr-rules.json`, `isolation.txt`, `app.toml`).
   - Emits exact feature-flag overrides (`--no-jit`, `--no-wasm`, `--no-webgl`, `--no-webrtc`, cache caps) so custom SDK toolchains can link [`include/ladybird_webapps.h`](../include/ladybird_webapps.h) immediately.
   - Emits clear capability warnings (instead of hard failing) when a feature like WebRTC or JIT is unsupported on the forced triple.

## 5. Next Implementation Milestones

1. Add `backend = "ladybird" | "lite-engine" | "split-render" | "thin-native"` to `UI/WebApps/src/config.rs` (`[targets]`).
2. Add `--force-target <triple>` and `--tier` / `--ram-mb` overrides to `tools/lb-build.sh`.
3. Prototype a `thin-native` bundle generator (`lb-webapp-builder emit-c-config <app>`) outputting a tiny static C header from `app.toml` for `vitasdk` / `devkitARM`.
4. Explore single-process `LibWeb`/`LibJS` stripping flags in upstream Ladybird builds.
5. Prototype a minimal `split-render` tile/input protocol bridging a headless Ladybird host to a constrained client.
