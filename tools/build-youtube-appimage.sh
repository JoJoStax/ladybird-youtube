#!/usr/bin/env bash
set -euo pipefail

# Reproducible builder: packages our LadyBird-webApp YouTube manifest, lb-webapp-builder
# filters/engine config, LadyBirdYoutube.svg icon, and unpacked YouTube ad-strip/skip
# WebExtension into a standalone Linux x86_64 AppImage using official Ladybird releases.

VERSION="${LB_VERSION:-2026.53.2}"
ARCH="${LB_ARCH:-x86_64}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WEBAPPS_DIR="${LB_WEBAPPS_DIR:-$REPO_ROOT/UI/WebApps}"
ICON_SVG="${LB_YOUTUBE_ICON:-$REPO_ROOT/LadyBirdYoutube.svg}"
OUT_APPIMAGE="${1:-$REPO_ROOT/Ladybird-YouTube-${VERSION}-${ARCH}.AppImage}"

if [[ ! -f "$ICON_SVG" ]]; then
  echo "Error: YouTube icon not found at $ICON_SVG (set LB_YOUTUBE_ICON=/path/to/LadyBirdYoutube.svg)" >&2
  exit 1
fi

for cmd in curl sha256sum cargo desktop-file-validate; do
  command -v "$cmd" >/dev/null || { echo "Error: missing required command: $cmd" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==> Checking official Ladybird release manifest for ${VERSION} (${ARCH})..."
MANIFEST_JSON="$WORK/releases.json"
curl -fSL -o "$MANIFEST_JSON" "https://download.ladybird.org/releases.json"
read -r DL_URL DL_SHA < <(python3 - "$MANIFEST_JSON" "$VERSION" "$ARCH" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
ver, arch = sys.argv[2], sys.argv[3]
for rel in data.get("releases", []):
    if rel.get("version") == ver:
        for dl in rel.get("downloads", []):
            if dl.get("platform") == "Linux" and dl.get("architecture") == arch:
                print(dl["url"], dl["sha256"])
                raise SystemExit(0)
raise SystemExit(f"Release {ver} Linux/{arch} not found in releases.json")
PY
)

echo "==> Downloading $DL_URL..."
curl -fSL -o "$WORK/ladybird.AppImage" "$DL_URL"
echo "$DL_SHA  $WORK/ladybird.AppImage" | sha256sum -c -
chmod +x "$WORK/ladybird.AppImage"

echo "==> Extracting Ladybird AppImage..."
mkdir -p "$WORK/yt-extract"
(cd "$WORK/yt-extract" && "$WORK/ladybird.AppImage" --appimage-extract >/dev/null)
APPDIR="$WORK/yt-extract/squashfs-root"

echo "==> Building lb-webapp-builder (release)..."
(cd "$WEBAPPS_DIR" && cargo build --release --quiet)
BUILDER="$WEBAPPS_DIR/target/release/lb-webapp-builder"

WEBAPP_DIR="$APPDIR/usr/share/ladybird-webapp/youtube"
EXT_DIR="$WEBAPP_DIR/extension"
mkdir -p "$EXT_DIR" "$APPDIR/usr/share/icons/hicolor/scalable/apps" "$APPDIR/usr/share/applications"

# Strip unused pdfjs viewer if present
if [[ -d "$APPDIR/usr/share/Lagom/ladybird/pdfjs" ]]; then
  rm -rf "$APPDIR/usr/share/Lagom/ladybird/pdfjs"
  echo "==> Stripped unused pdfjs viewer"
fi

# Generate filters & engine config from UI/WebApps/apps/youtube/app.toml
"$BUILDER" emit-filters youtube > "$WEBAPP_DIR/youtube-filters.txt"
"$BUILDER" emit-engine-config youtube > "$WEBAPP_DIR/engine-config.json"

# Bundle unpacked YouTube WebExtension (zero-reload ad strip, CSS hide, ad-skip)
cat > "$EXT_DIR/manifest.json" <<'JSON'
{
  "manifest_version": 3,
  "name": "Ladybird YouTube Enhancer",
  "version": "1.0.0",
  "description": "Lightweight YouTube adblock and ad-skip for Ladybird-webApp.",
  "browser_specific_settings": {
    "gecko": {
      "id": "youtube-enhancer@ladybird.webapp"
    }
  },
  "host_permissions": [
    "*://*.youtube.com/*",
    "*://sponsor.ajay.app/*",
    "*://returnyoutubedislikeapi.com/*"
  ],
  "content_scripts": [
    {
      "matches": ["*://*.youtube.com/*"],
      "js": ["adstrip.js"],
      "run_at": "document_start",
      "world": "MAIN",
      "all_frames": false
    }
  ]
}
JSON

cat > "$EXT_DIR/adstrip.js" <<'JS'
(() => {
  if (window.__lbYtDesktopLoaded) return;
  window.__lbYtDesktopLoaded = true;

  // 1. Zero-reload /youtubei/v1/player ad JSON stripping
  const origFetch = window.fetch;
  if (typeof origFetch === "function") {
    window.fetch = async function (input, init) {
      const res = await origFetch.apply(this, arguments);
      try {
        const url = typeof input === "string" ? input : (input && input.url) || "";
        if (url.includes("/youtubei/v1/player")) {
          const clone = res.clone();
          const data = await clone.json();
          if (data && typeof data === "object") {
            delete data.adPlacements;
            delete data.playerAds;
            delete data.adSlots;
            delete data.adBreakHeartbeatParams;
            return new Response(JSON.stringify(data), {
              status: res.status,
              statusText: res.statusText,
              headers: res.headers,
            });
          }
        }
      } catch (_) {}
      return res;
    };
  }

  // 2. CSS ad hiding (zero polling overhead)
  const injectCss = () => {
    if (document.getElementById("lb-yt-adblock-css")) return;
    const style = document.createElement("style");
    style.id = "lb-yt-adblock-css";
    style.textContent = `
      ytd-ad-slot-renderer,
      ytd-banner-promo-renderer,
      ytd-statement-banner-renderer,
      ytd-in-feed-ad-layout-renderer,
      ytd-promoted-sparkles-web-renderer,
      ytd-player-legacy-desktop-watch-ads-renderer,
      ytd-mealbar-promo-renderer,
      #player-ads,
      .ytp-ad-overlay-container,
      .ytp-ad-message-container {
        display: none !important;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  };
  injectCss();
  document.addEventListener("DOMContentLoaded", injectCss, { once: true });

  // 3. Lightweight ad-skip fallback
  const skipAd = () => {
    const player = document.querySelector(".html5-video-player");
    if (!player || !player.classList.contains("ad-showing")) return;
    const video = player.querySelector("video");
    if (video && Number.isFinite(video.duration) && video.duration > 0) {
      video.currentTime = video.duration;
    }
    const skipBtn = document.querySelector(".ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern");
    if (skipBtn) skipBtn.click();
  };
  setInterval(skipAd, 1200);
})();
JS

# Icon & desktop entry
rm -f "$APPDIR/org.ladybird.Ladybird.desktop" "$APPDIR/org.ladybird.Ladybird.svg" "$APPDIR/.DirIcon" "$APPDIR/AppRun"
cp "$ICON_SVG" "$APPDIR/usr/share/icons/hicolor/scalable/apps/org.ladybird.webapp.youtube.svg"
ln -s usr/share/icons/hicolor/scalable/apps/org.ladybird.webapp.youtube.svg "$APPDIR/org.ladybird.webapp.youtube.svg"
ln -s org.ladybird.webapp.youtube.svg "$APPDIR/.DirIcon"

rm -f "$APPDIR/usr/share/applications/org.ladybird.Ladybird.desktop"
cat > "$APPDIR/usr/share/applications/org.ladybird.webapp.youtube.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Ladybird YouTube
Comment=Lightweight standalone YouTube web app powered by Ladybird
Exec=AppRun %U
Icon=org.ladybird.webapp.youtube
Terminal=false
Categories=Network;AudioVideo;Video;
StartupWMClass=ladybird-youtube
DESKTOP
ln -s usr/share/applications/org.ladybird.webapp.youtube.desktop "$APPDIR/org.ladybird.webapp.youtube.desktop"

# Custom isolated AppRun launcher
cat > "$APPDIR/AppRun" <<'APPRUN'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"

DATA_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/ladybird-webapps/youtube"
PROFILE_DIR="$DATA_ROOT/profile"
mkdir -p "$PROFILE_DIR"

WEBAPP_DIR="$HERE/usr/share/ladybird-webapp/youtube"
FILTERS="$WEBAPP_DIR/youtube-filters.txt"
EXT_DIR="$WEBAPP_DIR/extension"

export LIBJS_JIT="${LIBJS_JIT:-compile-threads=1}"
export LADYBIRD_DISABLE_WEBGL="${LADYBIRD_DISABLE_WEBGL:-0}"

TARGET_URL="${1:-https://www.youtube.com}"
if [[ $# -gt 0 ]]; then shift; fi

ARGS=(
  --profile-path "$PROFILE_DIR"
  --max-site-request-servers 0
  --web-content-memory-limit 1024
  --enable-autoplay
)

[[ -f "$FILTERS" ]] && ARGS+=(--content-blocker-list "$FILTERS")
[[ -d "$EXT_DIR" ]] && ARGS+=(--load-extension "$EXT_DIR")

exec "$HERE/usr/bin/ladybird" "${ARGS[@]}" "$TARGET_URL" "$@"
APPRUN
chmod +x "$APPDIR/AppRun"

echo "==> Obtaining appimagetool..."
if command -v appimagetool >/dev/null; then
  TOOL="appimagetool"
else
  curl -fSL -o "$WORK/appimagetool.AppImage" "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-${ARCH}.AppImage"
  chmod +x "$WORK/appimagetool.AppImage"
  mkdir -p "$WORK/tool-extract"
  (cd "$WORK/tool-extract" && "$WORK/appimagetool.AppImage" --appimage-extract >/dev/null)
  TOOL="$WORK/tool-extract/squashfs-root/usr/bin/appimagetool"
fi

echo "==> Packaging $OUT_APPIMAGE..."
rm -f "$OUT_APPIMAGE"
ARCH="$ARCH" "$TOOL" --no-appstream "$APPDIR" "$OUT_APPIMAGE"
chmod +x "$OUT_APPIMAGE"
echo "==> Done: $OUT_APPIMAGE ($(du -h "$OUT_APPIMAGE" | awk '{print $1}'))"
echo "==> SHA-256: $(sha256sum "$OUT_APPIMAGE" | awk '{print $1}')"
