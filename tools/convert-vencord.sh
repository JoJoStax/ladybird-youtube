#!/usr/bin/env bash
set -euo pipefail

# Reusable converter tool: adapts the official Vendicated/Vencord browser MV3
# extension (extension-chrome.zip) into a Ladybird-compatible .xpi package.
#
# Ladybird supports Vencord's content_scripts[].world = "MAIN" and MV3
# declarative_net_request modifyHeaders (CSP stripping) natively, and only needs:
#   1. background.service_worker -> background.scripts (Ladybird rejects service_worker-only)
#   2. browser_specific_settings.gecko.id for stable extension identity

TAG="devbuild"
LOCAL_ZIP=""
OUT_XPI="$(pwd)/vencord-ladybird.xpi"
GECKO_ID="vencord-ladybird@vendicated.dev"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --tag <tag>     GitHub release tag from Vendicated/Vencord (default: $TAG)
  --zip <path>    Use a local extension-chrome.zip instead of downloading
  --out <path>    Output .xpi path (default: $OUT_XPI)
  --id <gecko_id> Override browser_specific_settings.gecko.id (default: $GECKO_ID)
  -h, --help      Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag) TAG="$2"; shift 2 ;;
    --zip) LOCAL_ZIP="$2"; shift 2 ;;
    --out) OUT_XPI="$2"; shift 2 ;;
    --id) GECKO_ID="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
WORK_DIR="$TMP_DIR/ext"
mkdir -p "$WORK_DIR"

if [[ -n "$LOCAL_ZIP" ]]; then
  SRC_ZIP="$LOCAL_ZIP"
  [[ -f "$SRC_ZIP" ]] || { echo "Error: zip not found: $SRC_ZIP" >&2; exit 1; }
  echo "==> Using local Vencord zip: $SRC_ZIP"
else
  echo "==> Downloading Vendicated/Vencord release $TAG (extension-chrome.zip)..."
  gh release download "$TAG" -R Vendicated/Vencord --pattern 'extension-chrome.zip' -D "$TMP_DIR"
  SRC_ZIP="$TMP_DIR/extension-chrome.zip"
fi

echo "==> Extracting extension archive..."
unzip -q "$SRC_ZIP" -d "$WORK_DIR"

echo "==> Injecting lightweight Discord mobile layout adapter + load watchdog..."
cat > "$WORK_DIR/discord-mobile-adapter.js" <<'JS'
(() => {
  if (window.__lbDiscordMobileAdapterLoaded) return;
  window.__lbDiscordMobileAdapterLoaded = true;

  const STYLE_ID = "lb-dc-mobile-style";
  const BTN_ID = "lb-dc-nav-toggle";
  const BAR_ID = "lb-dc-recovery-bar";
  const NAV_OPEN_CLASS = "lb-dc-nav-open";
  const MOBILE_CLASS = "lb-dc-mobile";
  const READY_CLASS = "lb-dc-ready";
  const MOBILE_MAX_WIDTH = 800;
  const RETRY_KEY = "lb_dc_auto_reload_count";
  const MAX_AUTO_RELOADS = 2;

  const logs = (window.__lbDiscordLogs = window.__lbDiscordLogs || []);
  function logDebug(msg) {
    const line = `[${new Date().toISOString().slice(11, 23)}] ${msg}`;
    logs.push(line);
    if (logs.length > 120) logs.shift();
    try { console.log("[LB-DC]", line); } catch (_) {}
  }

  window.addEventListener("error", (ev) => {
    logDebug(`error: ${ev.message || "unknown"} @ ${ev.filename || ""}:${ev.lineno || 0}`);
  });
  window.addEventListener("unhandledrejection", (ev) => {
    const r = ev.reason;
    logDebug(`rejection: ${r && r.message ? r.message : String(r)}`);
  });

  function isMobileWidth() {
    const w = window.innerWidth || 0;
    const sw = (window.screen && window.screen.width) || 0;
    const eff = w > 0 && sw > 0 ? Math.min(w, sw) : (w || sw);
    return eff > 0 && eff <= MOBILE_MAX_WIDTH;
  }

  function isChannelContentUrl() {
    return /^\/channels\/[^/]+\/[^/]+/.test(location.pathname);
  }

  function isDiscordAppMounted() {
    const guilds = document.querySelector('nav[aria-label="Servers sidebar"], [class*="guilds_"]');
    const base = document.querySelector('[class*="base_"]');
    return !!(guilds && base);
  }

  function hasAnyVisibleContent() {
    const mount = document.getElementById("app-mount");
    if (!mount) return false;
    if (mount.children.length === 0) return false;
    const txt = (mount.innerText || "").trim();
    if (txt.length > 0) return true;
    return !!mount.querySelector("input, button, svg, img, nav, main");
  }

  function ensureViewportMeta() {
    const head = document.head || document.documentElement;
    if (!head) return;
    let meta = document.querySelector('meta[name="viewport"]');
    if (!meta) {
      meta = document.createElement("meta");
      meta.name = "viewport";
      head.appendChild(meta);
    }
    const desired = "width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover";
    if (meta.getAttribute("content") !== desired) {
      meta.setAttribute("content", desired);
    }
  }

  function ensureStyles() {
    if (document.getElementById(STYLE_ID)) return;
    const style = document.createElement("style");
    style.id = STYLE_ID;
    style.textContent = `
      html, body, #app-mount {
        overscroll-behavior-y: none !important;
      }

      /* Mobile layout rules ONLY apply after the real Discord shell (guilds + base) mounts,
         so login, splash, loading spinner, and error screens can NEVER be hidden into a grey screen. */
      @media (max-width: ${MOBILE_MAX_WIDTH}px) {
        html.${MOBILE_CLASS}.${READY_CLASS},
        html.${MOBILE_CLASS}.${READY_CLASS} body,
        html.${MOBILE_CLASS}.${READY_CLASS} #app-mount {
          width: 100vw !important;
          max-width: 100vw !important;
          overflow-x: hidden !important;
          overscroll-behavior-y: none !important;
          -webkit-text-size-adjust: 100%;
        }

        html.${MOBILE_CLASS}.${READY_CLASS} [class*="app_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="layers_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="layer_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="container_"] {
          max-width: 100vw !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS} [class*="base_"] {
          width: 100vw !important;
          max-width: 100vw !important;
          min-width: 0 !important;
          overflow-x: hidden !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) nav[aria-label="Servers sidebar"],
        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="guilds_"],
        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="sidebar_"],
        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="sidebarList_"] {
          display: none !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="chat_"],
        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="chatContent_"],
        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="content_"],
        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) main,
        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="callContainer_"],
        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="wrapper_"] {
          min-width: 0 !important;
          max-width: 100vw !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="chat_"],
        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="callContainer_"],
        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="page_"],
        html.${MOBILE_CLASS}.${READY_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="tabBody_"] {
          width: 100vw !important;
          flex: 1 1 100% !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} nav[aria-label="Servers sidebar"],
        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} [class*="guilds_"] {
          display: flex !important;
          width: 56px !important;
          min-width: 56px !important;
          max-width: 56px !important;
          flex: 0 0 56px !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} [class*="sidebar_"],
        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} [class*="sidebarList_"] {
          display: flex !important;
          flex-direction: column !important;
          width: calc(100vw - 56px) !important;
          min-width: 0 !important;
          max-width: calc(100vw - 56px) !important;
          flex: 1 1 auto !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} [class*="panels_"] {
          width: 100% !important;
          max-width: 100% !important;
          box-sizing: border-box !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} [class*="chat_"],
        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} [class*="callContainer_"],
        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} [class*="container_"] > main,
        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} [class*="peopleColumn_"],
        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} [class*="nowPlayingColumn_"] {
          display: none !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS} [class*="membersWrap_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="members_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="nowPlayingColumn_"] {
          display: none !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS} [class*="bottomControls_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="videoControls_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="actionButtons_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="controlSection_"] {
          max-width: 100vw !important;
          flex-wrap: wrap !important;
          gap: 6px !important;
          justify-content: center !important;
          box-sizing: border-box !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS} [class*="headerBar_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="title_"] {
          min-width: 0 !important;
          max-width: 100vw !important;
          padding-left: 52px !important;
          box-sizing: border-box !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} [class*="headerBar_"],
        html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} [class*="title_"] {
          padding-left: 8px !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS} [class*="toolbar_"] {
          flex-shrink: 1 !important;
          min-width: 0 !important;
          overflow-x: auto !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS} [class*="form_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="channelTextArea_"] {
          max-width: 100% !important;
          min-width: 0 !important;
          margin-left: 6px !important;
          margin-right: 6px !important;
          box-sizing: border-box !important;
        }

        html.${MOBILE_CLASS}.${READY_CLASS} [class*="standardSidebarView_"] {
          flex-direction: column !important;
          overflow-y: auto !important;
        }
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="sidebarRegion_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="contentRegion_"] {
          width: 100vw !important;
          max-width: 100vw !important;
          min-width: 0 !important;
          flex: 0 0 auto !important;
        }
        html.${MOBILE_CLASS}.${READY_CLASS} [role="dialog"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="modal_"],
        html.${MOBILE_CLASS}.${READY_CLASS} [class*="popout_"] {
          max-width: 96vw !important;
          max-height: 92vh !important;
          overflow-y: auto !important;
          box-sizing: border-box !important;
        }
      }

      #${BTN_ID} {
        display: none;
        position: fixed;
        top: calc(env(safe-area-inset-top, 0px) + 6px);
        left: 6px;
        z-index: 2147483640;
        width: 42px;
        height: 42px;
        border: none;
        border-radius: 12px;
        background: rgba(43, 45, 49, 0.90);
        color: #f2f3f5;
        font-size: 20px;
        line-height: 42px;
        text-align: center;
        padding: 0;
        cursor: pointer;
        box-shadow: 0 2px 6px rgba(0, 0, 0, 0.38);
        -webkit-tap-highlight-color: transparent;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} #${BTN_ID} {
        display: block;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}.${NAV_OPEN_CLASS} #${BTN_ID} {
        background: rgba(88, 101, 242, 0.94);
      }

      #${BAR_ID} {
        position: fixed;
        top: calc(env(safe-area-inset-top, 0px) + 12px);
        left: 12px;
        right: 12px;
        z-index: 2147483647;
        display: flex;
        align-items: center;
        gap: 8px;
        padding: 10px 12px;
        border-radius: 14px;
        background: #2b2d31;
        color: #f2f3f5;
        font: 14px/1.3 sans-serif;
        box-shadow: 0 4px 16px rgba(0, 0, 0, 0.45);
      }
      #${BAR_ID} button {
        border: none;
        border-radius: 8px;
        padding: 6px 10px;
        font-weight: 600;
        color: #fff;
        background: #5865f2;
        cursor: pointer;
      }
      #${BAR_ID} button.secondary {
        background: #4e5058;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  }

  function ensureToggleButton() {
    if (!document.body || document.getElementById(BTN_ID)) return;
    const btn = document.createElement("button");
    btn.id = BTN_ID;
    btn.type = "button";
    btn.setAttribute("aria-label", "Toggle servers and channels");
    btn.textContent = "☰";
    btn.addEventListener("click", (ev) => {
      ev.preventDefault();
      ev.stopPropagation();
      const root = document.documentElement;
      const open = root.classList.toggle(NAV_OPEN_CLASS);
      btn.textContent = open ? "✕" : "☰";
      logDebug(`nav toggle -> ${open ? "open" : "closed"}`);
    }, true);
    document.body.appendChild(btn);
  }

  function removeRecoveryBar() {
    const bar = document.getElementById(BAR_ID);
    if (bar) bar.remove();
  }

  function showRecoveryBar(reason) {
    if (!document.body || document.getElementById(BAR_ID)) return;
    const bar = document.createElement("div");
    bar.id = BAR_ID;
    const label = document.createElement("span");
    label.style.flex = "1";
    label.textContent = `Discord didn't finish loading (${reason}).`;

    const retryBtn = document.createElement("button");
    retryBtn.textContent = "Retry";
    retryBtn.onclick = () => {
      try { sessionStorage.setItem(RETRY_KEY, "0"); } catch (_) {}
      location.reload();
    };

    const copyBtn = document.createElement("button");
    copyBtn.className = "secondary";
    copyBtn.textContent = "Copy Log";
    copyBtn.onclick = () => {
      const report = [
        `url=${location.href}`,
        `ua=${navigator.userAgent}`,
        `viewport=${window.innerWidth}x${window.innerHeight} screen=${screen.width}x${screen.height}`,
        `readyState=${document.readyState} appMountKids=${(document.getElementById("app-mount")?.children.length ?? -1)}`,
        `vencord=${typeof window.Vencord}`,
        `---`,
        ...logs,
      ].join("\n");
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(report).then(() => { copyBtn.textContent = "Copied!"; }).catch(() => {
          window.prompt("Copy Discord debug log:", report);
        });
      } else {
        window.prompt("Copy Discord debug log:", report);
      }
    };

    bar.appendChild(label);
    bar.appendChild(retryBtn);
    bar.appendChild(copyBtn);
    document.body.appendChild(bar);
  }

  function runWatchdog(elapsedSec) {
    if (hasAnyVisibleContent()) {
      try { sessionStorage.setItem(RETRY_KEY, "0"); } catch (_) {}
      removeRecoveryBar();
      return;
    }
    let count = 0;
    try { count = parseInt(sessionStorage.getItem(RETRY_KEY) || "0", 10) || 0; } catch (_) {}
    logDebug(`watchdog(${elapsedSec}s): #app-mount empty, retries=${count}/${MAX_AUTO_RELOADS}`);
    if (count < MAX_AUTO_RELOADS) {
      try { sessionStorage.setItem(RETRY_KEY, String(count + 1)); } catch (_) {}
      location.reload();
    } else {
      showRecoveryBar(`empty after ${count} retries`);
    }
  }

  let lastPathname = location.pathname;

  function syncState(autoCloseOnRoute) {
    try {
      const root = document.documentElement;
      if (!root) return;
      ensureViewportMeta();
      ensureStyles();
      ensureToggleButton();

      const mobile = isMobileWidth();
      root.classList.toggle(MOBILE_CLASS, mobile);
      const ready = isDiscordAppMounted();
      root.classList.toggle(READY_CLASS, ready);
      if (ready) {
        removeRecoveryBar();
        try { sessionStorage.setItem(RETRY_KEY, "0"); } catch (_) {}
      }

      if (!mobile || !ready) {
        if (!mobile) root.classList.remove(NAV_OPEN_CLASS);
        return;
      }

      const pathnameChanged = location.pathname !== lastPathname;
      if (pathnameChanged) {
        lastPathname = location.pathname;
        logDebug(`route -> ${lastPathname}`);
      }

      if (autoCloseOnRoute || pathnameChanged) {
        if (isChannelContentUrl()) {
          root.classList.remove(NAV_OPEN_CLASS);
        } else if (location.pathname === "/channels/@me" || location.pathname.startsWith("/channels/")) {
          root.classList.add(NAV_OPEN_CLASS);
        }
      }

      const btn = document.getElementById(BTN_ID);
      if (btn) {
        btn.textContent = root.classList.contains(NAV_OPEN_CLASS) ? "✕" : "☰";
      }
    } catch (err) {
      logDebug(`syncState error: ${err && err.message ? err.message : String(err)}`);
    }
  }

  try {
    for (const method of ["pushState", "replaceState"]) {
      const orig = history[method];
      if (typeof orig === "function") {
        history[method] = function (...args) {
          const ret = orig.apply(this, args);
          setTimeout(() => syncState(true), 0);
          return ret;
        };
      }
    }
  } catch (err) {
    logDebug(`history hook failed: ${err && err.message ? err.message : String(err)}`);
  }

  document.addEventListener("click", (ev) => {
    try {
      if (!isMobileWidth()) return;
      const root = document.documentElement;
      if (!root.classList.contains(NAV_OPEN_CLASS)) return;
      const target = ev.target && ev.target.closest ? ev.target.closest('a[href*="/channels/"]') : null;
      if (target) {
        const href = target.getAttribute("href") || "";
        if (/^\/channels\/[^/]+\/[^/]+/.test(href)) {
          root.classList.remove(NAV_OPEN_CLASS);
          const btn = document.getElementById(BTN_ID);
          if (btn) btn.textContent = "☰";
        }
      }
    } catch (_) {}
  }, true);

  window.addEventListener("resize", () => syncState(false), { passive: true });
  window.addEventListener("orientationchange", () => syncState(false), { passive: true });
  window.addEventListener("popstate", () => syncState(true), { passive: true });
  window.addEventListener("hashchange", () => syncState(true), { passive: true });

  logDebug(`init url=${location.href} vw=${window.innerWidth}`);
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", () => syncState(true), { once: true });
  } else {
    syncState(true);
  }
  window.addEventListener("load", () => syncState(true), { once: true });
  [250, 800, 1800, 3500, 6000, 10000].forEach((ms) => setTimeout(() => syncState(false), ms));
  [9000, 16000].forEach((ms) => setTimeout(() => runWatchdog(ms / 1000), ms));
})();
JS

echo "==> Adapting manifest.json for Ladybird MV3..."
python3 - "$WORK_DIR/manifest.json" "$WORK_DIR/modifyResponseHeaders.json" "$GECKO_ID" <<'PY'
import json, sys, pathlib

manifest_path = pathlib.Path(sys.argv[1])
rules_path = pathlib.Path(sys.argv[2])
gecko_id = sys.argv[3]

manifest = json.loads(manifest_path.read_text(encoding="utf-8"))

# 1. Convert MV3 service_worker -> scripts (Ladybird rejects service_worker-only manifests).
bg = manifest.get("background", {})
if "service_worker" in bg and "scripts" not in bg:
    sw = bg.pop("service_worker")
    bg["scripts"] = [sw]
    manifest["background"] = bg
    print(f"    converted background.service_worker ({sw}) -> background.scripts")

# 2. Add stable Gecko/Ladybird extension identity.
bss = manifest.setdefault("browser_specific_settings", {})
gecko = bss.setdefault("gecko", {})
gecko["id"] = gecko_id
print(f"    set browser_specific_settings.gecko.id = {gecko_id}")

# 3. Verify DNR CSP rules include explicit resourceTypes for main_frame.
if rules_path.is_file():
    rules = json.loads(rules_path.read_text(encoding="utf-8"))
    for rule in rules:
        cond = rule.get("condition", {})
        action = rule.get("action", {})
        if action.get("type") == "modifyHeaders" and "resourceTypes" not in cond and "excludedResourceTypes" not in cond:
            raise SystemExit(f"Rule id={rule.get('id')} omits resourceTypes (Ladybird requires explicit main_frame opt-in)")
    print(f"    verified {len(rules)} DNR modifyHeaders rule(s)")

# 4. Register lightweight Discord desktop-to-mobile responsive layout adapter in MAIN world.
content_scripts = manifest.setdefault("content_scripts", [])
adapter_entry = {
    "matches": ["*://*.discord.com/*"],
    "js": ["discord-mobile-adapter.js"],
    "run_at": "document_start",
    "all_frames": False,
    "world": "MAIN",
}
if not any("discord-mobile-adapter.js" in cs.get("js", []) for cs in content_scripts):
    content_scripts.append(adapter_entry)
    print("    registered discord-mobile-adapter.js content script (world: MAIN)")

manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
PY

mkdir -p "$(dirname "$OUT_XPI")"
rm -f "$OUT_XPI"
(cd "$WORK_DIR" && zip -q -r "$OUT_XPI" .)

echo "==> Done: $OUT_XPI ($(du -h "$OUT_XPI" | awk '{print $1}'))"
echo "==> Enable extensions.allow_unsigned=true in Ladybird before loading this .xpi."
