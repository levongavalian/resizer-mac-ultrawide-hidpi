#!/bin/sh
# Builds Resizer.app on this Mac, installs it into Applications and opens it.
# Run:  sh install.sh
set -e
cd "$(dirname "$0")"

echo "==> Resizer installer"

if ! xcode-select -p >/dev/null 2>&1 || ! command -v clang >/dev/null 2>&1; then
    echo "Apple's free Command Line Tools are needed to build the app."
    echo "A window will pop up: click Install, wait for it to finish, then run this again."
    xcode-select --install || true
    exit 1
fi

BUILD="$(mktemp -d)"
APP="$BUILD/Resizer.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp src/Info.plist "$APP/Contents/Info.plist"

echo "==> Building"
clang -fobjc-arc -O2 -mmacosx-version-min=11.0 \
    -framework Cocoa -framework CoreGraphics -framework ServiceManagement \
    src/main.m -o "$APP/Contents/MacOS/Resizer"

if [ -d src/AppIcon.iconset ] && command -v iconutil >/dev/null 2>&1; then
    iconutil -c icns src/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns" || true
fi

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

# Quit a running copy (it restores your displays on the way out).
if pgrep -x Resizer >/dev/null 2>&1; then
    pkill -x Resizer || true
    sleep 1
fi

DEST="/Applications"
if ! [ -w "$DEST" ]; then
    DEST="$HOME/Applications"
    mkdir -p "$DEST"
fi
rm -rf "$DEST/Resizer.app"
ditto "$APP" "$DEST/Resizer.app"
rm -rf "$BUILD"

echo "==> Installed to $DEST/Resizer.app"
open "$DEST/Resizer.app"
echo "Look for the display icon in your menu bar."
