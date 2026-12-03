#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Verification render: rasterises the shipped VectorDrawables (background +
# foreground, converted back to SVG by vd2svg.py) over the adaptive icon's 72 dp
# visible window at 512 px and compares the result with icon-512.png.
# Also checks the monochrome layer's alpha coverage against the foreground's.
# Needs python3, rsvg-convert (librsvg) and ImageMagick.
# usage: branding/icon/tools/verify.sh   (no arguments; the limit is fixed at RMSE 0.01)
set -eu
if [ "$#" -ne 0 ]; then
  echo "usage: verify.sh (takes no arguments; the RMSE limit is fixed)" >&2
  exit 2
fi
export PYTHONDONTWRITEBYTECODE=1
TOOLS=$(cd "$(dirname "$0")" && pwd)
ICON=$TOOLS/..
RES=${RES:-$ICON/../../android/app/src/main/res}
MAX=0.01
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 "$TOOLS/vd2svg.py" "$tmp/vd.svg" 18 18 72 72 \
  "$RES/drawable/ic_launcher_background.xml" "$RES/drawable/ic_launcher_foreground.xml"
rsvg-convert -w 512 -h 512 "$tmp/vd.svg" -o "$tmp/vd-512.png"
cp "$tmp/vd-512.png" "${VERIFY_OUT:-$tmp/out.png}"
# compare exits 0 (identical), 1 (differ) or 2 (error: missing/unreadable image);
# only 0 and 1 with an output that is exactly one numeric normalised metric count as a
# measurement.
# The images are compared as copies under fixed names inside $tmp, from $tmp, so no
# caller-controlled path (a directory name with parentheses or newlines) can reach
# compare's text, where its warnings quote the file name and could pose as a metric.
# usage: metric <a.png> <b.png>; sets RAW (compare's text) and FRAC (fraction).
NUM='[0-9]+(\.[0-9]+)?([eE][-+]?[0-9]+)?'
metric() {
  if ! cp -- "$1" "$tmp/cmp-a.png" 2>/dev/null || ! cp -- "$2" "$tmp/cmp-b.png" 2>/dev/null; then
    echo "FAIL: image comparison error: cannot read an input image" >&2
    exit 1
  fi
  status=0
  # compare prints its metric on stderr; -quiet drops libpng/decoder warnings, which
  # compare would otherwise glue onto the metric with no separator.
  RAW=$(cd "$tmp" && magick compare -quiet -metric RMSE cmp-a.png cmp-b.png null: 2>&1) || status=$?
  if [ "$status" -gt 1 ]; then
    echo "FAIL: image comparison error (exit $status): $RAW" >&2
    exit 1
  fi
  # The whole output must be exactly one "<raw> (<fraction>)" record, with nothing but
  # white space before or after it: a number prepended or appended to the real metric
  # (a wrapper, a warning quoting a pair) is no measurement, so refuse instead of
  # choosing a number. Line breaks are flattened first, so two records stay two records.
  flat=$(printf '%s' "$RAW" | tr '\n\r\t' '   ')
  if ! printf '%s' "$flat" | grep -Eq "^ *$NUM \\($NUM\\) *$"; then
    echo "FAIL: expected exactly one numeric metric from compare, nothing else: $RAW" >&2
    exit 1
  fi
  FRAC=$(printf '%s' "$flat" | sed 's/.*(\(.*\)) *$/\1/')
}
metric "$tmp/vd-512.png" "$ICON/icon-512.png"
frac=$FRAC
echo "VectorDrawable render vs icon-512.png: RMSE $RAW"
# Monochrome: same silhouette as the foreground (alpha only).
python3 "$TOOLS/vd2svg.py" "$tmp/fg.svg" 18 18 72 72 "$RES/drawable/ic_launcher_foreground.xml"
python3 "$TOOLS/vd2svg.py" "$tmp/mono.svg" 18 18 72 72 "$RES/drawable/ic_launcher_monochrome.xml"
rsvg-convert -w 512 -h 512 "$tmp/fg.svg" -o "$tmp/fg.png"
rsvg-convert -w 512 -h 512 "$tmp/mono.svg" -o "$tmp/mono.png"
magick "$tmp/fg.png" -alpha extract "$tmp/fg-a.png"
magick "$tmp/mono.png" -alpha extract "$tmp/mono-a.png"
metric "$tmp/fg-a.png" "$tmp/mono-a.png"
mfrac=$FRAC
echo "Monochrome alpha vs foreground alpha: RMSE $RAW"
awk -v a="$frac" -v b="$mfrac" -v m="$MAX" 'BEGIN { exit !(a <= m && b <= m) }' \
  || { echo "FAIL: render differs by more than $MAX" >&2; exit 1; }
echo "OK (limit $MAX)"
