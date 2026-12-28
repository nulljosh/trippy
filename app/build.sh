#!/bin/bash
# Builds dist/Trippy.app. ./build.sh for this Mac, ./build.sh --universal for a release.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(awk '/MARKETING_VERSION/ {print $2}' project.yml)
[ -d /Applications/Xcode.app ] && export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
ARCH=(); [ "${1:-}" = --universal ] && ARCH=(--arch arm64 --arch x86_64)
swift build -c release --product TripwireMac ${ARCH[@]+"${ARCH[@]}"}
BIN=$(swift build -c release --product TripwireMac ${ARCH[@]+"${ARCH[@]}"} --show-bin-path)/TripwireMac
APP=dist/Trippy.app; rm -rf "${APP:?}"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Trippy"
# The Mac icon is the square brand tile, rounded and inset the way macOS draws its own.
SET=$(mktemp -d)/Trippy.iconset; mkdir "$SET"; swift icon.swift ../brand/icon-1024.png "$SET"
iconutil -c icns "$SET" -o "$APP/Contents/Resources/Trippy.icns"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.nulljosh.tripwire</string>
<key>CFBundleName</key><string>Trippy</string>
<key>CFBundleExecutable</key><string>Trippy</string>
<key>CFBundleIconFile</key><string>Trippy</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>com.nulljosh.tripwire</string><key>CFBundleURLSchemes</key><array><string>trippy</string></array></dict></array>
<key>NSHumanReadableCopyright</key><string>Copyright 2026 Joshua Trommel. Apache License 2.0</string>
</dict></plist>
P
# Signed as the same person every time, so the Keychain gives the next build its sign-ins back.
WHO=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')
codesign --force --options runtime -s "${WHO:--}" "$APP"
echo "$APP $VERSION ($(lipo -archs "$APP/Contents/MacOS/Trippy"))"
