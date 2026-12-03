#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Android VectorDrawable layers -> one SVG, for the launcher-icon verification render.

Reads the shipped VectorDrawable XML (not the SVG masters), so a render of the
result checks the conversion itself. Layers are stacked in the order given
(background first). The viewBox is the adaptive icon's visible window.
usage: vd2svg.py out.svg x y w h layer.xml [layer.xml ...]
"""
import sys
import xml.etree.ElementTree as ET

A = "{http://schemas.android.com/apk/res/android}"
AAPT = "{http://schemas.android.com/aapt}"


def colour(argb):
    argb = argb.lstrip("#")
    if len(argb) != 8:
        raise SystemExit(f"unsupported colour #{argb}")
    return "#" + argb[2:], int(argb[:2], 16) / 255


# Path attributes this narrow renderer represents; anything else is rejected.
SUPPORTED = {"pathData", "fillColor", "strokeColor", "fillAlpha", "strokeAlpha", "fillType",
             "strokeWidth", "strokeLineCap", "strokeLineJoin"}


def number(path, attr):
    """Alpha-style attribute in [0, 1]; 1 when absent."""
    raw = path.get(A + attr)
    if raw is None:
        return 1.0
    value = float(raw)
    if not 0 <= value <= 1:
        raise SystemExit(f"{attr} {raw} outside 0..1")
    return value


def main():
    out, x, y, w, h, layers = sys.argv[1], *sys.argv[2:6], sys.argv[6:]
    defs, body = [], []
    gid = 0

    def paint(path, attr):
        """-> (value, opacity) for fillColor/strokeColor, or None when absent."""
        nonlocal gid
        if path.get(A + attr):
            c, op = colour(path.get(A + attr))
            return c, op
        for holder in path.findall(AAPT + "attr"):
            if holder.get("name") != "android:" + attr:
                continue
            g = holder.find("gradient")
            gid += 1
            ident = f"g{gid}"
            stops = "".join(
                f'<stop offset="{i.get(A + "offset")}" stop-color="{colour(i.get(A + "color"))[0]}" '
                f'stop-opacity="{colour(i.get(A + "color"))[1]:.4f}"/>'
                for i in g.findall("item"))
            kind = g.get(A + "type")
            if kind == "linear":
                defs.append(f'<linearGradient id="{ident}" gradientUnits="userSpaceOnUse" '
                            f'x1="{g.get(A + "startX")}" y1="{g.get(A + "startY")}" '
                            f'x2="{g.get(A + "endX")}" y2="{g.get(A + "endY")}">{stops}</linearGradient>')
            elif kind == "radial":
                defs.append(f'<radialGradient id="{ident}" gradientUnits="userSpaceOnUse" '
                            f'cx="{g.get(A + "centerX")}" cy="{g.get(A + "centerY")}" '
                            f'r="{g.get(A + "gradientRadius")}">{stops}</radialGradient>')
            else:
                raise SystemExit(f"unsupported gradient type {kind!r}")
            return f"url(#{ident})", None
        return None

    for layer in layers:
        root = ET.parse(layer).getroot()
        assert float(root.get(A + "viewportWidth")) == 108 and float(root.get(A + "viewportHeight")) == 108, layer
        assert root.get(A + "width") == "108dp" and root.get(A + "height") == "108dp", layer
        for child in root:
            if child.tag != "path":
                raise SystemExit(f"unsupported element <{child.tag}> in {layer}")
        for p in root.findall("path"):
            unknown = sorted(k[len(A):] for k in p.attrib if k.startswith(A)
                             and k[len(A):] not in SUPPORTED)
            unknown += sorted(k for k in p.attrib if not k.startswith(A))
            if unknown:
                raise SystemExit(f"unsupported path attributes {unknown} in {layer}")
            attrs = [f'd="{p.get(A + "pathData")}"']
            alpha = {"fill": number(p, "fillAlpha"), "stroke": number(p, "strokeAlpha")}
            for attr, name in (("fillColor", "fill"), ("strokeColor", "stroke")):
                v = paint(p, attr)
                if v is None:
                    if name == "fill":
                        attrs.append('fill="none"')
                    continue
                attrs.append(f'{name}="{v[0]}"')
                opacity = (1 if v[1] is None else v[1]) * alpha[name]
                if opacity != 1:
                    attrs.append(f'{name}-opacity="{opacity:.4f}"')
            fill_type = p.get(A + "fillType", "nonZero")
            if fill_type == "evenOdd":
                attrs.append('fill-rule="evenodd"')
            elif fill_type != "nonZero":
                raise SystemExit(f"unsupported fillType {fill_type!r} in {layer}")
            for attr in ("strokeWidth", "strokeLineCap", "strokeLineJoin"):
                if p.get(A + attr):
                    svg = {"strokeWidth": "stroke-width", "strokeLineCap": "stroke-linecap",
                           "strokeLineJoin": "stroke-linejoin"}[attr]
                    attrs.append(f'{svg}="{p.get(A + attr)}"')
            body.append("<path " + " ".join(attrs) + "/>")
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{x} {y} {w} {h}">'
           f'<defs>{"".join(defs)}</defs>{"".join(body)}</svg>\n')
    with open(out, "w") as fh:
        fh.write(svg)


if __name__ == "__main__":
    main()
