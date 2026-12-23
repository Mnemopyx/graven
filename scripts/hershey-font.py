#!/usr/bin/env python3
"""Writes lib/font/hershey-simplex.ttf: Graven's stroke font as a font file.

    pip install fonttools shapely
    python3 scripts/hershey-font.py

The glyphs are those of lib/geom/strokefont_data.zig (Hershey's Roman
Simplex and the symbols drawn to match; see scripts/strokefont.py), so text
in them is shaped, set in tracks and styled as text in any font is.

A stroke font's glyphs are lines a pen draws. Here each line is a hairline
(HAIR units wide), and a table of Graven's own, `Gpen`, says how wide a pen
draws it when nothing else does (PEN units) and how wide the hairline is:
two big-endian u16. Graven grows the hairline to the pen in use (`Face.pen`),
which rounds the pen's caps and joins. A program that does not know the
table shows hairlines.

The Hershey fonts were originally created by Dr. A. V. Hershey while
working at the U. S. National Bureau of Standards.
"""
import ast
import os
import re
import struct

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import newTable
from shapely.geometry import LineString, MultiPolygon
from shapely.geometry.polygon import orient
from shapely.ops import unary_union

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UNIT = 500  # font units in a Hershey unit; the cap height is 21 of them
HAIR = 100
PEN = 840  # 0.08 of the cap height
BASE = 9


def zig_string(s):
    return ast.literal_eval(s)


def read():
    src = open(os.path.join(ROOT, "lib/geom/strokefont_data.zig"), encoding="utf-8").read()
    ascii_part, extra = src.split("pub const extra", 1)
    lines = [l.strip().rstrip(",") for l in ascii_part.split("\n") if l.strip().startswith('"')]
    out = [(0x20 + i, zig_string(l)) for i, l in enumerate(lines) if 0x20 + i != 0x7F]
    out += [(int(cp, 16), zig_string(g)) for cp, g in re.findall(r'\.cp = (0x[0-9A-Fa-f]+), \.g = ("(?:[^"\\]|\\.)*")', extra)]
    return out


def glyph(code):
    v = [ord(c) - ord("R") for c in code]
    left, right = v[0], v[1]
    strokes, cur = [], []
    for k in range(2, len(code) - 1, 2):
        if code[k : k + 2] == " R":
            strokes.append(cur)
            cur = []
        else:
            cur.append(((v[k] - left) * UNIT, (BASE - v[k + 1]) * UNIT))
    strokes.append(cur)
    lines = [LineString(s).buffer(HAIR / 2, cap_style="flat", join_style="mitre", mitre_limit=2) for s in strokes if len(s) > 1]
    pen = TTGlyphPen(None)
    if lines:
        u = unary_union(lines)
        for p in u.geoms if isinstance(u, MultiPolygon) else [u]:
            p = orient(p, -1)  # TrueType: outsides clockwise, holes the other way
            for ring in [p.exterior, *p.interiors]:
                pts = []
                for x, y in list(ring.coords)[:-1]:
                    q = (round(x), round(y))
                    if not pts or pts[-1] != q:
                        pts.append(q)
                if len(pts) < 3:
                    continue
                pen.moveTo(pts[0])
                for q in pts[1:]:
                    pen.lineTo(q)
                pen.closePath()
    return pen.glyph(), (right - left) * UNIT


def main():
    glyphs = read()
    question = dict(glyphs)[ord("?")]
    names, cmap, glyf, adv = [".notdef"], {}, {}, {}
    glyf[".notdef"], adv[".notdef"] = glyph(question)
    for cp, code in glyphs:
        n = "uni%04X" % cp
        names.append(n)
        cmap[cp] = n
        glyf[n], adv[n] = glyph(code)
    cmap[0xA0] = "uni0020"
    fb = FontBuilder(16384, isTTF=True)
    fb.setupGlyphOrder(names)
    fb.setupCharacterMap(cmap)
    fb.setupGlyf(glyf)
    fb.setupHorizontalMetrics({n: (adv[n], glyf[n].xMin if glyf[n].numberOfContours else 0) for n in names})
    asc, desc = 26 * UNIT, 8 * UNIT
    fb.setupHorizontalHeader(ascent=asc, descent=-desc)
    fb.setupNameTable({
        "familyName": "Hershey Simplex",
        "styleName": "Regular",
        "uniqueFontIdentifier": "Graven Hershey Simplex 1",
        "fullName": "Hershey Simplex",
        "psName": "HersheySimplex-Regular",
        "version": "Version 1.000",
        "copyright": "The Hershey fonts were originally created by Dr. A. V. Hershey while working at the U. S. National Bureau of Standards.",
    })
    fb.setupOS2(sTypoAscender=asc, sTypoDescender=-desc, usWinAscent=asc, usWinDescent=desc, sxHeight=14 * UNIT, sCapHeight=21 * UNIT)
    fb.setupPost()
    t = newTable("Gpen")
    t.data = struct.pack(">HH", PEN, HAIR)
    fb.font["Gpen"] = t
    fb.font["head"].created = fb.font["head"].modified = 0
    fb.font.recalcTimestamp = False
    out = os.path.join(ROOT, "lib/font/hershey-simplex.ttf")
    fb.save(out)
    print(out, os.path.getsize(out), "bytes,", len(names), "glyphs")


if __name__ == "__main__":
    main()
