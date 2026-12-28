#!/bin/bash
# Builds "build/Jump Anywhere.app". With --open it also starts it.
# JUMP_OUT=folder puts the app there, so a test build does not touch the one in use.
# When nothing changed, the app on disk stays as it is, and so do its macOS permissions.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${JUMP_OUT:-$PWD/build}"
APP="$OUT/Jump Anywhere.app"
ID="ai.tensormedical.jumpanywhere"

swift build -c release --product JumpAnywhere
BIN="$(swift build -c release --show-bin-path)/JumpAnywhere"

NEW="$(mktemp -d)/Jump Anywhere.app"
trap 'rm -rf "$(dirname "$NEW")"' EXIT
mkdir -p "$NEW/Contents/MacOS"
cp "$BIN" "$NEW/Contents/MacOS/JumpAnywhere"
cat > "$NEW/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleName</key><string>Jump Anywhere</string>
<key>CFBundleExecutable</key><string>JumpAnywhere</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.2</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
xattr -cr "$NEW"
codesign --force --sign - --identifier "$ID" "$NEW"

hash_of() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
if [ -d "$APP" ] && [ "$(hash_of "$APP")" = "$(hash_of "$NEW")" ]; then
  echo "Same app as before: permissions stay valid."
else
  [ -d "$APP" ] && echo "The app changed: macOS forgets its permissions. See README, 'After a rebuild'."
  mkdir -p "$OUT"
  rm -rf "$APP"
  ditto "$NEW" "$APP"
fi
codesign --verify --strict "$APP"
echo "$APP"
if [ "${1:-}" = "--open" ]; then open "$APP"; fi
