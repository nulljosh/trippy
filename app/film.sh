#!/bin/bash
# The README's GIFs, drawn by the app itself from made-up issues: ./film.sh, after ./build.sh. Needs ffmpeg.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
for look in light dark; do
  mkdir -p "$work/$look"
  dist/Trippy.app/Contents/MacOS/Trippy --film "$work/$look" $look &
done
wait
gif() { # frames, width, colours, out
  ffmpeg -v error -y -framerate 8 -i "$1" -vf "scale=$2:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=$3:stats_mode=full[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" -loop 0 "$4"
}
for look in light dark; do
  gif "$work/$look/window-%03d.png" 1160 128 "../web/sweep-$look.gif"
  gif "$work/$look/tour-%03d.png" 1160 128 "../web/store-$look.gif"
  gif "$work/$look/menu-%03d.png" 680 96 "../web/menu-$look.gif"
done
ls -la ../web/*.gif
