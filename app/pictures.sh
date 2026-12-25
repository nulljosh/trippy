#!/bin/bash
# Every picture on the site and the README's GIF, redrawn by the app from made-up data. release.sh runs this. Needs ffmpeg.
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
swift build --product TripwireMac
app=.build/debug/TripwireMac
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
perl -e 'alarm 300; exec @ARGV' "$app" --shots "$work"
jpg() { sips -s format jpeg -s formatOptions 82 "${@:3}" "$1" --out "../web/$2.jpg" >/dev/null; }
for look in light dark; do
  for p in live progress money launch progress-phone money-phone launch-phone; do jpg "$work/${p}-$look.png" "${p%-phone}-$look${p#"${p%-phone}"}"; done
  jpg "$work/live-$look.png" "live-$look-phone" -c 1120 1122 --cropOffset 1 1197   # a narrow screen gets the right-hand pane
done
APP=$app ./film.sh
# A new number on each picture, so no browser shows the old one.
v=$(sed -nE 's/.*MARKETING_VERSION: *"?([0-9.]+).*/\1/p' project.yml | head -1)
sed -i '' -E "s/((live|progress|money|launch)-(light|dark)(-phone)?\.jpg)(\?v=[0-9.]+)?/\1?v=$v/g" ../web/index.html
