#!/usr/bin/env bash
set -euo pipefail

# Reusable converter tool: turns any upstream kleops9/ladybird-android (Vedalia)
# arm64-v8a release APK into a lightweight YouTube-only adblocking build, stripping
# unreferenced helper binaries and bundling updatable JS plugins from assets/youtube-plugins/.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ANDROID_DIR="$REPO_ROOT/UI/Android"
JNI_DIR="$ANDROID_DIR/build/prebuilt-jni/arm64-v8a"
ASSETS_DIR="$ANDROID_DIR/src/main/assets"
PLUGINS_ASSET_DIR="$ASSETS_DIR/youtube-plugins"

APP_VERSION="$(grep -E '^version=' "$ANDROID_DIR/version.properties" | head -n 1 | cut -d= -f2- | tr -d '[:space:]')"
APP_BUILD="$(grep -E '^appBuild=' "$ANDROID_DIR/version.properties" | head -n 1 | cut -d= -f2- | tr -d '[:space:]' || true)"
if [[ -n "$APP_BUILD" && "$APP_BUILD" =~ ^[0-9]+$ && "$APP_BUILD" -gt 0 ]]; then
  VERSION_NAME="${APP_VERSION}-yt${APP_BUILD}"
else
  VERSION_NAME="$APP_VERSION"
fi

TAG="v0.4.5.1"
LOCAL_APK=""
PLUGINS_DIR=""
OUT_APK="$REPO_ROOT/Ladybird-YouTube-v${VERSION_NAME}-arm64-v8a.apk"
STRIP_CANDIDATES=(
  "libladybird-webrtc.so"
  "libladybird-camera.so"
  "libladybird-screen.so"
)

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --tag <tag>           GitHub release tag from kleops9/ladybird-android (default: $TAG)
  --apk <path>          Use a local Vedalia arm64-v8a APK instead of downloading
  --plugins-dir <dir>   Copy *.js plugin scripts into assets/youtube-plugins/
  --out <path>          Output APK path (default: $OUT_APK)
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag) TAG="$2"; shift 2 ;;
    --apk) LOCAL_APK="$2"; shift 2 ;;
    --plugins-dir) PLUGINS_DIR="$2"; shift 2 ;;
    --out) OUT_APK="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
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

echo "==> Extracting arm64-v8a native libraries and assets..."
rm -rf "$JNI_DIR"
mkdir -p "$JNI_DIR" "$ASSETS_DIR" "$PLUGINS_ASSET_DIR"
unzip -q -o -j "$SRC_APK" 'lib/arm64-v8a/*' -d "$JNI_DIR"
unzip -q -o -j "$SRC_APK" 'assets/ladybird-assets.zip' -d "$ASSETS_DIR"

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
  echo "==> Syncing JS plugins from $PLUGINS_DIR into assets/youtube-plugins/..."
  rm -f "$PLUGINS_ASSET_DIR"/*.js
  shopt -s nullglob
  for js in "$PLUGINS_DIR"/*.js; do
    cp "$js" "$PLUGINS_ASSET_DIR/"
    echo "    + $(basename "$js")"
  done
  shopt -u nullglob
fi

echo "==> Running unit tests and assembling APK..."
(cd "$ANDROID_DIR" && ./gradlew testDebugUnitTest assembleDebug -PladybirdNativeBuildDir=../../Build/android-arm64-v8a --no-daemon)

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
