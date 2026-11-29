#!/usr/bin/env bash
# Build, stamp, sign and (by default) install PixelSaver.saver. See Shared/Contract.md §5.
# Usage: scripts/install.sh [--app] [--no-install]
set -euo pipefail

usage() { echo "Usage: $(basename "$0") [--app] [--no-install]"; }

BUILD_APP=0
INSTALL=1
for arg in "$@"; do
    case "$arg" in
        --app) BUILD_APP=1 ;;
        --no-install) INSTALL=0 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "error: unknown argument: $arg" >&2; usage >&2; exit 2 ;;
    esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

step() { printf '\n==> %s\n' "$*"; }

build_scheme() {
    xcodebuild -project PixelSaver.xcodeproj -scheme "$1" -configuration Debug \
        -derivedDataPath build ARCHS=arm64 build
}

PRODUCTS="$ROOT/build/Build/Products/Debug"
BUILT_SAVER="$PRODUCTS/PixelSaver.saver"
[[ -n "${HOME:-}" && -d "$HOME" ]] || { echo "HOME is empty or missing; refusing to install" >&2; exit 1; }
INSTALL_DIR="$HOME/Library/Screen Savers"
INSTALLED_SAVER="$INSTALL_DIR/PixelSaver.saver"

step "1. Generate Xcode project (xcodegen)"
xcodegen generate

step "2. Build PixelSaver.saver (Debug, arm64)"
build_scheme PixelSaver

step "3. Write build stamp"
if [[ ! -d "$BUILT_SAVER" ]]; then
    echo "error: built bundle not found at $BUILT_SAVER" >&2
    exit 1
fi
STAMP="$(date -u +%Y%m%d-%H%M%S)"
/usr/libexec/PlistBuddy -c "Set :PixelSaverBuildStamp $STAMP" "$BUILT_SAVER/Contents/Info.plist"
echo "PixelSaverBuildStamp = $STAMP"

# Editing Info.plist invalidates Xcode's signature, so sign again afterwards.
step "4. Re-sign ad-hoc"
codesign --force --sign - --deep "$BUILT_SAVER"
codesign --verify --deep --strict "$BUILT_SAVER"

if [[ "$INSTALL" -eq 1 ]]; then
    step "5. Install to $INSTALL_DIR"
    mkdir -p "$INSTALL_DIR"
    rm -rf "$INSTALLED_SAVER"
    cp -R "$BUILT_SAVER" "$INSTALLED_SAVER"
    xattr -cr "$INSTALLED_SAVER"
    # Kill the host so it loads the new code. It's fine if it isn't running.
    # Never while a saver is showing: that leaves macOS stuck in "Screen Saver
    # Already Running" (FINDINGS.md finding 11, Contract A14).
    if pgrep -x ScreenSaverEngine >/dev/null; then
        echo "ScreenSaverEngine is running (a saver is showing); NOT restarting legacyScreenSaver." >&2
        echo "Dismiss the saver, then re-run this script so the new build loads." >&2
    else
        killall legacyScreenSaver legacyScreenSaver-x86_64 2>/dev/null || true
    fi
    REPORT_SAVER="$INSTALLED_SAVER"
else
    step "5. Install skipped (--no-install)"
    REPORT_SAVER="$BUILT_SAVER"
fi

APP_PATH=""
if [[ "$BUILD_APP" -eq 1 ]]; then
    step "6. Build PixelSaverApp (Debug, arm64)"
    build_scheme PixelSaverApp
    APP_PATH="$PRODUCTS/PixelSaverApp.app"
    if [[ ! -d "$APP_PATH" ]]; then
        echo "error: built app not found at $APP_PATH" >&2
        exit 1
    fi
fi

# The summary runs last so it stays visible at the end of the output.
step "7. Summary"
echo "Build stamp: $STAMP"
echo "Saver bundle: $REPORT_SAVER"
for key in NSPrincipalClass PixelSaverBuildStamp; do
    plutil -p "$REPORT_SAVER/Contents/Info.plist" | grep "\"$key\""
done
# codesign -d writes to stderr.
codesign -dv "$REPORT_SAVER" 2>&1
if [[ -n "$APP_PATH" ]]; then
    echo "App: $APP_PATH"
fi
