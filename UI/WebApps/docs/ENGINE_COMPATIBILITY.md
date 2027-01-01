# Ladybird Engine Compatibility Notes (Core Discoveries)

Findings verified directly against Ladybird's Rust WebExtensions implementation (`Libraries/LibWebView/Rust/src/web_extensions/`), discovered while integrating **YouTube** and **Discord + Vencord Web**.

## Supported Out of the Box

| Feature | Status | Location & Notes |
| --- | --- | --- |
| `content_scripts[].world: "MAIN"` | Supported | `manifest.rs:130-134, 1207-1216`; executes in the page's own JS realm (`ContentScripts.cpp:200-206`), allowing mods like Vencord to hook `webpackChunkdiscord_app` at `document_start`. |
| `content_scripts[].all_frames` & `match_about_blank` | Supported | `content_scripts.rs:38-45`; `blob:` and `data:` documents never match. Setting `match_origin_as_fallback` (even `false`) clears `match_about_blank`. |
| DNR `modifyHeaders` (`operation: "remove"` on `responseHeaders`) | Supported | `declarative_net_request.rs:261-323, 341-373, 479-484`; removes `content-security-policy` and `content-security-policy-report-only` case-insensitively. |
| DNR `modifyHeaders` (`operation: "set"` on `responseHeaders`) | Supported | Used by Vencord to set `content-type: text/css` on `raw.githubusercontent.com` stylesheets. |
| `storage.local` / `storage.sync` (local file) / `storage.session` | Supported | `storage.rs` (`storage.managed` is not implemented). |
| `scripting` (`executeScript` with `world: "MAIN"`, `insertCSS`/`removeCSS`) | Supported | `scripting.rs:25-27, 128-132`. |
| `response_filters` (`webRequest.filterResponseData`) | Supported | `response_filters.rs:575-697` exposes C FFI hooks for rewriting HTTP response bodies before page parsing (path to zero-reload ad/JSON stripping in Rust). |

## Required Adaptations & Caveats

1. **No MV3 `background.service_worker`:**
   - `manifest.rs:1093-1096` rejects manifests with only `background.service_worker`.
   - Fix: replace `"background": { "service_worker": "x.js" }` with `"background": { "scripts": ["x.js"] }`. (Verified on Vencord `v1.15.23`: its `service-worker.js` is 518 bytes and uses only `chrome.commands`, `chrome.tabs`, and `chrome.runtime`.)
2. **Unsigned extensions disabled by default:**
   - `extensions.allow_unsigned` defaults to `false` (`settings/config_variables.rs:162-165`). Must be enabled (`[plugins] allow_unsigned = true`) for bundled/adapted `.xpi` packages.
3. **Explicit `resourceTypes` required for `main_frame` DNR rules:**
   - `declarative_net_request.rs:755-757` skips `main_frame` if both `resourceTypes` and `excludedResourceTypes` are omitted. Rules stripping document CSP **must** include `"main_frame"` (and `"sub_frame"`).
4. **Host permissions required for DNR header modification:**
   - `Rules::patterns` (`declarative_net_request.rs:1068-1072`) skips `Kind::Headers` / `Kind::Redirect` rules unless the extension declares matching `host_permissions` (e.g., `*://*.discord.com/*`).
5. **No `data:` URL redirects in DNR:**
   - `declarative_net_request.rs:459-461, 696` rejects `data:` targets in `redirect.url` / `regexSubstitution`; use `redirect.extensionPath` for empty `200 OK` local stubs.
6. **No built-in battery/power config variables yet:**
   - `settings/config_variables.rs` has no timer/power throttling variables (only `debug.compositor.disable_high_dynamic_range_surfaces`, `debug.process.show_web_content_process_id`, and `debug.ui.show_tab_performance_monitor`), so `UI/WebApps/src/battery.rs` defines the policy contract for future engine hooks.
