#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Regenerates the Android VectorDrawables from the SVG sources in branding/icon/:
# the three launcher layers and the notification icon. The layer masters, icon.svg,
# icon-512.png and preview.png are sourced from the approved Ember Glow proposal and
# are not regenerated here; ic_notification.svg is derived from the monochrome layer
# (see README.md).
# Needs python3. usage (from anywhere): branding/icon/tools/build.sh
set -eu
export PYTHONDONTWRITEBYTECODE=1
TOOLS=$(cd "$(dirname "$0")" && pwd)
ICON=$TOOLS/..
RES=${RES:-$ICON/../../android/app/src/main/res}
for name in ic_launcher_background ic_launcher_foreground ic_launcher_monochrome ic_notification; do
  python3 "$TOOLS/svg2vd.py" "$ICON/$name.svg" "$RES/drawable/$name.xml" \
    "Generated from branding/icon/$name.svg by branding/icon/tools/build.sh; edit the SVG, not this file."
done
