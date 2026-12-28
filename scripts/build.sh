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
<key>CFBundleShortVersionString</key><string>0.2</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>15.2</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
xattr -cr "$NEW"
# With this certificate in the keychain, macOS keeps the permissions from one build to the next.
# Without it the signature is ad hoc, and each change of the code loses them.
CERT="Jump Anywhere Local Signing"
IDENTITY="$(security find-identity -p codesigning | awk -v n="\"$CERT\"" 'index($0, n) { print $2; exit }')"
codesign --force --timestamp=none --sign "${IDENTITY:--}" --identifier "$ID" "$NEW"

# What macOS remembers with a permission.
rule_of() { codesign -d -r- "$1" 2>/dev/null | sed -n 's/^.*designated => //p'; }
hash_of() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
if [ -d "$APP" ] && [ "$(hash_of "$APP")" = "$(hash_of "$NEW")" ] && [ "$(rule_of "$APP")" = "$(rule_of "$NEW")" ]; then
  echo "Same app as before: permissions stay valid."
else
  if [ -d "$APP" ] && [ "$(rule_of "$APP")" = "$(rule_of "$NEW")" ]; then
    echo "New build, same certificate: permissions stay valid."
  elif [ -d "$APP" ]; then
    echo "The signature changed: macOS forgets its permissions. See README, 'After a rebuild'."
  fi
  mkdir -p "$OUT"
  rm -rf "$APP"
  ditto "$NEW" "$APP"
fi
codesign --verify --strict "$APP"
echo "$APP"
if [ "${1:-}" = "--open" ]; then open "$APP"; fi
