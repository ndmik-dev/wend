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

# Ad-hoc signature: the helper first, then the app that seals it.
codesign --force --sign - --identifier dev.ndmik.wend.cli "$APP/Contents/Helpers/wend" >/dev/null 2>&1 || echo "warning: ad-hoc signing of wend failed"
codesign --force --sign - --identifier dev.ndmik.wend "$APP" >/dev/null 2>&1 || echo "warning: ad-hoc signing failed"
echo "built $APP"

# --install replaces the copy in /Applications, restarts it and links the CLI into ~/.local/bin.
if [ "${1:-}" = "--install" ]; then
	pkill -f "Wend.app/Contents/MacOS/Wend" 2>/dev/null || true
	i=0
	while pgrep -f "Wend.app/Contents/MacOS/Wend" >/dev/null && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
	if pgrep -f "Wend.app/Contents/MacOS/Wend" >/dev/null; then
		echo "error: the running Wend did not quit; quit it and run this again" >&2
		exit 1
	fi
	rm -rf /Applications/Wend.app
	cp -R "$APP" /Applications/Wend.app
	mkdir -p "$HOME/.local/bin"
	ln -sf /Applications/Wend.app/Contents/Helpers/wend "$HOME/.local/bin/wend"
	open /Applications/Wend.app
	echo "installed /Applications/Wend.app and ~/.local/bin/wend"
fi
