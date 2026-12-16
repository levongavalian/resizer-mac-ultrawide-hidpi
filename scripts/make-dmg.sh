#!/bin/sh
# Builds a universal Resizer.app and packs it into dist/Resizer.dmg (run on a Mac).
set -e
cd "$(dirname "$0")/.."

VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' src/Info.plist)
BUILD=build
APP="$BUILD/Resizer.app"
rm -rf "$BUILD" dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist

clang -fobjc-arc -O2 -mmacosx-version-min=11.0 -arch arm64 -arch x86_64 \
    -framework Cocoa -framework CoreGraphics -framework ServiceManagement \
    src/main.m -o "$APP/Contents/MacOS/Resizer"
cp src/Info.plist "$APP/Contents/Info.plist"
iconutil -c icns src/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$APP"

STAGE="$BUILD/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname Resizer -srcfolder "$STAGE" -ov -format UDZO "dist/Resizer-$VERSION.dmg"
echo "Built dist/Resizer-$VERSION.dmg"
