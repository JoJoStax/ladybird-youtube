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

echo "==> Injecting Discord dc9 native-style mobile adapter (no bottom nav bar, top-left back + swipe, env-dependent user bar)..."
cat > "$WORK_DIR/discord-mobile-adapter.js" <<'JS'
(() => {
  if (window.__lbDiscordMobileAdapterLoaded) return;
  window.__lbDiscordMobileAdapterLoaded = true;

  const STYLE_ID = "lb-dc-mobile-style";
  const BACK_BTN_ID = "lb-dc-back-btn";
  const BAR_ID = "lb-dc-recovery-bar";
  const MOBILE_CLASS = "lb-dc-mobile";
  const READY_CLASS = "lb-dc-ready";
  const VIEW_ATTR = "data-lb-view";
  const DOM_ATTR = "data-lb-dom";
  // Above 900px (external display / desktop mode / landscape tablet), render native full desktop Discord untouched.
  const MOBILE_MAX_WIDTH = 900;
  const RETRY_KEY = "lb_dc_auto_reload_count";
  const MAX_AUTO_RELOADS = 2;

  // Always start on the left side (Servers + Channels/DMs)
  let currentView = "nav"; // "nav" | "chat" | "settings-nav" | "settings-content"
  let lastMainView = "nav";
  let lastPathname = location.pathname;
  let lastPanelsEl = null;
  let panelsObserver = null;
  let lastPanelsHeight = -1;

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
      /* Theme-aware tokens mapped to Discord's own CSS variables so Discord/Vencord themes skin our UI */
      :root {
        --lb-bg: var(--background-floating, var(--bg-base-tertiary, #1e1f22));
        --lb-surface: var(--background-secondary, var(--bg-base-secondary, #2b2d31));
        --lb-accent: var(--brand-experiment, var(--brand-500, #5865f2));
        --lb-text: var(--text-normal, #f2f3f5);
        --lb-muted: var(--text-muted, #949ba4);
        --lb-border: var(--background-modifier-accent, rgba(255, 255, 255, 0.08));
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
        overflow-x: hidden !important;
        -webkit-text-size-adjust: 100%;
      }

      html.${MOBILE_CLASS}.${READY_CLASS} [class*="sidebarResizeHandle_"] {
        display: none !important;
      }

      /* Reserve bottom space for the user bar ONLY in nav (DMs / Servers) where it is displayed */
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [class*="app_"] > [class*="layers_"] {
        bottom: var(--lb-panels-h) !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [class*="app_"] > [class*="layers_"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}^="settings-"] [class*="app_"] > [class*="layers_"] {
        bottom: 0 !important;
      }

      /* Neutralize fixed-position containing block properties on ancestors of panels_ so position: fixed stays viewport-anchored */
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

      /* ---- View: nav (DMs / Servers — full-width left side, user panel pinned at bottom: 0) ---- */
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="base"] {
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        flex: 1 1 100% !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="page"] {
        display: none !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"][${DOM_ATTR}="refresh"] [data-lb-role="sidebar"] {
        display: flex !important;
        flex-direction: row !important;
        flex-wrap: nowrap !important;
        width: 100% !important;
        max-width: 100% !important;
        min-width: 0 !important;
        flex: 1 1 100% !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="guilds"] {
        display: flex !important;
        width: 68px !important;
        min-width: 68px !important;
        max-width: 68px !important;
        flex: 0 0 68px !important;
        padding-bottom: 0 !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"][${DOM_ATTR}="refresh"] [data-lb-role="channels"] {
        display: flex !important;
        flex-direction: column !important;
        width: calc(100% - 68px) !important;
        max-width: calc(100% - 68px) !important;
        min-width: 0 !important;
        flex: 1 1 auto !important;
        padding-bottom: 0 !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"][${DOM_ATTR}="classic"] [data-lb-role="sidebar"] {
        display: flex !important;
        flex-direction: column !important;
        width: calc(100% - 68px) !important;
        max-width: calc(100% - 68px) !important;
        min-width: 0 !important;
        flex: 1 1 auto !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"][${DOM_ATTR}="classic"] [data-lb-role="channels"] {
        width: 100% !important;
        min-width: 0 !important;
      }

      /* User panel (name, mic, headphones, settings, voice strip): pinned at bottom: 0 ONLY in nav (DMs/Servers) */
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="nav"] [data-lb-role="panels"] {
        position: fixed !important;
        left: 0 !important;
        right: 0 !important;
        bottom: 0 !important;
        top: auto !important;
        width: 100% !important;
        max-width: 100% !important;
        max-height: 36vh !important;
        overflow-y: auto !important;
        margin: 0 !important;
        border-radius: 0 !important;
        border-top: 1px solid var(--lb-border) !important;
        box-sizing: border-box !important;
        z-index: 200 !important;
      }

      /* ---- View: chat (full-screen chat / DM / voice call — clean, no bottom bars) ---- */
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="guilds"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="sidebar"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="channels"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="panels"] {
        display: none !important;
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
        flex: 1 1 100% !important;
      }

      /* Make room at top-left of chat header for the back arrow button */
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="page"] [class*="headerBar_"] {
        padding-left: 46px !important;
        box-sizing: border-box !important;
        min-width: 0 !important;
        max-width: 100% !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="toolbar_"] {
        flex-shrink: 1 !important;
        min-width: 0 !important;
        overflow-x: auto !important;
      }

      /* Hide right-side member list / activity sidebar on narrow chat view unless toggled full-width */
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="page"] [class*="membersWrap_"],
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] [data-lb-role="page"] [class*="nowPlayingColumn_"] {
        display: none !important;
      }

      /* Voice/video call stage & controls fit cleanly within 100% */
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

      /* Message composer fits cleanly without clipping */
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="form_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="channelTextArea_"] {
        max-width: 100% !important;
        min-width: 0 !important;
        margin-left: 6px !important;
        margin-right: 6px !important;
        box-sizing: border-box !important;
      }

      /* ---- Two-pane User & Vencord Settings ---- */
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}^="settings-"] [data-lb-role="panels"] {
        display: none !important;
      }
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
        padding-top: 44px !important;
        box-sizing: border-box !important;
      }
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="contentColumn_"],
      html.${MOBILE_CLASS}.${READY_CLASS} [class*="customColumn_"] {
        max-width: 100% !important;
        min-width: 0 !important;
        padding-left: 12px !important;
        padding-right: 12px !important;
        box-sizing: border-box !important;
      }

      /* Modals fit cleanly inside phone width */
      html.${MOBILE_CLASS}.${READY_CLASS} [role="dialog"] {
        max-width: 96% !important;
        max-height: 92% !important;
        overflow-y: auto !important;
        box-sizing: border-box !important;
      }

      /* ---- Minimal top-left back button (visible in chat & settings-content only; zero bottom nav bar!) ---- */
      #${BACK_BTN_ID} {
        display: none;
        position: fixed;
        top: 6px;
        left: 6px;
        z-index: 1500;
        width: 36px;
        height: 36px;
        border: none;
        border-radius: 10px;
        background: var(--lb-surface);
        color: var(--lb-text);
        font: 700 20px/36px sans-serif;
        text-align: center;
        padding: 0;
        cursor: pointer;
        box-shadow: 0 1px 4px rgba(0, 0, 0, 0.28);
        -webkit-tap-highlight-color: transparent;
      }
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="chat"] #${BACK_BTN_ID},
      html.${MOBILE_CLASS}.${READY_CLASS}[${VIEW_ATTR}="settings-content"] #${BACK_BTN_ID} {
        display: block;
      }

      #${BAR_ID} {
        position: fixed;
        top: 12px;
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
    if (!panelsEl || currentView !== "nav") return;
    const h = Math.ceil(panelsEl.getBoundingClientRect().height);
    if (h <= 0) return;
    const maxH = Math.floor((window.innerHeight || 800) * 0.36);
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
    } else {
      for (const child of sidebarEl.children) {
        if (child !== panelsEl && !child.contains(panelsEl)) {
          channelsEl = child;
          break;
        }
      }
    }

    const trackEl = sidebarEl.parentElement;
    let pageEl = null;
    if (trackEl) {
      for (const child of trackEl.children) {
        if (child !== sidebarEl && child.tagName !== "STYLE") {
          pageEl = child;
          break;
        }
      }
    }
    const baseEl = trackEl ? trackEl.closest('[class*="base_"]') : null;

    clearShellTags();
    panelsEl.setAttribute("data-lb-role", "panels");
    guildsEl.setAttribute("data-lb-role", "guilds");
    sidebarEl.setAttribute("data-lb-role", "sidebar");
    if (channelsEl) channelsEl.setAttribute("data-lb-role", "channels");
    if (trackEl) trackEl.setAttribute("data-lb-role", "track");
    if (pageEl) pageEl.setAttribute("data-lb-role", "page");
    if (baseEl) baseEl.setAttribute("data-lb-role", "base");

    const appMount = document.getElementById("app-mount");
    let anc = panelsEl.parentElement;
    while (anc && anc !== document.documentElement) {
      anc.setAttribute("data-lb-panels-ancestor", "true");
      if (anc === appMount) break;
      anc = anc.parentElement;
    }

    attachPanelsObserver(panelsEl);
    return true;
  }

  function setView(view) {
    if (view === "nav" || view === "chat") {
      lastMainView = view;
    }
    currentView = view;
    const root = document.documentElement;
    if (root) root.setAttribute(VIEW_ATTR, view);
    if (view === "nav" && lastPanelsEl) {
      requestAnimationFrame(() => measurePanelsHeight(lastPanelsEl));
    }
  }

  function ensureBackButton() {
    if (!document.body || document.getElementById(BACK_BTN_ID)) return;
    const btn = document.createElement("button");
    btn.id = BACK_BTN_ID;
    btn.type = "button";
    btn.setAttribute("aria-label", "Back");
    btn.textContent = "←";
    btn.addEventListener("click", (ev) => {
      ev.preventDefault();
      ev.stopPropagation();
      if (currentView === "settings-content") setView("settings-nav");
      else if (currentView === "chat") setView("nav");
    }, true);
    document.body.appendChild(btn);
  }

  // Natural left-to-right edge swipe to go back (chat -> nav, settings-content -> settings-nav)
  let swipeStartX = -1;
  let swipeStartY = -1;
  let swipeActive = false;

  document.addEventListener("touchstart", (ev) => {
    if (!isMobileWidth() || !ev.touches || ev.touches.length !== 1) return;
    const t = ev.touches[0];
    if ((currentView === "chat" || currentView === "settings-content") && t.clientX <= 40) {
      swipeStartX = t.clientX;
      swipeStartY = t.clientY;
      swipeActive = true;
    } else {
      swipeActive = false;
    }
  }, { passive: true });

  document.addEventListener("touchend", (ev) => {
    if (!swipeActive || !ev.changedTouches || ev.changedTouches.length !== 1) {
      swipeActive = false;
      return;
    }
    const t = ev.changedTouches[0];
    const dx = t.clientX - swipeStartX;
    const dy = Math.abs(t.clientY - swipeStartY);
    swipeActive = false;
    if (dx >= 60 && dx > dy * 1.4) {
      if (currentView === "settings-content") setView("settings-nav");
      else if (currentView === "chat") setView("nav");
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
        `view=${currentView} dom=${document.documentElement.getAttribute(DOM_ATTR)} panelsH=${lastPanelsHeight}`,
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
    if (currentView === "chat") { setView("nav"); return true; }
    return false;
  };

  function syncState(autoSwitchOnRoute) {
    try {
      const root = document.documentElement;
      if (!root) return;
      ensureViewportMeta();
      ensureStyles();
      ensureBackButton();

      const mobile = isMobileWidth();
      root.classList.toggle(MOBILE_CLASS, mobile);
      if (!mobile) {
        // Full native desktop UI on external displays / desktop mode (>900px)
        root.classList.remove(READY_CLASS);
        root.removeAttribute(VIEW_ATTR);
        root.removeAttribute(DOM_ATTR);
        root.style.removeProperty("--lb-panels-h");
        if (panelsObserver) { try { panelsObserver.disconnect(); } catch (_) {} panelsObserver = null; lastPanelsEl = null; lastPanelsHeight = -1; }
        clearShellTags();
        return;
      }

      const tagged = tagShellElements();
      root.classList.toggle(READY_CLASS, tagged);
      if (!tagged) return;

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
      if (autoSwitchOnRoute && pathnameChanged && isChannelContentUrl()) {
        setView("chat");
      } else {
        root.setAttribute(VIEW_ATTR, currentView);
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

  // Click delegation: channel/DM -> chat, server -> stay on nav, settings item -> settings-content
  document.addEventListener("click", (ev) => {
    try {
      if (!isMobileWidth()) return;
      const target = ev.target;
      if (!target || !target.closest) return;

      if (currentView === "nav") {
        if (target.closest('[data-lb-role="channels"] a[href*="/channels/"], [data-lb-role="channels"] [data-list-item-id^="channels___"], [data-lb-role="channels"] a[href="/channels/@me"]')) {
          setView("chat");
          return;
        }
      }
      if (currentView === "settings-nav") {
        if (target.closest('[class*="sidebarRegion_"] [role="tab"], [class*="sidebarRegion_"] [class*="item_"]')) {
          setTimeout(() => setView("settings-content"), 40);
          return;
        }
      }
      if (target.closest('[aria-label="User Settings"], [class*="closeButton_"]')) {
        setTimeout(() => syncState(false), 120);
      }
    } catch (_) {}
  }, true);

  window.addEventListener("resize", () => syncState(false), { passive: true });
  window.addEventListener("orientationchange", () => syncState(false), { passive: true });
  window.addEventListener("popstate", () => syncState(true), { passive: true });
  window.addEventListener("hashchange", () => syncState(true), { passive: true });

  logDebug(`init url=${location.href} vw=${window.innerWidth} view=${currentView}`);
  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", () => syncState(false), { once: true });
  } else {
    syncState(false);
  }
  window.addEventListener("load", () => syncState(false), { once: true });
  [250, 800, 1800, 3500, 6000, 10000].forEach((ms) => setTimeout(() => syncState(false), ms));
  [9000, 16000].forEach((ms) => setTimeout(() => runWatchdog(ms / 1000), ms));
})();
JS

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
