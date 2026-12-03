#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Minimal SVG -> Android VectorDrawable converter for the Ferrux icon layers.

Supports exactly what the layers use: <path> and <rect> with fill / stroke (solid
colour or url(#id) to a linear/radial gradient), stroke-width/-linecap/-linejoin
and fill-rule. Gradients may use userSpaceOnUse or the SVG default
objectBoundingBox units; the latter are resolved against the filled <rect>
(a bounding-box gradient on a <path> is rejected). stop-opacity becomes the
alpha channel of the item colour. Anything else is rejected loudly.
usage: svg2vd.py in.svg out.xml [comment]
"""
import sys
import xml.etree.ElementTree as ET

NS = "{http://www.w3.org/2000/svg}"
SKIP = ("svg", "defs", "title", "linearGradient", "radialGradient", "stop")


# Allowlist: an attribute the converter does not carry over (opacity, fill-opacity,
# transform, style, ...) is rejected instead of silently dropped.
PAINT_ATTRS = {"id", "fill", "fill-rule", "stroke", "stroke-width", "stroke-linecap",
               "stroke-linejoin"}
# The root <svg> is converted from its viewBox alone; width/height/id/version describe
# the file, not the picture. Presentation attributes on it (opacity, fill, transform,
# style, filter, mask, clip-path, ...) would change the render and are rejected by name.
ATTRS = {"svg": {"width", "height", "viewBox", "id", "version"},
         "path": PAINT_ATTRS | {"d"},
         "rect": PAINT_ATTRS | {"x", "y", "width", "height", "rx", "ry"},
         "linearGradient": {"id", "x1", "y1", "x2", "y2", "gradientUnits"},
         "radialGradient": {"id", "cx", "cy", "r", "gradientUnits"},
         "stop": {"offset", "stop-color", "stop-opacity"}}


def check_attrs(el, tag):
    bad = sorted(k for k in el.attrib if k not in ATTRS[tag])
    if bad:
        raise SystemExit(f"unsupported <{tag}> attributes {bad}; the converter would drop them")


def num(v):
    s = f"{float(v):.4f}".rstrip("0").rstrip(".")
    return "0" if s in ("", "-0") else s


def argb(c, opacity="1"):
    c = c.strip()
    if not (c.startswith("#") and len(c) == 7):
        raise SystemExit(f"unsupported colour {c!r}")
    alpha = int(float(opacity) * 255 + 0.5)
    return f"#{alpha:02X}" + c[1:].upper()


def main():
    src, dst = sys.argv[1], sys.argv[2]
    comment = sys.argv[3] if len(sys.argv) > 3 else None
    root = ET.parse(src).getroot()
    if root.tag != NS + "svg":
        raise SystemExit(f"root element <{root.tag.replace(NS, '')}> is not <svg>")
    check_attrs(root, "svg")
    vb = [float(v) for v in root.get("viewBox").split()]
    assert vb[:2] == [0, 0], "viewBox must start at 0,0"
    # The output size comes from the viewBox. A root width/height that differs from it
    # would scale the picture in SVG while the converter emits the same XML, so refuse.
    for name, want in (("width", vb[2]), ("height", vb[3])):
        got = root.get(name)
        if got is not None:
            try:
                same = float(got) == want
            except ValueError:  # "100%", "108px", ...: units the converter does not resolve
                same = False
            if not same:
                raise SystemExit(f"root {name}={got!r} does not match the viewBox size "
                                 f"{num(want)}; the converter sizes the drawable from the viewBox")
    grads = {}
    for g in root.iter():
        tag = g.tag.replace(NS, "")
        if tag in ("linearGradient", "radialGradient"):
            grads[g.get("id")] = (tag, g)

    def paint_xml(attr, value, indent, box=None):
        if value.startswith("url(#"):
            tag, g = grads[value[5:-1]]
            user = g.get("gradientUnits") == "userSpaceOnUse"
            if not user and box is None:
                raise SystemExit(f"bounding-box gradient {g.get('id')!r} needs a <rect> fill")
            bx, by, bw, bh = box if box else (0, 0, 1, 1)

            def px(v, d):
                return float(g.get(v, d)) if user else bx + float(g.get(v, d)) * bw

            def py(v, d):
                return float(g.get(v, d)) if user else by + float(g.get(v, d)) * bh

            pad = " " * indent
            if tag == "linearGradient":
                head = (f'{pad}    <gradient\n{pad}        android:type="linear"\n'
                        f'{pad}        android:startX="{num(px("x1", 0))}"\n{pad}        android:startY="{num(py("y1", 0))}"\n'
                        f'{pad}        android:endX="{num(px("x2", 1))}"\n{pad}        android:endY="{num(py("y2", 0))}">\n')
            else:
                if not user and bw != bh:
                    raise SystemExit("bounding-box radial gradient needs a square box")
                r = float(g.get("r", 0.5)) * (1 if user else bw)
                head = (f'{pad}    <gradient\n{pad}        android:type="radial"\n'
                        f'{pad}        android:centerX="{num(px("cx", 0.5))}"\n{pad}        android:centerY="{num(py("cy", 0.5))}"\n'
                        f'{pad}        android:gradientRadius="{num(r)}">\n')
            items = "".join(
                f'{pad}        <item android:offset="{s.get("offset")}" '
                f'android:color="{argb(s.get("stop-color"), s.get("stop-opacity", "1"))}" />\n'
                for s in g if s.tag.replace(NS, "") == "stop")
            return ("aapt", f'{pad}<aapt:attr name="android:{attr}">\n{head}{items}'
                            f'{pad}    </gradient>\n{pad}</aapt:attr>\n')
        return ("attr", f'android:{attr}="{argb(value)}"')

    parent = {child: el for el in root.iter() for child in el}
    paths = []
    uses_aapt = False
    for el in root.iter():
        tag = el.tag.replace(NS, "")
        if tag == "svg":
            if el is not root:
                raise SystemExit("unsupported nested <svg>; the converter would drop its viewport")
            continue  # root attributes were checked above
        if tag in ATTRS:
            check_attrs(el, tag)
        if tag in SKIP:
            continue
        if tag in ("path", "rect") and parent[el] is not root:
            # inside <defs> (or a gradient) SVG draws nothing, yet the converter would emit it
            raise SystemExit(f"<{tag}> inside <{parent[el].tag.replace(NS, '')}> is not rendered "
                             "by SVG; draw it as a direct child of the root <svg>")
        box = None
        if tag == "rect":
            x, y = float(el.get("x", 0)), float(el.get("y", 0))
            w, h = float(el.get("width")), float(el.get("height"))
            if el.get("rx") or el.get("ry"):
                raise SystemExit("rounded <rect> is unsupported")
            box = (x, y, w, h)
            d = f"M{num(x)},{num(y)} H{num(x + w)} V{num(y + h)} H{num(x)} Z"
        elif tag == "path":
            d = el.get("d")
        else:
            raise SystemExit(f"unsupported element <{tag}>")
        attrs = [f'android:pathData="{d}"']
        children = []
        fill = el.get("fill", "#000000")
        if fill != "none":
            kind, x = paint_xml("fillColor", fill, 8, box)
            (children if kind == "aapt" else attrs).append(x)
            if el.get("fill-rule") == "evenodd":
                attrs.append('android:fillType="evenOdd"')
        stroke = el.get("stroke")
        if stroke and stroke != "none":
            kind, x = paint_xml("strokeColor", stroke, 8, box)
            (children if kind == "aapt" else attrs).append(x)
            width = float(el.get("stroke-width", "1"))
            if not 0 < width < float("inf"):  # SVG draws nothing; Android would draw a hairline
                raise SystemExit(f"stroke-width {el.get('stroke-width')!r} must be above 0")
            attrs.append(f'android:strokeWidth="{el.get("stroke-width", "1")}"')
            if el.get("stroke-linecap"):
                attrs.append(f'android:strokeLineCap="{el.get("stroke-linecap")}"')
            if el.get("stroke-linejoin"):
                attrs.append(f'android:strokeLineJoin="{el.get("stroke-linejoin")}"')
        uses_aapt |= bool(children)
        a = "\n        ".join(attrs)
        if children:
            paths.append(f"    <path\n        {a}>\n" + "".join(children) + "    </path>\n")
        else:
            paths.append(f"    <path\n        {a} />\n")

    w, h = vb[2], vb[3]
    ns = ' xmlns:android="http://schemas.android.com/apk/res/android"'
    if uses_aapt:
        ns += '\n    xmlns:aapt="http://schemas.android.com/aapt"'
    out = '<?xml version="1.0" encoding="utf-8"?>\n'
    if comment:
        out += f"<!-- {comment} -->\n"
    out += (f'<vector{ns}\n    android:width="{num(w)}dp"\n    android:height="{num(h)}dp"\n'
            f'    android:viewportWidth="{num(w)}"\n    android:viewportHeight="{num(h)}">\n')
    out += "".join(paths) + "</vector>\n"
    with open(dst, "w") as fh:
        fh.write(out)


if __name__ == "__main__":
    main()
