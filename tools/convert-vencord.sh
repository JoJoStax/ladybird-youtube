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

echo "==> Injecting Discord dc11 adapter (fixed bottom user bar, server/channels nav, Home->Friends, full swipes)..."
cat > "$WORK_DIR/discord-mobile-adapter.js" <<'JS'
(() => {
  if (window.__lbDiscordMobileAdapterLoaded) return;
  window.__lbDiscordMobileAdapterLoaded = true;

  const STYLE_ID = "lb-dc-mobile-style";
  const TOP_BAR_ID = "lb-dc-top-bar";
  const BAR_ID = "lb-dc-recovery-bar";
  const MOBILE_CLASS = "lb-dc-mobile";
  const READY_CLASS = "lb-dc-ready";
  const VIEW_ATTR = "data-lb-view";
  const DOM_ATTR = "data-lb-dom";
  // Above 900px (external display / desktop mode / landscape tablet), render native full desktop Discord untouched.
  const MOBILE_MAX_WIDTH = 900;
  const ADAPTER_BUILD = "dc14";
  const RETRY_KEY = "lb_dc_auto_reload_count";
  const VIEW_STORAGE_KEY = "lb_dc_last_view";
  const MAX_AUTO_RELOADS = 2;

  let currentView = "nav"; // "nav" | "chat" | "settings-nav" | "settings-content"
  try {
    const saved = sessionStorage.getItem(VIEW_STORAGE_KEY);
    if (saved === "chat" && /^\/channels\/[^/]+\/[^/]+/.test(location.pathname)) {
      currentView = "chat";
    }
  } catch (_) {}
  let lastMainView = currentView;
  let lastPathname = location.pathname;
  let lastPanelsEl = null;
  let panelsObserver = null;
  let lastPanelsHeight = -1;
  let activeSettingsTitle = "Settings";
  let showMembersInChat = false;
  let suppressAutoChatUntil = 0;
  let shellObserver = null;
  let shellObserveTimer = null;
  let observedSidebarEl = null;
  let observedTrackEl = null;
  let lastShellRefs = null;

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
    const w = document.documentElement.clientWidth || window.innerWidth || 0;
    return w > 0 && w <= MOBILE_MAX_WIDTH;
  }

  function isChannelContentUrl() {
    return /^\/channels\/[^/]+\/[^/]+/.test(location.pathname);
  }

  function isDmsRoot() {
    return location.pathname === "/channels/@me" || location.pathname === "/app" || location.pathname === "/";
  }

  function isSettingsOpen() {
    return !!document.querySelector('[class*="standardSidebarView_"]');
  }

  function hasAnyVisibleContent() {
    const mount = document.getElementById("app-mount");
    if (!mount || mount.children.length === 0) return false;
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
    const desired = "width=device-width, initial-scale=1.0, viewport-fit=cover";
    if (meta.getAttribute("content") !== desired) {
      meta.setAttribute("content", desired);
    }
  }

  function ensureStyles() {
    if (document.getElementById(STYLE_ID)) return;
    const style = document.createElement("style");
    style.id = STYLE_ID;
    style.textContent = `
      /* Theme-aware tokens mapped to Discord's own CSS variables so Discord/Vencord themes skin our bars */
      :root {
        --lb-bg: var(--background-floating, var(--bg-base-tertiary, #1e1f22));
        --lb-surface: var(--background-secondary, var(--bg-base-secondary, #2b2d31));
        --lb-accent: var(--brand-experiment, var(--brand-500, #5865f2));
        --lb-text: var(--text-normal, #f2f3f5);
        --lb-muted: var(--text-muted, #949ba4);
        --lb-border: var(--background-modifier-accent, rgba(255, 255, 255, 0.08));
        --lb-top-h: 48px;
        --lb-panels-h: 58px;
      }

      html, body, #app-mount {
        overscroll-behavior-y: none !important;
      }

      /* Strictly gated behind lb-dc-mobile AND lb-dc-ready so login, splash, and external desktop displays (>900px) are untouched */
      html.${MOBILE_CLASS}.${READY_CLASS},
      html.${MOBILE_CLASS}.${READY_CLASS} body,
      html.${MOBILE_CLASS}.${READY_CLASS} #app-mount {
        width: 100% !important;
        max-width: 100% !important;
        overflow-x: clip !important;
        -webkit-text-size-adjust: 100%;
      }

      /* Override Discord Visual Refresh desktop sizing variables on mobile */
      html.${MOBILE_CLASS}.${READY_CLASS},
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="base"] {
        --custom-guild-list-width: 68px !important;
        --custom-guild-sidebar-width: 100% !important;
        --custom-app-panels-height: 0px !important;
        --custom-app-top-bar-height: 0px !important;
      }

      /* Hide Visual Refresh desktop titlebar & resize handle (our #lb-dc-top-bar replaces it) */
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="base"] > [class*="bar_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="sidebarResizeHandle_"] {
        display: none !important;
      }

      /* Lock layers_ strictly to [topBar .. bottomPanels] even when Discord uses position:relative */
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="app_"] > [class*="layers_"] {
        position: absolute !important;
        left: 0 !important;
        right: 0 !important;
        top: var(--lb-top-h) !important;
        bottom: var(--lb-panels-h) !important;
        height: auto !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}^="settings-"] [class*="app_"] > [class*="layers_"] {
        top: var(--lb-top-h) !important;
        bottom: 0 !important;
      }

      /* Neutralize fixed-position containing block properties on ancestors of panels_ */
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-panels-ancestor="true"] {
        transform: none !important;
        translate: none !important;
        rotate: none !important;
        scale: none !important;
        filter: none !important;
        backdrop-filter: none !important;
        contain: none !important;
        perspective: none !important;
        will-change: auto !important;
      }

      /* ---- Dynamic Top Bar ---- */
      #${TOP_BAR_ID} {
        display: none;
        position: fixed;
        top: 0;
        left: 0;
        right: 0;
        height: var(--lb-top-h);
        z-index: 210;
        background: var(--lb-surface);
        border-bottom: 1px solid var(--lb-border);
        color: var(--lb-text);
        align-items: center;
        gap: 8px;
        padding: 0 10px;
        box-sizing: border-box;
        font: 600 16px/1.2 sans-serif;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} #${TOP_BAR_ID} {
        display: flex;
      }
      #${TOP_BAR_ID} button {
        border: none;
        border-radius: 10px;
        background: transparent;
        color: var(--lb-text);
        height: 36px;
        padding: 0 10px;
        font: 600 14px/1 sans-serif;
        display: inline-flex;
        align-items: center;
        justify-content: center;
        cursor: pointer;
        flex: 0 0 auto;
        -webkit-tap-highlight-color: transparent;
      }
      #${TOP_BAR_ID} button.lb-top-pill {
        background: var(--lb-bg);
        color: var(--lb-text);
        font-size: 13px;
        padding: 0 12px;
      }
      #${TOP_BAR_ID} .lb-top-title {
        flex: 1 1 auto;
        min-width: 0;
        overflow: hidden;
        text-overflow: ellipsis;
        white-space: nowrap;
        font-weight: 700;
        font-size: 16px;
      }

      /* ---- Always-visible bottom user bar (strict column stack + zero horizontal overflow on 360-412px) ---- */
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] {
        display: flex !important;
        flex-direction: column !important;
        align-items: stretch !important;
        position: fixed !important;
        left: 0 !important;
        right: 0 !important;
        bottom: 0 !important;
        top: auto !important;
        width: 100% !important;
        min-width: 0 !important;
        max-width: 100% !important;
        max-height: 34vh !important;
        overflow-x: hidden !important;
        overflow-y: auto !important;
        margin: 0 !important;
        padding: 0 !important;
        border-radius: 0 !important;
        border-top: 1px solid var(--lb-border) !important;
        box-sizing: border-box !important;
        transform: none !important;
        z-index: 200 !important;
        pointer-events: auto !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}^="settings-"] [data-lb-role="panels"] {
        display: none !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] > * {
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        margin-left: 0 !important;
        margin-right: 0 !important;
        box-sizing: border-box !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="user-panel"],
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] > [class*="container_"] {
        display: flex !important;
        flex-direction: row !important;
        flex-wrap: nowrap !important;
        align-items: center !important;
        justify-content: space-between !important;
        gap: 4px !important;
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        min-height: 52px !important;
        height: auto !important;
        padding: 6px 8px !important;
        margin: 0 !important;
        box-sizing: border-box !important;
        overflow: hidden !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="avatarWrapper_"] {
        display: flex !important;
        align-items: center !important;
        flex: 1 1 0% !important;
        min-width: 0 !important;
        max-width: 100% !important;
        margin: 0 !important;
        padding: 2px 4px 2px 0 !important;
        overflow: hidden !important;
        box-sizing: border-box !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="avatarWrapper_"] > [class*="avatar_"] {
        flex: 0 0 auto !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="nameTag_"] {
        flex: 1 1 0% !important;
        min-width: 0 !important;
        max-width: 100% !important;
        overflow: hidden !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="nameTag_"] > *,
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="panelTitleContainer_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="panelSubtextContainer_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="nameTag_"] [class*="title_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="nameTag_"] [class*="subtext_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="nameTag_"] [class*="hovered_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="nameTag_"] [class*="default_"] {
        min-width: 0 !important;
        max-width: 100% !important;
        overflow: hidden !important;
        text-overflow: ellipsis !important;
        white-space: nowrap !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="buttons_"] {
        display: flex !important;
        flex-direction: row !important;
        flex-wrap: nowrap !important;
        align-items: center !important;
        justify-content: flex-end !important;
        flex: 0 0 auto !important;
        gap: 2px !important;
        margin: 0 0 0 auto !important;
        padding: 0 !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="buttons_"] > * {
        flex-shrink: 0 !important;
        min-width: 0 !important;
        margin: 0 !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="connection_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [data-lb-role="panels"] [class*="activityPanel_"] {
        min-width: 0 !important;
        max-width: 100% !important;
        box-sizing: border-box !important;
      }

      /* ---- View: nav (Servers rail + Channels/DMs list, full viewport width & height) ---- */
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="page"] {
        display: none !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"][${DOM_ATTR}="refresh"] [data-lb-role="base"] {
        display: flex !important;
        flex-direction: column !important;
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        height: 100% !important;
        flex: 1 1 100% !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"][${DOM_ATTR}="classic"] [data-lb-role="base"] {
        display: flex !important;
        flex-direction: column !important;
        width: calc(100% - 68px) !important;
        max-width: calc(100% - 68px) !important;
        min-width: 0 !important;
        height: 100% !important;
        flex: 1 1 auto !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="track"] {
        display: flex !important;
        flex-direction: row !important;
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        height: 100% !important;
        flex: 1 1 100% !important;
        overflow: hidden !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"][${DOM_ATTR}="refresh"] [data-lb-role="sidebar"] {
        display: flex !important;
        flex-direction: row !important;
        flex-wrap: nowrap !important;
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        height: 100% !important;
        flex: 1 1 100% !important;
        margin: 0 !important;
        padding: 0 !important;
        overflow: visible !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"][${DOM_ATTR}="classic"] [data-lb-role="sidebar"] {
        display: flex !important;
        flex-direction: column !important;
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        height: 100% !important;
        flex: 1 1 100% !important;
        margin: 0 !important;
        padding: 0 !important;
        overflow: visible !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="guilds"] {
        display: flex !important;
        flex-direction: column !important;
        width: 68px !important;
        min-width: 68px !important;
        max-width: 68px !important;
        height: 100% !important;
        flex: 0 0 68px !important;
        margin: 0 !important;
        padding: 0 !important;
        overflow: hidden !important;
        box-sizing: border-box !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="guilds"] [class*="tree_"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="guilds"] [class*="scroller_"] {
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        box-sizing: border-box !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"][${DOM_ATTR}="refresh"] [data-lb-role="channels"] {
        display: flex !important;
        flex-direction: column !important;
        width: calc(100% - 68px) !important;
        max-width: calc(100% - 68px) !important;
        min-width: 0 !important;
        height: 100% !important;
        flex: 1 1 0% !important;
        margin: 0 !important;
        padding: 0 !important;
        overflow: hidden !important;
        box-sizing: border-box !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"][${DOM_ATTR}="classic"] [data-lb-role="channels"] {
        display: flex !important;
        flex-direction: column !important;
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        height: 100% !important;
        flex: 1 1 100% !important;
        margin: 0 !important;
        padding: 0 !important;
        overflow: hidden !important;
        box-sizing: border-box !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="channels"] > *,
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="channels"] [class*="privateChannels_"] {
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        height: 100% !important;
        flex: 1 1 100% !important;
        box-sizing: border-box !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="channels"] [class*="scroller_"] {
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        box-sizing: border-box !important;
      }

      /* ---- View: chat (full-screen DM / Channel / Friends / Voice call) ---- */
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="guilds"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="channels"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] nav[aria-label="Servers sidebar"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [class*="guilds_"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [class*="sidebarList_"] {
        display: none !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="sidebar"] {
        width: 0 !important;
        min-width: 0 !important;
        max-width: 0 !important;
        flex: 0 0 0 !important;
        padding: 0 !important;
        margin: 0 !important;
        border: none !important;
        overflow: visible !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [class*="app_"] > [class*="layers_"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="base"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="track"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="page"] {
        display: flex !important;
        overflow-x: clip !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="base"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="track"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="page"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="page"] [class*="chat_"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="page"] [class*="peopleColumn_"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="page"] [class*="tabBody_"] {
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        height: 100% !important;
        flex: 1 1 100% !important;
      }

      /* Hide right-side member list / Active Now column unless toggled via top bar */
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"]:not(.lb-dc-show-members) [data-lb-role="page"] [class*="membersWrap_"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"]:not(.lb-dc-show-members) [data-lb-role="page"] [class*="nowPlayingColumn_"] {
        display: none !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"].lb-dc-show-members [data-lb-role="page"] [class*="chatContent_"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"].lb-dc-show-members [data-lb-role="page"] [class*="peopleColumn_"] {
        display: none !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"].lb-dc-show-members [data-lb-role="page"] [class*="membersWrap_"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"].lb-dc-show-members [data-lb-role="page"] [class*="members_"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"].lb-dc-show-members [data-lb-role="page"] [class*="nowPlayingColumn_"] {
        display: flex !important;
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        flex: 1 1 100% !important;
      }

      /* Toolbar / composer / voice call controls fit cleanly */
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="toolbar_"] {
        flex-shrink: 1 !important;
        min-width: 0 !important;
        overflow-x: auto !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="form_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="channelTextArea_"] {
        width: auto !important;
        max-width: calc(100% - 12px) !important;
        min-width: 0 !important;
        margin-left: 6px !important;
        margin-right: 6px !important;
        box-sizing: border-box !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="callContainer_"] {
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="bottomControls_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="videoControls_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="actionButtons_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="controlSection_"] {
        max-width: 100% !important;
        flex-wrap: wrap !important;
        gap: 6px !important;
        justify-content: center !important;
        box-sizing: border-box !important;
      }

      /* ---- Two-pane User & Vencord Settings ---- */
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="standardSidebarView_"] {
        width: 100% !important;
        max-width: 100% !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="settings-nav"] [class*="sidebarRegion_"] {
        display: flex !important;
        width: 100% !important;
        max-width: 100% !important;
        flex: 1 1 100% !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="settings-nav"] [class*="contentRegion_"] {
        display: none !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="settings-content"] [class*="sidebarRegion_"] {
        display: none !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="settings-content"] [class*="contentRegion_"] {
        display: flex !important;
        width: 100% !important;
        max-width: 100% !important;
        flex: 1 1 100% !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="contentColumn_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="customColumn_"] {
        max-width: 100% !important;
        min-width: 0 !important;
        padding-left: 12px !important;
        padding-right: 12px !important;
        box-sizing: border-box !important;
      }

      html.${MOBILE_CLASS}.${READY_CLASS} [role="dialog"] {
        max-width: 96% !important;
        max-height: 92% !important;
        overflow-y: auto !important;
        box-sizing: border-box !important;
      }

      #${BAR_ID} {
        position: fixed;
        top: calc(var(--lb-top-h) + 8px);
        left: 12px;
        right: 12px;
        z-index: 2147483647;
        display: flex;
        align-items: center;
        gap: 8px;
        padding: 10px 12px;
        border-radius: 14px;
        background: var(--lb-surface);
        color: var(--lb-text);
        font: 14px/1.3 sans-serif;
        box-shadow: 0 4px 16px rgba(0, 0, 0, 0.45);
      }
      #${BAR_ID} button {
        border: none;
        border-radius: 8px;
        padding: 6px 10px;
        font-weight: 600;
        color: #fff;
        background: var(--lb-accent);
        cursor: pointer;
      }
      #${BAR_ID} button.secondary {
        background: #4e5058;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  }

  function clearShellTags() {
    for (const el of document.querySelectorAll("[data-lb-role]")) el.removeAttribute("data-lb-role");
    for (const el of document.querySelectorAll("[data-lb-panels-ancestor]")) el.removeAttribute("data-lb-panels-ancestor");
  }

  function measurePanelsHeight(panelsEl) {
    if (!panelsEl) return;
    const h = Math.ceil(panelsEl.getBoundingClientRect().height);
    if (h <= 0) return;
    const maxH = Math.floor((window.innerHeight || 800) * 0.34);
    const clamped = Math.max(0, Math.min(h, maxH));
    if (clamped !== lastPanelsHeight) {
      lastPanelsHeight = clamped;
      document.documentElement.style.setProperty("--lb-panels-h", `${clamped}px`);
    }
  }

  function attachPanelsObserver(panelsEl) {
    if (panelsEl === lastPanelsEl) {
      if (panelsEl) measurePanelsHeight(panelsEl);
      return;
    }
    if (panelsObserver) {
      try { panelsObserver.disconnect(); } catch (_) {}
      panelsObserver = null;
    }
    lastPanelsEl = panelsEl;
    if (!panelsEl) return;
    measurePanelsHeight(panelsEl);
    if (typeof ResizeObserver === "function") {
      panelsObserver = new ResizeObserver(() => measurePanelsHeight(panelsEl));
      panelsObserver.observe(panelsEl);
    }
  }

  function attachShellObserver(sidebarEl, trackEl) {
    if (sidebarEl === observedSidebarEl && trackEl === observedTrackEl) return;
    if (shellObserver) { try { shellObserver.disconnect(); } catch (_) {} shellObserver = null; }
    observedSidebarEl = sidebarEl;
    observedTrackEl = trackEl;
    if (typeof MutationObserver !== "function") return;
    shellObserver = new MutationObserver(() => {
      if (shellObserveTimer) return;
      shellObserveTimer = setTimeout(() => {
        shellObserveTimer = null;
        syncState(false);
      }, 30);
    });
    if (sidebarEl) shellObserver.observe(sidebarEl, { childList: true });
    if (trackEl && trackEl !== sidebarEl) shellObserver.observe(trackEl, { childList: true });
  }

  function tagShellElements() {
    const panelsEl = document.querySelector('section[class*="panels_"], [class*="panels_"]');
    const guildsEl = document.querySelector('nav[aria-label="Servers sidebar"]') ||
      (document.querySelector('[data-list-id="guildsnav"]')?.closest('nav, [class*="guilds_"]')) ||
      document.querySelector('[class*="guilds_"]');
    if (!panelsEl || !guildsEl) return false;

    const sidebarEl = panelsEl.closest('[class*="sidebar_"]');
    if (!sidebarEl) return false;

    const isRefresh = sidebarEl.contains(guildsEl);
    document.documentElement.setAttribute(DOM_ATTR, isRefresh ? "refresh" : "classic");

    let channelsEl = null;
    if (isRefresh) {
      channelsEl = sidebarEl.querySelector('[class*="sidebarList_"]');
    }
    if (!channelsEl) {
      for (const child of sidebarEl.children) {
        if (child === panelsEl || child === guildsEl || child.contains(panelsEl) || child.contains(guildsEl)) continue;
        if (child.matches && child.matches('style, script, [class*="sidebarResizeHandle_"]')) continue;
        channelsEl = child;
        break;
      }
    }

    const trackEl = sidebarEl.parentElement;
    let pageEl = null;
    if (trackEl) {
      const candidates = Array.from(trackEl.children).filter((child) => {
        if (child === sidebarEl || child === guildsEl) return false;
        if (child.tagName === "STYLE" || child.tagName === "SCRIPT") return false;
        if (child.matches && child.matches('[class*="bar_"], [class*="notice_"], [class*="sidebarResizeHandle_"]')) return false;
        return true;
      });
      pageEl =
        candidates.find((c) => c.matches && c.matches('[class*="page_"], [class*="chat_"]')) ||
        candidates.find((c) => c.querySelector && c.querySelector('main, [class*="chat_"], [class*="peopleColumn_"], [class*="tabBody_"], [class*="callContainer_"]')) ||
        candidates[0] ||
        null;
    }
    const baseEl = trackEl ? trackEl.closest('[class*="base_"]') : null;
    const avatarWrap = panelsEl.querySelector('[class*="avatarWrapper_"]');
    const userPanelEl = avatarWrap ? (avatarWrap.closest('[class*="container_"]') || avatarWrap.parentElement) : null;

    const sameRefs = lastShellRefs &&
      lastShellRefs.panelsEl === panelsEl &&
      lastShellRefs.userPanelEl === userPanelEl &&
      lastShellRefs.guildsEl === guildsEl &&
      lastShellRefs.sidebarEl === sidebarEl &&
      lastShellRefs.channelsEl === channelsEl &&
      lastShellRefs.trackEl === trackEl &&
      lastShellRefs.pageEl === pageEl &&
      lastShellRefs.baseEl === baseEl;
    if (sameRefs) {
      return true;
    }
    lastShellRefs = { panelsEl, userPanelEl, guildsEl, sidebarEl, channelsEl, trackEl, pageEl, baseEl };

    clearShellTags();
    panelsEl.setAttribute("data-lb-role", "panels");
    if (userPanelEl && userPanelEl !== panelsEl) userPanelEl.setAttribute("data-lb-role", "user-panel");
    guildsEl.setAttribute("data-lb-role", "guilds");
    sidebarEl.setAttribute("data-lb-role", "sidebar");
    if (channelsEl) channelsEl.setAttribute("data-lb-role", "channels");
    if (trackEl) trackEl.setAttribute("data-lb-role", "track");
    if (pageEl) pageEl.setAttribute("data-lb-role", "page");
    if (baseEl && baseEl !== trackEl) baseEl.setAttribute("data-lb-role", "base");

    const appMount = document.getElementById("app-mount");
    let anc = panelsEl.parentElement;
    while (anc && anc !== document.documentElement) {
      anc.setAttribute("data-lb-panels-ancestor", "true");
      if (anc === appMount) break;
      anc = anc.parentElement;
    }

    attachPanelsObserver(panelsEl);
    attachShellObserver(sidebarEl, trackEl);
    return true;
  }

  function cleanDocTitle() {
    return (document.title || "").replace(/^\(\d+\)\s*/, "").replace(/\s*\|\s*Discord\s*$/i, "").replace(/^Discord\s*$/i, "").trim();
  }

  function computeTopTitle() {
    if (currentView === "settings-nav") return "Settings";
    if (currentView === "settings-content") return activeSettingsTitle || "Settings";
    if (currentView === "nav") {
      if (isDmsRoot() || location.pathname.startsWith("/channels/@me")) {
        return "Direct Messages";
      }
      const hdr = document.querySelector('[data-lb-role="channels"] header h1, [data-lb-role="channels"] header h2, [data-lb-role="channels"] [class*="name_"]');
      if (hdr && hdr.textContent && hdr.textContent.trim()) return hdr.textContent.trim();
      return cleanDocTitle() || "Servers";
    }
    if (showMembersInChat) return isDmsRoot() ? "Active Now" : "Members";
    const hdr = document.querySelector('[data-lb-role="page"] h1, [data-lb-role="page"] [class*="headerBar_"] h2');
    if (hdr && hdr.textContent && hdr.textContent.trim()) return hdr.textContent.trim();
    if (location.pathname === "/channels/@me") return "Friends";
    return cleanDocTitle() || "Chat";
  }

  function ensureTopBar() {
    if (!document.body || document.getElementById(TOP_BAR_ID)) return;
    const bar = document.createElement("header");
    bar.id = TOP_BAR_ID;

    const leftBtn = document.createElement("button");
    leftBtn.type = "button";
    leftBtn.id = "lb-top-left";
    leftBtn.tabIndex = -1;
    leftBtn.addEventListener("mousedown", (ev) => ev.preventDefault(), true);
    leftBtn.addEventListener("click", (ev) => {
      ev.preventDefault();
      ev.stopPropagation();
      if (currentView === "settings-content") setView("settings-nav");
      else if (currentView === "settings-nav") {
        const closeBtn = document.querySelector('[class*="closeButton_"], [aria-label="Close"]');
        if (closeBtn) closeBtn.click();
        setView(lastMainView);
      } else if (currentView === "chat") {
        if (showMembersInChat) {
          showMembersInChat = false;
          document.documentElement.classList.remove("lb-dc-show-members");
          updateTopBar();
        } else {
          setView("nav");
        }
      }
    }, true);

    const title = document.createElement("div");
    title.className = "lb-top-title";
    title.id = "lb-top-title";

    const rightBtn = document.createElement("button");
    rightBtn.type = "button";
    rightBtn.id = "lb-top-right";
    rightBtn.className = "lb-top-pill";
    rightBtn.addEventListener("click", (ev) => {
      ev.preventDefault();
      ev.stopPropagation();
      if (currentView === "nav") {
        setView("chat");
      } else if (currentView === "chat") {
        showMembersInChat = !showMembersInChat;
        document.documentElement.classList.toggle("lb-dc-show-members", showMembersInChat);
        if (showMembersInChat) {
          const hasMembers = !!document.querySelector('[data-lb-role="page"] [class*="membersWrap_"], [data-lb-role="page"] [class*="nowPlayingColumn_"]');
          if (!hasMembers) {
            const showBtn = document.querySelector('[aria-label="Show Member List"]');
            if (showBtn) showBtn.click();
          }
        }
        updateTopBar();
      }
    }, true);

    bar.appendChild(leftBtn);
    bar.appendChild(title);
    bar.appendChild(rightBtn);
    document.body.appendChild(bar);
    updateTopBar();
  }

  function updateTopBar() {
    const leftBtn = document.getElementById("lb-top-left");
    const titleEl = document.getElementById("lb-top-title");
    const rightBtn = document.getElementById("lb-top-right");
    if (!leftBtn || !titleEl || !rightBtn) return;

    titleEl.textContent = computeTopTitle();

    if (currentView === "nav") {
      leftBtn.style.display = "none";
      if (isChannelContentUrl()) {
        rightBtn.style.display = "inline-flex";
        rightBtn.textContent = "Chat →";
      } else {
        rightBtn.style.display = "none";
      }
    } else if (currentView === "chat") {
      leftBtn.style.display = "inline-flex";
      leftBtn.textContent = "←";
      rightBtn.style.display = "inline-flex";
      if (isDmsRoot()) {
        rightBtn.textContent = showMembersInChat ? "Friends" : "Active";
      } else {
        rightBtn.textContent = showMembersInChat ? "Chat" : "Members";
      }
    } else {
      leftBtn.style.display = "inline-flex";
      leftBtn.textContent = "←";
      rightBtn.style.display = "none";
    }
  }

  function resetHorizontalScroll() {
    try {
      window.scrollTo(0, window.scrollY || 0);
      const targets = [
        document.documentElement,
        document.body,
        document.getElementById("app-mount"),
        ...document.querySelectorAll('[class*="layers_"], [data-lb-role="base"], [data-lb-role="track"], [data-lb-role="page"]'),
      ];
      for (const el of targets) {
        if (el && el.scrollLeft) el.scrollLeft = 0;
      }
    } catch (_) {}
  }

  function setView(view, reason) {
    if (view === "nav" || view === "chat") {
      lastMainView = view;
      try { sessionStorage.setItem(VIEW_STORAGE_KEY, view); } catch (_) {}
    }
    if (view !== "chat") {
      showMembersInChat = false;
      document.documentElement.classList.remove("lb-dc-show-members");
    }
    if (currentView !== view) {
      logDebug(`setView ${currentView} -> ${view}${reason ? " (" + reason + ")" : ""}`);
    }
    currentView = view;
    const root = document.documentElement;
    if (root) root.setAttribute(VIEW_ATTR, view);
    updateTopBar();
    if (view === "chat") resetHorizontalScroll();
    if (lastPanelsEl) requestAnimationFrame(() => measurePanelsHeight(lastPanelsEl));
  }

  // Real full-screen horizontal swipes like Discord Mobile (ignores horizontal scrollers)
  let swipeStartX = -1;
  let swipeStartY = -1;
  let swipeStartTime = 0;
  let swipeActive = false;
  let maxViewportHeight = window.innerHeight || 0;

  function isKeyboardLikelyOpen() {
    const h = window.innerHeight || 0;
    if (h > maxViewportHeight) maxViewportHeight = h;
    return maxViewportHeight > 0 && (maxViewportHeight - h) > 120;
  }

  function isInsideHorizontalScroller(el) {
    let cur = el && el.nodeType === 3 ? el.parentElement : el;
    while (cur && cur !== document.body) {
      if (cur.scrollWidth > cur.clientWidth + 12) {
        try {
          const ox = getComputedStyle(cur).overflowX;
          if (ox === "auto" || ox === "scroll") return true;
        } catch (_) {}
      }
      cur = cur.parentElement;
    }
    return false;
  }

  function isEditableEl(el) {
    if (!el) return false;
    if (el.nodeType === 3) el = el.parentElement;
    if (!el) return false;
    if (el.isContentEditable) return true;
    return !!(el.closest && el.closest('input, textarea, [contenteditable=""], [contenteditable="true"], [role="textbox"], [data-slate-editor="true"], [class*="channelTextArea_"], [class*="editor_"]'));
  }

  function resetSwipe() {
    swipeActive = false;
    swipeStartX = -1;
    swipeStartY = -1;
    swipeStartTime = 0;
  }

  document.addEventListener("touchcancel", resetSwipe, { passive: true });
  document.addEventListener("scroll", resetSwipe, { capture: true, passive: true });
  document.addEventListener("keydown", resetSwipe, { passive: true });
  document.addEventListener("input", resetSwipe, { passive: true });
  document.addEventListener("focusin", () => {
    resetSwipe();
    if (currentView === "chat") setTimeout(resetHorizontalScroll, 0);
  }, true);
  document.addEventListener("focusout", resetSwipe, true);

  document.addEventListener("touchmove", (ev) => {
    if (!swipeActive || !ev.touches || ev.touches.length !== 1) return;
    const t = ev.touches[0];
    const adx = Math.abs(t.clientX - swipeStartX);
    const ady = Math.abs(t.clientY - swipeStartY);
    if (ady > 24 || ady > adx) resetSwipe();
  }, { passive: true });

  // Only allow swipe-left in nav -> chat; chat -> nav uses the top-left <- button so typing/scrolling NEVER drags back to nav.
  document.addEventListener("touchstart", (ev) => {
    if (currentView !== "nav") { resetSwipe(); return; }
    if (!isMobileWidth() || !ev.touches || ev.touches.length !== 1) { resetSwipe(); return; }
    if (isKeyboardLikelyOpen() || isEditableEl(ev.target) || isEditableEl(document.activeElement)) { resetSwipe(); return; }
    if (isInsideHorizontalScroller(ev.target)) { resetSwipe(); return; }
    const t = ev.touches[0];
    swipeStartX = t.clientX;
    swipeStartY = t.clientY;
    swipeStartTime = Date.now();
    swipeActive = true;
  }, { passive: true });

  document.addEventListener("touchend", (ev) => {
    if (!swipeActive || currentView !== "nav" || !ev.changedTouches || ev.changedTouches.length !== 1) {
      resetSwipe();
      return;
    }
    const elapsed = Date.now() - swipeStartTime;
    const t = ev.changedTouches[0];
    const dx = t.clientX - swipeStartX;
    const dy = Math.abs(t.clientY - swipeStartY);
    resetSwipe();
    if (elapsed > 450) return;
    if (dx <= -84 && Math.abs(dx) >= dy * 2.0 && isChannelContentUrl()) {
      setView("chat", "nav-swipe");
    }
  }, { passive: true });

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
        `build=${ADAPTER_BUILD} view=${currentView} dom=${document.documentElement.getAttribute(DOM_ATTR)} panelsH=${lastPanelsHeight}`,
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

  window.__lbDiscordHandleBack = () => {
    if (!isMobileWidth()) return false;
    if (currentView === "settings-content") { setView("settings-nav"); return true; }
    if (currentView === "settings-nav") {
      const closeBtn = document.querySelector('[class*="closeButton_"], [aria-label="Close"]');
      if (closeBtn) closeBtn.click();
      setView(lastMainView);
      return true;
    }
    if (currentView === "chat") {
      if (showMembersInChat) {
        showMembersInChat = false;
        document.documentElement.classList.remove("lb-dc-show-members");
        updateTopBar();
      } else {
        setView("nav");
      }
      return true;
    }
    return false;
  };

  function syncState(autoSwitchOnRoute) {
    try {
      const root = document.documentElement;
      if (!root) return;
      ensureViewportMeta();
      ensureStyles();
      ensureTopBar();

      const vw = document.documentElement.clientWidth || window.innerWidth || 0;
      if (vw <= 0) return;
      const vh = window.innerHeight || 0;
      if (vh > maxViewportHeight) maxViewportHeight = vh;
      const mobile = vw <= MOBILE_MAX_WIDTH;
      root.classList.toggle(MOBILE_CLASS, mobile);
      if (!mobile) {
        root.classList.remove(READY_CLASS, "lb-dc-show-members");
        root.removeAttribute(VIEW_ATTR);
        root.removeAttribute(DOM_ATTR);
        root.style.removeProperty("--lb-panels-h");
        if (panelsObserver) { try { panelsObserver.disconnect(); } catch (_) {} panelsObserver = null; lastPanelsEl = null; lastPanelsHeight = -1; }
        if (shellObserver) { try { shellObserver.disconnect(); } catch (_) {} shellObserver = null; observedSidebarEl = null; observedTrackEl = null; }
        lastShellRefs = null;
        clearShellTags();
        return;
      }

      const tagged = tagShellElements();
      if (!tagged) {
        // Once mounted on mobile, don't strip READY_CLASS on transient re-renders (prevents flashing desktop left sidebar)
        return;
      }
      root.classList.add(READY_CLASS);

      removeRecoveryBar();
      try { sessionStorage.setItem(RETRY_KEY, "0"); } catch (_) {}

      const settingsOpen = isSettingsOpen();
      if (settingsOpen && currentView !== "settings-nav" && currentView !== "settings-content") {
        setView("settings-nav");
        return;
      }
      if (!settingsOpen && (currentView === "settings-nav" || currentView === "settings-content")) {
        setView(lastMainView);
        return;
      }

      const pathnameChanged = location.pathname !== lastPathname;
      if (pathnameChanged) {
        lastPathname = location.pathname;
        logDebug(`route -> ${lastPathname}`);
      }
      if (autoSwitchOnRoute && pathnameChanged && isChannelContentUrl() && Date.now() > suppressAutoChatUntil) {
        setView("chat");
      } else {
        root.setAttribute(VIEW_ATTR, currentView);
        updateTopBar();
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
          setTimeout(() => syncState(false), 120);
          setTimeout(() => syncState(false), 400);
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
      const target = ev.target;
      if (!target || !target.closest) return;

      // 1. Guilds rail clicks (only active while in nav view)
      const inGuilds = currentView === "nav" ? target.closest('[data-lb-role="guilds"]') : null;
      if (inGuilds) {
        const isHomeBtn = !!target.closest('[data-list-item-id="guildsnav___home"], [data-list-id="guildsnav___home"], a[href="/channels/@me"], [aria-label="Direct Messages"]');
        suppressAutoChatUntil = Date.now() + 1200;
        if (isHomeBtn && currentView === "nav" && (isDmsRoot() || location.pathname.startsWith("/channels/@me"))) {
          // Already on DMs in nav: pressing Discord Home opens Friends directly
          const friendsLink = document.querySelector('[data-lb-role="channels"] a[href="/channels/@me"], [data-lb-role="channels"] [data-list-item-id*="friends"]');
          if (friendsLink && location.pathname !== "/channels/@me") friendsLink.click();
          setTimeout(() => setView("chat"), 40);
        } else {
          // Server tap or Home tap from a server -> stay in nav to show server channels or DMs+Friends
          setView("nav");
          setTimeout(() => syncState(false), 120);
          setTimeout(() => syncState(false), 380);
        }
        return;
      }

      // 2. Channels / DMs / Friends clicks inside sidebar -> open chat/Friends view
      if (currentView === "nav") {
        if (target.closest('[aria-expanded], [class*="closeButton_"], [aria-label="Close DM"]')) return;
        if (target.closest('[data-lb-role="channels"] a[href*="/channels/"], [data-lb-role="channels"] [data-list-item-id^="channels___"], [data-lb-role="channels"] a[href="/channels/@me"], [data-lb-role="channels"] [data-list-item-id*="friends"], [data-lb-role="channels"] a[href="/store"], [data-lb-role="channels"] a[href="/shop"], [data-lb-role="channels"] a[href="/message-requests"], [data-lb-role="channels"] a[href="/quest-home"]')) {
          suppressAutoChatUntil = 0;
          setView("chat");
          setTimeout(() => syncState(false), 120);
          return;
        }
      }

      if (currentView === "settings-nav") {
        const item = target.closest('[class*="sidebarRegion_"] [role="tab"], [class*="sidebarRegion_"] [class*="item_"]');
        if (item) {
          activeSettingsTitle = (item.textContent || "Settings").trim() || "Settings";
          setTimeout(() => setView("settings-content"), 40);
          return;
        }
      }
      if (target.closest('[aria-label="User Settings"], [class*="closeButton_"]')) {
        setTimeout(() => syncState(false), 120);
      }
    } catch (_) {}
  }, true);

  window.addEventListener("resize", () => { syncState(false); if (currentView === "chat") resetHorizontalScroll(); }, { passive: true });
  window.addEventListener("orientationchange", () => syncState(false), { passive: true });
  window.addEventListener("popstate", () => syncState(true), { passive: true });
  window.addEventListener("hashchange", () => syncState(true), { passive: true });

  logDebug(`init build=${ADAPTER_BUILD} url=${location.href} vw=${window.innerWidth} view=${currentView}`);
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", () => syncState(false), { once: true });
  } else {
    syncState(false);
  }
  window.addEventListener("load", () => syncState(false), { once: true });
  [250, 800, 1800, 3500, 6000, 10000].forEach((ms) => setTimeout(() => { if (!document.documentElement.classList.contains(READY_CLASS)) syncState(false); }, ms));
  [9000, 16000].forEach((ms) => setTimeout(() => runWatchdog(ms / 1000), ms));
})();
JS

if [[ -d "$WORK_DIR/vendor/monaco" ]]; then
  rm -rf "$WORK_DIR/vendor/monaco"
  echo "    stripped unused vendor/monaco/ (~4.88 MB unpacked saved)"
fi
rm -f "$WORK_DIR/service-worker.js"

echo "==> Adapting manifest.json for Ladybird MV3 (Android RAM optimizations)..."
python3 - "$WORK_DIR/manifest.json" "$WORK_DIR/modifyResponseHeaders.json" "$GECKO_ID" <<'PY'
import json, sys, pathlib

manifest_path = pathlib.Path(sys.argv[1])
rules_path = pathlib.Path(sys.argv[2])
gecko_id = sys.argv[3]

manifest = json.loads(manifest_path.read_text(encoding="utf-8"))

# 1. Remove background worker on Android (Vencord's service-worker.js is only 518B for desktop
#    keyboard shortcuts, yet spawns an extra 20-40+ MB isolated WebContent process!).
if "background" in manifest:
    manifest.pop("background", None)
    print("    dropped unused background worker (saves ~20-40+ MB isolated process)")

# 2. Add stable Gecko/Ladybird extension identity.
bss = manifest.setdefault("browser_specific_settings", {})
gecko = bss.setdefault("gecko", {})
gecko["id"] = gecko_id
base_ver = str(manifest.get("version", "1.0.0"))
parts = base_ver.split(".")[:3]
while len(parts) < 3:
    parts.append("0")
manifest["version"] = ".".join(parts) + ".14"
print(f"    set browser_specific_settings.gecko.id = {gecko_id}, version = {manifest['version']}")

# 3. Verify DNR CSP rules include explicit resourceTypes for main_frame.
if rules_path.is_file():
    rules = json.loads(rules_path.read_text(encoding="utf-8"))
    for rule in rules:
        cond = rule.get("condition", {})
        action = rule.get("action", {})
        if action.get("type") == "modifyHeaders" and "resourceTypes" not in cond and "excludedResourceTypes" not in cond:
            raise SystemExit(f"Rule id={rule.get('id')} omits resourceTypes (Ladybird requires explicit main_frame opt-in)")
    print(f"    verified {len(rules)} DNR modifyHeaders rule(s)")

# 4. Disable subframe injection (avoids parsing 760 KB Vencord.js inside every iframe!).
content_scripts = manifest.setdefault("content_scripts", [])
for cs in content_scripts:
    if cs.get("all_frames") is True:
        cs["all_frames"] = False
print("    set all_frames=false on Vencord content_scripts")

# 5. Register theme-ready Discord mobile layout adapter in MAIN world.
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
