#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Regenerates the Android VectorDrawables from the three layer SVG masters in
# branding/icon/. The masters, icon.svg, icon-512.png and preview.png are sourced
# from the approved Ember Glow proposal and are not regenerated here (see README.md).
# Needs python3. usage (from anywhere): branding/icon/tools/build.sh
set -eu
export PYTHONDONTWRITEBYTECODE=1
TOOLS=$(cd "$(dirname "$0")" && pwd)
ICON=$TOOLS/..
RES=${RES:-$ICON/../../android/app/src/main/res}
for layer in background foreground monochrome; do
  python3 "$TOOLS/svg2vd.py" "$ICON/ic_launcher_$layer.svg" "$RES/drawable/ic_launcher_$layer.xml" \
    "Generated from branding/icon/ic_launcher_$layer.svg by branding/icon/tools/build.sh; edit the SVG, not this file."
done
