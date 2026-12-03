#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Reads a raw `adb exec-out screencap` frame from stdin (a 12- or 16-byte header, then RGBA)
and prints facts about painted pixels, so CI can check colours without an image library.

  ci-frame.py status-bar          -> "same|different <bar> <below> <ratio>"
  ci-frame.py region X0 Y0 X1 Y1  -> "<background> <ratio>"
  ci-frame.py nav-icons Y0        -> "<background> <glyph> <ratio>"
  ci-frame.py glyph X0 Y0 X1 Y1   -> "<background> <glyph> <ratio>"

The ratio is the best WCAG contrast between any pixel of the region (the glyphs) and the
background. For `status-bar` the region is the clock's area and the background is the bar
between the clock and the icons; for `region` it is the pixel at the right edge of the
region's first row.
"""
import sys


def main() -> int:
    data = sys.stdin.buffer.read()
    w = int.from_bytes(data[0:4], "little")
    h = int.from_bytes(data[4:8], "little")
    off = len(data) - w * h * 4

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
    elif mode == "nav-icons":
        # The three-button bar: rows Y0.. of the frame, between the screen's side margins. The
        # background is the colour at the left margin; the glyph is the pixel contrasting most.
        y0 = int(sys.argv[2])
        x0, x1 = w // 8, w - w // 8
        bg = px(w // 40, (y0 + h) // 2)
        r, g = 0.0, bg
        for y in range(y0, h):
            for x in range(x0, x1):
                c = px(x, y)
                v = ratio(c, bg)
                if v > r:
                    r, g = v, c
        print("%s %s %.2f" % (hexc(bg), hexc(g), r))
    else:
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
