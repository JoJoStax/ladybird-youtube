# LadyBird-webApp — Discord + Vencord Web (`discord` branch)

This branch holds the **Discord + Vencord Web** adapter and setup for [**LadyBird-webApp**](https://github.com/JoJoStax/LadyBird-webApp).

The shared multi-app Rust core (`UI/WebApps/`), `[plugins]` policy, DNR CSP-stripping generator, isolation model, and engine findings live on the [`main`](https://github.com/JoJoStax/LadyBird-webApp/tree/main) branch.

## Why It Works Cleanly on Ladybird

Verified directly against Ladybird's Rust WebExtensions code (see [`UI/WebApps/docs/ENGINE_COMPATIBILITY.md`](UI/WebApps/docs/ENGINE_COMPATIBILITY.md)):

- **`MAIN`-world `document_start` injection:** Supported natively (`manifest.rs:130-134`, `ContentScripts.cpp:200-206`), allowing `dist/Vencord.js` to hook Discord's `webpackChunkdiscord_app` directly.
- **DNR `modifyHeaders` CSP stripping:** Supported natively (`declarative_net_request.rs:261-373`), allowing Vencord's `modifyResponseHeaders.json` to remove `content-security-policy` and `content-security-policy-report-only` on `discord.com` (`main_frame`, `sub_frame`) and set `content-type: text/css` on `raw.githubusercontent.com` themes.
- **Only 2 manifest adaptations needed** (automated by `tools/convert-vencord.sh`):
  1. `"background": { "service_worker": "service-worker.js" }` → `"background": { "scripts": ["service-worker.js"] }` (Ladybird rejects `service_worker`-only manifests; Vencord's 518-byte `service-worker.js` uses only `chrome.commands`, `chrome.tabs`, and `chrome.runtime`).
  2. Add `"browser_specific_settings": { "gecko": { "id": "vencord-ladybird@vendicated.dev" } }` and run with `extensions.allow_unsigned = true`.
- **Voice, video & screen share preserved:** Unlike the YouTube build, [`UI/WebApps/apps/discord/app.toml`](UI/WebApps/apps/discord/app.toml) keeps `webrtc = true` and `strip_unused_helpers = []`.

## Build the Ladybird-Ready Vencord Extension (`.xpi`)

```bash
./tools/convert-vencord.sh \
  --tag devbuild \
  --out ./vencord-ladybird.xpi
```

Options:
- `--tag <tag>`: Download `extension-chrome.zip` from `Vendicated/Vencord` releases (default: `devbuild`).
- `--zip <path>`: Convert a local `extension-chrome.zip`.
- `--out <path>`: Output `.xpi` path (default: `./vencord-ladybird.xpi`).
- `--id <gecko_id>`: Override `browser_specific_settings.gecko.id`.

## Config & DNR Rule Inspection

```bash
cd UI/WebApps
cargo run -- validate discord
cargo run -- emit-dnr discord
cargo run -- isolation discord
cargo run -- desktop-entry discord
cargo run -- targets discord
```

## Status

- Verified `tools/convert-vencord.sh` produces a clean **1.5 MB** `vencord-ladybird.xpi` from `Vendicated/Vencord` `devbuild` (`v1.15.23`) with valid DNR rules and `background.scripts`.
- Next step: wire `vencord-ladybird.xpi` + `discord/app.toml` into the Android/desktop app runner with `extensions.allow_unsigned = true` and WebRTC enabled.
