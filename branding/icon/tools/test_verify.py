#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Probes for the launcher-icon verifier (vd2svg.py + verify.sh).

The approved VectorDrawables must pass; each hostile variant, written to a scratch
copy outside the repository, must make the verifier exit non-zero with a clear
message. Colour decoding is checked on all four Android literal forms.
usage: python3 -I branding/icon/tools/test_verify.py   (needs rsvg-convert and ImageMagick;
VERIFY_REQUIRE_TOOLS=1 turns a missing tool into a failure instead of a skip)
"""
import os
import re
import shutil
import struct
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
        # verify.sh finds the reference as <its dir>/../icon-512.png, so run a scratch
        # copy of the tools next to a scratch copy of the reference to corrupt it safely.
        self.tools = os.path.join(self.dir, "icon", "tools")
        os.makedirs(self.tools)
        for name in ("verify.sh", "vd2svg.py"):
            shutil.copy(os.path.join(TOOLS, name), self.tools)
        self.reference = os.path.join(self.dir, "icon", "icon-512.png")
        shutil.copy(os.path.join(TOOLS, "..", "icon-512.png"), self.reference)

    def edit_fg(self, old, new):
        with open(self.fg, encoding="utf-8") as fh:
            text = fh.read()
        self.assertEqual(text.count(old), 1, old)
        with open(self.fg, "w", encoding="utf-8") as fh:
            fh.write(text.replace(old, new))

    def verify(self, *args, path=None):
        env = dict(os.environ, RES=self.res)
        if path:
            env["PATH"] = path + os.pathsep + env["PATH"]
        return subprocess.run(["sh", os.path.join(self.tools, "verify.sh"), *args],
                              capture_output=True, text=True, env=env)

    def assert_rejected(self, proc, needle=None):
        self.assertNotEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        if needle:
            self.assertIn(needle, proc.stderr)


HAVE_RENDERERS = bool(shutil.which("rsvg-convert") and shutil.which("magick"))
if os.environ.get("VERIFY_REQUIRE_TOOLS") and not HAVE_RENDERERS:
    # CI sets this: a missing tool must fail the job, not skip the render tests unseen.
    raise SystemExit("VERIFY_REQUIRE_TOOLS is set but rsvg-convert or magick is missing")


@unittest.skipUnless(HAVE_RENDERERS, "needs rsvg-convert and ImageMagick")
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

    def test_stroke_without_a_width_above_zero_is_rejected(self):
        # Android draws width 0 (and the default, omitted width) as a hairline; SVG draws nothing.
        segments = " ".join(f"L{i},{i % 2}" for i in range(71))
        for name, attrs in {"zero": 'android:strokeWidth="0"', "omitted": ""}.items():
            with self.subTest(width=name):
                shutil.copy(os.path.join(RES, "drawable", "ic_launcher_foreground.xml"), self.fg)
                self.edit_fg("</vector>", f'<path android:pathData="M0,0 {segments}" '
                                          f'android:strokeColor="#FF0000FF" {attrs} /></vector>')
                self.assert_rejected(self.verify(), "painted stroke needs a strokeWidth above 0")

    def test_an_invisible_zero_width_stroke_passes_the_approved_icon(self):
        for attrs in ('android:strokeColor="#00000000"',
                      'android:strokeColor="#FF0000FF" android:strokeAlpha="0" android:strokeWidth="0"'):
            with self.subTest(attrs=attrs):
                shutil.copy(os.path.join(RES, "drawable", "ic_launcher_foreground.xml"), self.fg)
                self.edit_fg("</vector>", f'<path android:pathData="M0,0 L108,108" {attrs} /></vector>')
                proc = self.verify()
                self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
                self.assertIn("OK", proc.stdout)

    def test_gradients_android_cannot_inflate_are_rejected(self):
        item = '<item android:offset="0" android:color="#FF0000" />'
        two = item + '<item android:offset="1" android:color="#0000FF" />'
        linear = ('<gradient android:type="linear" android:startX="0" android:startY="0" '
                  'android:endX="108" android:endY="108">{}</gradient>')
        radial = ('<gradient android:type="radial" android:centerX="54" android:centerY="54" '
                  'android:gradientRadius="{}">' + two + '</gradient>')
        cases = {
            "radius 0": (radial.format("0"), "must be positive"),
            "negative radius": (radial.format("-5"), "must be positive"),
            "one stop": (linear.format(item), "at least two"),
            "no stops": (linear.format(""), "at least two"),
            "clip-path in item": (linear.format(
                '<item android:offset="0" android:color="#FF0000">'
                f'<clip-path android:pathData="{FULL_TILE}" /></item>'
                '<item android:offset="1" android:color="#0000FF" />'), "must be a leaf"),
        }
        for name, (gradient, needle) in cases.items():
            with self.subTest(case=name):
                shutil.copy(os.path.join(RES, "drawable", "ic_launcher_foreground.xml"), self.fg)
                self.edit_fg("</vector>", f'<path android:pathData="{FULL_TILE}" '
                                          'android:fillAlpha="0"><aapt:attr name="android:fillColor">'
                                          f'{gradient}</aapt:attr></path></vector>')
                self.assert_rejected(self.verify(), needle)

    def test_a_limit_argument_is_refused_instead_of_weakening_the_check(self):
        # An opaque overlay differs by ~61 %; no argument may turn that into a pass.
        self.edit_fg("</vector>", f'<path android:pathData="{FULL_TILE}" '
                                  'android:fillColor="#FF0000FF" /></vector>')
        self.assert_rejected(self.verify(), "FAIL: render differs")
        for arg in ("garbage", "", "1", "0.5", "nan", "-1", "1e9"):
            with self.subTest(arg=arg):
                self.assert_rejected(self.verify(arg), "takes no arguments")
        shutil.copy(os.path.join(RES, "drawable", "ic_launcher_foreground.xml"), self.fg)
        self.assert_rejected(self.verify("garbage"), "takes no arguments")  # approved files too

    def test_unusable_reference_png_is_a_failure(self):
        with open(self.reference, "rb") as fh:
            valid = fh.read()
        small = os.path.join(self.dir, "small.png")
        self.assertEqual(run("magick", "-size", "16x16", "xc:red", small).returncode, 0)
        with open(small, "rb") as fh:
            other_size = fh.read()
        cases = {"empty": (b"", "FAIL: image comparison error"),
                 "garbage": (b"this is not a png\n" * 20, "FAIL: image comparison error"),
                 "truncated": (valid[:100], "FAIL: image comparison error"),
                 # compare measures a size mismatch as a difference instead of erroring
                 "different size": (other_size, "FAIL: render differs")}
        for name, (content, needle) in cases.items():
            with self.subTest(reference=name):
                with open(self.reference, "wb") as fh:
                    fh.write(content)
                proc = self.verify()
                self.assert_rejected(proc, needle)
                self.assertNotIn("OK", proc.stdout)
        with self.subTest(reference="missing"):
            os.remove(self.reference)
            self.assert_rejected(self.verify(), "FAIL: image comparison error")

    def test_comparison_output_that_is_not_a_number_is_a_failure(self):
        real = shutil.which("magick")
        fakes = os.path.join(self.dir, "fakebin")
        os.makedirs(fakes)
        script = os.path.join(fakes, "magick")
        text = os.path.join(fakes, "compare-output")
        with open(script, "w", encoding="utf-8") as fh:
            fh.write(f'#!/bin/sh\nif [ "$1" = compare ]; then cat "{text}"; '
                     f'exit "$(cat "{text}.status")"; fi\nexec "{real}" "$@"\n')
        os.chmod(script, 0o755)
        # none, or more than one, "<raw> (<fraction>)" pair is no measurement; neither is a
        # pair whose fraction is not a plain number or that is glued to other text
        for status, output in ((0, "0 (garbage)"), (1, "5 (.)"), (1, "5 (e)"), (0, "0 (nan)"),
                               (1, "5 (-)"), (0, "0 ()"), (1, "no metric at all"),
                               (0, "0 (0)\n0 (0)"), (1, "0.5 (0.9)\n0 (0)"),
                               (1, "x (.)\n(0)"), (0, "0 (0) 0 (0)"),
                               (1, "warning: 0.9 (0.9)\n40040.9 (0.610985)"), (0, "x0 (0)"),
                               # a record glued before or after the real one
                               (1, "0 (0)34202.5 (0.521896)"), (1, "0 (0)garbage"),
                               (1, "0 (0)compare: warning"), (1, "34202.5 (0.521896)0 (0)"),
                               (1, "garbage 34202.5 (0.521896)"), (1, "34202.5 (0.521896) tail"),
                               (1, "0 (0)\t0 (0)")):
            with self.subTest(output=output, status=status):
                with open(text, "w", encoding="utf-8") as fh:
                    fh.write(output + "\n")
                with open(text + ".status", "w", encoding="utf-8") as fh:
                    fh.write(str(status))
                self.assert_rejected(self.verify(path=fakes),
                                     "FAIL: expected exactly one numeric metric")

    def fake_magick(self, output, status):
        real = shutil.which("magick")
        fakes = os.path.join(self.dir, "fakebin")
        os.makedirs(fakes, exist_ok=True)
        script = os.path.join(fakes, "magick")
        text = os.path.join(fakes, "compare-output")
        with open(script, "w", encoding="utf-8") as fh:
            fh.write(f'#!/bin/sh\nif [ "$1" = compare ]; then cat "{text}"; '
                     f'exit {status}; fi\nexec "{real}" "$@"\n')
        os.chmod(script, 0o755)
        with open(text, "w", encoding="utf-8") as fh:
            fh.write(output)
        return fakes

    def test_one_complete_metric_record_is_accepted_with_surrounding_white_space(self):
        # the wrapper's exit status is compare's: 0 identical, 1 differ; both are measurements
        for status, output in ((0, "0 (0)"), (1, "0 (0)\n"), (1, "  0.5 (7.6e-06) \n\n"),
                               (1, "\t12.5 (1.9e-4)\r\n")):
            with self.subTest(status=status, output=output):
                proc = self.verify(path=self.fake_magick(output, status))
                self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
                self.assertIn("OK", proc.stdout)

    def test_a_valid_metric_with_a_compare_error_status_is_a_failure(self):
        for status in (2, 3, 127):
            with self.subTest(status=status):
                proc = self.verify(path=self.fake_magick("0 (0)", status))
                self.assert_rejected(proc, "FAIL: image comparison error")
                self.assertNotIn("OK", proc.stdout)

    def hostile_tools(self):
        """Scratch tools + reference under a directory name that poses as compare output."""
        root = os.path.join(self.dir, "hostile (.)\n(0)")
        tools = os.path.join(root, "icon", "tools")
        os.makedirs(tools)
        for name in ("verify.sh", "vd2svg.py"):
            shutil.copy(os.path.join(TOOLS, name), tools)
        with open(self.reference, "rb") as fh:
            png = fh.read()
        # a tEXt chunk with a wrong CRC: libpng warns, and compare's warning quotes the path
        chunk = b"Comment\0x"
        bad = (struct.pack(">I", len(chunk)) + b"tEXt" + chunk + struct.pack(">I", 0xDEADBEEF))
        after_ihdr = 8 + 4 + 4 + 13 + 4
        with open(os.path.join(root, "icon", "icon-512.png"), "wb") as fh:
            fh.write(png[:after_ihdr] + bad + png[after_ihdr:])
        return os.path.join(tools, "verify.sh")

    def run_hostile(self, script):
        env = dict(os.environ, RES=self.res)
        return subprocess.run(["sh", script], capture_output=True, text=True, env=env, cwd=self.dir)

    def test_a_path_that_poses_as_a_metric_cannot_hide_a_mismatch(self):
        # Probe: blue background overlay + bad tEXt CRC in the reference, run from a directory
        # whose name holds "(.)", a newline and "(0)". compare reported RMSE 0.52 against the
        # 0.01 limit; the old parser read the name's "." and "0" as metrics and printed OK.
        bg = os.path.join(self.res, "drawable", "ic_launcher_background.xml")
        with open(bg, encoding="utf-8") as fh:
            text = fh.read()
        with open(bg, "w", encoding="utf-8") as fh:
            fh.write(text.replace("</vector>", f'<path android:pathData="{FULL_TILE}" '
                                               'android:fillColor="#FF0000FF" /></vector>'))
        proc = self.run_hostile(self.hostile_tools())
        self.assert_rejected(proc, "FAIL: render differs")
        self.assertNotIn("OK", proc.stdout)
        self.assertNotIn("hostile", proc.stdout + proc.stderr)  # the name never reaches the text

    def test_the_approved_icon_still_passes_from_a_hostile_directory_with_a_warning(self):
        proc = self.run_hostile(self.hostile_tools())
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("OK", proc.stdout)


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

    def test_painted_stroke_needs_a_positive_width_in_every_paint_form(self):
        gradient_stroke = ('<aapt:attr name="android:strokeColor"><gradient android:type="linear" '
                           'android:startX="0" android:startY="0" android:endX="108" android:endY="108">'
                           '<item android:offset="0" android:color="#F00" />'
                           '<item android:offset="1" android:color="#00F" /></gradient></aapt:attr>')
        head = f'<path android:pathData="{FULL_TILE}" '
        cases = {
            "colour, zero": head + 'android:strokeColor="#F00" android:strokeWidth="0" />',
            "colour, omitted": head + 'android:strokeColor="#F00" />',
            "colour, 0.0": head + 'android:strokeColor="#F00" android:strokeWidth="0.0" />',
            "gradient, zero": head + 'android:strokeWidth="0">' + gradient_stroke + '</path>',
            "gradient, omitted": head + '>' + gradient_stroke + '</path>',
        }
        for name, body in cases.items():
            with self.subTest(case=name):
                proc, _ = self.render(body)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("painted stroke needs a strokeWidth above 0", proc.stderr)
        proc, _ = self.render(f'<path android:pathData="{FULL_TILE}" android:strokeColor="#F00" '
                              'android:strokeWidth="1" />')
        self.assertEqual(proc.returncode, 0, proc.stderr)
        proc, svg = self.render(f'<path android:pathData="{FULL_TILE}" android:fillColor="#F00" '
                                'android:strokeWidth="0" />')  # no stroke painted: nothing to hide
        self.assertEqual(proc.returncode, 0, proc.stderr)

    @unittest.skipUnless(HAVE_RENDERERS, "needs rsvg-convert")
    def test_a_stroke_with_no_effective_paint_is_not_a_hairline(self):
        # Android skips a transparent stroke, so width 0 / omitted hides nothing; the image
        # must equal the same path without any stroke.
        def two(a, b):
            return ('<aapt:attr name="android:strokeColor"><gradient android:type="linear" '
                    'android:startX="0" android:startY="0" android:endX="108" android:endY="108">'
                    f'<item android:offset="0" android:color="{a}" />'
                    f'<item android:offset="1" android:color="{b}" /></gradient></aapt:attr>')
        head = f'<path android:pathData="{FULL_TILE}" android:fillColor="#FF336699" '
        cases = {
            "#00000000, omitted width": head + 'android:strokeColor="#00000000" />',
            "#00000000, zero width": head + 'android:strokeColor="#00000000" android:strokeWidth="0" />',
            "#0000, zero width": head + 'android:strokeColor="#0000" android:strokeWidth="0" />',
            "#00FF0000, omitted width": head + 'android:strokeColor="#00FF0000" />',
            "strokeAlpha 0, omitted width": head + 'android:strokeColor="#FF0000FF" '
                                                   'android:strokeAlpha="0" />',
            "strokeAlpha 0, zero width": head + 'android:strokeColor="#FF0000FF" '
                                                'android:strokeAlpha="0" android:strokeWidth="0" />',
            "gradient all transparent, omitted width": head + '>' + two("#00FF0000", "#000000FF")
                                                       + '</path>',
            "gradient all transparent, zero width": head + 'android:strokeWidth="0">'
                                                    + two("#0F00", "#0000") + '</path>',
            "gradient transparent, strokeAlpha 1, width 0": head + 'android:strokeAlpha="1" '
                                                            'android:strokeWidth="0">'
                                                            + two("#00000000", "#00000000") + '</path>',
        }
        _, baseline = self.render(head + '/>')
        for name, body in cases.items():
            with self.subTest(case=name):
                proc, svg = self.render(body)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertEqual(self.raster(svg), self.raster(baseline), svg)

    def test_a_visible_stroke_without_a_width_above_zero_still_fails(self):
        def gradient(a, b):
            return ('<aapt:attr name="android:strokeColor"><gradient android:type="linear" '
                    'android:startX="0" android:startY="0" android:endX="108" android:endY="108">'
                    f'<item android:offset="0" android:color="{a}" />'
                    f'<item android:offset="1" android:color="{b}" /></gradient></aapt:attr>')
        head = f'<path android:pathData="{FULL_TILE}" '
        cases = {
            "colour 1/255 alpha": head + 'android:strokeColor="#01000000" />',
            "colour, strokeAlpha 0.01": head + 'android:strokeColor="#FF000000" '
                                               'android:strokeAlpha="0.01" android:strokeWidth="0" />',
            "colour, strokeAlpha 1": head + 'android:strokeColor="#FF000000" android:strokeAlpha="1" />',
            "gradient, one visible stop": head + '>' + gradient("#00000000", "#01000000") + '</path>',
            "gradient, one visible stop, zero width": head + 'android:strokeWidth="0">'
                                                      + gradient("#FF000000", "#00000000") + '</path>',
            "gradient visible, strokeAlpha 0.5": head + 'android:strokeAlpha="0.5">'
                                                 + gradient("#FF0000", "#0000FF") + '</path>',
        }
        for name, body in cases.items():
            with self.subTest(case=name):
                proc, _ = self.render(body)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("painted stroke needs a strokeWidth above 0", proc.stderr)

    def raster(self, svg):
        """PNG bytes of an SVG string, for an exact before/after comparison."""
        src = os.path.join(self.dir, "raster.svg")
        with open(src, "w", encoding="utf-8") as fh:
            fh.write(svg)
        proc = subprocess.run(["rsvg-convert", "-w", "108", "-h", "108", src],
                              capture_output=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        return proc.stdout

    def test_a_radial_gradient_with_a_positive_radius_and_two_stops_still_renders(self):
        body = (f'<path android:pathData="{FULL_TILE}"><aapt:attr name="android:fillColor">'
                '<gradient android:type="radial" android:centerX="54" android:centerY="54" '
                'android:gradientRadius="40"><item android:offset="0" android:color="#F00" />'
                '<item android:offset="1" android:color="#00F" /></gradient></aapt:attr></path>')
        proc, svg = self.render(body)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn('r="40"', svg)


class Svg2Vd(Scratch):
    """The SVG -> VectorDrawable converter: faithful or loud, never silently lossy."""

    MASTERS = os.path.join(TOOLS, "..")

    def convert(self, svg_text):
        src = os.path.join(self.dir, "in.svg")
        with open(src, "w", encoding="utf-8") as fh:
            fh.write(svg_text)
        dst = os.path.join(self.dir, "out.xml")
        proc = run(sys.executable, "-I", os.path.join(TOOLS, "svg2vd.py"), src, dst)
        return proc, dst

    def svg(self, element):
        return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108">'
                f'{element}</svg>')

    def test_approved_resources_regenerate_byte_for_byte(self):
        out = os.path.join(self.dir, "regen")
        os.makedirs(os.path.join(out, "drawable"))
        proc = subprocess.run(["sh", os.path.join(TOOLS, "build.sh")], capture_output=True, text=True,
                              env=dict(os.environ, RES=out, PYTHONDONTWRITEBYTECODE="1"))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        for name in ("ic_launcher_background.xml", "ic_launcher_foreground.xml",
                     "ic_launcher_monochrome.xml", "ic_notification.xml"):
            with self.subTest(name=name):
                with open(os.path.join(out, "drawable", name), "rb") as new, \
                        open(os.path.join(RES, "drawable", name), "rb") as old:
                    self.assertEqual(new.read(), old.read())

    def test_plain_rect_and_path_convert(self):
        proc, dst = self.convert(self.svg('<rect x="0" y="0" width="108" height="108" fill="#112233"/>'
                                          '<path d="M0,0 L10,10" stroke="#FF0000" stroke-width="2"/>'))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        with open(dst, encoding="utf-8") as fh:
            xml = fh.read()
        self.assertIn('android:fillColor="#FF112233"', xml)
        self.assertIn('android:strokeWidth="2"', xml)

    def test_unsupported_paint_attributes_are_rejected_not_dropped(self):
        rect = '<rect x="0" y="0" width="108" height="108" fill="#112233" {}/>'
        path = '<path d="M0,0 L10,10" fill="#112233" {}/>'
        for element, attr in ((rect, 'opacity="0"'), (rect, 'fill-opacity="0.5"'),
                              (rect, 'stroke-opacity="0.5"'), (rect, 'transform="translate(5)"'),
                              (rect, 'style="opacity:0"'), (rect, 'display="none"'),
                              (rect, 'visibility="hidden"'), (path, 'opacity="0"'),
                              (path, 'transform="scale(2)"'), (path, 'clip-path="url(#c)"')):
            with self.subTest(element=element[:5], attr=attr):
                proc, _ = self.convert(self.svg(element.format(attr)))
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("unsupported", proc.stderr)
                self.assertIn(attr.split("=")[0], proc.stderr)

    def test_unsupported_root_attributes_are_rejected_not_dropped(self):
        body = '<rect x="0" y="0" width="108" height="108" fill="#112233"/>'
        for attr in ('opacity="0"', 'fill-opacity="0"', 'stroke-opacity="0"', 'transform="scale(0)"',
                     'style="opacity:0"', 'filter="url(#f)"', 'mask="url(#m)"',
                     'clip-path="url(#c)"', 'display="none"', 'visibility="hidden"',
                     'fill="#FF0000"', 'stroke="#FF0000"', 'color="#FF0000"', 'x="5"',
                     'preserveAspectRatio="none"'):
            with self.subTest(attr=attr):
                proc, dst = self.convert(
                    f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108" {attr}>'
                    f'{body}</svg>')
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("unsupported <svg> attributes", proc.stderr)
                self.assertIn(attr.split("=")[0], proc.stderr)
                self.assertFalse(os.path.exists(dst))
        # the approved masters' own root attributes, and file-describing ones, stay accepted
        proc, _ = self.convert('<svg xmlns="http://www.w3.org/2000/svg" '
                               'xmlns:xlink="http://www.w3.org/1999/xlink" width="108" height="108" '
                               f'viewBox="0 0 108 108" id="r" version="1.1">{body}</svg>')
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def master(self, layer):
        with open(os.path.join(self.MASTERS, f"ic_launcher_{layer}.svg"), encoding="utf-8") as fh:
            return fh.read()

    def test_a_root_size_that_differs_from_the_viewbox_is_rejected(self):
        # width 108 -> 216 scales the picture in SVG but the XML would be identical
        text = self.master("foreground")
        self.assertEqual(text.count('width="108"'), 1)
        for attr, value in (("width", "216"), ("height", "54"), ("width", "100%"),
                            ("width", "108px"), ("height", "abc"), ("width", "")):
            with self.subTest(attr=attr, value=value):
                widened = text.replace(f'{attr}="108"', f'{attr}="{value}"', 1)
                self.assertNotEqual(widened, text)
                proc, dst = self.convert(widened)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn(f"root {attr}=", proc.stderr)
                self.assertIn("viewBox", proc.stderr)
                self.assertFalse(os.path.exists(dst))
        # a matching size (or none) is fine; so is a non-integer spelling of the same number
        for layer in ("background", "foreground", "monochrome"):
            with self.subTest(layer=layer):
                proc, _ = self.convert(self.master(layer))
                self.assertEqual(proc.returncode, 0, proc.stderr)
        proc, _ = self.convert(self.master("foreground").replace('width="108"', 'width="108.0"'))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        proc, _ = self.convert(self.master("foreground").replace(' width="108" height="108"', ""))
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_drawable_content_outside_the_root_is_rejected(self):
        rect = '<rect x="0" y="0" width="108" height="108" fill="#112233"/>'
        path = '<path d="M0,0 L10,10" fill="#112233"/>'
        stops = '<stop offset="0" stop-color="#FF0000"/><stop offset="1" stop-color="#0000FF"/>'
        cases = {
            "rect in defs": f"<defs>{rect}</defs>",
            "path in defs": f"<defs>{path}</defs>",
            "path in defs beside a gradient": ('<defs><linearGradient id="g">' + stops
                                               + f'</linearGradient>{path}</defs>'),
            "path in a gradient": f'<defs><linearGradient id="g">{stops}{path}</linearGradient></defs>',
            "rect in a root gradient": f'<radialGradient id="g">{stops}{rect}</radialGradient>',
        }
        for name, element in cases.items():
            with self.subTest(case=name):
                proc, dst = self.convert(self.svg(element))
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("is not rendered by SVG", proc.stderr)
                self.assertFalse(os.path.exists(dst))
        # the real foreground with its paths moved into <defs> renders nothing: refuse it
        text = self.master("foreground")
        body = text[text.index("</defs>") + len("</defs>"):text.rindex("</svg>")]
        self.assertIn("<path", body)
        moved = text.replace(body, "").replace("</defs>", body + "</defs>")
        proc, _ = self.convert(moved)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("is not rendered by SVG", proc.stderr)
        # gradients, <title> and root-level drawables stay accepted
        proc, _ = self.convert(self.svg('<title>t</title><defs><linearGradient id="g" '
                                        f'gradientUnits="userSpaceOnUse">{stops}</linearGradient></defs>'
                                        '<path d="M0,0 L10,10" fill="url(#g)"/>'))
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_a_nested_svg_is_rejected_not_flattened(self):
        proc, _ = self.convert(self.svg(
            '<svg opacity="0"><rect x="0" y="0" width="108" height="108" fill="#112233"/></svg>'))
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("nested <svg>", proc.stderr)

    def test_unsupported_gradient_attributes_are_rejected_not_dropped(self):
        for gradient in ('<linearGradient id="g" gradientTransform="rotate(90)">',
                         '<linearGradient id="g" spreadMethod="reflect">',
                         '<radialGradient id="g" fx="0.2">'):
            with self.subTest(gradient=gradient):
                tag = gradient[1:gradient.index(" ")]
                proc, _ = self.convert(self.svg(
                    f'<defs>{gradient}<stop offset="0" stop-color="#FF0000"/>'
                    f'<stop offset="1" stop-color="#0000FF"/></{tag}></defs>'
                    '<rect x="0" y="0" width="108" height="108" fill="url(#g)"/>'))
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("unsupported", proc.stderr)

    def test_stroke_widths_android_would_draw_as_hairlines_are_rejected(self):
        for width in ('stroke-width="0"', 'stroke-width="-1"', 'stroke-width="nan"',
                      'stroke-width="inf"'):
            with self.subTest(width=width):
                proc, _ = self.convert(self.svg(
                    f'<path d="M0,0 L10,10" fill="none" stroke="#FF0000" {width}/>'))
                self.assertNotEqual(proc.returncode, 0)
        proc, _ = self.convert(self.svg('<path d="M0,0 L10,10" fill="none" stroke="#FF0000"/>'))
        self.assertEqual(proc.returncode, 0, proc.stderr)  # SVG default width 1 is explicit in the XML


if __name__ == "__main__":
    unittest.main(verbosity=2)
