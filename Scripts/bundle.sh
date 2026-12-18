#!/bin/sh
# Assembles build/Wend.app from the SwiftPM executables; no Xcode project.
set -eu
cd "$(dirname "$0")/.."

swift build -c release --product WendApp
swift build -c release --product wend

APP="build/Wend.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp .build/release/WendApp "$APP/Contents/MacOS/Wend"
# Not next to Wend in MacOS/: the default APFS volume is case-insensitive.
cp .build/release/wend "$APP/Contents/Helpers/wend"
cp Bundling/Info.plist "$APP/Contents/Info.plist"

cp Bundling/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - --identifier dev.ndmik.wend.cli "$APP/Contents/Helpers/wend"
codesign --force --sign - --identifier dev.ndmik.wend "$APP"
codesign --verify --strict --deep "$APP"
echo "built $APP"

if [ "${1:-}" = "--install" ]; then
    Scripts/install.sh "$APP" /Applications
    mkdir -p "$HOME/.local/bin"
    ln -sf /Applications/Wend.app/Contents/Helpers/wend "$HOME/.local/bin/wend"
fi
