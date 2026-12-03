#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Probes for the launcher-icon verifier (vd2svg.py + verify.sh).

The approved VectorDrawables must pass; each hostile variant, written to a scratch
copy outside the repository, must make the verifier exit non-zero with a clear
message. Colour decoding is checked on all four Android literal forms.
usage: python3 -I branding/icon/tools/test_verify.py   (needs rsvg-convert and ImageMagick)
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

TOOLS = os.path.dirname(os.path.abspath(__file__))
RES = os.environ.get("RES") or os.path.normpath(
    os.path.join(TOOLS, "..", "..", "..", "android", "app", "src", "main", "res"))
HEADER = ('<vector xmlns:android="http://schemas.android.com/apk/res/android" '
          'xmlns:aapt="http://schemas.android.com/aapt" '
          'android:width="108dp" android:height="108dp" '
          'android:viewportWidth="108" android:viewportHeight="108"{extra}>')
FULL_TILE = 'M0,0 H108 V108 H0 Z'


def run(*args):
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    return subprocess.run(args, capture_output=True, text=True, env=env)


class Scratch(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="icon-verify-test-")
        self.addCleanup(shutil.rmtree, self.dir, ignore_errors=True)
        self.res = os.path.join(self.dir, "res")
        shutil.copytree(RES, self.res)
        self.fg = os.path.join(self.res, "drawable", "ic_launcher_foreground.xml")

    def edit_fg(self, old, new):
        with open(self.fg, encoding="utf-8") as fh:
            text = fh.read()
        self.assertEqual(text.count(old), 1, old)
        with open(self.fg, "w", encoding="utf-8") as fh:
            fh.write(text.replace(old, new))

    def verify(self):
        env = dict(os.environ, RES=self.res)
        return subprocess.run(["sh", os.path.join(TOOLS, "verify.sh")],
                              capture_output=True, text=True, env=env)

    def assert_rejected(self, proc, needle=None):
        self.assertNotEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        if needle:
            self.assertIn(needle, proc.stderr)


@unittest.skipUnless(shutil.which("rsvg-convert") and shutil.which("magick"),
                     "needs rsvg-convert and ImageMagick")
class VerifyScript(Scratch):
    def test_approved_files_pass(self):
        proc = self.verify()
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("OK", proc.stdout)

    def test_root_attributes_that_change_rendering_are_rejected(self):
        for attr in ("android:alpha=\"0\"", "android:tint=\"#FF0000\"",
                     "android:tintMode=\"src_in\"", "android:autoMirrored=\"true\"",
                     "android:opacity=\"transparent\"", "android:name=\"x\"",
                     "android:alpha=\"1\"", "alpha=\"0\""):
            with self.subTest(attr=attr):
                shutil.copy(os.path.join(RES, "drawable", "ic_launcher_foreground.xml"), self.fg)
                self.edit_fg('android:viewportHeight="108"',
                             'android:viewportHeight="108"\n    ' + attr)
                proc = self.verify()
                self.assert_rejected(proc, "unsupported <vector> attributes")
                self.assertIn(attr.split("=")[0].replace("android:", ""), proc.stderr)

    def test_opaque_overlay_is_rejected_in_every_colour_form(self):
        for literal in ("#00F", "#F00F", "#0000FF", "#FF0000FF"):
            with self.subTest(literal=literal):
                shutil.copy(os.path.join(RES, "drawable", "ic_launcher_foreground.xml"), self.fg)
                self.edit_fg("</vector>", f'<path android:pathData="{FULL_TILE}" '
                                          f'android:fillColor="{literal}" /></vector>')
                proc = self.verify()
                self.assert_rejected(proc, "FAIL: render differs")

    def test_unsupported_elements_and_children_are_rejected(self):
        cases = {
            "group": ("</vector>", f'<group android:alpha="0"><path android:pathData="{FULL_TILE}" '
                                   'android:fillColor="#FF0000FF" /></group></vector>'),
            "clip-path": ("</vector>", f'<clip-path android:pathData="{FULL_TILE}" /></vector>'),
            "path alpha": ("</vector>", f'<path android:pathData="{FULL_TILE}" android:alpha="0" '
                                        'android:fillColor="#FF0000FF" /></vector>'),
            "unknown aapt attr": ("</vector>", f'<path android:pathData="{FULL_TILE}">'
                                               '<aapt:attr name="android:trimPathEnd"><gradient/></aapt:attr>'
                                               '</path></vector>'),
        }
        for name, (old, new) in cases.items():
            with self.subTest(case=name):
                shutil.copy(os.path.join(RES, "drawable", "ic_launcher_foreground.xml"), self.fg)
                self.edit_fg(old, new)
                self.assert_rejected(self.verify())


class ColourDecoding(Scratch):
    def render(self, body, extra=""):
        layer = os.path.join(self.dir, "layer.xml")
        with open(layer, "w", encoding="utf-8") as fh:
            fh.write(HEADER.format(extra=extra) + body + "</vector>")
        out = os.path.join(self.dir, "out.svg")
        proc = run(sys.executable, "-I", os.path.join(TOOLS, "vd2svg.py"),
                   out, "0", "0", "108", "108", layer)
        svg = None
        if proc.returncode == 0:
            with open(out, encoding="utf-8") as fh:
                svg = fh.read()
        return proc, svg

    def fill(self, literal):
        return self.render(f'<path android:pathData="{FULL_TILE}" android:fillColor="{literal}" />')

    def test_all_four_android_forms_decode(self):
        cases = {
            "#00F": ('fill="#0000FF"', False),
            "#0000FF": ('fill="#0000FF"', False),
            "#FF0000FF": ('fill="#0000FF"', False),
            "#F00F": ('fill="#0000FF"', False),
            "#8F00": ('fill="#FF0000"', "0.5333"),
            "#80FF0000": ('fill="#FF0000"', "0.5020"),
            "#00F0": ('fill="#00FF00"', "0.0000"),
            "#00112233": ('fill="#112233"', "0.0000"),
            "#abc": ('fill="#AABBCC"', False),
        }
        for literal, (fill, opacity) in cases.items():
            with self.subTest(literal=literal):
                proc, svg = self.fill(literal)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertIn(fill, svg)
                if opacity is False:
                    self.assertNotIn("fill-opacity", svg)
                else:
                    self.assertIn(f'fill-opacity="{opacity}"', svg)

    def test_other_colour_literals_are_rejected(self):
        for literal in ("#", "#1", "#12", "#12345", "#1234567", "#123456789", "#GGG", "FF0000FF",
                        "red", "@color/x", "?attr/x", "#FF00 00", ""):
            with self.subTest(literal=literal):
                proc, _ = self.fill(literal)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("unsupported colour", proc.stderr)

    def test_gradient_stops_use_the_same_decoder(self):
        gradient = ('<path android:pathData="' + FULL_TILE + '"><aapt:attr name="android:fillColor">'
                    '<gradient android:type="linear" android:startX="0" android:startY="0" '
                    'android:endX="108" android:endY="108">'
                    '<item android:offset="0" android:color="#F00" />'
                    '<item android:offset="1" android:color="#8000FF00" /></gradient></aapt:attr></path>')
        proc, svg = self.render(gradient)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn('stop-color="#FF0000" stop-opacity="1.0000"', svg)
        self.assertIn('stop-color="#00FF00" stop-opacity="0.5020"', svg)
        proc, _ = self.render(gradient.replace('"#F00"', '"#12345"'))
        self.assertNotEqual(proc.returncode, 0)

    def test_root_attributes_rejected_by_the_converter_itself(self):
        path = f'<path android:pathData="{FULL_TILE}" android:fillColor="#FF0000" />'
        for extra in (' android:alpha="0"', ' android:tint="#FF0000"', ' android:autoMirrored="true"',
                      ' android:tintMode="multiply"', ' foo="1"'):
            with self.subTest(extra=extra):
                proc, _ = self.render(path, extra)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("unsupported <vector> attributes", proc.stderr)
        # design-time tools: attributes do not render and stay accepted
        proc, _ = self.render(path, ' xmlns:tools="http://schemas.android.com/tools" tools:ignore="x"')
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_attribute_values_cannot_inject_svg(self):
        for attr in ('android:strokeLineCap="round&quot; opacity=&quot;0"',
                     'android:strokeLineJoin="x"', 'android:strokeWidth="1&quot; opacity=&quot;0"',
                     'android:fillAlpha="nan"'):
            with self.subTest(attr=attr):
                proc, _ = self.render(f'<path android:pathData="{FULL_TILE}" '
                                      f'android:fillColor="#FF0000" {attr} />')
                self.assertNotEqual(proc.returncode, 0)
        proc, _ = self.render('<path android:pathData="M0,0 H1&quot; opacity=&quot;0" '
                              'android:fillColor="#FF0000" />')
        self.assertNotEqual(proc.returncode, 0)

    def test_gradient_attributes_not_implemented_are_rejected(self):
        for extra in ('android:tileMode="mirror"', 'android:centerColor="#FF0000"',
                      'android:startColor="#FF0000"'):
            with self.subTest(extra=extra):
                body = ('<path android:pathData="' + FULL_TILE + '"><aapt:attr name="android:fillColor">'
                        '<gradient android:type="linear" android:startX="0" android:startY="0" '
                        f'android:endX="108" android:endY="108" {extra}>'
                        '<item android:offset="0" android:color="#FF0000" /></gradient></aapt:attr></path>')
                proc, _ = self.render(body)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("unsupported gradient attributes", proc.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
