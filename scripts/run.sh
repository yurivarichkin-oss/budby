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
cp -R Resources/en.lproj Resources/uk.lproj "$APP/Contents/Resources/"
# постійний локальний підпис (scripts/setup_signing.sh) — дозволи macOS не злітають після оновлень
if security find-certificate -c "Budby Local Signing" >/dev/null 2>&1; then
  codesign --force --sign "Budby Local Signing" "$APP"
else
  codesign --force --sign - "$APP" >/dev/null
fi
pkill -x Budby 2>/dev/null && sleep 1 || true
open "$APP"
# перевірка: чи Budby справді живий через кілька секунд (а не впав на старті)
sleep 5
if pgrep -x Budby >/dev/null; then
  echo "Budby запущено: $APP"
else
  echo "ПОМИЛКА: Budby впав одразу після запуску."
  CRASH=$(ls -t ~/Library/Logs/DiagnosticReports/Budby-*.ips 2>/dev/null | head -1)
  [ -n "$CRASH" ] && python3 - "$CRASH" <<'PY'
import json, sys
d = json.loads(open(sys.argv[1]).read().split("\n", 1)[1])
t = [t for t in d["threads"] if t.get("triggered")][0]
for f in t["frames"][:6]:
    print("  ", f.get("symbol", "?"))
PY
  exit 1
fi
