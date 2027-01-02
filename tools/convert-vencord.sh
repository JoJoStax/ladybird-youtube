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

echo "==> Injecting lightweight Discord mobile layout adapter..."
cat > "$WORK_DIR/discord-mobile-adapter.js" <<'JS'
(() => {
  if (window.__lbDiscordMobileAdapterLoaded) return;
  window.__lbDiscordMobileAdapterLoaded = true;

  const STYLE_ID = "lb-dc-mobile-style";
  const BTN_ID = "lb-dc-nav-toggle";
  const NAV_OPEN_CLASS = "lb-dc-nav-open";
  const MOBILE_CLASS = "lb-dc-mobile";
  const MOBILE_MAX_WIDTH = 800;

  function isMobileWidth() {
    const w = window.innerWidth || 0;
    const sw = (window.screen && window.screen.width) || 0;
    const eff = w > 0 && sw > 0 ? Math.min(w, sw) : (w || sw);
    return eff > 0 && eff <= MOBILE_MAX_WIDTH;
  }

  function isChannelContentUrl() {
    const p = location.pathname;
    // Matches /channels/@me/<dmId> or /channels/<guildId>/<channelId>
    return /^\/channels\/[^/]+\/[^/]+/.test(p);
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

      @media (max-width: ${MOBILE_MAX_WIDTH}px) {
        html.${MOBILE_CLASS},
        html.${MOBILE_CLASS} body,
        html.${MOBILE_CLASS} #app-mount {
          width: 100vw !important;
          max-width: 100vw !important;
          overflow-x: hidden !important;
          overscroll-behavior-y: none !important;
          -webkit-text-size-adjust: 100%;
        }

        /* Keep app shell locked to viewport width */
        html.${MOBILE_CLASS} [class*="app_"],
        html.${MOBILE_CLASS} [class*="layers_"],
        html.${MOBILE_CLASS} [class*="layer_"],
        html.${MOBILE_CLASS} [class*="container_"] {
          max-width: 100vw !important;
        }

        html.${MOBILE_CLASS} [class*="base_"] {
          width: 100vw !important;
          max-width: 100vw !important;
          min-width: 0 !important;
          overflow-x: hidden !important;
        }

        /* Make main content / chat / voice stage fill full width when nav drawer is closed */
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) nav[aria-label="Servers sidebar"],
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="guilds_"],
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="sidebar_"],
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="sidebarList_"] {
          display: none !important;
        }

        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="chat_"],
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="chatContent_"],
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="content_"],
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) main,
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="callContainer_"],
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="wrapper_"] {
          min-width: 0 !important;
          max-width: 100vw !important;
        }

        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="chat_"],
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="callContainer_"],
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="page_"],
        html.${MOBILE_CLASS}:not(.${NAV_OPEN_CLASS}) [class*="tabBody_"] {
          width: 100vw !important;
          flex: 1 1 100% !important;
        }

        /* Nav open: show server rail (56px) + full-width channel/DM sidebar + bottom user/voice panels */
        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} nav[aria-label="Servers sidebar"],
        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} [class*="guilds_"] {
          display: flex !important;
          width: 56px !important;
          min-width: 56px !important;
          max-width: 56px !important;
          flex: 0 0 56px !important;
        }

        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} [class*="sidebar_"],
        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} [class*="sidebarList_"] {
          display: flex !important;
          flex-direction: column !important;
          width: calc(100vw - 56px) !important;
          min-width: 0 !important;
          max-width: calc(100vw - 56px) !important;
          flex: 1 1 auto !important;
        }

        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} [class*="panels_"] {
          width: 100% !important;
          max-width: 100% !important;
          box-sizing: border-box !important;
        }

        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} [class*="chat_"],
        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} [class*="callContainer_"],
        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} [class*="container_"] > main,
        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} [class*="peopleColumn_"],
        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} [class*="nowPlayingColumn_"] {
          display: none !important;
        }

        /* Hide right-side member list & friends activity column by default to save horizontal space */
        html.${MOBILE_CLASS} [class*="membersWrap_"],
        html.${MOBILE_CLASS} [class*="members_"],
        html.${MOBILE_CLASS} [class*="nowPlayingColumn_"] {
          display: none !important;
        }

        /* Voice / video call controls: wrap and fit cleanly within 100vw */
        html.${MOBILE_CLASS} [class*="bottomControls_"],
        html.${MOBILE_CLASS} [class*="videoControls_"],
        html.${MOBILE_CLASS} [class*="actionButtons_"],
        html.${MOBILE_CLASS} [class*="controlSection_"] {
          max-width: 100vw !important;
          flex-wrap: wrap !important;
          gap: 6px !important;
          justify-content: center !important;
          box-sizing: border-box !important;
        }

        html.${MOBILE_CLASS} [class*="headerBar_"],
        html.${MOBILE_CLASS} [class*="title_"] {
          min-width: 0 !important;
          max-width: 100vw !important;
          padding-left: 44px !important;
          box-sizing: border-box !important;
        }

        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} [class*="headerBar_"],
        html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} [class*="title_"] {
          padding-left: 8px !important;
        }

        html.${MOBILE_CLASS} [class*="toolbar_"] {
          flex-shrink: 1 !important;
          min-width: 0 !important;
          overflow-x: auto !important;
        }

        /* Message composer fits full width without clipping */
        html.${MOBILE_CLASS} [class*="form_"],
        html.${MOBILE_CLASS} [class*="channelTextArea_"] {
          max-width: 100% !important;
          min-width: 0 !important;
          margin-left: 6px !important;
          margin-right: 6px !important;
          box-sizing: border-box !important;
        }

        /* User Settings, modals, and popouts fit within viewport */
        html.${MOBILE_CLASS} [class*="standardSidebarView_"] {
          flex-direction: column !important;
          overflow-y: auto !important;
        }
        html.${MOBILE_CLASS} [class*="sidebarRegion_"],
        html.${MOBILE_CLASS} [class*="contentRegion_"] {
          width: 100vw !important;
          max-width: 100vw !important;
          min-width: 0 !important;
          flex: 0 0 auto !important;
        }
        html.${MOBILE_CLASS} [role="dialog"],
        html.${MOBILE_CLASS} [class*="modal_"],
        html.${MOBILE_CLASS} [class*="popout_"] {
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
      html.${MOBILE_CLASS} #${BTN_ID} {
        display: block;
      }
      html.${MOBILE_CLASS}.${NAV_OPEN_CLASS} #${BTN_ID} {
        background: rgba(88, 101, 242, 0.94);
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
    }, true);
    document.body.appendChild(btn);
  }

  let lastPathname = location.pathname;

  function syncState(autoCloseOnRoute) {
    const root = document.documentElement;
    if (!root) return;
    ensureViewportMeta();
    ensureStyles();
    ensureToggleButton();

    const mobile = isMobileWidth();
    root.classList.toggle(MOBILE_CLASS, mobile);
    if (!mobile) {
      root.classList.remove(NAV_OPEN_CLASS);
      return;
    }

    const pathnameChanged = location.pathname !== lastPathname;
    if (pathnameChanged) {
      lastPathname = location.pathname;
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
  }

  // Hook SPA history transitions so /app -> /channels/@me -> /channels/<guild>/<channel> always updates layout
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

  // Close drawer cleanly when tapping a channel/DM link inside the sidebar
  document.addEventListener("click", (ev) => {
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
  }, true);

  window.addEventListener("resize", () => syncState(false), { passive: true });
  window.addEventListener("orientationchange", () => syncState(false), { passive: true });
  window.addEventListener("popstate", () => syncState(true), { passive: true });
  window.addEventListener("hashchange", () => syncState(true), { passive: true });

  // Lightweight bounded retries while Discord mounts — zero MutationObserver overhead
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", () => syncState(true), { once: true });
  } else {
    syncState(true);
  }
  window.addEventListener("load", () => syncState(true), { once: true });
  [120, 450, 1200, 2600, 4500].forEach((ms) => setTimeout(() => syncState(false), ms));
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
