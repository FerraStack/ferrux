#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Reads a raw `adb exec-out screencap` frame from stdin (a 12- or 16-byte header, then RGBA)
and prints facts about painted pixels, so CI can check colours without an image library.

  ci-frame.py status-bar          -> "same|different <bar> <below> <ratio>"
  ci-frame.py region X0 Y0 X1 Y1  -> "<background> <ratio>"
  ci-frame.py nav-icons Y0        -> "<background> <glyph> <ratio> all=<back>,<home>,<recents>"
  ci-frame.py side-nav-icons X0 X1 -> the same for a bar on a side (columns X0..X1, any order)
  ci-frame.py glyph X0 Y0 X1 Y1   -> "<background> <glyph> <ratio>"

Exit status 3 means the frame was cut short (nothing was measured).

The ratio is the best WCAG contrast between any pixel of the region (the glyphs) and the
background (for the `nav-icons` modes, the worst of the three buttons, each against its own
background). For `status-bar` the region is the clock's area and the background is the bar
between the clock and the icons; for `region` it is the pixel at the right edge of the
region's first row.
"""
import sys
from collections import Counter


def main() -> int:
    data = sys.stdin.buffer.read()
    w = int.from_bytes(data[0:4], "little")
    h = int.from_bytes(data[4:8], "little")
    off = len(data) - w * h * 4
    # A capture cut short (the emulator can drop the end of the stream) has no header of a known
    # size: say so with its own status, so the caller captures again instead of reading garbage.
    if w <= 0 or h <= 0 or off not in (12, 16):
        print("truncated frame: %d bytes for %dx%d" % (len(data), w, h), file=sys.stderr)
        return 3

    def px(x, y):
        i = off + (y * w + x) * 4
        return tuple(data[i:i + 3])

    def lum(c):
        def f(v):
            v /= 255
            return v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4

        return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2])

    def ratio(a, b):
        hi, lo = sorted((lum(a), lum(b)), reverse=True)
        return (hi + 0.05) / (lo + 0.05)

    def hexc(c):
        return "#%02x%02x%02x" % c

    def best(x0, y0, x1, y1, bg):
        return max(ratio(px(x, y), bg) for y in range(y0, y1) for x in range(x0, x1))

    mode = sys.argv[1]
    if mode == "status-bar":
        below = px(w - 24, h // 8)  # the screen background, right of the title
        bar = px(w // 2, 8)  # the status bar between the clock and the icons
        same = all(abs(a - b) <= 2 for a, b in zip(bar, below))
        r = best(w // 40, 20, w // 4, h // 24, bar)
        print("%s %s %s %.2f" % ("same" if same else "different", hexc(bar), hexc(below), r))
    elif mode == "region":
        x0, y0, x1, y1 = (int(v) for v in sys.argv[2:6])
        bg = px(x1 - 1, y0 + 1)
        print("%s %.2f" % (hexc(bg), best(x0, y0, x1, y1, bg)))
    elif mode == "glyph":
        # The colour of the region's background (its first row's right edge) and of the pixel
        # that contrasts most with it: what a program's own cells are painted in.
        x0, y0, x1, y1 = (int(v) for v in sys.argv[2:6])
        bg = px(x1 - 1, y0 + 1)
        r, g = 0.0, bg
        for y in range(y0, y1):
            for x in range(x0, x1):
                c = px(x, y)
                v = ratio(c, bg)
                if v > r:
                    r, g = v, c
        print("%s %s %.2f" % (hexc(bg), hexc(g), r))
    elif mode in ("nav-icons", "side-nav-icons"):
        # The three-button bar: rows Y0.. of the frame, or for a bar on a side the columns
        # X0..X1 over the whole height. Each button is judged on its own: the bar is cut into
        # thirds along its length (Back, Home, Recents; top to bottom on a side), the background
        # of a third is its most common colour and its glyph is the pixel contrasting most with
        # that background. One button that reads well says nothing about its neighbours, so the
        # result is the worst of the three: "<background> <glyph> <ratio> all=<a>,<b>,<c>".
        if mode == "nav-icons":
            y0 = int(sys.argv[2])
            thirds = [(k * w // 3, y0, (k + 1) * w // 3, h) for k in range(3)]
        else:
            x0, x1 = int(sys.argv[2]), int(sys.argv[3])
            thirds = [(x0, k * h // 3, x1, (k + 1) * h // 3) for k in range(3)]
        worst = None
        ratios = []
        for xa, ya, xb, yb in thirds:
            counts = Counter(px(x, y) for y in range(ya, yb) for x in range(xa, xb))
            bg = counts.most_common(1)[0][0]
            r, g = 0.0, bg
            for c in counts:
                v = ratio(c, bg)
                if v > r:
                    r, g = v, c
            ratios.append(r)
            if worst is None or r < worst[2]:
                worst = (bg, g, r)
        print("%s %s %.2f all=%s" % (hexc(worst[0]), hexc(worst[1]), worst[2],
                                     ",".join("%.2f" % r for r in ratios)))
    else:
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
