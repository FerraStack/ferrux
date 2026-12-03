#!/bin/sh
# Verification render: rasterises the shipped VectorDrawables (background +
# foreground, converted back to SVG by vd2svg.py) over the adaptive icon's 72 dp
# visible window at 512 px and compares the result with icon-512.png.
# Also checks the monochrome layer's alpha coverage against the foreground's.
# Needs python3, rsvg-convert (librsvg) and ImageMagick.
# usage: branding/icon/tools/verify.sh [max-RMSE-fraction, default 0.01]
set -eu
export PYTHONDONTWRITEBYTECODE=1
TOOLS=$(cd "$(dirname "$0")" && pwd)
ICON=$TOOLS/..
RES=${RES:-$ICON/../../android/app/src/main/res}
MAX=${1:-0.01}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 "$TOOLS/vd2svg.py" "$tmp/vd.svg" 18 18 72 72 \
  "$RES/drawable/ic_launcher_background.xml" "$RES/drawable/ic_launcher_foreground.xml"
rsvg-convert -w 512 -h 512 "$tmp/vd.svg" -o "$tmp/vd-512.png"
cp "$tmp/vd-512.png" "${VERIFY_OUT:-$tmp/out.png}"
# Normalised RMSE (0 = identical); compare exits 1 when the images differ at all.
rmse=$(magick compare -metric RMSE "$tmp/vd-512.png" "$ICON/icon-512.png" "$tmp/diff.png" 2>&1 || true)
frac=$(printf '%s' "$rmse" | sed -n 's/.*(\(.*\)).*/\1/p')
echo "VectorDrawable render vs icon-512.png: RMSE $rmse"
# Monochrome: same silhouette as the foreground (alpha only).
python3 "$TOOLS/vd2svg.py" "$tmp/fg.svg" 18 18 72 72 "$RES/drawable/ic_launcher_foreground.xml"
python3 "$TOOLS/vd2svg.py" "$tmp/mono.svg" 18 18 72 72 "$RES/drawable/ic_launcher_monochrome.xml"
rsvg-convert -w 512 -h 512 "$tmp/fg.svg" -o "$tmp/fg.png"
rsvg-convert -w 512 -h 512 "$tmp/mono.svg" -o "$tmp/mono.png"
magick "$tmp/fg.png" -alpha extract "$tmp/fg-a.png"
magick "$tmp/mono.png" -alpha extract "$tmp/mono-a.png"
mrmse=$(magick compare -metric RMSE "$tmp/fg-a.png" "$tmp/mono-a.png" "$tmp/mdiff.png" 2>&1 || true)
mfrac=$(printf '%s' "$mrmse" | sed -n 's/.*(\(.*\)).*/\1/p')
echo "Monochrome alpha vs foreground alpha: RMSE $mrmse"
awk -v a="$frac" -v b="$mfrac" -v m="$MAX" 'BEGIN { exit !(a <= m && b <= m) }' \
  || { echo "FAIL: render differs by more than $MAX" >&2; exit 1; }
echo "OK (limit $MAX)"
