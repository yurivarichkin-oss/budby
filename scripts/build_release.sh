#!/bin/zsh
# Збирає реліз Budby: universal-застосунок із вкладеним yt-dlp → DMG «перетягни в Програми».
# Результат: dist/Budby-<версія>.dmg (+ .sha256).
#
# Підпис — локальний (ad-hoc): без платної підписки Apple Developer. Тому при першому запуску
# macOS попросить підтвердити відкриття (README → «Встановлення»).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
YTDLP_VERSION=2026.11.23
DIST=dist
APP="$DIST/Budby.app"
DMG="$DIST/Budby-$VERSION.dmg"

echo "▸ Budby $VERSION"

# 1) yt-dlp (офіційна збірка «onedir» — стартує за частку секунди), з перевіркою контрольної суми
if [ ! -x vendor/yt-dlp-dir/yt-dlp_macos ]; then
  echo "▸ Завантажую yt-dlp $YTDLP_VERSION"
  mkdir -p vendor && cd vendor
  base="https://github.com/yt-dlp/yt-dlp/releases/download/$YTDLP_VERSION"
  curl -sSL -o yt-dlp_macos.zip "$base/yt-dlp_macos.zip"
  curl -sSL -o SHA2-256SUMS "$base/SHA2-256SUMS"
  expected=$(grep " yt-dlp_macos.zip$" SHA2-256SUMS | awk '{print $1}')
  actual=$(shasum -a 256 yt-dlp_macos.zip | awk '{print $1}')
  [ "$expected" = "$actual" ] || { echo "✘ контрольна сума yt-dlp не збігається"; exit 1; }
  rm -rf yt-dlp-dir && mkdir yt-dlp-dir && ditto -x -k yt-dlp_macos.zip yt-dlp-dir
  cd ..
fi

# 2) universal-збірка (Apple Silicon + Intel)
echo "▸ Збираю (arm64 + x86_64)"
swift build -c release --arch arm64 --arch x86_64 2>&1 | grep -E "error:" && exit 1
BIN=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Budby
lipo -info "$BIN"

# 3) застосунок
rm -rf "$DIST" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Budby"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp -R Resources/en.lproj Resources/uk.lproj "$APP/Contents/Resources/"
ditto vendor/yt-dlp-dir "$APP/Contents/Resources/yt-dlp"
echo -n "$YTDLP_VERSION" > "$APP/Contents/Resources/yt-dlp/VERSION"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"

# 4) підпис (ad-hoc) і перевірка
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP" && echo "▸ Підпис перевірено"

# 5) DMG: застосунок + ярлик «Програми», фон і розташування іконок
echo "▸ Пакую DMG"
STAGE="$DIST/stage"; mkdir -p "$STAGE/.background"
ditto "$APP" "$STAGE/Budby.app"
ln -s /Applications "$STAGE/Applications"
swift scripts/make_dmg_background.swift "$DIST/bg.png" >/dev/null
tiffutil -cathidpicheck "$DIST/bg.png" "$DIST/bg.2x.png" -out "$STAGE/.background/bg.tiff" >/dev/null 2>&1
RW="$DIST/rw.dmg"
hdiutil create -quiet -volname "Budby" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW"
MNT=$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | awk -F'\t' '/\/Volumes\// {print $NF}')
# вигляд вікна (якщо Finder дозволить; інакше DMG усе одно робочий)
osascript <<APPLESCRIPT || echo "  (розташування іконок не застосовано — DMG робочий)"
tell application "Finder"
  tell disk "Budby"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 840, 562}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:bg.tiff"
    set position of item "Budby.app" of container window to {170, 210}
    set position of item "Applications" of container window to {470, 210}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
sync
hdiutil detach -quiet "$MNT"
hdiutil convert -quiet "$RW" -format ULFO -o "$DMG"   # стиснення LZFSE
rm -rf "$RW" "$STAGE" "$DIST/bg.png" "$DIST/bg.2x.png"

shasum -a 256 "$DMG" | tee "$DMG.sha256"
ls -lh "$DMG" | awk '{print "▸ Готово:", $NF, $5}'
