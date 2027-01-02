#!/usr/bin/env bash
set -euo pipefail

# Reusable converter tool: turns any upstream kleops9/ladybird-android (Vedalia)
# arm64-v8a release APK into a lightweight web-app build, stripping unused
# helper binaries per UI/WebApps/apps/<app>/app.toml and bundling updatable JS
# plugins into the app's assets directory.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ANDROID_DIR="$REPO_ROOT/UI/Android"
JNI_DIR="$ANDROID_DIR/build/prebuilt-jni/arm64-v8a"
ASSETS_DIR="$ANDROID_DIR/src/main/assets"

APP_VERSION="$(grep -E '^version=' "$ANDROID_DIR/version.properties" | head -n 1 | cut -d= -f2- | tr -d '[:space:]')"
APP_BUILD="$(grep -E '^appBuild=' "$ANDROID_DIR/version.properties" | head -n 1 | cut -d= -f2- | tr -d '[:space:]' || true)"
if [[ -n "$APP_BUILD" && "$APP_BUILD" =~ ^[0-9]+$ && "$APP_BUILD" -gt 0 ]]; then
  VERSION_NAME="${APP_VERSION}-b${APP_BUILD}"
else
  VERSION_NAME="$APP_VERSION"
fi

APP_NAME="youtube"
TAG="v0.4.5.1"
LOCAL_APK=""
PLUGINS_DIR=""
OUT_APK=""

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --app <name>          Web app name under UI/WebApps/apps/ (default: $APP_NAME)
  --tag <tag>           GitHub release tag from kleops9/ladybird-android (default: $TAG)
  --apk <path>          Use a local Vedalia arm64-v8a APK instead of downloading
  --plugins-dir <dir>   Copy *.js plugin scripts into the app's plugins asset dir
  --out <path>          Output APK path (default: Ladybird-<AppName>-v${VERSION_NAME}-arm64-v8a.apk)
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app) APP_NAME="$2"; shift 2 ;;
    --tag) TAG="$2"; shift 2 ;;
    --apk) LOCAL_APK="$2"; shift 2 ;;
    --plugins-dir) PLUGINS_DIR="$2"; shift 2 ;;
    --out) OUT_APK="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

APP_MANIFEST="$REPO_ROOT/UI/WebApps/apps/${APP_NAME}/app.toml"

if [[ "$APP_NAME" == "youtube" ]]; then
  PLUGINS_ASSET_REL="assets/youtube-plugins"
else
  PLUGINS_ASSET_REL="assets/webapp-plugins"
fi
PLUGINS_ASSET_DIR="$ANDROID_DIR/src/main/$PLUGINS_ASSET_REL"

# Read display name for default output APK filename (fallback to capitalized APP_NAME).
APP_DISPLAY_NAME="$(python3 - "$APP_MANIFEST" "$APP_NAME" <<'PY'
import sys, os, re
manifest, app_name = sys.argv[1], sys.argv[2]
fallback = app_name[:1].upper() + app_name[1:]
if not os.path.isfile(manifest):
    print(fallback)
    sys.exit(0)
try:
    import tomllib
    with open(manifest, "rb") as f:
        data = tomllib.load(f)
    name = data.get("app", {}).get("name", "")
    name = re.sub(r"[^A-Za-z0-9._-]", "", name)
    print(name or fallback)
except Exception:
    print(fallback)
PY
)"

if [[ -z "$OUT_APK" ]]; then
  OUT_APK="$REPO_ROOT/Ladybird-${APP_DISPLAY_NAME}-v${VERSION_NAME}-arm64-v8a.apk"
fi

# Read strip_unused_helpers from app.toml (fallback: "webrtc camera screen" for youtube, empty for discord/others).
mapfile -t STRIP_HELPERS < <(python3 - "$APP_MANIFEST" "$APP_NAME" <<'PY'
import sys, os
manifest, app_name = sys.argv[1], sys.argv[2]
fallback = ["webrtc", "camera", "screen"] if app_name == "youtube" else []
if not os.path.isfile(manifest):
    for h in fallback:
        print(h)
    sys.exit(0)
try:
    import tomllib
    with open(manifest, "rb") as f:
        data = tomllib.load(f)
    features = data.get("features", {})
    if "strip_unused_helpers" in features:
        for h in features["strip_unused_helpers"]:
            if h:
                print(h)
    else:
        for h in fallback:
            print(h)
except Exception:
    for h in fallback:
        print(h)
PY
)

STRIP_CANDIDATES=()
for helper in "${STRIP_HELPERS[@]}"; do
  [[ -n "$helper" ]] || continue
  STRIP_CANDIDATES+=("libladybird-${helper}.so")
done

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

if [[ -n "$LOCAL_APK" ]]; then
  SRC_APK="$LOCAL_APK"
  [[ -f "$SRC_APK" ]] || { echo "Error: APK not found: $SRC_APK" >&2; exit 1; }
  echo "==> Using local APK: $SRC_APK"
else
  echo "==> Downloading kleops9/ladybird-android release $TAG..."
  gh release download "$TAG" -R kleops9/ladybird-android --pattern '*.apk' -D "$TMP_DIR"
  SRC_APK="$(find "$TMP_DIR" -maxdepth 1 -name '*.apk' | head -n 1)"
  [[ -n "$SRC_APK" && -f "$SRC_APK" ]] || { echo "Error: no APK found in release $TAG" >&2; exit 1; }
fi

echo "==> App: $APP_NAME ($APP_DISPLAY_NAME)"
echo "==> Extracting arm64-v8a native libraries and assets..."
rm -rf "$JNI_DIR"
mkdir -p "$JNI_DIR" "$ASSETS_DIR" "$PLUGINS_ASSET_DIR"
unzip -q -o -j "$SRC_APK" 'lib/arm64-v8a/*' -d "$JNI_DIR"
unzip -q -o -j "$SRC_APK" 'assets/ladybird-assets.zip' -d "$ASSETS_DIR"
if unzip -l "$ASSETS_DIR/ladybird-assets.zip" | grep -F 'ladybird/pdfjs/' >/dev/null; then
  BEFORE_ASSETS=$(stat -c '%s' "$ASSETS_DIR/ladybird-assets.zip")
  zip -q -d "$ASSETS_DIR/ladybird-assets.zip" 'ladybird/pdfjs/*' >/dev/null || true
  AFTER_ASSETS=$(stat -c '%s' "$ASSETS_DIR/ladybird-assets.zip")
  SAVED_ASSETS_KB=$(( (BEFORE_ASSETS - AFTER_ASSETS) / 1024 ))
  echo "==> Stripped unused ladybird/pdfjs/ viewer (${SAVED_ASSETS_KB} KB saved in assets zip)"
fi
if unzip -l "$ASSETS_DIR/ladybird-assets.zip" | grep -F 'ladybird/about-pages/' >/dev/null; then
  BEFORE_ABOUT=$(stat -c '%s' "$ASSETS_DIR/ladybird-assets.zip")
  zip -q -d "$ASSETS_DIR/ladybird-assets.zip" 'ladybird/about-pages/*' >/dev/null || true
  AFTER_ABOUT=$(stat -c '%s' "$ASSETS_DIR/ladybird-assets.zip")
  SAVED_ABOUT_KB=$(( (BEFORE_ABOUT - AFTER_ABOUT) / 1024 ))
  echo "==> Stripped unused desktop ladybird/about-pages/ (${SAVED_ABOUT_KB} KB saved in assets zip)"
fi

echo "==> Checking DT_NEEDED references before stripping unused helpers..."
BEFORE_BYTES=$(du -sb "$JNI_DIR" | awk '{print $1}')
STRIPPED_COUNT=0
for candidate in "${STRIP_CANDIDATES[@]}"; do
  TARGET="$JNI_DIR/$candidate"
  [[ -f "$TARGET" ]] || continue
  REFERENCED_BY=""
  for so in "$JNI_DIR"/*.so; do
    [[ "$so" == "$TARGET" ]] && continue
    if readelf -d "$so" 2>/dev/null | grep -F "[$candidate]" >/dev/null; then
      REFERENCED_BY+="$(basename "$so") "
    fi
  done
  if [[ -n "$REFERENCED_BY" ]]; then
    echo "    KEEP $candidate (DT_NEEDED by: $REFERENCED_BY)"
  else
    SIZE_KB=$(( $(stat -c '%s' "$TARGET") / 1024 ))
    rm -f "$TARGET"
    STRIPPED_COUNT=$((STRIPPED_COUNT + 1))
    echo "    STRIP $candidate (${SIZE_KB} KB saved)"
  fi
done
AFTER_BYTES=$(du -sb "$JNI_DIR" | awk '{print $1}')
SAVED_MB=$(awk "BEGIN {printf \"%.2f\", ($BEFORE_BYTES - $AFTER_BYTES) / 1048576}")
SO_COUNT=$(find "$JNI_DIR" -maxdepth 1 -name '*.so' | wc -l)
echo "==> Stripped $STRIPPED_COUNT unused helpers (${SAVED_MB} MB uncompressed saved; $SO_COUNT .so files kept)"

if [[ -n "$PLUGINS_DIR" ]]; then
  [[ -d "$PLUGINS_DIR" ]] || { echo "Error: plugins dir not found: $PLUGINS_DIR" >&2; exit 1; }
  echo "==> Syncing JS plugins from $PLUGINS_DIR into ${PLUGINS_ASSET_REL}/..."
  rm -f "$PLUGINS_ASSET_DIR"/*.js
  shopt -s nullglob
  for js in "$PLUGINS_DIR"/*.js; do
    cp "$js" "$PLUGINS_ASSET_DIR/"
    echo "    + $(basename "$js")"
  done
  shopt -u nullglob
fi

if [[ "$APP_NAME" == "discord" ]]; then
  echo "==> Bundling Vencord Web (.xpi) for Discord..."
  rm -f "$PLUGINS_ASSET_DIR/vencord-ladybird.xpi"
  "$SCRIPT_DIR/convert-vencord.sh" --tag devbuild --out "$PLUGINS_ASSET_DIR/vencord-ladybird.xpi"
fi

echo "==> Running unit tests and assembling APK for $APP_NAME..."
(cd "$ANDROID_DIR" && ./gradlew testDebugUnitTest assembleDebug -PladybirdNativeBuildDir=../../Build/android-arm64-v8a -PladybirdWebApp="$APP_NAME" --no-daemon)

BUILT_APK="$ANDROID_DIR/build/outputs/apk/debug/Ladybird-debug.apk"
[[ -f "$BUILT_APK" ]] || { echo "Error: expected built APK not found at $BUILT_APK" >&2; exit 1; }
mkdir -p "$(dirname "$OUT_APK")"
cp "$BUILT_APK" "$OUT_APK"

APKSIGNER="${ANDROID_HOME:-/opt/android-sdk}/build-tools/35.0.0/apksigner"
if [[ -x "$APKSIGNER" ]]; then
  "$APKSIGNER" verify "$OUT_APK"
  echo "==> Signature verified OK"
fi

AAPT2="${ANDROID_HOME:-/opt/android-sdk}/build-tools/35.0.0/aapt2"
if [[ -x "$AAPT2" ]]; then
  "$AAPT2" dump badging "$OUT_APK" | grep '^package:' || true
fi

echo "==> Done: $OUT_APK ($(du -h "$OUT_APK" | awk '{print $1}'))"
