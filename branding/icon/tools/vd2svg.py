#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Android VectorDrawable layers -> one SVG, for the launcher-icon verification render.

Reads the shipped VectorDrawable XML (not the SVG masters), so a render of the
result checks the conversion itself. Layers are stacked in the order given
(background first). The viewBox is the adaptive icon's visible window.
usage: vd2svg.py out.svg x y w h layer.xml [layer.xml ...]
"""
import re
import sys
import xml.etree.ElementTree as ET
from html import escape

A = "{http://schemas.android.com/apk/res/android}"
AAPT = "{http://schemas.android.com/aapt}"
TOOLS_NS = "{http://schemas.android.com/tools}"  # design-time only, never rendered

# Everything below is an allowlist: an attribute or element the converter does not
# render is rejected, so the verification render cannot pass over it unseen.
ROOT_ATTRS = {"width", "height", "viewportWidth", "viewportHeight"}
PATH_ATTRS = {"pathData", "fillColor", "strokeColor", "fillAlpha", "strokeAlpha", "fillType",
              "strokeWidth", "strokeLineCap", "strokeLineJoin"}
GRADIENT_ATTRS = {"linear": {"type", "startX", "startY", "endX", "endY"},
                  "radial": {"type", "centerX", "centerY", "gradientRadius"}}
LINE_CAPS = {"butt", "round", "square"}
LINE_JOINS = {"miter", "round", "bevel"}
PATH_DATA = re.compile(r"[MmLlHhVvCcSsQqTtAaZz0-9eE+\-.,\s]*")
HEX = re.compile(r"#([0-9a-fA-F]{3,4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})")


def fail(message):
    raise SystemExit(f"FAIL: {message}")


def colour(literal):
    """Android colour literal -> (#RRGGBB, opacity). Forms: #RGB #ARGB #RRGGBB #AARRGGBB."""
    if literal is None or not HEX.fullmatch(literal):
        fail(f"unsupported colour {literal!r} (expected #RGB, #ARGB, #RRGGBB or #AARRGGBB)")
    digits = literal[1:].upper()
    if len(digits) in (3, 4):
        digits = "".join(c * 2 for c in digits)
    if len(digits) == 6:
        digits = "FF" + digits
    return "#" + digits[2:], int(digits[:2], 16) / 255


def num(raw, what):
    try:
        value = float(raw)
    except (TypeError, ValueError):
        fail(f"{what} {raw!r} is not a number")
    if value != value or value in (float("inf"), float("-inf")):
        fail(f"{what} {raw!r} is not finite")
    return value


def number(path, attr):
    """Alpha-style attribute in [0, 1]; 1 when absent."""
    raw = path.get(A + attr)
    if raw is None:
        return 1.0
    value = num(raw, attr)
    if not 0 <= value <= 1:
        fail(f"{attr} {raw} outside 0..1")
    return value


def unsupported(element, allowed, layer, what):
    """Reject every attribute outside `allowed` (android: names), except tools: ones."""
    bad = sorted((k[len(A):] if k.startswith(A) else k) for k in element.attrib
                 if not k.startswith(TOOLS_NS) and not (k.startswith(A) and k[len(A):] in allowed))
    if bad:
        fail(f"unsupported {what} attributes {bad} in {layer}")


def main():
    out, x, y, w, h, layers = sys.argv[1], *sys.argv[2:6], sys.argv[6:]
    defs, body = [], []
    gid = 0

    def gradient(holder, layer):
        nonlocal gid
        kids = list(holder)
        if len(kids) != 1 or kids[0].tag != "gradient":
            fail(f"<aapt:attr> must hold exactly one <gradient> in {layer}")
        g = kids[0]
        kind = g.get(A + "type")
        if kind not in GRADIENT_ATTRS:
            fail(f"unsupported gradient type {kind!r} in {layer}")
        unsupported(g, GRADIENT_ATTRS[kind], layer, "gradient")
        values = {k: num(g.get(A + k), f"gradient {k}") for k in GRADIENT_ATTRS[kind] - {"type"}}
        # Android refuses these at inflate time (a radial radius must be > 0, a
        # gradient needs at least two colours), so they must not render here either.
        if kind == "radial" and values["gradientRadius"] <= 0:
            fail(f"radial gradientRadius {values['gradientRadius']:g} must be positive in {layer}")
        stops = []
        visible = False  # some stop has a non-zero alpha
        for item in g:
            if item.tag != "item":
                fail(f"unsupported gradient element <{item.tag}> in {layer}")
            if len(item):
                fail(f"gradient <item> must be a leaf, found <{item[0].tag}> inside it in {layer}")
            unsupported(item, {"offset", "color"}, layer, "gradient item")
            offset = num(item.get(A + "offset"), "gradient offset")
            if not 0 <= offset <= 1:
                fail(f"gradient offset {offset} outside 0..1 in {layer}")
            c, op = colour(item.get(A + "color"))
            visible |= op > 0
            stops.append(f'<stop offset="{offset:g}" stop-color="{c}" stop-opacity="{op:.4f}"/>')
        if len(stops) < 2:
            fail(f"gradient needs at least two <item> stops, found {len(stops)} in {layer}")
        gid += 1
        ident = f"g{gid}"
        if kind == "linear":
            defs.append(f'<linearGradient id="{ident}" gradientUnits="userSpaceOnUse" '
                        f'x1="{values["startX"]:g}" y1="{values["startY"]:g}" '
                        f'x2="{values["endX"]:g}" y2="{values["endY"]:g}">{"".join(stops)}</linearGradient>')
        else:
            defs.append(f'<radialGradient id="{ident}" gradientUnits="userSpaceOnUse" '
                        f'cx="{values["centerX"]:g}" cy="{values["centerY"]:g}" '
                        f'r="{values["gradientRadius"]:g}">{"".join(stops)}</radialGradient>')
        return f"url(#{ident})", None, visible

    def paint(path, attr, holders, layer):
        """-> (value, opacity, visible) for fillColor/strokeColor, or None when absent.
        `visible` is False when the colour, or every gradient stop, is fully transparent."""
        literal = path.get(A + attr)
        nested = holders.get("android:" + attr)
        if literal is not None and nested is not None:
            fail(f"{attr} given both as attribute and as <aapt:attr> in {layer}")
        if literal is not None:
            c, op = colour(literal)
            return c, op, op > 0
        if nested is not None:
            return gradient(nested, layer)
        return None

    for layer in layers:
        root = ET.parse(layer).getroot()
        if root.tag != "vector":
            fail(f"root element <{root.tag}> is not <vector> in {layer}")
        unsupported(root, ROOT_ATTRS, layer, "<vector>")
        if (num(root.get(A + "viewportWidth"), "viewportWidth") != 108
                or num(root.get(A + "viewportHeight"), "viewportHeight") != 108):
            fail(f"viewport is not 108x108 in {layer}")
        if root.get(A + "width") != "108dp" or root.get(A + "height") != "108dp":
            fail(f"size is not 108dp x 108dp in {layer}")
        for child in root:
            if child.tag != "path":
                fail(f"unsupported element <{child.tag}> in {layer}")
        for p in root.findall("path"):
            unsupported(p, PATH_ATTRS, layer, "path")
            holders = {}
            for child in p:
                if child.tag != AAPT + "attr" or child.get("name") not in ("android:fillColor",
                                                                           "android:strokeColor"):
                    fail(f"unsupported path child <{child.tag}> {child.get('name') or ''} in {layer}")
                if child.get("name") in holders:
                    fail(f"duplicate {child.get('name')} in {layer}")
                holders[child.get("name")] = child
            path_data = p.get(A + "pathData")
            if path_data is None or not PATH_DATA.fullmatch(path_data):
                fail(f"missing or unsupported pathData in {layer}")
            attrs = [f'd="{escape(path_data)}"']
            alpha = {"fill": number(p, "fillAlpha"), "stroke": number(p, "strokeAlpha")}
            stroke_visible = False
            for attr, name in (("fillColor", "fill"), ("strokeColor", "stroke")):
                v = paint(p, attr, holders, layer)
                if v is None:
                    if name == "fill":
                        attrs.append('fill="none"')
                    continue
                if name == "stroke":
                    stroke_visible = v[2] and alpha["stroke"] > 0
                attrs.append(f'{name}="{v[0]}"')
                opacity = (1 if v[1] is None else v[1]) * alpha[name]
                if opacity != 1:
                    attrs.append(f'{name}-opacity="{opacity:.4f}"')
            fill_type = p.get(A + "fillType", "nonZero")
            if fill_type == "evenOdd":
                attrs.append('fill-rule="evenodd"')
            elif fill_type != "nonZero":
                fail(f"unsupported fillType {fill_type!r} in {layer}")
            if p.get(A + "strokeWidth") is not None:
                width = num(p.get(A + "strokeWidth"), "strokeWidth")
                if width < 0:
                    fail(f"strokeWidth {width:g} is negative in {layer}")
                attrs.append(f'stroke-width="{width:g}"')
            else:
                width = 0.0
            if stroke_visible and width <= 0:
                # Android draws a zero (or default, omitted) width as a one-pixel hairline;
                # SVG draws nothing, so the render cannot stand in for the device. A stroke
                # with no effective paint (transparent colour, all stops transparent, or
                # strokeAlpha 0) draws nothing on Android either, so it is not a hairline.
                fail(f"painted stroke needs a strokeWidth above 0 (found "
                     f"{'none' if p.get(A + 'strokeWidth') is None else p.get(A + 'strokeWidth')}) in {layer}")
            for attr, svg_name, allowed in (("strokeLineCap", "stroke-linecap", LINE_CAPS),
                                            ("strokeLineJoin", "stroke-linejoin", LINE_JOINS)):
                value = p.get(A + attr)
                if value is not None:
                    if value not in allowed:
                        fail(f"unsupported {attr} {value!r} in {layer}")
                    attrs.append(f'{svg_name}="{value}"')
            body.append("<path " + " ".join(attrs) + "/>")
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{x} {y} {w} {h}">'
           f'<defs>{"".join(defs)}</defs>{"".join(body)}</svg>\n')
    with open(out, "w") as fh:
        fh.write(svg)


if __name__ == "__main__":
    main()
