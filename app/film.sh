#!/bin/bash
# The README's GIF, drawn by the app itself from made-up issues: ./film.sh, after ./build.sh. Needs ffmpeg.
# APP picks another build, for example APP=.build/debug/TripwireMac.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
for look in light dark; do
  mkdir -p "$work/$look"
  "${APP:-dist/Trippy.app/Contents/MacOS/Trippy}" --film "$work/$look" $look &
done
wait
for look in light dark; do
  n=0; for f in "$work/$look"/window-*.png "$work/$look"/tour-*.png; do mv "$f" "$work/$look/all-$(printf %03d $n).png"; n=$((n + 1)); done
  # Filmed at 8 pictures a second and played at 6, so there is time to read.
  ffmpeg -v error -y -framerate 6 -i "$work/$look/all-%03d.png" -vf "scale=1160:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=full[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" -loop 0 "../web/trippy-$look.gif"
  # A phone gets the same film without the sidebar, so the words are big enough to read.
  ffmpeg -v error -y -i "../web/trippy-$look.gif" -vf "crop=960:740:200:0,scale=760:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" -loop 0 "../web/trippy-$look-phone.gif"
done
ls -la ../web/*.gif
