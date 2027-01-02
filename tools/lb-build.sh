#!/usr/bin/env bash
set -euo pipefail

# Universal shared entry point for LadyBird-webApp across all hardware & OS targets.
# One command validates app.toml, builds the zero-dependency Rust core (lb-webapp-builder),
# emits a unified platform-agnostic bundle under dist/<app>/<target>/, and dispatches to
# the target packager (Android APK, Linux AppImage, or macOS/Windows staging).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
WEBAPPS_DIR="${LB_WEBAPPS_DIR:-$REPO_ROOT/UI/WebApps}"

usage() {
  cat <<EOF
Usage: $(basename "$0") <app> [target] [options]

Arguments:
  <app>            App ID under UI/WebApps/apps/<app>/app.toml (e.g. youtube, discord)
  [target]         host (default), android-arm64, linux-x64, linux-arm64, macos-arm64, windows-x64

Options:
  --stage-only     Only build the Rust core & emit the unified dist/<app>/<target>/ bundle
  --out <dir>      Override output root directory (default: dist)
  --release        Build lb-webapp-builder in release mode (default)
  --debug          Build lb-webapp-builder in debug mode
  -h, --help       Show this help message

Examples:
  $(basename "$0") youtube host --stage-only
  $(basename "$0") youtube linux-x64
  $(basename "$0") discord android-arm64
  $(basename "$0") discord windows-x64 --stage-only
  $(basename "$0") youtube macos-arm64 --stage-only
EOF
}

if [[ $# -lt 1 ]] || [[ "${1:-}" == "-h" ]] || [[ "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

APP="$1"
shift

TARGET="host"
if [[ $# -gt 0 ]] && [[ "${1:0:1}" != "-" ]]; then
  TARGET="$1"
  shift
fi

STAGE_ONLY=0
OUT_ROOT="$REPO_ROOT/dist"
PROFILE="release"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stage-only) STAGE_ONLY=1; shift ;;
    --out) OUT_ROOT="$2"; shift 2 ;;
    --release) PROFILE="release"; shift ;;
    --debug) PROFILE="debug"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

detect_host_target() {
  local os arch
  os="$(uname -s)"
  arch="$(uname -m)"
  case "$os" in
    Linux)
      case "$arch" in
        x86_64|amd64) echo "linux-x64" ;;
        aarch64|arm64) echo "linux-arm64" ;;
        *) echo "Unsupported Linux arch: $arch" >&2; exit 1 ;;
      esac
      ;;
    Darwin)
      echo "macos-arm64"
      ;;
    MINGW*|MSYS*|CYGWIN*|Windows_NT)
      echo "windows-x64"
      ;;
    *)
      echo "Unsupported host OS: $os" >&2
      exit 1
      ;;
  esac
}

if [[ "$TARGET" == "host" ]]; then
  TARGET="$(detect_host_target)"
fi

case "$TARGET" in
  android-arm64|linux-x64|linux-arm64|macos-arm64|windows-x64) ;;
  *) echo "Error: unknown target '$TARGET'" >&2; usage; exit 1 ;;
esac

APP_TOML="$WEBAPPS_DIR/apps/$APP/app.toml"
if [[ ! -f "$APP_TOML" ]]; then
  echo "Error: missing app manifest: $APP_TOML" >&2
  exit 1
fi

echo "==> [lb-build] App: $APP | Target: $TARGET | Profile: $PROFILE"

# 1. Build the shared zero-dependency Rust core CLI
CARGO_FLAGS=()
if [[ "$PROFILE" == "release" ]]; then
  CARGO_FLAGS+=(--release)
fi
(cd "$WEBAPPS_DIR" && cargo build "${CARGO_FLAGS[@]}" --quiet)
BUILDER="$WEBAPPS_DIR/target/$PROFILE/lb-webapp-builder"

# 2. Validate app.toml and emit unified platform-agnostic bundle
"$BUILDER" validate "$APP"

BUNDLE_DIR="$OUT_ROOT/$APP/$TARGET"
mkdir -p "$BUNDLE_DIR"

"$BUILDER" emit-engine-config "$APP" > "$BUNDLE_DIR/engine-config.json"
"$BUILDER" emit-filters "$APP"       > "$BUNDLE_DIR/filters.txt"
"$BUILDER" emit-dnr "$APP"           > "$BUNDLE_DIR/dnr-rules.json"
"$BUILDER" isolation "$APP"          > "$BUNDLE_DIR/isolation.txt"
"$BUILDER" targets "$APP"            > "$BUNDLE_DIR/targets.txt"
cp "$APP_TOML" "$BUNDLE_DIR/app.toml"

if [[ "$TARGET" == linux-* ]]; then
  "$BUILDER" desktop-entry "$APP" > "$BUNDLE_DIR/${APP}.desktop"
fi

cat > "$BUNDLE_DIR/build-info.txt" <<EOF
app=$APP
target=$TARGET
profile=$PROFILE
manifest=UI/WebApps/apps/$APP/app.toml
generated_by=tools/lb-build.sh
EOF

echo "==> [lb-build] Unified bundle written to: $BUNDLE_DIR"

if [[ "$STAGE_ONLY" -eq 1 ]]; then
  echo "==> [lb-build] --stage-only set; skipping platform packaging."
  exit 0
fi

# 3. Dispatch to platform-specific packager
case "$TARGET" in
  android-arm64)
    if [[ -x "$SCRIPT_DIR/convert-vedalia.sh" ]]; then
      exec "$SCRIPT_DIR/convert-vedalia.sh" --app "$APP"
    else
      echo "Error: $SCRIPT_DIR/convert-vedalia.sh not found or not executable" >&2
      exit 1
    fi
    ;;
  linux-x64|linux-arm64)
    ARCH_SUFFIX="x86_64"
    [[ "$TARGET" == "linux-arm64" ]] && ARCH_SUFFIX="aarch64"
    APPIMAGE_SCRIPT="$SCRIPT_DIR/build-${APP}-appimage.sh"
    if [[ -x "$APPIMAGE_SCRIPT" ]]; then
      LB_ARCH="$ARCH_SUFFIX" exec "$APPIMAGE_SCRIPT" "$BUNDLE_DIR/Ladybird-${APP}-${ARCH_SUFFIX}.AppImage"
    else
      echo "==> [lb-build] Bundle ready for Linux ($ARCH_SUFFIX)."
      echo "    To compile the native Rust C-ABI library for this target:"
      echo "      cmake -S UI/WebApps -B build-$TARGET"
      echo "      cmake --build build-$TARGET"
    fi
    ;;
  macos-arm64)
    echo "==> [lb-build] Bundle ready for macOS (arm64)."
    echo "    To compile the native Rust C-ABI library:"
    echo "      cmake -S UI/WebApps -B build-macos-arm64 -DLADYBIRD_WEBAPPS_CARGO_TARGET=aarch64-apple-darwin"
    echo "      cmake --build build-macos-arm64"
    ;;
  windows-x64)
    echo "==> [lb-build] Bundle ready for Windows (x64)."
    echo "    To compile the native Rust C-ABI library:"
    echo "      cmake -S UI/WebApps -B build-windows-x64 -DLADYBIRD_WEBAPPS_CARGO_TARGET=x86_64-pc-windows-msvc"
    echo "      cmake --build build-windows-x64"
    ;;
esac
