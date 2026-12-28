#!/bin/bash
# Packs the built app into build/Jump-Anywhere-VERSION.dmg, with a link to Applications.
# Usage: scripts/dmg.sh [path to the app]. It does not build: a rebuild changes the ad hoc signature.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-build/Jump Anywhere.app}"
codesign --verify --strict "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
out="build/Jump-Anywhere-$version.dmg"
stage=$(mktemp -d); chmod 755 "$stage"
trap 'rm -rf "$stage"' EXIT
ditto --norsrc --noextattr "$app" "$stage/Jump Anywhere.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -format UDZO -fs HFS+ -volname "Jump Anywhere $version" -srcfolder "$stage" "$out"
hdiutil verify -quiet "$out"
echo "$out"
