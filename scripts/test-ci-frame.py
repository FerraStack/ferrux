#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Checks `ci-frame.py nav-icons` and `side-nav-icons` on synthetic frames, so the oracle that judges the three
navigation buttons is itself tested (no device needed). Run: python3 -I scripts/test-ci-frame.py

A frame is what `adb exec-out screencap` prints: a 12-byte header (width, height, format), then
RGBA rows. The bar is the bottom 48 px; each of the three buttons is a small rectangle in its own
third of the width, drawn in the colour the system picks for it.
"""
import os
import subprocess
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
FRAME = os.path.join(HERE, "ci-frame.py")

NORD = (0x2E, 0x34, 0x40)
SOLARIZED_LIGHT = (0xFD, 0xF6, 0xE3)
WHITE = (0xFF, 0xFF, 0xFF)
BLACK = (0x00, 0x00, 0x00)
# The system's button colours: dark buttons for the light appearance (measured on API 35), light
# buttons for the dark one.
DARK_GLYPH = (0x44, 0x46, 0x4F)
LIGHT_GLYPH = (0xE3, 0xE3, 0xE3)


def frame(w, h, app, bar, glyphs, bar_h=48):
    """`app` above the bar, `bar` behind the buttons, one glyph colour per button."""
    rows = []
    for y in range(h):
        row = []
        in_bar = y >= h - bar_h
        for x in range(w):
            c = bar if in_bar else app
            if in_bar and h - bar_h + 16 <= y < h - bar_h + 32:
                third = x * 3 // w
                centre = (2 * third + 1) * w // 6
                if abs(x - centre) < 8:
                    c = glyphs[third]
            row.append(bytes(c) + b"\xff")
        rows.append(b"".join(row))
    header = w.to_bytes(4, "little") + h.to_bytes(4, "little") + (1).to_bytes(4, "little")
    return header + b"".join(rows)


def nav_icons(data, h, bar_h=48):
    out = subprocess.run(
        [sys.executable, "-I", FRAME, "nav-icons", str(h - bar_h + 8)],
        input=data, capture_output=True, check=True,
    ).stdout.decode().split()
    ratios = [float(r) for r in out[3].removeprefix("all=").split(",")]
    return float(out[2]), ratios


class NavIcons(unittest.TestCase):
    def check(self, app, bar, glyph, expect_ok, w=1080, h=2400):
        worst, ratios = nav_icons(frame(w, h, app, bar, (glyph,) * 3), h)
        self.assertEqual(worst >= 3.0, expect_ok, (worst, ratios))
        self.assertEqual(min(ratios), worst)

    # The four combinations the Settings window has to get right: a dark and a light terminal
    # theme, on a device in light and in dark mode. The glyphs follow the device. Behind them is
    # the theme's own background where it is as dark or light as the device, else the backdrop.
    def test_nord_on_light_device(self):
        self.check(NORD, WHITE, DARK_GLYPH, True)

    def test_nord_on_dark_device(self):
        self.check(NORD, NORD, LIGHT_GLYPH, True)

    def test_solarized_light_on_light_device(self):
        self.check(SOLARIZED_LIGHT, SOLARIZED_LIGHT, DARK_GLYPH, True)

    def test_solarized_light_on_dark_device(self):
        self.check(SOLARIZED_LIGHT, BLACK, LIGHT_GLYPH, True)

    # What the unfixed window painted: the theme itself behind the buttons.
    def test_dark_buttons_on_a_dark_theme_fail(self):
        worst, _ = nav_icons(frame(1080, 2400, NORD, NORD, (DARK_GLYPH,) * 3), 2400)
        self.assertLess(worst, 3.0)

    def test_light_buttons_on_a_light_theme_fail(self):
        worst, _ = nav_icons(frame(1080, 2400, SOLARIZED_LIGHT, SOLARIZED_LIGHT, (LIGHT_GLYPH,) * 3), 2400)
        self.assertLess(worst, 3.0)

    # The asymmetric fixture: Home reads at 16.9:1 while Back and Recents are about 1.4:1 on the same
    # bar. A check on the best pixel of the whole bar passes it; judging each button does not.
    def test_one_readable_button_does_not_hide_two_unreadable_ones(self):
        w, h = 320, 720
        hidden = (0x42, 0x4A, 0x5A)  # 1.40:1 on Nord
        data = frame(w, h, NORD, NORD, (hidden, (0xFF, 0xFF, 0xFF), hidden))
        worst, ratios = nav_icons(data, h)
        self.assertLess(worst, 3.0)
        self.assertAlmostEqual(ratios[0], 1.40, delta=0.05)
        self.assertGreater(ratios[1], 10.0)
        self.assertAlmostEqual(ratios[2], 1.40, delta=0.05)

    def test_a_missing_button_fails(self):
        data = frame(1080, 2400, NORD, NORD, (LIGHT_GLYPH, NORD, LIGHT_GLYPH))
        worst, ratios = nav_icons(data, 2400)
        self.assertAlmostEqual(ratios[1], 1.0, delta=0.01)
        self.assertLess(worst, 3.0)


def side_frame(w, h, app, bar, glyphs, left=False, bar_w=48):
    """A bar on a side: `bar` in the outer `bar_w` columns, one glyph colour per third of height."""
    rows = []
    for y in range(h):
        third = y * 3 // h
        centre = (2 * third + 1) * h // 6
        row = []
        for x in range(w):
            inward = x if left else w - 1 - x
            c = bar if inward < bar_w else app
            if 16 <= inward < 32 and abs(y - centre) < 8:
                c = glyphs[third]
            row.append(bytes(c) + b"\xff")
        rows.append(b"".join(row))
    header = w.to_bytes(4, "little") + h.to_bytes(4, "little") + (1).to_bytes(4, "little")
    return header + b"".join(rows)


class SideNavIcons(unittest.TestCase):
    def worst(self, app, bar, glyphs, left=False, w=800, h=360):
        x0, x1 = (0, 40) if left else (w - 40, w)
        out = subprocess.run(
            [sys.executable, "-I", FRAME, "side-nav-icons", str(x0), str(x1)],
            input=side_frame(w, h, app, bar, glyphs, left), capture_output=True, check=True,
        ).stdout.decode().split()
        return float(out[2])

    def test_a_backed_bar_reads_on_either_side(self):
        for left in (False, True):
            self.assertGreaterEqual(self.worst(NORD, WHITE, (DARK_GLYPH,) * 3, left), 3.0)
            self.assertGreaterEqual(self.worst(SOLARIZED_LIGHT, BLACK, (LIGHT_GLYPH,) * 3, left), 3.0)

    # The unfixed landscape window: the theme behind the buttons of the other device mode.
    def test_an_unbacked_bar_fails_on_either_side(self):
        for left in (False, True):
            self.assertLess(self.worst(NORD, NORD, (DARK_GLYPH,) * 3, left), 3.0)
            self.assertLess(self.worst(SOLARIZED_LIGHT, SOLARIZED_LIGHT, (LIGHT_GLYPH,) * 3, left), 3.0)

    def test_one_unreadable_button_fails(self):
        self.assertLess(self.worst(NORD, NORD, (LIGHT_GLYPH, LIGHT_GLYPH, DARK_GLYPH)), 3.0)


class Truncated(unittest.TestCase):
    def test_a_cut_short_capture_is_reported_not_measured(self):
        data = frame(320, 720, NORD, NORD, (DARK_GLYPH,) * 3)
        for cut in (len(data) // 2, len(data) - 1, 5):
            r = subprocess.run(
                [sys.executable, "-I", FRAME, "region", "0", "0", "320", "10"],
                input=data[:cut], capture_output=True,
            )
            self.assertEqual(r.returncode, 3, (cut, r.stderr))
            self.assertIn(b"truncated", r.stderr)
            self.assertEqual(r.stdout, b"")


if __name__ == "__main__":
    unittest.main()
