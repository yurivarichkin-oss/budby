#!/bin/zsh
# Збирає Budby.app і запускає його (попередній екземпляр закривається).
set -e
cd "$(dirname "$0")/.."
swift build -c release
APP=build/Budby.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Budby "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP" >/dev/null
pkill -x Budby 2>/dev/null && sleep 1 || true
open "$APP"
echo "Budby запущено: $APP"
