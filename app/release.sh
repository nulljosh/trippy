#!/bin/bash
# Universal build, signed with the Developer ID, notarized by Apple, in a disk image: ./release.sh [out folder]
# Needs the Developer ID in ~/.appstoreconnect/devid or in the keychain, and `asc` signed in. It doesn't publish anything.
set -euo pipefail
cd "$(dirname "$0")"
ID_DIR=${ID_DIR:-$HOME/.appstoreconnect/devid}; OUT=$(mkdir -p "${1:-dist}" && cd "${1:-dist}" && pwd)
WORK=$(mktemp -d); KC="$WORK/sign.keychain-db"; KP=$(uuidgen)
BEFORE=$(security list-keychains -d user | tr -d '" ')
cleanup() { security list-keychains -d user -s $BEFORE; security delete-keychain "$KC" 2>/dev/null || true; rm -rf "${WORK:?}"; }
trap cleanup EXIT

# On macOS 13 a new keychain sometimes can't find Apple's chain, so each one signs a small file first.
keys() {
  security list-keychains -d user -s $BEFORE; security delete-keychain "$KC" 2>/dev/null || true
  KC="$WORK/sign$(uuidgen).keychain-db"
  security create-keychain -p "$KP" "$KC"; security unlock-keychain -p "$KP" "$KC"; security set-keychain-settings "$KC"
  security import "$ID_DIR/devid.p12" -k "$KC" -P "$(cat "$ID_DIR/devid.p12.pass")" -T /usr/bin/codesign > /dev/null
  [ -f "$ID_DIR/g2.cer" ] && security import "$ID_DIR/g2.cer" -k "$KC" > /dev/null 2>&1 || true
  security set-key-partition-list -S apple-tool:,apple: -s -k "$KP" "$KC" > /dev/null
  security list-keychains -d user -s "$KC" $BEFORE
  WHO=$(security find-identity -v -p codesigning "$KC" | awk '/Developer ID Application/ {print $2; exit}')
  [ -n "$WHO" ] || { echo "no Developer ID found in $ID_DIR"; exit 1; }
  cp /bin/ls "$WORK/try"; codesign --force -s "$WHO" "$WORK/try" 2> /dev/null && echo "keychain ready after $n"
}
if [ -f "$ID_DIR/devid.p12" ]; then
  for n in 1 2 3 4 5 6 7 8 9 10; do keys && break; [ $n = 10 ] && { echo "codesign can't use the certificate"; exit 1; }; sleep 15; done
else   # no file here, so the one installed in this Mac's own keychain
  WHO=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')
  [ -n "$WHO" ] || { echo "no Developer ID in $ID_DIR or in the keychain"; exit 1; }
fi

echo "0. pictures"
./pictures.sh
git add ../web/*.jpg ../web/*.gif ../web/index.html && { git diff --cached --quiet -- ../web || git commit -qm "New pictures for the site and README" -- ../web; }
echo "1. build"
./build.sh --universal
APP="$WORK/Trippy.app"; ditto dist/Trippy.app "$APP"
[ "$(lipo -archs "$APP/Contents/MacOS/Trippy" | tr ' ' '\n' | sort | xargs)" = "arm64 x86_64" ] || { echo "not a universal build"; exit 1; }

echo "2. sign"
codesign --force --options runtime --timestamp -s "$WHO" "$APP"
codesign --verify --strict "$APP"

echo "3. disk image"
DMG="$OUT/Trippy.dmg"   # the same name every time, so the site's download link never changes
M="$WORK/volume"; mkdir "$M"; rm -f "$DMG"
hdiutil create -quiet -size "$(($(du -sm "$APP" | cut -f1) + 20))m" -fs HFS+ -volname Trippy -o "$WORK/raw.dmg"
hdiutil attach -quiet -nobrowse -owners off -mountpoint "$M" "$WORK/raw.dmg"
OK=1; ditto --noextattr --norsrc "$APP" "$M/Trippy.app" && ln -s /Applications "$M/Applications" && codesign --verify --deep --strict "$M/Trippy.app" || OK=0
hdiutil detach -quiet "$M"; [ $OK = 1 ] || { echo "the app didn't copy cleanly"; exit 1; }
hdiutil convert -quiet "$WORK/raw.dmg" -format UDZO -o "$DMG"
codesign --timestamp -s "$WHO" "$DMG"

echo "4. notarize"
asc notarization submit --file "$DMG" --wait --output json | tee "$WORK/notary.json"
grep -q Accepted "$WORK/notary.json" || { echo "Apple didn't accept it"; exit 1; }
xcrun stapler staple -q "$DMG"
spctl -a -t open --context context:primary-signature "$DMG" && echo "ready: $DMG"
