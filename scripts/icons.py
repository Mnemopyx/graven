#!/usr/bin/env python3
"""Graven's own icons, drawn from shared style rules, and the icon atlas.

    python3 scripts/icons.py svg              # apps/gui/icons/graven/*.svg
    python3 scripts/icons.py build            # apps/gui/icons/graven.png + .json
    python3 scripts/icons.py sheet ATLAS.json OUT.png   # a contact sheet
    python3 scripts/icons.py ribbon ATLAS.json OUT.png  # as the ribbon draws them
    python3 scripts/icons.py hints ATLAS.json OUT.png [a,b]  # before/after hinting

The style rules: style B of the icon style guide, the owner's choice
(2026-11-27; https://claude.ai/artifact/5rY6HHY3TZef3JNcbsZSoS, blueprint
"Icon style guide: style B"). Every filled region outlined in the one ink,
1.35 on the 24 grid, round caps and joins; gaps of at least 1.5 units
between inks, dashes 2 on 1.5 off. Fills flat, each one of six slots named
by role (SLOT), at most three chromatic slots an icon: paper (knock-outs,
blank sheets, the ring of a +), neutral (things with no part in the
action), base (what a tool works in: containers, views), subject (what it
makes or acts on: tracks, text, tiles), mark (drawn geometry, points,
attention), focus (selection, choosing). A dashed outline for the
container a tool works inside (what it makes is solid); a ringed + for a
tool that adds; the lowest band (below LIGHT_BELOW) left light for the
key's fade.

A drawing tool's icon follows the click-point rule (the owner, 2026-11-28):
it shows the points the user clicks as hot points (slot "hot", used for
nothing else: large, thinly ringed so the colour carries at the smallest
size), any construction geometry those points sit on thin (THIN) and
dashed, and the result in full ink over a subtle cool fill (slot
"result"; a container or track a tool makes keeps its own role slot).
The order of the clicks is not shown (too busy; a try or two teaches it),
and the hot points stand in for the ringed + of adding. Each variant of a
tool has its icon (`tool-*`, `roundrect-*`). On a dark ground the ink is drawn light (DARK_INK) and the
slots take the deeper DARK values (the JSON's `schemes.dark`).

The icon file (the owner's choice, 2026-11-22): one PNG and its JSON, the
JSON in msdf-atlas-gen's layout (`atlas`, `glyphs` with `atlasBounds`), its
type Graven's own ("graven-ink"). Each icon is a cell of the PNG.

  RGB  the icon's ground: a plain raster image in full colour. Sub-pixel
       detail is not asked of it. Two kinds of colour are read specially,
       both named in the JSON: the transparent key (saturated magenta), where
       whatever lies behind the icon shows; and the override keys, each a
       named slot ("base", "subject" ...) whose colour the program may
       replace (a theme, a colour-blind set). An override key is the slot's
       default colour itself, so the PNG looks right as it is.
  A    the ink, one colour chosen when drawing: 0.5 - d / range, d the
       distance (pixels at the made size) to the ink's edge, positive inside.
       So 255 is no ink (pure RGB), low values ink; the edge is 128. Tools
       that drop or premultiply the colour of low-alpha pixels lose only
       colour the ink covers.

Drawing it: each texel's colour is resolved first (key -> transparent,
override -> its colour, as premultiplied RGBA), then filtered (averaged to
shrink, bilinear to enlarge), so neither key shows as a fringe. The ink's
coverage comes from A, sharpened to one pixel at the size drawn (when
shrinking, worked out per texel and averaged, so thin ink keeps its weight).
"""
import json, math, os, sys

STROKE = 1.35  # on the 24-unit grid
THIN = 0.75  # construction geometry in a tool's icon
INK = "#2a2530"
LIGHT_BELOW = 19
# The fills' slots, by role, and their default colours (each colour is the
# slot's override key in the file).
SLOT = {
    "paper": "#fbfaf7",
    "neutral": "#d6d3cc",
    "base": "#8fd1c3",
    "subject": "#f4c95d",
    "mark": "#f0907a",
    "focus": "#8fc1f0",
    # A tool's icon (the click-point rule): where the user clicks, and the
    # subtle cool fill of what the tool makes.
    "hot": "#ff5a1f",
    "result": "#d4e4ef",
}
# On a dark ground (the panes): the ink light, the slots deeper. A first
# set, to be tuned on the panes.
DARK_INK = "#ece6f2"
DARK = {
    "paper": "#3e3150",
    "neutral": "#5d5468",
    "base": "#2f7e70",
    "subject": "#a77f12",
    "mark": "#b14a33",
    "focus": "#2a6fae",
    "hot": "#ff7a3d",
    "result": "#34495a",
}
KEY = "#ff00ff"  # transparent

HERE = os.path.dirname(os.path.abspath(__file__))
ICON_DIR = os.path.join(HERE, "..", "apps", "gui", "icons")
SVG_DIR = os.path.join(ICON_DIR, "graven")

# The file. A cell is a whole button (its ground may fill it): 64 px, the
# ribbon's pitch at 200 %, a BUTTON-unit grid (2 px a unit). The drawing,
# on its 24-unit grid, sits inside at ART units square (the ribbon's 26 of
# 32), MARGIN all round. The ink's distance range (pixels across both sides
# of the edge); the padding between cells (edge texels repeated, so a
# ground filling its cell keeps its edge when enlarged).
CELL = 64
BUTTON = 32
ART = 26
MARGIN = (BUTTON - ART) / 2
RANGE = 4.0
PAD = 4
# The key in the ribbon's fade: its letters' foot this far above the button's
# bottom (device pixels at 64; the owner, 2026-11-22).
KEY_MARGIN = 6

# --- Geometry --------------------------------------------------------------
#
# An icon is a list of parts, in painting order:
#   ("fill", polygon, kind)     a filled region (no ink)
#   ("ink", polyline)           an ink line (open or closed)
# Shapes below make these.


def arc(cx, cy, r, a0, a1, n=8):
    return [(cx + r * math.cos(a0 + (a1 - a0) * i / n), cy + r * math.sin(a0 + (a1 - a0) * i / n)) for i in range(n + 1)]


def rounded(x, y, w, h, r):
    if r <= 0:
        return [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]
    pts = []
    pts += arc(x + w - r, y + r, r, -math.pi / 2, 0)
    pts += arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    pts += arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    pts += arc(x + r, y + r, r, math.pi, 1.5 * math.pi)
    return pts


def closed(poly):
    return poly + [poly[0]]


def rect(x, y, w, h, kind, r=1.2):
    p = rounded(x, y, w, h, r)
    return [("fill", p, kind), ("ink", closed(p))]


def circle(cx, cy, r, kind):
    p = arc(cx, cy, r, 0, 2 * math.pi, 32)[:-1]
    return [("fill", p, kind), ("ink", closed(p))]


def line(x1, y1, x2, y2):
    return [("ink", [(x1, y1), (x2, y2)])]


def width(parts, w):
    """`parts` with their ink drawn `w` wide (construction: THIN)."""
    return [(p[0], p[1], w) if p[0] == "ink" else p for p in parts]


def dashes(points, on=2.0, off=1.5):
    """A dashed polyline as separate ink lines: dash k covers [k * period,
    k * period + on] of its length, cut where it turns a corner."""
    segs = []
    at = 0.0
    for (x1, y1), (x2, y2) in zip(points, points[1:]):
        n = math.hypot(x2 - x1, y2 - y1)
        segs.append((at, n, x1, y1, x2, y2))
        at += n
    total, period, out, k = at, on + off, [], 0
    while k * period < total:
        d0, d1 = k * period, min(k * period + on, total)
        piece = []
        for (s0, n, x1, y1, x2, y2) in segs:
            lo, hi = max(d0, s0), min(d1, s0 + n)
            if hi - lo > 1e-6:
                a0, a1 = (lo - s0) / n, (hi - s0) / n
                p0 = (x1 + (x2 - x1) * a0, y1 + (y2 - y1) * a0)
                p1 = (x1 + (x2 - x1) * a1, y1 + (y2 - y1) * a1)
                if piece and math.hypot(piece[-1][0] - p0[0], piece[-1][1] - p0[1]) < 1e-6:
                    piece.append(p1)
                else:
                    if piece:
                        out.append(("ink", piece))
                    piece = [p0, p1]
        if piece:
            out.append(("ink", piece))
        k += 1
    return out


def container(x, y, w, h, kind="base"):
    """The container a tool works inside: filled, its outline dashed."""
    p = [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]
    return [("fill", p, kind)] + dashes(closed(p))


def arrow(x1, y1, x2, y2, head=3.0):
    a = math.atan2(y2 - y1, x2 - x1)
    p1 = (x2 - head * math.cos(a - 0.55), y2 - head * math.sin(a - 0.55))
    p2 = (x2 - head * math.cos(a + 0.55), y2 - head * math.sin(a + 0.55))
    return line(x1, y1, x2, y2) + [("ink", [p1, (x2, y2), p2])]


def adds(x=19, y=14.5):
    """The ringed + of a tool that adds."""
    return circle(x, y, 3.8, "paper") + line(x - 2, y, x + 2, y) + line(x, y - 2, x, y + 2)


def polygon(pts, kind):
    return [("fill", pts, kind), ("ink", closed(pts))]


def polyline(pts):
    return [("ink", pts)]


def corners(x0, y0, x1, y1, n):
    """Four corner brackets of a frame, each arm `n` long."""
    return (polyline([(x0, y0 + n), (x0, y0), (x0 + n, y0)]) + polyline([(x1 - n, y0), (x1, y0), (x1, y0 + n)])
            + polyline([(x0, y1 - n), (x0, y1), (x0 + n, y1)]) + polyline([(x1 - n, y1), (x1, y1), (x1, y1 - n)]))


def pointer(x, y):
    """The pointer's arrow, its tip at (x, y), on paper."""
    pts = [(0, 0), (0, 7.2), (1.7, 5.6), (2.9, 8.2), (4.1, 7.6), (2.9, 5.1), (5.2, 4.9)]
    return polygon([(x + a, y + b) for a, b in pts], "paper")


def curve(pts, n=10):
    """A smooth line through `pts` (Catmull-Rom), as ink."""
    out = []
    p = [pts[0]] + pts + [pts[-1]]
    for i in range(1, len(p) - 2):
        p0, p1, p2, p3 = p[i - 1], p[i], p[i + 1], p[i + 2]
        for k in range(n):
            t = k / n
            t2, t3 = t * t, t * t * t
            out.append(tuple(0.5 * ((2 * p1[j]) + (-p0[j] + p2[j]) * t + (2 * p0[j] - 5 * p1[j] + 4 * p2[j] - p3[j]) * t2 + (-p0[j] + 3 * p1[j] - 3 * p2[j] + p3[j]) * t3) for j in (0, 1)))
    out.append(pts[-1])
    return [("ink", out)]


def dimension(a, b, off):
    """A dimension between points `a` and `b`: a line `off` to the left of
    them (looking from a to b), arrowheads at both ends, short extension
    lines down to the points."""
    dx, dy = b[0] - a[0], b[1] - a[1]
    n = math.hypot(dx, dy)
    nx, ny = dy / n * off, -dx / n * off
    a2 = (a[0] + nx, a[1] + ny)
    b2 = (b[0] + nx, b[1] + ny)
    gap = 0.25
    ext = line(a[0] + nx * gap, a[1] + ny * gap, a2[0] + nx * 0.2, a2[1] + ny * 0.2) + line(b[0] + nx * gap, b[1] + ny * gap, b2[0] + nx * 0.2, b2[1] + ny * 0.2)
    return note(ext + arrow(a2[0], a2[1], b2[0], b2[1], 2.2) + arrow(b2[0], b2[1], a2[0], a2[1], 2.2))


def ring(cx, cy, r, a0=0.0, a1=2 * math.pi, n=32):
    """An unfilled circle or arc, as ink (angles clockwise on screen)."""
    return [("ink", arc(cx, cy, r, a0, a1, n))]


def dot(x, y, r=2.0):
    """A sketch point already there (not clicked): the hot points' size and
    thin ring, in the mark slot."""
    return width(circle(x, y, r, "mark"), 0.9)


ANNOT = 0.9  # annotation: dimensions, ticks, angle marks, a constraint's sign


def note(parts):
    """`parts` as annotation: thin, solid."""
    return width(parts, ANNOT)


def hot(x, y, r=2.0):
    """A point the user clicks, in a tool's icon (the click-point rule):
    large, ringed thinly, so its colour carries at the smallest size."""
    return width(circle(x, y, r, "hot"), 0.9)


def construction(points, on=1.6, off=1.2):
    """Construction geometry in a tool's icon: thin, dashed, each piece
    dashed from its start (so a corner gets a dash)."""
    out = []
    for a, b in zip(points, points[1:]):
        out += dashes([a, b], on, off)
    return width(out, THIN)


def made(outline):
    """What a tool makes: the result's fill, subtle and cool (no ink)."""
    return [("fill", outline, "result")]


def drawn(outline):
    """The result's outline, in full ink, over what it covers."""
    return [("ink", closed(outline))]


# The round rectangle tools' frame: a rectangle 20 x 16, corners radius 5.
RR = (2.0, 1.5, 22.0, 17.5, 5.0)
H = math.sqrt(0.5)  # an arc's radius at 45 degrees


def tool_rect_corners():
    """Rectangle by opposite corners: the two corners (hot)."""
    x0, y0, x1, y1, _ = RR
    box = [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]
    return made(box) + drawn(box) + hot(x0, y0) + hot(x1, y1)


def tool_slot():
    """Slot (FreeCAD's): its ends' centres (hot) on the dashed join between
    them, then a point its side passes (hot), a dashed radius to it; the
    stadium made round them."""
    c0, c1, cy, r = 7.0, 17.0, 10.0, 5.5
    out = arc(c1, cy, r, -math.pi / 2, math.pi / 2, 14) + arc(c0, cy, r, math.pi / 2, math.pi * 3 / 2, 14)
    return (closed_fill(out) + construction([(c0, cy), (c1, cy)]) + construction([(c1, cy), (c1, cy - r)])
            + hot(c0, cy) + hot(c1, cy) + hot(c1, cy - r))


def arc_slot(flat):
    """Arc slot (FreeCAD's): its centre (hot), the middle of its start
    (hot) on the dashed arc it follows, its end's angle (hot), and a point
    its outer side passes (hot); its ends round or flat."""
    cx, cy, r, h = 12.0, 18.0, 9.5, 3.7
    a0, a1 = math.pi + 0.62, 2 * math.pi - 0.62  # clockwise on screen from a0 to a1
    m0, m1 = pt(cx, cy, r, a0), pt(cx, cy, r, a1)
    outer = arc(cx, cy, r + h, a0, a1, 24)
    if flat:
        ends1 = []
        ends0 = []
    else:
        ends1 = arc(m1[0], m1[1], h, a1, a1 + math.pi, 10)[1:-1]
        ends0 = arc(m0[0], m0[1], h, a0 + math.pi, a0 + 2 * math.pi, 10)[1:-1]
    inner = arc(cx, cy, r - h, a1, a0, 24)
    out = outer + ends1 + inner + ends0
    mid = (a0 + a1) / 2
    return (closed_fill(out) + construction([(cx, cy), m0]) + construction([(cx, cy), m1])
            + hot(cx, cy) + hot(*m0) + hot(*m1) + hot(*pt(cx, cy, r + h, mid)))


def corner_tool(chamfer):
    """Fillet and Chamfer (FreeCAD's, keeping the corner): the corner
    clicked (hot), kept as construction where the dashed edges would meet;
    the edges trimmed back and joined round it (an arc) or across it (a
    line), over the result's fill. The corner at the top left, clear of
    the key's drop arrow."""
    x0, y0, x1, y1, r = 4.0, 3.5, 21.0, 18.5, 8.0
    if chamfer:
        turn = [(x0, y0 + r), (x0 + r, y0)]
    else:
        turn = arc(x0 + r, y0 + r, r, math.pi, 1.5 * math.pi, 16)
    edge = [(x0, y1)] + turn + [(x1, y0)]
    return (made(edge + [(x1, y1)]) + polyline(edge) + construction([(x0, y0 + r), (x0, y0), (x0 + r, y0)])
            + hot(x0, y0))


def tool_fillet():
    return corner_tool(False)


def tool_chamfer():
    return corner_tool(True)


def tool_trim():
    """Trim: a line crossed by another, its piece past the crossing
    (clicked: hot) going, dashed."""
    return (existing(line(13, 3, 13, 18)) + polyline([(3, 10.5), (13, 10.5)])
            + construction([(14.5, 10.5), (22, 10.5)]) + hot(18.2, 10.5))


def tool_split():
    """Split: a line cut in two where it is clicked (hot), the parts drawn
    a little apart."""
    return (existing(line(2, 14.2, 9.8, 11.3)) + line(14.2, 8.7, 22, 5.8)
            + construction([(8.6, 2.5), (15.4, 17.5)]) + hot(12, 10))


def tool_mirror():
    """Mirror: a shape and its reflection across a dashed axis (clicked:
    hot)."""
    a = [(9.5, 3.5), (9.5, 14), (2.5, 14)]
    return (existing(polyline(a + a[:1])) + closed_fill([(24 - x, y) for x, y in a])
            + construction([(12, 1), (12, 19)]) + hot(12, 17))


def tool_radial():
    """Radial symmetry: one leaf, there already, and its copies turned
    about a centre (clicked: hot)."""
    cx, cy = 12, 10
    out = []
    for k in range(6):
        t = -math.pi / 2 + k * math.pi / 3
        leaf = [pt(cx, cy, 3.4, t), pt(cx, cy, 7, t - 0.33), pt(cx, cy, 9.6, t), pt(cx, cy, 7, t + 0.33)]
        out += existing(polyline(leaf + leaf[:1])) if k == 0 else closed_fill(leaf)
    return out + hot(cx, cy)


def tool_guide():
    """A guide for symmetric drawing: its square and sections dashed
    (construction), a hole drawn in one and copied into the rest; its
    centre and its size clicked (hot)."""
    cx, cy, r = 12, 10.5, 8.5
    corners = [(cx - r, cy - r), (cx + r, cy - r), (cx + r, cy + r), (cx - r, cy + r)]
    out = construction(corners + corners[:1]) + construction([corners[0], corners[2]]) + construction([corners[1], corners[3]])
    for k in range(4):
        out += circle(*pt(cx, cy, 7.4, k * math.pi / 2 + math.pi / 4), 1.8, "result")
    return out + hot(cx, cy) + hot(cx + r, cy)


def tool_offset():
    """Offset: an outline already there, and its parallel round it, by
    where it goes (clicked: hot)."""
    outer = [(2.5, 2), (21.5, 2), (21.5, 18), (2.5, 18)]
    inner = [(7, 6.5), (17, 6.5), (17, 13.5), (7, 13.5)]
    return closed_fill(outer) + existing(polyline(inner + inner[:1])) + hot(21.5, 10)


def pencil(x, y):
    """A pencil, its point at (x, y), leaning left (clear of the key's drop
    arrow): made as you draw."""
    def at(along, across):
        c = math.cos(math.pi / 4)
        return (x - (along + across) * c, y - (along - across) * c)
    return (closed_fill([at(3.4, -2), at(11, -2), at(11, 2), at(3.4, 2)])
            + polyline([at(3.4, -2), at(0, 0), at(3.4, 2)]))


def draw_offset():
    """Offset as you draw: a path from the pencil, and its parallel."""
    return (polyline([(9.5, 9.5), (20.5, 9.5), (20.5, 18.5)]) + construction([(9.5, 13.5), (16.5, 13.5), (16.5, 18.5)])
            + pencil(9.5, 9.5))


def tool_extend():
    """Extend: a line's end (clicked: hot) run on, dashed, to the next
    line."""
    return (existing(line(20, 3, 20, 18)) + polyline([(3, 10.5), (10, 10.5)])
            + construction([(12, 10.5), (20, 10.5)]) + hot(10, 10.5))


def tool_arc_slot():
    return arc_slot(False)


def tool_arc_slot_flat():
    return arc_slot(True)


def tool_rect_centre():
    """Rectangle about its centre, mirrored: the centre (hot) where the
    dashed mirror axes cross, and a corner (hot)."""
    x0, y0, x1, y1, _ = RR
    box = [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]
    mx, my = (x0 + x1) / 2, (y0 + y1) / 2
    return (made(box) + construction([(mx, y0 - 1.2), (mx, y1 + 1.2)]) + construction([(x0 - 1.2, my), (x1 + 1.2, my)])
            + drawn(box) + hot(mx, my) + hot(x1, y1))


def roundrect_corners():
    """Round rectangle by opposite corners: the two corners dragged between
    (hot) on the dashed construction rectangle, and the third click, the
    centre of a corner's arc (hot), a dashed radius from it to the arc at 45
    degrees."""
    x0, y0, x1, y1, r = RR
    rr = rounded(x0, y0, x1 - x0, y1 - y0, r)
    cx, cy = x1 - r, y0 + r
    return (made(rr) + construction(closed([(x0, y0), (x1, y0), (x1, y1), (x0, y1)]))
            + construction([(cx, cy), (cx + r * H, cy - r * H)]) + drawn(rr)
            + hot(x0, y0) + hot(x1, y1) + hot(cx, cy))


def roundrect_centre():
    """Round rectangle by its centre, mirrored: the centre (hot) where the
    dashed mirror axes cross, one corner (hot) on the dashed construction
    rectangle, and the centre of a corner's arc (hot), a dashed radius from
    it to the arc at 45 degrees."""
    x0, y0, x1, y1, r = RR
    rr = rounded(x0, y0, x1 - x0, y1 - y0, r)
    mx, my = (x0 + x1) / 2, (y0 + y1) / 2
    cx, cy = x0 + r, y0 + r
    return (made(rr) + construction(closed([(x0, y0), (x1, y0), (x1, y1), (x0, y1)]))
            + construction([(mx, y0 - 1.2), (mx, y1 + 1.2)]) + construction([(x0 - 1.2, my), (x1 + 1.2, my)])
            + construction([(cx, cy), (cx - r * H, cy - r * H)]) + drawn(rr)
            + hot(mx, my) + hot(x1, y1) + hot(cx, cy))


# --- Drawing tools (the click-point rule) -------------------------------------
# Each shows the points its user clicks (hot), the construction they sit on
# (thin, dashed) and what it makes (ink; a closed result over its fill: the
# result slot for drawn geometry, the made thing's own role slot for a
# container or a track). Variants of one tool share one frame.


def pt(cx, cy, r, a):
    """The point at angle `a` (radians, clockwise on screen from +x) on the
    circle about (cx, cy) of radius `r`."""
    return (cx + r * math.cos(a), cy + r * math.sin(a))


def closed_fill(outline, kind="result"):
    """A closed result: its fill, its ink outline."""
    return [("fill", outline, kind), ("ink", closed(outline))]


def tool_point():
    c = (12, 10)
    return (construction([(c[0] - 8, c[1]), (c[0] + 8, c[1])]) + construction([(c[0], c[1] - 8), (c[0], c[1] + 8)])
            + hot(*c, 2.6))


def tool_text():
    """Text: a stroke letter on the baseline it is held by, its start hot."""
    return construction([(3, 16), (21.5, 16)]) + polyline([(6, 16), (11.5, 3), (17, 16)]) + line(8, 11.3, 15, 11.3) + hot(3, 16)


def tool_segment():
    return line(4, 16, 20, 4) + hot(4, 16) + hot(20, 4)


def tool_ray():
    # Rays are construction: what it makes is dashed, at full weight.
    a, b = (3.5, 16.5), (11, 10.5)
    end = (20.5, 2.9)
    return dashes([a, end], 2.0, 1.5) + arrow(a[0], a[1], end[0], end[1], 3.0)[1:] + hot(*a) + hot(*b)


def tool_line():
    return dashes([(1.5, 17.5), (22.5, 1.5)], 2.0, 1.5) + hot(7, 13.3) + hot(17, 5.7)


def bez_pts(p0, p1, p2, p3, n=24):
    """A cubic Bézier curve as a polyline of `n` steps."""
    out = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        out.append((u * u * u * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t * t * t * p3[0],
                    u * u * u * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t * t * t * p3[1]))
    return out


BEZ = ((3, 17), (5, 2.5), (19, 21), (21, 6))  # start, its handle, the end's handle, end


def tool_bezier():
    p0, c1, c2, p3 = BEZ
    return (construction([p0, c1]) + construction([p3, c2]) + [("ink", bez_pts(p0, c1, c2, p3))]
            + hot(*p0) + hot(*c1) + hot(*c2) + hot(*p3))


def tool_polyline():
    p = [(3, 16), (8, 4.5), (15, 13.5), (21, 3.5)]
    return polyline(p) + sum((hot(*q) for q in p), [])


ARC = (12, 15, 9.5, math.pi + 0.2, 2 * math.pi - 0.2)  # centre, radius, from, to


def tool_arc_centre():
    cx, cy, r, a0, a1 = ARC
    s, e = pt(cx, cy, r, a0), pt(cx, cy, r, a1)
    return (construction([(cx, cy), s]) + construction([(cx, cy), e]) + ring(cx, cy, r, a0, a1, 24)
            + hot(cx, cy) + hot(*s) + hot(*e))


def tool_arc_3pt():
    cx, cy, r, a0, a1 = ARC
    return ring(cx, cy, r, a0, a1, 24) + hot(*pt(cx, cy, r, a0)) + hot(*pt(cx, cy, r, 1.5 * math.pi)) + hot(*pt(cx, cy, r, a1))


CIRCLE = (12, 10, 7.5)


def tool_circle_centre():
    cx, cy, r = CIRCLE
    rim = pt(cx, cy, r, -math.pi / 4)
    return (closed_fill(arc(cx, cy, r, 0, 2 * math.pi, 40)[:-1]) + construction([(cx, cy), rim])
            + hot(cx, cy) + hot(*rim))


def tool_circle_3pt():
    cx, cy, r = CIRCLE
    return (closed_fill(arc(cx, cy, r, 0, 2 * math.pi, 40)[:-1])
            + sum((hot(*pt(cx, cy, r, a)) for a in (-math.pi / 2, math.pi * 5 / 6, math.pi / 6)), []))


def existing(parts):
    """Geometry already in the sketch that a tool starts from: thin and
    solid (neither construction, dashed, nor what the tool makes)."""
    return width(parts, 0.9)


def tool_arc_tangent():
    # From the end of a line, on along it, turning.
    cx, cy, r = 11, 9.5, 7.5
    end = pt(cx, cy, r, -math.pi / 4)
    return (existing(line(2, cy + r, cx, cy + r)) + ring(cx, cy, r, -math.pi / 4, math.pi / 2, 24)
            + hot(cx, cy + r) + hot(*end))


def tool_circle_2pt():
    cx, cy, r = CIRCLE
    a, b = pt(cx, cy, r, math.pi * 3 / 4), pt(cx, cy, r, -math.pi / 4)
    return (closed_fill(arc(cx, cy, r, 0, 2 * math.pi, 40)[:-1]) + construction([a, b]) + hot(*a) + hot(*b))


def tool_circle_tangent():
    cx, cy, r = CIRCLE
    return (closed_fill(arc(cx, cy, r, 0, 2 * math.pi, 40)[:-1]) + existing(line(2, cy + r, 22, cy + r))
            + hot(cx, cy + r) + hot(*pt(cx, cy, r, -math.pi / 4)))


ELLIPSE = (12, 10, 9.5, 6.0)  # centre, semi-axes


def ellipse_pts(cx, cy, a, b, t0=0.0, t1=2 * math.pi, n=40):
    return [(cx + a * math.cos(t0 + (t1 - t0) * i / n), cy + b * math.sin(t0 + (t1 - t0) * i / n)) for i in range(n + 1)]


def tool_ellipse_centre():
    cx, cy, a, b = ELLIPSE
    through = (cx + a * math.cos(-2.2), cy + b * math.sin(-2.2))
    return (closed_fill(ellipse_pts(cx, cy, a, b)[:-1]) + construction([(cx, cy), (cx + a, cy)])
            + hot(cx, cy) + hot(cx + a, cy) + hot(*through))


def tool_ellipse_axis():
    cx, cy, a, b = ELLIPSE
    through = (cx + a * math.cos(-1.3), cy + b * math.sin(-1.3))
    return (closed_fill(ellipse_pts(cx, cy, a, b)[:-1]) + construction([(cx - a, cy), (cx + a, cy)])
            + hot(cx - a, cy) + hot(cx + a, cy) + hot(*through))


def tool_ellipse_arc():
    cx, cy, a, b = ELLIPSE
    t0, t1 = -2.6, -0.3
    s, e = (cx + a * math.cos(t0), cy + b * math.sin(t0)), (cx + a * math.cos(t1), cy + b * math.sin(t1))
    return (construction([(cx, cy), (cx + a, cy)]) + [("ink", ellipse_pts(cx, cy, a, b, t0, t1, 24))]
            + hot(cx, cy) + hot(cx + a, cy) + hot(*s) + hot(*e))


def tool_polygon():
    cx, cy, r = 12, 10, 8.5
    vs = [pt(cx, cy, r, -math.pi / 2 + k * math.pi / 3) for k in range(6)]
    return closed_fill(vs) + construction([(cx, cy), vs[1]]) + hot(cx, cy) + hot(*vs[1])


def tool_rect_array():
    x0, y0, x1, y1 = 2.5, 2.5, 21.5, 17.5
    out = closed_fill([(x0, y0), (x1, y0), (x1, y1), (x0, y1)])
    for k in (1, 2):
        x = x0 + (x1 - x0) * k / 3
        out += line(x, y0, x, y1)
    out += line(x0, (y0 + y1) / 2, x1, (y0 + y1) / 2)
    return out + hot(x0, y0) + hot(x1, y1)


SWEEP = (12, 17.5, 12, 6, math.pi + math.pi / 6, 2 * math.pi - math.pi / 6)  # centre, outer and inner radius, from, to


def tool_polar_grid():
    cx, cy, r, ri, a0, a1 = SWEEP
    fan = [(cx, cy)] + arc(cx, cy, r, a0, a1, 24)
    out = [("fill", fan, "result")] + ring(cx, cy, r, a0, a1, 24) + ring(cx, cy, ri, a0, a1, 16)
    for a in (a0, (a0 + a1) / 2, a1):
        out += line(cx, cy, *pt(cx, cy, r, a))
    return out + hot(cx, cy) + hot(*pt(cx, cy, r, a0)) + hot(*pt(cx, cy, r, a1))


def tool_polar_array():
    """The canvas's polar array: dragged from its centre out to its edge."""
    cx, cy, r = 12, 10, 8.5
    rim = pt(cx, cy, r, -math.pi / 4)
    out = closed_fill(arc(cx, cy, r, 0, 2 * math.pi, 40)[:-1]) + ring(cx, cy, r * 0.55)
    for k in range(6):
        a = -math.pi / 4 + k * math.pi / 3
        out += line(*pt(cx, cy, r * 0.55, a), *pt(cx, cy, r, a))
    return out + hot(cx, cy) + hot(*rim)


def tool_dial():
    cx, cy, r = 12, 10.5, 8.5
    a0, a1 = math.pi * 0.75, math.pi * 2.25  # a 270 degree gauge, through the top
    out = closed_fill(arc(cx, cy, r, 0, 2 * math.pi, 40)[:-1])
    for k in range(5):
        a = a0 + (a1 - a0) * k / 4
        out += line(*pt(cx, cy, r - 2.6, a), *pt(cx, cy, r - 0.6, a))
    return out + hot(cx, cy) + hot(*pt(cx, cy, r, a0)) + hot(*pt(cx, cy, r, a1))


def hexagon(cx, cy, r):
    return [pt(cx, cy, r, k * math.pi / 3) for k in range(6)]


def tool_tessellate():
    # The closed path it fills (there already: paper, in ink), its tiles
    # what it makes, the click inside.
    out = rect(1.5, 1.5, 21, 16.5, "paper", 4.0)
    r = 3.6
    h = r * math.sqrt(3) / 2
    x0, y0 = 6.5, 6.0
    for cx, cy in ((x0, y0), (x0 + 1.5 * r, y0 + h), (x0 + 3 * r, y0), (x0, y0 + 2 * h)):
        out += closed_fill(hexagon(cx, cy, r))
    return out + hot(x0 + 1.5 * r, y0 + h)


# --- Ink, fill and the sketch's other commands -------------------------------
#
# A stroke the Ink group makes is drawn as what it is on the sheet: a band of
# ink, its region outlined like every other (filled "subject": what the
# command makes). Geometry the command starts from is thin (existing()).
# The commands on the selection show it haloed in focus, as Select
# boundaries does; the tools a click puts to work show the click (hot) and
# the pointer, as the select tools do.


def offset_line(pts, d):
    """`pts` moved `d` to their left (looking along them), mitred."""
    out = []
    n = len(pts)
    for i in range(n):
        ns = []
        for a, b in ((pts[i - 1], pts[i]) if i > 0 else (None, None), (pts[i], pts[i + 1]) if i + 1 < n else (None, None)):
            if a is None:
                continue
            dx, dy = b[0] - a[0], b[1] - a[1]
            k = math.hypot(dx, dy) or 1.0
            ns.append((dy / k, -dx / k))
        nx, ny = sum(v[0] for v in ns), sum(v[1] for v in ns)
        k = math.hypot(nx, ny) or 1.0
        nx, ny = nx / k, ny / k
        cos = max(0.5, nx * ns[0][0] + ny * ns[0][1])
        out.append((pts[i][0] + nx * d / cos, pts[i][1] + ny * d / cos))
    return out


def band_outline(pts, w):
    """The outline of a stroke `w` wide along open `pts`, round capped."""
    h = w / 2
    left, right = offset_line(pts, h), offset_line(pts, -h)
    def cap(c, a):
        return arc(c[0], c[1], h, a, a + math.pi, 8)[1:-1]
    (x0, y0), (x1, y1) = pts[0], pts[1]
    (xa, ya), (xb, yb) = pts[-2], pts[-1]
    a_end = math.atan2(yb - ya, xb - xa) - math.pi / 2
    a_start = math.atan2(y1 - y0, x1 - x0) + math.pi / 2
    return left + cap(pts[-1], a_end) + right[::-1] + cap(pts[0], a_start)


def band(pts, w=3.4, kind="subject"):
    """A stroke of ink as made: a band, outlined."""
    o = band_outline(pts, w)
    return [("fill", o, kind), ("ink", closed(o))]


def halo(pts, w=7.0):
    """The selection's halo along open `pts` (focus, no ink)."""
    return [("fill", band_outline(pts, w), "focus")]


def grown(poly, d):
    """Closed `poly` grown `d` outward (either winding), its corners round."""
    area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(poly, poly[1:] + poly[:1]))
    sgn = 1 if area > 0 else -1
    out = []
    n = len(poly)
    for i in range(n):
        p0, p1, p2 = poly[i - 1], poly[i], poly[(i + 1) % n]
        a_in = math.atan2(p1[1] - p0[1], p1[0] - p0[0]) - sgn * math.pi / 2
        a_out = math.atan2(p2[1] - p1[1], p2[0] - p1[0]) - sgn * math.pi / 2
        while sgn * (a_out - a_in) < 0:
            a_out += sgn * 2 * math.pi
        out += arc(p1[0], p1[1], d, a_in, a_out, 6)
    return out


INK_PATH = bez_pts((3.5, 14.5), (7.5, 1.5), (14.5, 18.5), (20.5, 4.5), 20)


def ink_selection():
    """Ink the selection: the chosen line, haloed, given its stroke."""
    return halo(INK_PATH) + band(INK_PATH)


def stroke_tool():
    """The stroke tool: a click on a piece of a line between its crossings
    strokes that piece."""
    y = 9.0
    return (existing(line(2, y, 22, y) + line(5.5, 2.5, 5.5, 16.5) + line(18.5, 2.5, 18.5, 16.5))
            + band([(5.5, y), (18.5, y)]) + hot(10, y) + pointer(10, y))


FILL_AREA = [(3, 6), (11.5, 1.5), (21, 4.5), (20, 16.5), (5, 17)]


def fill_area():
    """Fill (the owner, 2026-12-01: any fill shows the paint can): a closed
    path, its area filled, the paint can in it."""
    return polygon(FILL_AREA, "subject") + paint_can(12.0, 9.8)


def paint_can(cx, cy):
    """The fill tool's pointer, the classic paint can: tipped to the left,
    its paint pouring from the lip, the drop (hot) where the click lands."""
    a = math.radians(-45)
    rot = lambda pts: [(cx + x * math.cos(a) - y * math.sin(a), cy + x * math.sin(a) + y * math.cos(a)) for x, y in pts]
    w, h = 2.7, 3.1
    body = rot([(-w, -h), (w, -h), (w, h) , (-w, h)])
    handle = rot(arc(0, -h, w, math.pi, 2 * math.pi, 12))
    mouth = rot(ellipse_pts(0, -h, w, 1.1)[:-1])
    lip = body[0]
    r = 1.6
    dc = (lip[0], lip[1] + 4.6)
    drop = [lip] + arc(dc[0], dc[1], r, -math.pi * 0.2, math.pi * 1.2, 12)
    return (polygon(body, "neutral") + polygon(mouth, "subject") + [("ink", handle)]
            + width(polygon(drop, "hot"), 0.9))


def add_caption():
    """Add caption: a leader out square from a curve, jogged level, and a
    track of text held to its end."""
    cx, cy, r = 6, 12.5, 4.5
    p = pt(cx, cy, r, -math.pi / 4)
    ty = 5.0
    knee = (p[0] + (p[1] - ty), ty)
    return (existing(ring(cx, cy, r)) + rect(14.5, ty - 2.5, 8, 5, "subject", 0.8)
            + polyline([p, knee, (14.5, ty)]) + dot(*p, 1.6))


def connect():
    """Connect: a connection from a point on a side, a straight lead, a
    turn and a straight lead, a dot at its end."""
    sx, sy = 6.5, 16.0
    r = 4.5
    path = [(sx, sy), (sx, 9.5)] + arc(sx + r, 9.5, r, math.pi, 1.5 * math.pi, 10)[1:] + [(19.5, 9.5 - r)]
    return existing(line(2, sy, 13, sy)) + polyline(path) + dot(sx, sy, 1.6) + dot(19.5, 9.5 - r)


def divide_path():
    """Divide path: a curve marked in equal parts along its length."""
    cx, cy, r, a0, a1 = 12, 17, 10.5, math.pi + 0.25, 2 * math.pi - 0.25
    out = ring(cx, cy, r, a0, a1, 32)
    n = 4
    for k in range(n + 1):
        out += dot(*pt(cx, cy, r, a0 + (a1 - a0) * k / n), 1.5)
    return out


def ink_only():
    """Ink only: the drawing seen alone (an eye over the stroke it shows)."""
    # The lids: arcs through the corners (2, 10) and (22, 10), 6.6 apart.
    r, k = 10.64, 0.349
    eye = arc(12, 13.64, r, math.pi + k, 2 * math.pi - k, 16) + arc(12, 6.36, r, k, math.pi - k, 16)[1:-1]
    return polygon(eye, "paper") + circle(12, 10, 4.2, "subject") + circle(12, 10, 1.5, "base")


def new_drawing():
    """New drawing: a sheet with a stroke on it, added."""
    return (rect(2.5, 2.5, 15, 15, "paper", 1.2) + band(bez_pts((5.5, 13.5), (8, 4), (12, 15), (14.5, 5.5), 14), 2.8)
            + adds())


def check_mark():
    """Finish: a tick, as a band."""
    return band([(4, 10.5), (9.5, 16), (20.5, 4)], 3.6, "base")


def turn_arrow(cx, cy, r, a0, a1, head=3.0, n=16):
    """An arc from `a0` to `a1` (clockwise on screen when a1 > a0), its
    head at the end."""
    pts = arc(cx, cy, r, a0, a1, n)
    end = pts[-1]
    d = 1 if a1 > a0 else -1
    t = a1 + d * math.pi / 2  # the direction it runs at its end
    back = (end[0] - head * math.cos(t), end[1] - head * math.sin(t))
    h1 = (back[0] + head * 0.6 * math.cos(t + math.pi / 2), back[1] + head * 0.6 * math.sin(t + math.pi / 2))
    h2 = (back[0] - head * 0.6 * math.cos(t + math.pi / 2), back[1] - head * 0.6 * math.sin(t + math.pi / 2))
    return [("ink", pts), ("ink", [h1, end, h2])]


def update_sketch():
    """Update: the sketch's edits carried out to its drawings (two arrows
    round a sheet)."""
    return (rect(8, 5.5, 8, 9, "paper", 0.8) + turn_arrow(12, 10, 8, -math.pi * 0.95, -math.pi * 0.2)
            + turn_arrow(12, 10, 8, math.pi * 0.05, math.pi * 0.8))


def discard_edits():
    """Discard: back to the sketch as it was (an arrow turning back over
    a sheet)."""
    return (rect(9.5, 6.5, 8, 10, "paper", 0.8) + turn_arrow(11.5, 10, 7.5, math.pi * 0.15, -math.pi * 1.05, 3.0, 20))


def transform_tool():
    """Transform: art turned about its centre (where it was, dashed)."""
    c = (10.5, 10.5)
    h = 5.0
    sq = [(-h, -h), (h, -h), (h, h), (-h, h)]
    a = math.radians(-25)
    turned = [(c[0] + x * math.cos(a) - y * math.sin(a), c[1] + x * math.sin(a) + y * math.cos(a)) for x, y in sq]
    return (polygon(turned, "subject") + construction(closed([(c[0] + x, c[1] + y) for x, y in sq]))
            + turn_arrow(c[0], c[1], 10.0, -math.pi * 0.42, -math.pi * 0.02, 2.8, 10))


def star(cx, cy, r, ri, n=5):
    return [pt(cx, cy, r if k % 2 == 0 else ri, -math.pi / 2 + k * math.pi / n) for k in range(2 * n)]


def insert_figure():
    """Insert figure: the figure (line art) dragged out between two corners."""
    x0, y0, x1, y1 = 2.5, 2.5, 21.5, 17.5
    return (construction(closed([(x0, y0), (x1, y0), (x1, y1), (x0, y1)])) + polygon(star(12, 10.5, 7.2, 3.1), "subject")
            + drag_corners(x0, y0, x1, y1))


def add_prototype():
    """Add a tile prototype: a tile, added."""
    return rect(2.5, 3, 14, 13, "subject", 2.0) + adds()


def duplicate_prototype():
    """Duplicate the prototype: a tile and its copy."""
    return rect(7.5, 2, 13.5, 12, "neutral", 2.0) + rect(3, 6, 13.5, 12, "subject", 2.0)


def delete_prototype():
    """Delete the prototype: a bin."""
    body = [(5.5, 6.5), (18.5, 6.5), (17, 18), (7, 18)]
    return (polygon(body, "neutral") + line(9.7, 9.5, 10.2, 15.5) + line(14.3, 9.5, 13.8, 15.5)
            + rect(3.5, 4, 17, 2.5, "mark", 0.6) + polyline([(9.5, 4), (10, 2), (14, 2), (14.5, 4)]))


def drag_corners(x0, y0, x1, y1):
    """The two corners a drag runs between."""
    return hot(x0, y0) + hot(x1, y1)


# --- Space icons (the owner, 2026-12-09) -------------------------------------
#
# Drawn on a viewport's tab before its name: what kind of space it shows.


def space_settings():
    """Settings: a gear (eight teeth round a hole)."""
    c, ro, ri, n = (12, 12), 10.0, 7.4, 8
    pts = []
    for k in range(n):
        a = 2 * math.pi * k / n
        h = math.pi / n
        for da, r in ((-h * 0.92, ri), (-h * 0.42, ro), (h * 0.42, ro), (h * 0.92, ri)):
            pts.append(pt(c[0], c[1], r, a + da))
    return polygon(pts, "neutral") + circle(c[0], c[1], 3.4, "paper")


def iso(x, y, z, o=(12, 13.6), u=4.2):
    """A point of the isometric view: x to the right and toward the viewer,
    y to the left and toward the viewer, z up; `u` units a cube's edge."""
    c, s = math.cos(math.pi / 6) * u, math.sin(math.pi / 6) * u
    return (o[0] + (x - y) * c, o[1] + (x + y) * s - z * u)


def space_canvas():
    """A canvas: a T of four blocks stood upright, in an isometric view
    (the owner: a Tetris-like T, solid, so a design shown with depth)."""
    P = lambda x, y, z: iso(x, y, z, o=(7.67, 12.75), u=5.0)
    out = []
    # Faces seen, back to front: the right sides (+x), the bar's top (+z),
    # then the front (+y), the T itself.
    out += polygon([P(2, 0, 0), P(2, 0, 1), P(2, 1, 1), P(2, 1, 0)], "base")
    out += polygon([P(3, 0, 1), P(3, 0, 2), P(3, 1, 2), P(3, 1, 1)], "base")
    out += polygon([P(0, 0, 2), P(3, 0, 2), P(3, 1, 2), P(0, 1, 2)], "neutral")
    front = [(0, 2), (3, 2), (3, 1), (2, 1), (2, 0), (1, 0), (1, 1), (0, 1)]
    out += polygon([P(x, 1, z) for x, z in front], "subject")
    # The blocks' seams, thin.
    for a, b in (((1, 1, 1), (1, 1, 2)), ((2, 1, 1), (2, 1, 2)), ((1, 1, 1), (2, 1, 1)), ((1, 0, 2), (1, 1, 2)), ((2, 0, 2), (2, 1, 2))):
        out += width(line(*P(*a), *P(*b)), 0.8)
    return out


def space_sketch():
    """A sketch: a shape drawn and dimensioned (its width above, its height
    at its side)."""
    o = [(2, 8.5), (16, 8.5), (16, 21), (2, 21)]
    return (made(o) + drawn(o) + ring(9, 14.75, 3.2) + dot(2, 8.5, 1.3) + dot(16, 8.5, 1.3) + dot(16, 21, 1.3)
            + dimension((2, 8.5), (16, 8.5), 4.5) + dimension((16, 8.5), (16, 21), 4.5))


def space_sheet():
    """A sheet: its upper left corner, the column heads along the top and
    the row heads down the side, the first cell chosen."""
    x0, y0, x1, y1, hw, hh, cw, ch = 1.5, 2.5, 22.5, 21.5, 5.5, 4.5, 8.5, 4.75
    out = [("fill", [(x0, y0), (x1, y0), (x1, y1), (x0, y1)], "paper")]
    out += [("fill", [(x0, y0), (x1, y0), (x1, y0 + hh), (x0, y0 + hh)], "neutral")]
    out += [("fill", [(x0, y0), (x0 + hw, y0), (x0 + hw, y1), (x0, y1)], "neutral")]
    out += [("fill", [(x0 + hw, y0 + hh), (x0 + hw + cw, y0 + hh), (x0 + hw + cw, y0 + hh + ch), (x0 + hw, y0 + hh + ch)], "focus")]
    # The grid runs on past the right and bottom edges (open there).
    out += polyline([(x1, y0), (x0, y0), (x0, y1)])
    out += line(x0, y0 + hh, x1, y0 + hh) + line(x0 + hw, y0, x0 + hw, y1)
    out += width(line(x0 + hw + cw, y0, x0 + hw + cw, y1) + line(x0, y0 + hh + ch, x1, y0 + hh + ch)
                 + line(x0, y0 + hh + 2 * ch, x1, y0 + hh + 2 * ch) + line(x0, y0 + hh + 3 * ch, x1, y0 + hh + 3 * ch), 0.8)
    return out


def space_manufacture():
    """A manufacturing plan: a cutting head over the stock, its beam on
    the part's outline (dashed where it is still to cut)."""
    stock = [(1.5, 16), (22.5, 16), (22.5, 21), (1.5, 21)]
    head = [(8, 2), (16, 2), (16, 7), (13.6, 11), (10.4, 11), (8, 7)]
    return (polygon(stock, "base") + dashes([(4, 18.5), (12, 18.5)], 1.6, 1.2) + line(12, 18.5, 20, 18.5)
            + polygon(head, "neutral") + line(8, 7, 16, 7) + width(line(12, 11.8, 12, 17.2), 1.6) + hot(12, 18.5, 1.8))


def project_plane():
    """Project plane onto surface (key 5 in a 3D view): a sketch on its
    plane (dashed, above) carried down onto a solid's face where it was
    clicked, and cut there."""
    P = lambda x, y, z: iso(x, y, z, o=(12, 14.2), u=3.6)
    ell = lambda cx, cy, z, r: [P(cx + r * math.cos(t), cy + r * math.sin(t), z) for t in [2 * math.pi * k / 32 for k in range(32)]]
    out = []
    # The solid: a slab, its right and front sides, then its top.
    out += polygon([P(1.4, -1.4, 0), P(1.4, 1.4, 0), P(1.4, 1.4, -0.7), P(1.4, -1.4, -0.7)], "neutral")
    out += polygon([P(-1.4, 1.4, 0), P(1.4, 1.4, 0), P(1.4, 1.4, -0.7), P(-1.4, 1.4, -0.7)], "neutral")
    out += polygon([P(-1.4, -1.4, 0), P(1.4, -1.4, 0), P(1.4, 1.4, 0), P(-1.4, 1.4, 0)], "base")
    # The cut, where the sketch lands.
    out += polygon(ell(0, 0, 0, 0.62), "mark")
    # The sketch's plane, above, dashed, its circle drawn on it.
    out += construction(closed([P(-1.2, -1.2, 2.4), P(1.2, -1.2, 2.4), P(1.2, 1.2, 2.4), P(-1.2, 1.2, 2.4)]))
    out += polygon(ell(0, 0, 2.4, 0.62), "subject")
    # Carried down.
    for t in (0, math.pi):
        a = P(0.62 * math.cos(t), 0.62 * math.sin(t), 2.15)
        b = P(0.62 * math.cos(t), 0.62 * math.sin(t), 0.3)
        out += note(arrow(a[0], a[1], b[0], b[1], 1.8))
    return out


# Part Design in a 3D view (pad, pocket, edges rounded) and the cut plane:
# solids in the isometric view `iso` draws.

def prism(profile, h, P, kind_top="base", kind_side="neutral", kind_cap="neutral"):
    """A solid: `profile` (x, z points, counter-clockwise as seen from +y)
    drawn out along y over [-h, h]: its strips that face +x or +z, then its
    cap at y = h."""
    out = []
    n = len(profile)
    for i in range(n):
        (x1, z1), (x2, z2) = profile[i], profile[(i + 1) % n]
        nx, nz = z2 - z1, -(x2 - x1)  # outward, for counter-clockwise
        if nx <= 1e-9 and nz <= 1e-9:
            continue
        kind = kind_top if nz > abs(nx) else kind_side
        out += polygon([P(x1, -h, z1), P(x2, -h, z2), P(x2, h, z2), P(x1, h, z1)], kind)
    out += polygon([P(x, h, z) for x, z in profile], kind_cap)
    return out


def ccw(profile):
    """`profile` turned counter-clockwise as seen from +y (x right, z up)."""
    a = sum(x1 * z2 - x2 * z1 for (x1, z1), (x2, z2) in zip(profile, profile[1:] + profile[:1]))
    return profile if a > 0 else profile[::-1]


PD = lambda x, y, z: iso(x, y, z, o=(12, 11.2), u=4.0)
SLAB = [(-1.5, -0.35), (1.5, -0.35), (1.5, 0.35), (-1.5, 0.35)]


def tool_pad():
    """Pad (E): a sketch's face drawn up out of the solid's top."""
    out = prism(ccw(SLAB), 1.5, PD)
    out += prism(ccw([(-0.7, 0.35), (0.7, 0.35), (0.7, 1.55), (-0.7, 1.55)]), 0.7, PD, "subject", "subject", "subject")
    return out


def recess(P, r, z0, z1, kind="mark"):
    """A square recess r a side's half in a top at z1, its floor at z0:
    its floor, then the two walls seen (at -x and -y)."""
    out = polygon([P(-r, -r, z0), P(r, -r, z0), P(r, r, z0), P(-r, r, z0)], kind)
    out += polygon([P(-r, -r, z0), P(-r, r, z0), P(-r, r, z1), P(-r, -r, z1)], "neutral")
    out += polygon([P(-r, -r, z0), P(r, -r, z0), P(r, -r, z1), P(-r, -r, z1)], "neutral")
    return out


def tool_pocket(through):
    """Pocket (D): a sketch's face cut down into the solid; Shift+D through
    it (the ground showing at its foot)."""
    out = prism(ccw(SLAB), 1.5, PD)
    out += recess(PD, 0.75, -0.35 if through else -0.05, 0.35, "paper" if through else "mark")
    return out


def tool_hole():
    """Hole (H): a round hole in the solid's top, countersunk: its wide
    rim, the sloping wall, and the bore."""
    def ring(r, z):
        return [PD(r * math.cos(t), r * math.sin(t), z) for t in [math.tau * k / 40 for k in range(40)]]

    out = prism(ccw(SLAB), 1.5, PD)
    out += polygon(ring(0.95, 0.35), "neutral")
    out += polygon(ring(0.5, 0.05), "mark")
    out += hot(*PD(0, 0, 0.05), 1.6)
    return out


def tool_round_edges(chamfer):
    """Edges rounded (Shift+E) or chamfered (Shift+C): a block, its top
    right edge rounded or cut, that face in the focus slot."""
    P = lambda x, y, z: iso(x, y, z, o=(11, 12.4), u=4.2)
    x0, x1, z0, z1, r = -1.3, 1.3, -0.8, 0.8, 0.9
    if chamfer:
        prof = [(x0, z0), (x1, z0), (x1, z1 - r), (x1 - r, z1), (x0, z1)]
    else:
        prof = [(x0, z0), (x1, z0)] + [(x1 - r + r * math.cos(t), z1 - r + r * math.sin(t)) for t in [math.pi / 2 * k / 6 for k in range(7)]] + [(x0, z1)]
    out = []
    n = len(prof)
    h = 1.3
    for i in range(n):
        (a1, c1), (a2, c2) = prof[i], prof[(i + 1) % n]
        nx, nz = c2 - c1, -(a2 - a1)
        if nx <= 1e-9 and nz <= 1e-9:
            continue
        rounded_part = a1 > x1 - r + 1e-6 and c1 > z1 - r - 1e-6 and a2 > x1 - r - 1e-6 and c2 > z1 - r - 1e-6 and not (abs(nx) < 1e-9 or abs(nz) < 1e-9)
        kind = "focus" if rounded_part else ("base" if nz > abs(nx) else "neutral")
        out.append(("fill", [P(a1, -h, c1), P(a2, -h, c2), P(a2, h, c2), P(a1, h, c1)], kind))
    # One outline round the rounded face (not each strip), then the rest's.
    out += [("ink", [P(a, -h, c) for a, c in prof]), ("ink", [P(a, h, c) for a, c in prof])]
    for a, c in prof:
        if abs(a - x0) < 1e-6 and abs(c - z0) < 1e-6:
            continue
        if (abs(a - x1) < 1e-6 and abs(c - (z1 - r)) < 1e-6) or (abs(a - (x1 - r)) < 1e-6 and abs(c - z1) < 1e-6) or (abs(a - x0) < 1e-6) or (abs(a - x1) < 1e-6 and abs(c - z0) < 1e-6):
            out += line(*P(a, -h, c), *P(a, h, c))
    out += polygon([P(a, h, c) for a, c in prof], "neutral")
    return out


def cut_plane():
    """Cut plane (4): a solid with the plane through it, the section where
    they meet."""
    P = lambda x, y, z: iso(x, y, z, o=(12, 11.5), u=4.3)
    out = prism(ccw([(-1.6, -0.6), (0.0, -0.6), (0.0, 0.6), (-1.6, 0.6)]), 1.2, P)
    out += polygon([P(0, -1.2, -0.6), P(0, 1.2, -0.6), P(0, 1.2, 0.6), P(0, -1.2, 0.6)], "mark")
    out += construction(closed([P(0, -2.1, -1.5), P(0, 2.1, -1.5), P(0, 2.1, 1.6), P(0, -2.1, 1.6)]))
    return out


def reference_plane():
    """Reference plane (key 6 in a 3D view): a plane stood on a solid's
    face where it was clicked (the hot point, its origin), its x and y
    axes drawn from there."""
    P = lambda x, y, z: iso(x, y, z, o=(12, 15.6), u=3.6)
    out = []
    # The solid: a slab, its right and front sides, then its top.
    out += polygon([P(1.6, -1.6, 0), P(1.6, 1.6, 0), P(1.6, 1.6, -0.7), P(1.6, -1.6, -0.7)], "neutral")
    out += polygon([P(-1.6, 1.6, 0), P(1.6, 1.6, 0), P(1.6, 1.6, -0.7), P(-1.6, 1.6, -0.7)], "neutral")
    out += polygon([P(-1.6, -1.6, 0), P(1.6, -1.6, 0), P(1.6, 1.6, 0), P(-1.6, 1.6, 0)], "base")
    # The plane made: upright on the top, across it.
    out += polygon([P(-1.3, 0, 0), P(1.3, 0, 0), P(1.3, 0, 2.7), P(-1.3, 0, 2.7)], "subject")
    # Its axes from the origin: x along the face, y up the plane.
    o = P(0, 0, 0.0)
    ax = P(1.05, 0, 0)
    ay = P(0, 0, 2.0)
    out += note(arrow(o[0], o[1], ax[0], ax[1], 1.8))
    out += note(arrow(o[0], o[1], ay[0], ay[1], 1.8))
    out += hot(o[0], o[1], 1.7)
    return out


def space_project():
    """A project's home: a folder."""
    back = [(2, 4.5), (9, 4.5), (11, 7), (22, 7), (22, 19.5), (2, 19.5)]
    front = [(2, 10), (22, 10), (22, 19.5), (2, 19.5)]
    return polygon(back, "neutral") + polygon(front, "base")



# --- A flow's workspace (Mnemopyx, 2026-12-17: its ribbon in Graven's
# own icons, as every other workspace's) ------------------------------------


def text_page(x, y, w, h, kind="paper", lines=4):
    """A page of running text: its lines, the last one short."""
    out = rect(x, y, w, h, kind, 1.2)
    step = (h - 6) / max(lines - 1, 1)
    for k in range(lines):
        ly = y + 3 + k * step
        x1 = x + w - 3 if k < lines - 1 else x + w * 0.55
        out += width(line(x + 3, ly, x1, ly), 1.0)
    return out


def space_flow():
    """A flow (its galley): a column of running text."""
    return text_page(4, 2, 16, 20, "paper", 5)


def new_flow():
    """New flow: a page of text, added."""
    return text_page(2.5, 2, 13, 17, "paper", 4) + adds()


def flow_export():
    """Export the flow as a file (RTF): its page, carried out."""
    return text_page(2.5, 2, 12.5, 18, "paper", 4) + width(arrow(11, 15, 21.5, 15, 3.2), 1.6)


def flow_make_independent():
    """Make the flow independent of its track: its text lifted off the
    track (dashed, below), an object of its own."""
    track = [(2.5, 16), (21.5, 16), (21.5, 21.5), (2.5, 21.5)]
    return dashes(track + [track[0]]) + text_page(6, 2, 12, 11, "subject", 3) + width(arrow(12, 19.5, 12, 14.5, 2.4), 1.2)



# --- The app's own keys (Mnemopyx, 2026-12-29: the title bar's app track
# and the view keys on every ribbon, as the menu bar goes).


def blank_page(x, y, w, h, kind="paper"):
    """A page with its top right corner folded."""
    f = 4.0
    body = [(x, y), (x + w - f, y), (x + w, y + f), (x + w, y + h), (x, y + h)]
    return polygon(body, kind) + polyline([(x + w - f, y), (x + w - f, y + f), (x + w, y + f)])


def app_new():
    """New project: a blank page, added."""
    return blank_page(3, 2, 13, 17) + adds()


def app_open():
    """Open project: its folder, the front leaf swung open."""
    back = [(2, 4.5), (9, 4.5), (11, 7), (20, 7), (20, 19.5), (2, 19.5)]
    front = [(5, 10), (22.5, 10), (19.5, 19.5), (2, 19.5)]
    return polygon(back, "neutral") + polygon(front, "base")


def app_save():
    """Save: the project's page, an arrow down into the tray it is kept in."""
    tray = [(2.5, 13), (2.5, 19.5), (21.5, 19.5), (21.5, 13)]
    return blank_page(6.5, 2, 11, 12) + [("fill", [(2.5, 15), (21.5, 15), (21.5, 19.5), (2.5, 19.5)], "base")] + polyline(tray) + width(arrow(12, 5, 12, 16.5, 3.0), 1.6)


def app_import():
    """Import: a file's arrow coming in to the project's page."""
    return blank_page(9, 2, 12.5, 17) + width(arrow(1.5, 10.5, 13.5, 10.5, 3.2), 1.6)


def app_export():
    """Export: the project's page, an arrow carrying it out."""
    return blank_page(2.5, 2, 12.5, 17) + width(arrow(10, 10.5, 22, 10.5, 3.2), 1.6)


def app_undo():
    """Undo: back over what was done."""
    return width(turn_arrow(12, 13, 7.5, -math.pi * 0.1, -math.pi * 1.0, 3.2), 1.6)


def app_redo():
    """Redo: on again."""
    return width(turn_arrow(12, 13, 7.5, -math.pi * 0.9, 0.0, 3.2), 1.6)


def app_help():
    """Help: the Guide, a book open on a question."""
    left = [(12, 5), (3, 3), (3, 18), (12, 20)]
    right = [(12, 5), (21, 3), (21, 18), (12, 20)]
    q = arc(12, 9.2, 2.6, math.pi * 1.05, math.pi * 2.35, 10) + [(12, 13.2)]
    return polygon(left, "paper") + polygon(right, "paper") + width([("ink", q)], 1.35) + dot(12, 16.4, 1.0)


def edit_cut():
    """Cut: scissors, open."""
    return (line(6.2, 2, 15.2, 13.6) + line(17.8, 2, 8.8, 13.6)
            + circle(7, 16, 2.9, "base") + circle(17, 16, 2.9, "base"))


def edit_copy():
    """Copy: a page and the one it is of."""
    return rect(8.5, 2, 12, 12.5, "neutral", 1.4) + rect(3.5, 6.5, 12, 12.5, "paper", 1.4) + line(6.5, 11, 12.5, 11) + line(6.5, 14.5, 12.5, 14.5)


def edit_paste():
    """Paste: a page off the clipboard."""
    return (rect(3, 3.5, 14.5, 15.5, "neutral", 1.4) + rect(7, 1.8, 6.5, 3.6, "base", 1.0)
            + rect(10, 8.5, 11.5, 11, "paper", 1.0) + line(12.8, 12.2, 18.7, 12.2) + line(12.8, 15.8, 18.7, 15.8))


def edit_duplicate():
    """Duplicate: a shape there already, and its copy put beside it."""
    return existing(rect(2.5, 2, 11, 9.5, "neutral", 0.8)) + rect(10, 9, 11.5, 9.5, "focus", 0.8)


def edit_group():
    """Group: two shapes held in one frame."""
    return corners(2, 1.5, 22, 19, 4) + rect(5.5, 5, 7.5, 6, "subject", 0.6) + circle(15.2, 12.6, 3.4, "focus")


def edit_explode():
    """Explode: a shape's parts, come away from it."""
    out = []
    for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        x, y = 12 + sx * 3.4, 10.5 + sy * 3.2
        out += width(polyline([(x + sx * 5.2, y + sy * 0.4), (x + sx * 5.2, y + sy * 5.0), (x + sx * 0.4, y + sy * 5.0)]), 1.5)
        out += line(12 + sx * 1.6, 10.5 + sy * 1.5, 12 + sx * 5.0, 10.5 + sy * 4.7)
    return out


def view_zoom_selection():
    """Zoom to selection: the chosen thing filling the view's frame."""
    return [("fill", [(3, 2), (21, 2), (21, 17), (3, 17)], "base")] + corners(3, 2, 21, 17, 4) + rect(5.5, 4.5, 13, 10, "focus", 0.8)


def view_depth():
    """2D / 3D: a flat square and the block it stands up into."""
    o, u = (14, 12.5), 5.0
    top = [iso(x, y, z, o, u) for (x, y, z) in [(0, 0, 1), (1, 0, 1), (1, 1, 1), (0, 1, 1)]]
    left = [iso(x, y, z, o, u) for (x, y, z) in [(0, 1, 1), (1, 1, 1), (1, 1, 0), (0, 1, 0)]]
    right = [iso(x, y, z, o, u) for (x, y, z) in [(1, 0, 1), (1, 1, 1), (1, 1, 0), (1, 0, 0)]]
    flat = rect(1.5, 3, 7, 7, "subject", 0.6)
    return flat + polygon(top, "subject") + polygon(left, "neutral") + polygon(right, "base")


def view_split():
    """Split view: the view in two, side by side, the new one lit."""
    return rect(2, 3, 9, 15, "base", 1.0) + rect(13, 3, 9, 15, "focus", 1.0)


# --- The text track (Mnemopyx, 2026-12-29: the Text menu's commands on
# keys of the ribbon): letter case and the Fonts window.


def cap_a(x, top=2.0, foot=14.0, w=7.0):
    """A capital A, its feet at x and x + w."""
    m = x + w / 2
    cross = top + (foot - top) * 0.62
    k = (cross - top) / (foot - top) * (w / 2)
    return polyline([(x, foot), (m, top), (x + w, foot)]) + line(m - k, cross, m + k, cross)


def small_a(x, foot=14.0):
    """A lowercase a: its bowl and stem, x its left."""
    r = 2.9
    return polyline(closed(arc(x + r, foot - r, r, 0, 2 * math.pi, 20)[:-1])) + line(x + 2 * r, foot - 2 * r - 1.2, x + 2 * r, foot)


def case_upper():
    return cap_a(2.5) + cap_a(13.5)


def case_lower():
    return small_a(4) + small_a(13.5)


def case_title():
    return cap_a(3) + small_a(13.5)


def text_fonts():
    """Fonts: cards of faces, the front one's A."""
    return rect(7, 1.5, 14, 15, "paper", 1.2) + rect(3, 4, 14, 15, "paper", 1.2) + width(cap_a(6.5, 7, 16.5, 7), 1.8)


ICONS = {
    # Containers made on the canvas.
    # Dragged out: the panel between its two corners.
    "add-panel": rect(2.5, 2.5, 19, 15, "base") + drag_corners(2.5, 2.5, 21.5, 17.5),
    "add-rows": container(2.5, 2, 19, 16) + rect(4.5, 4, 15, 3.4, "subject", 0.6) + rect(4.5, 8.3, 15, 3.4, "subject", 0.6) + rect(4.5, 12.6, 15, 3.4, "subject", 0.6) + drag_corners(4.5, 4, 19.5, 16),
    "add-columns": container(2.5, 2, 19, 16) + rect(4.5, 4, 3.4, 12, "subject", 0.6) + rect(10.3, 4, 3.4, 12, "subject", 0.6) + rect(16.1, 4, 3.4, 12, "subject", 0.6) + drag_corners(4.5, 4, 19.5, 16),
    "add-track": rect(2.5, 7.5, 19, 4.5, "subject", 0.8) + hot(2.5, 9.75) + hot(21.5, 9.75),
    # A single column: the same track stood up, drawn from its foot.
    "add-column-track": rect(9.75, 2.5, 4.5, 19, "subject", 0.8) + hot(12, 21.5) + hot(12, 2.5),
    "fit-to-tiles": container(2.5, 3, 19, 5.5) + rect(2.5, 3, 9, 5.5, "subject", 0.6) + container(2.5, 10.5, 19, 5.5) + rect(2.5, 10.5, 13, 5.5, "subject", 0.6) + arrow(21, 5.75, 13, 5.75) + arrow(21, 13.25, 17, 13.25),
    # Guides.
    "construction-line": dashes([(1.5, 16.5), (22.5, 3.5)], 2.4, 1.8) + hot(7, 13.1) + hot(17, 6.9),
    # The view's layers.
    "layers": polygon([(12, 9), (21, 13.5), (12, 18), (3, 13.5)], "neutral") + polygon([(12, 5.5), (21, 10), (12, 14.5), (3, 10)], "neutral") + polygon([(12, 2), (21, 6.5), (12, 11), (3, 6.5)], "base"),
    # The view: what is chosen, framed.
    # Snap to grid: the grid (thin, dashed), a line's end held on one of
    # its crossings.
    "snap-grid": sum((construction([(x, 2.5), (x, 17.5)]) for x in (6, 12, 18)), []) + sum((construction([(2.5, y), (21.5, y)]) for y in (4, 10, 16)), []) + line(3.5, 16.5, 12, 10) + dot(12, 10),
    # Rulers: two short rulers before the pointer, above it and to its
    # left (as the view draws them), their ticks toward it.
    "rulers": rect(7.5, 1.8, 14.5, 5, "neutral", 0.6) + note(sum((line(x, 6.8, x, 6.8 - (2.4 if k % 2 == 0 else 1.3)) for k, x in enumerate((9.5, 11.5, 13.5, 15.5, 17.5, 19.5))), []))
    + rect(1.8, 8.5, 5, 9.5, "neutral", 0.6) + note(sum((line(6.8, y, 6.8 - (2.4 if k % 2 == 0 else 1.3), y) for k, y in enumerate((10.5, 12.5, 14.5, 16.5))), []))
    + pointer(13.5, 11.5),
    "zoom-to-context": [("fill", [(3, 2), (21, 2), (21, 17), (3, 17)], "base")] + corners(3, 2, 21, 17, 4) + rect(8, 6.5, 8, 6, "focus", 0.8),
    # Choosing: a container's boundary (haloed), an area.
    "select-boundaries": [("fill", rounded(1.2, 1.2, 17.6, 15.6, 2.4), "focus")] + rect(3, 3, 14, 12, "base") + rect(5, 7.2, 10, 3.6, "subject", 0.6) + hot(17, 11.5) + pointer(17, 11.5),
    "select-area": container(3, 2.5, 15, 12, "focus") + hot(3, 2.5) + hot(18, 14.5) + pointer(18, 14.5),
    # Sketching inside a sketch: one made; a shape drawn; constrained.
    # One click: where its origin goes (its axes dashed), a drawing in it.
    "new-sketch": container(2.5, 2.5, 19, 15, "paper") + construction([(7, 2.5), (7, 17.5)]) + construction([(2.5, 13), (21.5, 13)]) + curve([(9.5, 10.5), (12, 5.5), (15.5, 9), (19, 5)]) + hot(7, 13),
    # Dragged out on a panel: line art between two corners.
    "add-shape": construction(closed([(2.5, 2.5), (21.5, 2.5), (21.5, 17.5), (2.5, 17.5)])) + circle(9, 8.5, 5.2, "result") + rect(10.5, 9, 9, 7.5, "result", 0.4) + drag_corners(2.5, 2.5, 21.5, 17.5),
    # Text: a style (a line of text set in it, on its track).
    "text-style": rect(2.5, 9.5, 19, 6.5, "subject", 0.8) + polyline([(5, 3), (13, 3)]) + line(9, 3, 9, 13.5) + polyline([(14.5, 13.5), (17, 6.5), (19.5, 13.5)]) + line(15.4, 11, 18.6, 11),
    # Text marks (the flow editor's ribbon): the letter each is known by,
    # in plain ink; bold drawn heavier.
    "text-bold": width(polyline([(7.5, 14), (7.5, 2), (11.5, 2)] + arc(11.5, 5, 3, -math.pi / 2, math.pi / 2) + [(7.5, 8), (12, 8)] + arc(12, 11, 3, -math.pi / 2, math.pi / 2) + [(7.5, 14)]), 2.4),
    "text-italic": line(15, 2, 10, 14) + line(12, 2, 18, 2) + line(7, 14, 13, 14),
    "text-underline": polyline([(8, 2), (8, 7)] + arc(12, 7, 4, math.pi, 0) + [(16, 2)]) + line(5.5, 14, 18.5, 14),
    "text-strike": polyline(arc(12, 4.5, 2.6, -0.35, -1.5 * math.pi, 12) + arc(12, 9.7, 2.6, -math.pi / 2, math.pi - 0.35, 12)) + line(5, 7.1, 19, 7.1),
    "text-superscript": line(4, 7, 10.5, 13.5) + line(10.5, 7, 4, 13.5) + polyline([(13.5, 3.3), (14.8, 2), (17.2, 2), (18.5, 3.2), (18.5, 4.3), (13.5, 8.5), (18.8, 8.5)]),
    "text-subscript": line(4, 2, 10.5, 8.5) + line(10.5, 2, 4, 8.5) + polyline([(13.5, 8.3), (14.8, 7), (17.2, 7), (18.5, 8.2), (18.5, 9.3), (13.5, 13.5), (18.8, 13.5)]),
    # Paragraph kinds (the flow editor's ribbon): an H and its level; body
    # text a pilcrow.
    "heading-1": line(3, 2, 3, 14) + line(10, 2, 10, 14) + line(3, 8, 10, 8) + polyline([(13.5, 4.5), (16.5, 2), (16.5, 14)]) + line(13.5, 14, 19.5, 14),
    "heading-2": line(3, 2, 3, 14) + line(10, 2, 10, 14) + line(3, 8, 10, 8) + polyline([(13.5, 4), (15, 2), (18, 2), (19.5, 3.5), (19.5, 5.5), (13.5, 14), (19.8, 14)]),
    "heading-3": line(3, 2, 3, 14) + line(10, 2, 10, 14) + line(3, 8, 10, 8) + polyline([(13.5, 2), (19.5, 2), (16.2, 6.8)] + arc(16.2, 10.3, 3.5, -math.pi / 2, 0.8 * math.pi)),
    # Tables in flows: a grid; a row or column added (+) or removed (-),
    # the one meant drawn heavier.
    "table-insert": polyline(closed(rounded(3, 2, 18, 12, 0.8))) + line(3, 6, 21, 6) + line(3, 10, 21, 10) + line(9, 2, 9, 14) + line(15, 2, 15, 14),
    "table-add-row": polyline(closed(rounded(3, 2, 18, 7, 0.8))) + line(3, 5.5, 21, 5.5) + line(9, 2, 9, 9) + line(15, 2, 15, 9) + width(line(12, 10.5, 12, 14.5) + line(10, 12.5, 14, 12.5), 1.8),
    "table-add-column": polyline(closed(rounded(2, 2, 10, 12, 0.8))) + line(2, 6, 12, 6) + line(2, 10, 12, 10) + line(7, 2, 7, 14) + width(line(17, 6, 17, 10) + line(15, 8, 19, 8), 1.8),
    "table-remove-row": polyline(closed(rounded(3, 2, 18, 7, 0.8))) + line(3, 5.5, 21, 5.5) + line(9, 2, 9, 9) + line(15, 2, 15, 9) + width(line(10, 12.5, 14, 12.5), 1.8),
    "table-remove-column": polyline(closed(rounded(2, 2, 10, 12, 0.8))) + line(2, 6, 12, 6) + line(2, 10, 12, 10) + line(7, 2, 7, 14) + width(line(15, 8, 19, 8), 1.8),
    # Sheets' cells: a block of cells merged (its inner rules gone, arrows
    # meeting), each row merged on its own, split apart again; emptied;
    # rows and columns frozen (the part that stays put filled, a heavier
    # rule where scrolling starts).
    "sheet-merge": rect(3, 3, 18, 11, "paper", 0.8) + construction([(12, 3), (12, 14)]) + arrow(4.5, 8.5, 10.5, 8.5, 2.4) + arrow(19.5, 8.5, 13.5, 8.5, 2.4),
    "sheet-merge-across": rect(3, 2, 18, 14, "paper", 0.8) + line(3, 9, 21, 9) + construction([(12, 2), (12, 16)]) + arrow(5, 5.5, 10.5, 5.5, 2.0) + arrow(19, 5.5, 13.5, 5.5, 2.0) + arrow(5, 12.5, 10.5, 12.5, 2.0) + arrow(19, 12.5, 13.5, 12.5, 2.0),
    "sheet-unmerge": rect(3, 3, 18, 11, "paper", 0.8) + line(12, 3, 12, 14) + arrow(10, 8.5, 4.5, 8.5, 2.4) + arrow(14, 8.5, 19.5, 8.5, 2.4),
    "sheet-clear": rect(2.5, 2, 13, 9, "paper", 0.8) + line(9, 2, 9, 11) + line(2.5, 6.5, 15.5, 6.5) + polygon([(12, 14), (17, 9), (21.5, 13.5), (18.5, 16.5), (14.5, 16.5)], "focus") + line(14.5, 11.5, 19, 16),
    "sheet-freeze": [("fill", [(3, 2), (21, 2), (21, 6), (8, 6), (8, 16), (3, 16)], "base")] + polyline(closed([(3, 2), (21, 2), (21, 16), (3, 16)])) + line(14.5, 6, 14.5, 16) + line(8, 11, 21, 11) + width(polyline([(21, 6), (8, 6), (8, 16)]), 2.0),
    "sheet-freeze-row": [("fill", [(3, 2), (21, 2), (21, 6), (3, 6)], "base")] + polyline(closed([(3, 2), (21, 2), (21, 16), (3, 16)])) + line(9, 2, 9, 16) + line(15, 2, 15, 16) + line(3, 11, 21, 11) + width(line(3, 6, 21, 6), 2.0),
    "sheet-freeze-column": [("fill", [(3, 2), (8, 2), (8, 16), (3, 16)], "base")] + polyline(closed([(3, 2), (21, 2), (21, 16), (3, 16)])) + line(14.5, 2, 14.5, 16) + line(3, 7, 21, 7) + line(3, 11.5, 21, 11.5) + width(line(8, 2, 8, 16), 2.0),
    # Keys a sheet names: by their place in the grid (row and column
    # marks over a key), by their first legend (a letter on it).
    "sheet-name-by-position": rect(7, 5, 12, 11, "subject", 1.6) + note(line(3, 7, 5, 7) + line(3, 10.5, 5, 10.5) + line(3, 14, 5, 14) + line(9.5, 2, 9.5, 3.5) + line(13, 2, 13, 3.5) + line(16.5, 2, 16.5, 3.5)) + dot(13, 10.5, 1.4),
    "sheet-name-by-legend": rect(5, 3, 14, 13, "subject", 1.6) + polyline([(8.5, 13), (12, 5.5), (15.5, 13)]) + line(9.8, 10.3, 14.2, 10.3),
    # A sheet opened beside the canvas: two views side by side, cells in
    # the right one.
    "sheet-open-beside": rect(2, 2.5, 9, 13, "paper", 0.8) + rect(13, 2.5, 9, 13, "paper", 0.8) + line(13, 6.5, 22, 6.5) + line(13, 10.5, 22, 10.5) + line(17.5, 2.5, 17.5, 15.5) + curve([(4, 12), (6, 7), (9, 9)]),
    "paragraph-body": polyline([(17.5, 2), (10.5, 2)] + arc(10.5, 5.5, 3.5, -math.pi / 2, -1.5 * math.pi) + [(13, 9)]) + line(13, 2, 13, 14) + line(16.5, 2, 16.5, 14),
    # Drawing tools (the click-point rule): the points clicked hot, the
    # construction thin and dashed, the result inked over a subtle cool fill.
    "tool-slot": tool_slot(),
    "tool-arc-slot": tool_arc_slot(),
    "tool-fillet": tool_fillet(),
    "tool-chamfer": tool_chamfer(),
    "tool-trim": tool_trim(),
    "tool-split": tool_split(),
    "tool-text": tool_text(),
    "tool-extend": tool_extend(),
    "tool-mirror": tool_mirror(),
    "tool-radial": tool_radial(),
    "tool-offset": tool_offset(),
    "tool-guide": tool_guide(),
    "draw-offset": draw_offset(),
    "tool-arc-slot-flat": tool_arc_slot_flat(),
    "tool-ellipse-centre": tool_ellipse_centre(),
    "tool-ellipse-axis": tool_ellipse_axis(),
    "tool-ellipse-arc": tool_ellipse_arc(),
    "tool-rect-corners": tool_rect_corners(),
    "tool-rect-centre": tool_rect_centre(),
    "roundrect-corners": roundrect_corners(),
    "roundrect-centre": roundrect_centre(),
    # The sketch editor's geometry tools, a variant each.
    "tool-point": tool_point(),
    "tool-segment": tool_segment(),
    "tool-ray": tool_ray(),
    "tool-line": tool_line(),
    "tool-polyline": tool_polyline(),
    "tool-bezier": tool_bezier(),
    "tool-arc-centre": tool_arc_centre(),
    "tool-arc-3pt": tool_arc_3pt(),
    "tool-circle-centre": tool_circle_centre(),
    "tool-circle-3pt": tool_circle_3pt(),
    "tool-arc-tangent": tool_arc_tangent(),
    "tool-circle-2pt": tool_circle_2pt(),
    "tool-circle-tangent": tool_circle_tangent(),
    "tool-polygon": tool_polygon(),
    "tool-rect-array": tool_rect_array(),
    "tool-polar-grid": tool_polar_grid(),
    "tool-polar-array": tool_polar_array(),
    # Extensions (the owner, 2026-12-07: the missing-block metaphor): a
    # 2 x 2 set of blocks, one missing (its place dashed), that block
    # coming in from above right, in the subject slot.
    "extensions": rect(3, 4.5, 6.5, 6.5, "base", 1.0) + rect(3, 13, 6.5, 6.5, "base", 1.0) + rect(11.5, 13, 6.5, 6.5, "base", 1.0)
        + dashes(closed([(11.5, 4.5), (18, 4.5), (18, 11), (11.5, 11)]), 1.5, 1.6)
        + rect(15, 0.75, 6.5, 6.5, "subject", 1.0),
    "tool-dial": tool_dial(),
    "tool-tessellate": tool_tessellate(),
    # The sketch ribbon's Ink group and its other commands.
    "ink-selection": ink_selection(),
    "stroke-tool": stroke_tool(),
    "fill-area": fill_area(),
    "add-caption": add_caption(),
    "connect": connect(),
    "divide-path": divide_path(),
    "ink-only": ink_only(),
    "new-drawing": new_drawing(),
    "sketch-update": update_sketch(),
    "sketch-discard": discard_edits(),
    "sketch-finish": check_mark(),
    # The canvas ribbon's tools that had no icon of Graven's own.
    "transform": transform_tool(),
    "insert-figure": insert_figure(),
    "add-prototype": add_prototype(),
    "duplicate-prototype": duplicate_prototype(),
    "delete-prototype": delete_prototype(),
    "constrain": line(4, 15, 18, 9) + dot(4, 15) + dot(18, 9) + dimension((4, 15), (18, 9), 4.2),
    # Spaces, drawn on a viewport's tab before its name.
    "space-settings": space_settings(),
    "space-canvas": space_canvas(),
    "space-sketch": space_sketch(),
    "space-sheet": space_sheet(),
    "space-manufacture": space_manufacture(),
    "space-project": space_project(),
    "space-flow": space_flow(),
    "new-flow": new_flow(),
    "flow-export": flow_export(),
    "flow-make-independent": flow_make_independent(),
    # The app's keys (title bar) and the view keys on every ribbon.
    "case-upper": case_upper(),
    "case-lower": case_lower(),
    "case-title": case_title(),
    "text-fonts": text_fonts(),
    "app-new": app_new(),
    "app-open": app_open(),
    "app-save": app_save(),
    "app-import": app_import(),
    "app-export": app_export(),
    "app-undo": app_undo(),
    "app-redo": app_redo(),
    "app-help": app_help(),
    "edit-cut": edit_cut(),
    "edit-copy": edit_copy(),
    "edit-paste": edit_paste(),
    "edit-duplicate": edit_duplicate(),
    "edit-group": edit_group(),
    "edit-explode": edit_explode(),
    "view-zoom-selection": view_zoom_selection(),
    "view-depth": view_depth(),
    "view-split": view_split(),
    # A 3D view's tools.
    "project-plane": project_plane(),
    "reference-plane": reference_plane(),
    "tool-pad": tool_pad(),
    "tool-pocket": tool_pocket(False),
    "tool-pocket-through": tool_pocket(True),
    "tool-hole": tool_hole(),
    "tool-fillet-edges": tool_round_edges(False),
    "tool-chamfer-edges": tool_round_edges(True),
    "cut-plane": cut_plane(),
    # Panes, each named by its official name ("pane-" + its id): drawn in
    # its heading and on its tab, so a pane is known at a glance wherever
    # it is docked.
    "pane-browser": rect(2.5, 2.5, 9, 4.5, "base", 0.8) + polyline([(5.5, 7), (5.5, 16.5), (9, 16.5)]) + line(5.5, 11.5, 9, 11.5) + rect(9, 9.25, 12.5, 4.5, "subject", 0.8) + rect(9, 14.25, 12.5, 4.5, "subject", 0.8),
    "pane-properties": rect(3, 2, 18, 17.5, "paper", 1.2) + line(5.5, 6, 10, 6) + rect(12, 4.25, 7, 3.5, "focus", 0.5) + line(5.5, 10.75, 10, 10.75) + rect(12, 9, 7, 3.5, "focus", 0.5) + line(5.5, 15.5, 10, 15.5) + rect(12, 13.75, 7, 3.5, "focus", 0.5),
    "pane-expression-bar": rect(1.5, 6, 21, 9, "paper", 1.2) + polyline([(4, 11), (5.5, 10.2), (7, 13), (9, 8.2), (14, 8.2)]) + line(10, 10, 13, 13) + line(13, 10, 10, 13) + line(16.5, 8, 16.5, 13.2),
    "pane-log": rect(4, 2, 16, 17.5, "paper", 1.2) + dot(7, 6.5, 1.1) + line(9.5, 6.5, 17.5, 6.5) + dot(7, 10.75, 1.1) + line(9.5, 10.75, 16, 10.75) + dot(7, 15, 1.1) + line(9.5, 15, 17.5, 15),
    # Sketch geometry, as Properties names a constraint's objects.
    "geo-point": dot(12, 11, 2.6),
    "geo-segment": line(5, 17, 19, 5) + dot(5, 17) + dot(19, 5),
    "geo-circle": closed_fill(arc(12, 11, 7.5, 0, 2 * math.pi, 40)[:-1]) + dot(12, 11, 1.3),
    "geo-arc": ring(12, 14, 8.5, math.pi, 2 * math.pi, 16) + dot(3.5, 14) + dot(20.5, 14) + dot(12, 14, 1.3),
    "geo-bezier": [("ink", bez_pts((3, 17), (6, 3), (18, 20), (21, 5)))] + dot(3, 17) + dot(21, 5),
    "geo-line": dashes([(1.5, 17.5), (22.5, 1.5)], 2.0, 1.5),
    "geo-ray": dashes([(4, 16), (20.5, 3.4)], 2.0, 1.5) + arrow(4, 16, 20.5, 3.4, 3.0)[1:] + dot(4, 16),
    "geo-edge": [("fill", [(4, 4), (20, 4), (20, 18), (4, 18)], "base")] + line(4, 4, 4, 18) + dashes([(4, 4), (20, 4), (20, 18), (4, 18)], 2, 1.5),
    # Constraint kinds.
    "con-coincident": line(3, 17, 12, 10) + line(12, 10, 21, 15) + dot(12, 10, 2.4),
    "con-horizontal": line(4, 12, 20, 12) + dot(4, 12) + dot(20, 12) + note(line(12, 4.5, 12, 8)),
    "con-vertical": line(12, 3.5, 12, 18.5) + dot(12, 3.5) + dot(12, 18.5) + note(line(4.5, 11, 8, 11)),
    "con-on-object": ring(12, 20, 13, math.pi * 1.15, math.pi * 1.85, 16) + dot(12, 7),
    # A dimension that only informs: the shackle swung open, unfilled.
    "con-unlocked": rect(6, 10, 12, 9, "paper", 1.0) + ring(6, 10, 4, math.pi * 1.08, 2 * math.pi, 12) + line(12, 13.5, 12, 15.5),
    "con-locked": rect(6, 10, 12, 9, "mark", 1.0) + ring(12, 10, 4, math.pi, 2 * math.pi, 12) + line(12, 13.5, 12, 15.5),
    "con-distance": dot(4, 16) + dot(20, 8) + dimension((4, 16), (20, 8), 3.5),
    "con-distance-x": dot(4, 16) + dot(20, 16) + note(line(4, 13.5, 4, 6) + line(20, 13.5, 20, 6) + arrow(12, 8, 4, 8, 2.2) + arrow(12, 8, 20, 8, 2.2)),
    "con-distance-y": dot(5, 4) + dot(5, 18) + note(line(7.5, 4, 18, 4) + line(7.5, 18, 18, 18) + arrow(16, 11, 16, 4, 2.2) + arrow(16, 11, 16, 18, 2.2)),
    "con-line-distance": line(3, 18, 21, 18) + dot(12, 5) + note(arrow(12, 11.5, 12, 7, 2.2) + arrow(12, 11.5, 12, 18, 2.2)),
    "con-radius": ring(12, 11, 8) + dot(12, 11, 1.3) + note(arrow(12, 11, 17.6, 5.4, 2.4)),
    "con-diameter": ring(12, 11, 8) + note(arrow(12, 11, 17.6, 5.4, 2.4) + arrow(12, 11, 6.4, 16.6, 2.4)),
    "con-angle": line(4, 18, 21, 18) + line(4, 18, 17, 5) + note(ring(4, 18, 10, -math.pi / 4, 0, 8)),
    "con-parallel": line(4, 14, 14, 4) + line(10, 20, 20, 10),
    "con-perpendicular": line(4, 18, 20, 18) + line(12, 18, 12, 4) + note(polyline([(12, 14), (16, 14), (16, 18)])),
    "con-tangent": ring(10, 12, 6.5) + line(3, 5.5, 21, 5.5) + dot(10, 5.5),
    "con-equal": line(3, 8, 13, 8) + line(11, 15, 21, 15) + note(line(8, 5.5, 8, 10.5) + line(16, 12.5, 16, 17.5)),
    "con-equal-distance": line(3, 12, 21, 12) + dot(3, 12) + dot(12, 12) + dot(21, 12) + note(line(6.5, 9, 8.5, 15) + line(15.5, 9, 17.5, 15)),
    "con-symmetric": construction([(12, 2), (12, 20)]) + dot(5, 11) + dot(19, 11) + note(arrow(9.5, 11, 6.5, 11, 2) + arrow(14.5, 11, 17.5, 11, 2)),
}

# --- Hinting -----------------------------------------------------------------
#
# The field scales freely, but at small sizes a line that falls between two
# pixel columns is drawn as two grey ones. For the sizes in HINT_SIZES
# (device pixels a button; the owner, 2026-11-28: 24, 32 and 48) each icon
# gets a cell of its own, hinted for that size: its horizontal and vertical
# lines moved onto the pixel grid. The GUI draws that cell when it draws the
# icon at exactly that size, and the free one otherwise.
#
# The rule (one primitive for every icon, nothing drawn per icon):
#   1. The drawing is put in the size's pixels.
#   2. Each ink's width is rounded to whole pixels (a width under one pixel
#      is kept: thin construction stays lighter than the ink).
#   3. Anchors, on each axis: every axis-aligned piece of ink (its centre to
#      a pixel's centre when its width is odd or under a pixel, to a pixel
#      boundary when even) and every axis-aligned edge of a fill (to a pixel
#      boundary; an ink on the same line wins). Order is kept, and lines at
#      least HINT_KEEP_APART pixels apart stay apart by at least their
#      distance rounded (at least a pixel): snapping never closes a gap.
#   4. Every point of the drawing is moved by the warp those anchors make:
#      linear between neighbouring anchors, beyond the outermost moved as
#      it is. So diagonals, arcs and dots follow the lines they meet.
# The hinted cell is made at HINT_OVERSAMPLE texels a pixel, so the GUI
# shrinks it by a whole factor, texels lying exactly in pixels.
HINT_SIZES = (24, 32, 48)
HINT_OVERSAMPLE = 2
HINT_KEEP_APART = 0.75


def hint(parts, px):
    """`parts` in pixels of a `px` button, their ink widths in pixels,
    hinted (the rule above)."""
    s = px / BUTTON * ART / 24.0
    off = px / BUTTON * MARGIN
    to_px = lambda p: [(off + x * s, off + y * s) for x, y in p]
    out = []
    for part in parts:
        if part[0] == "ink":
            w = (part[2] if len(part) > 2 else STROKE) * s
            out.append(("ink", to_px(part[1]), float(round(w)) if w >= 1 else w))
        else:
            out.append(("fill", to_px(part[1]), part[2]))

    def snap(c, w):
        if w is None:  # a fill's edge
            return round(c)
        return round(c) if (w >= 1 and round(w) % 2 == 0) else math.floor(c) + 0.5

    warps = []
    for axis in (0, 1):
        other = 1 - axis
        found = {}  # rounded position -> (position, target, from ink)
        for part in out:
            pts = part[1] + ([part[1][0]] if part[0] == "fill" else [])
            w = part[2] if part[0] == "ink" else None
            for a, b in zip(pts, pts[1:]):
                if abs(a[axis] - b[axis]) > 1e-6 or abs(a[other] - b[other]) < 1e-6:
                    continue
                c = a[axis]
                key = round(c, 3)
                # An ink wins over a fill's edge, a wider ink over a thinner.
                rank = -1 if w is None else w
                if key in found and found[key][2] >= rank:
                    continue
                found[key] = (c, snap(c, w), rank)
        anchors = sorted((c, t) for c, t, _ in found.values())
        for i in range(1, len(anchors)):
            (c0, t0), (c1, t1) = anchors[i - 1], anchors[i]
            floor_t = t0 + (max(1, round(c1 - c0)) if c1 - c0 >= HINT_KEEP_APART else 0)
            if t1 < floor_t:
                anchors[i] = (c1, floor_t)
        warps.append(anchors)

    def warp(v, anchors):
        if not anchors:
            return v
        if v <= anchors[0][0]:
            return v + anchors[0][1] - anchors[0][0]
        if v >= anchors[-1][0]:
            return v + anchors[-1][1] - anchors[-1][0]
        for (c0, t0), (c1, t1) in zip(anchors, anchors[1:]):
            if c0 <= v <= c1:
                return t0 + (v - c0) / (c1 - c0) * (t1 - t0) if c1 > c0 else t0
        return v

    moved = lambda p: [(warp(x, warps[0]), warp(y, warps[1])) for x, y in p]
    return [(p[0], moved(p[1]), p[2]) for p in out]


# --- SVG -------------------------------------------------------------------


def to_svg(parts):
    out = []
    # Paths only: DVUI's SVG reader knows no polygon or polyline.
    d = lambda p: "M" + " L".join(f"{x:.2f} {y:.2f}" for x, y in p)
    for part in parts:
        if part[0] == "fill":
            out.append(f'<path d="{d(part[1])} Z" fill="{SLOT[part[2]]}"/>')
        else:
            w = part[2] if len(part) > 2 else STROKE
            out.append(f'<path d="{d(part[1])}" fill="none" stroke="{INK}" stroke-width="{w:g}" stroke-linecap="round" stroke-linejoin="round"/>')
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">{"".join(out)}</svg>\n'


def write_svgs():
    os.makedirs(SVG_DIR, exist_ok=True)
    for name, parts in ICONS.items():
        with open(os.path.join(SVG_DIR, name + ".svg"), "w") as f:
            f.write(to_svg(parts))
    print(f"{len(ICONS)} SVGs into {os.path.normpath(SVG_DIR)}")


# --- The icon file -----------------------------------------------------------


def cell_image(parts, size=CELL, s=None, off=None):
    """An icon's cell: the ink's distance (pixels, positive inside) and its
    ground (RGB, the key where nothing is filled). Parts are painted in
    order, so a fill hides the ink beneath it: the distance there becomes
    at most minus the depth inside the fill (fields combined by min and
    max, exact where it matters, at the edges)."""
    import numpy as np

    if s is None:
        s = size / BUTTON * ART / 24.0  # pixels per drawing unit
        off = size / BUTTON * MARGIN
    CELL = size
    ys, xs = np.mgrid[0:CELL, 0:CELL]
    px = (xs + 0.5 - off) / s
    py = (ys + 0.5 - off) / s

    def seg_dist(pts):
        best = np.full((CELL, CELL), 1e9)
        for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
            dx, dy = x2 - x1, y2 - y1
            L2 = dx * dx + dy * dy
            if L2 < 1e-12:
                d = np.hypot(px - x1, py - y1)
            else:
                t = np.clip(((px - x1) * dx + (py - y1) * dy) / L2, 0, 1)
                d = np.hypot(px - (x1 + t * dx), py - (y1 + t * dy))
            best = np.minimum(best, d)
        return best

    dist = np.full((CELL, CELL), -1e9)
    rgb = np.empty((CELL, CELL, 3), dtype=np.uint8)
    rgb[:] = hexrgb(KEY)
    for part in parts:
        if part[0] == "ink":
            w = part[2] if len(part) > 2 else STROKE
            dist = np.maximum(dist, (w / 2 - seg_dist(part[1])) * s)
            continue
        poly = part[1]
        inside = np.zeros((CELL, CELL), dtype=bool)
        n = len(poly)
        for i in range(n):
            x1, y1 = poly[i]
            x2, y2 = poly[(i + 1) % n]
            cross = (y1 > py) != (y2 > py)
            with np.errstate(divide="ignore", invalid="ignore"):
                xi = x1 + (py - y1) * (x2 - x1) / (y2 - y1)
            inside ^= cross & (px < xi)
        rgb[inside] = hexrgb(SLOT[part[2]])
        depth = seg_dist(poly + [poly[0]]) * s
        dist = np.where(inside, np.minimum(dist, -depth), dist)
    return dist, rgb


def build():
    import numpy as np
    from PIL import Image

    names = list(ICONS)
    # The cells: each icon free (CELL), then hinted for each of HINT_SIZES
    # (the glyph's "px" says for which size; its cell HINT_OVERSAMPLE
    # texels a pixel). Packed in shelves, one size a shelf.
    jobs = [(name, CELL, None) for name in names]
    for px in HINT_SIZES:
        jobs += [(name, px * HINT_OVERSAMPLE, px) for name in names]
    cols = min(8, len(names))
    W = cols * (CELL + 2 * PAD)
    placed, x, y, shelf, last = [], 0, 0, 0, None
    for name, size, px in jobs:
        step = size + 2 * PAD
        if x + step > W or (last is not None and size != last):
            x, y, shelf = 0, y + shelf, 0
        placed.append((name, size, px, x + PAD, y + PAD))
        x += step
        shelf = max(shelf, step)
        last = size
    H = y + shelf
    rgba = np.zeros((H, W, 4), dtype=np.uint8)
    rgba[..., :3] = hexrgb(KEY)
    rgba[..., 3] = 255
    glyphs = []
    for i, (name, size, px, x0, y0) in enumerate(placed):
        if px is None:
            dist, rgb = cell_image(ICONS[name])
        else:
            dist, rgb = cell_image(hint(ICONS[name], px), size, HINT_OVERSAMPLE, 0.0)
        a = np.clip(np.round((0.5 - dist / RANGE) * 255), 0, 255).astype(np.uint8)
        cell = np.dstack([rgb, a])
        rgba[y0 - PAD:y0 + size + PAD, x0 - PAD:x0 + size + PAD] = np.pad(cell, ((PAD, PAD), (PAD, PAD), (0, 0)), mode="edge")
        g = {
            "index": i,
            "icon": name,
            "advance": 1.0,
            "planeBounds": {"left": 0.0, "top": 0.0, "right": 1.0, "bottom": 1.0},
            "atlasBounds": {"left": x0, "top": y0, "right": x0 + size, "bottom": y0 + size},
        }
        if px is not None:
            g["px"] = px
        glyphs.append(g)
    png = os.path.join(ICON_DIR, "graven.png")
    Image.fromarray(rgba, "RGBA").save(png, optimize=True)
    meta = {
        "atlas": {"type": "graven-ink", "distanceRange": RANGE, "size": CELL, "width": W, "height": H, "yOrigin": "top"},
        "graven": {
            "format": "graven-icons 1",
            "about": "RGB: the icon's ground, a raster; `transparent` lets what is behind show, `overrides` name colours a program may replace. A: the ink, 0.5 - d / distanceRange (d px to the ink's edge, positive inside): 255 no ink, 128 the edge. Straight alpha, not premultiplied.",
            "button": "each cell is a whole button; its ground may fill it",
            "hinted": "a glyph with `px` is its icon hinted for a button exactly px device pixels square (its lines on that size's pixel grid); its cell is atlasBounds' size, a whole multiple of px. Draw it at that size only; at any other, the glyph without `px`.",
            "grid": 24,
            "art": {"grid": BUTTON, "left": MARGIN, "top": MARGIN, "size": ART},
            "ink": INK,
            "transparent": KEY,
            "overrides": [{"key": SLOT[k], "name": k} for k in SLOT],
            "schemes": {"dark": {"ink": DARK_INK, "slots": DARK}},
        },
        "glyphs": glyphs,
    }
    with open(os.path.join(ICON_DIR, "graven.json"), "w") as f:
        json.dump(meta, f, indent=1)
    print(f"{len(names)} icons (hinted at {', '.join(map(str, HINT_SIZES))} px) into {os.path.normpath(png)} ({W} x {H}) and graven.json")


# --- Reading it back ---------------------------------------------------------


def hexrgb(h):
    h = h.lstrip("#")
    return [int(h[i:i + 2], 16) for i in (0, 2, 4)]


def resolve(cell, meta, recolour):
    """A cell's ground as premultiplied RGBA floats (0..1): the key made
    transparent, override keys given their slot's colour (`recolour` maps
    names to colours; a slot not in it keeps its key)."""
    import numpy as np

    g = meta["graven"]
    rgb = cell[..., :3].astype(int)
    out = np.empty(cell.shape[:2] + (4,), dtype=float)
    out[..., :3] = rgb / 255
    out[..., 3] = 1
    def is_(c):
        c = hexrgb(c)
        return (rgb[..., 0] == c[0]) & (rgb[..., 1] == c[1]) & (rgb[..., 2] == c[2])
    for o in g.get("overrides", []):
        if o["name"] in recolour:
            out[is_(o["key"]), :3] = np.array(hexrgb(recolour[o["name"]])) / 255
    out[is_(g["transparent"])] = 0
    return out


def render(atlas, meta, glyph, px, ground, ink=None, recolour={}, shrink="average"):
    # Shrinking by less than half reads the field directly (averaging over
    # 1.2 texels a pixel beats against the texel grid: uneven dashes); by
    # half or more, texels drawn sharply and averaged.
    """Icon `glyph` drawn `px` pixels square over `ground` (RGB 0..255)."""
    import numpy as np
    from PIL import Image

    b = glyph["atlasBounds"]
    size = b["right"] - b["left"]
    rng = meta["atlas"]["distanceRange"]
    ink = np.array(hexrgb(ink or meta["graven"]["ink"])) / 255
    ground = np.asarray(ground, dtype=float) / 255  # a colour, or px x px x 3
    k = size / px  # texels per pixel
    if shrink == "average" and k >= 2:
        # Shrinking: each texel drawn sharply (the ink over one texel), then
        # averaged down: thin ink keeps its weight.
        cell = atlas[b["top"]:b["bottom"], b["left"]:b["right"]]
        col = resolve(cell, meta, recolour)
        cov = np.clip((0.5 - cell[..., 3] / 255) * rng + 0.5, 0, 1)[..., None]
        out = ground * (1 - col[..., 3:]) + col[..., :3]
        out = out * (1 - cov) + ink * cov
        chans = [np.asarray(Image.fromarray(out[..., c].astype(np.float32), "F").resize((px, px), Image.BOX)) for c in range(3)]
        out = np.stack(chans, -1)
    else:
        # Enlarging: the ground bilinear from resolved texels; the ink's
        # field bilinear, its edge one screen pixel wide.
        pad = 1
        x0, y0 = b["left"] - pad, b["top"] - pad
        cell = atlas[y0:b["bottom"] + pad, x0:b["right"] + pad]
        col = resolve(cell, meta, recolour)
        a = cell[..., 3] / 255
        ys, xs = np.mgrid[0:px, 0:px]
        u = (xs + 0.5) * k - 0.5 + pad
        v = (ys + 0.5) * k - 0.5 + pad
        iu, iv = np.floor(u).astype(int), np.floor(v).astype(int)
        fu, fv = (u - iu)[..., None], (v - iv)[..., None]
        def bil(f):
            f = f if f.ndim == 3 else f[..., None]
            at = lambda yy, xx: f[np.clip(yy, 0, f.shape[0] - 1), np.clip(xx, 0, f.shape[1] - 1)]
            return at(iv, iu) * (1 - fu) * (1 - fv) + at(iv, iu + 1) * fu * (1 - fv) + at(iv + 1, iu) * (1 - fu) * fv + at(iv + 1, iu + 1) * fu * fv
        c = bil(col)
        cov = np.clip((0.5 - bil(a)) * rng / k + 0.5, 0, 1)
        out = ground * (1 - c[..., 3:]) + c[..., :3]
        out = out * (1 - cov) + ink * cov
    return (out * 255).clip(0, 255).round().astype(np.uint8)


def sheet(json_path, out_path):
    import numpy as np
    from PIL import Image, ImageDraw

    meta = json.load(open(json_path))
    atlas = np.array(Image.open(os.path.join(os.path.dirname(json_path), "graven.png")).convert("RGBA"))
    sizes = [16, 26, 32, 64, 96, 128]
    columns = [
        ("light", (246, 245, 242), None, {}),
        ("dark pane: light ink, the dark slots", (44, 34, 54), DARK_INK, DARK),
    ]
    glyphs = [g for g in meta["glyphs"] if "px" not in g]
    colw = sum(s + 12 for s in sizes) + 20
    W = 160 + colw * len(columns)
    rowh = max(sizes) + 16
    H = 60 + rowh * len(glyphs)
    img = Image.new("RGB", (W, H), (216, 214, 209))
    d = ImageDraw.Draw(img)
    d.text((10, 10), "Graven icon file: RGB the ground (magenta transparent, override keys), A the ink's distance; each cell a whole button (outlined). 16, 26, 32, 64, 96, 128 px.", fill=(40, 40, 40))
    x = 160
    for title, *_ in columns:
        d.text((x, 36), title, fill=(40, 40, 40))
        x += colw
    for r, g in enumerate(glyphs):
        y = 60 + r * rowh
        d.text((10, y + rowh // 2 - 6), g["icon"], fill=(40, 40, 40))
        x = 160
        for _, ground, ink, rec in columns:
            d.rectangle([x - 6, y - 4, x + colw - 20, y + rowh - 8], fill=ground)
            for s in sizes:
                tile = render(atlas, meta, g, s, ground, ink, rec)
                ty = y + (max(sizes) - s) // 2
                img.paste(Image.fromarray(tile), (x, ty))
                # The button the cell covers.
                d.rectangle([x - 1, ty - 1, x + s, ty + s], outline=(150, 146, 140))
                x += s + 12
            x += 20
    img.save(out_path)
    print(f"sheet into {out_path}")


def ribbon(json_path, out_path):
    """The icons as the ribbon draws them, at the owner's screen's device
    pixels: 64 px buttons at a 64 px pitch, the raised-key shade (A3) as
    each cell's ground, the key in a fade across the bottom. Rows: the fade
    as now (a 32 px band, 55 %), with Alt held (92 %), and a shorter band
    (24 px) to compare."""
    import numpy as np
    from PIL import Image, ImageDraw, ImageFont

    meta = json.load(open(json_path))
    atlas = np.array(Image.open(os.path.join(os.path.dirname(json_path), "graven.png")).convert("RGBA"))
    keys = {"add-panel": "P", "add-rows": "R", "add-columns": "\u21e7R", "add-track": "T", "add-column-track": "\u21e7T", "fit-to-tiles": "F", "construction-line": "G", "layers": "L",
            "zoom-to-context": "0", "snap-grid": "%", "rulers": ";", "select-boundaries": "B", "select-area": "A", "new-sketch": "N", "add-shape": "S", "constrain": "K"}
    font = ImageFont.truetype(os.path.join(HERE, "..", "apps", "gui", "uifont", "DejaVuSans-Bold.ttf"), 20)
    label = ImageFont.truetype(os.path.join(HERE, "..", "apps", "gui", "uifont", "DejaVuSans.ttf"), 22)
    B = 64
    fade_ink = np.array([0x2c, 0x20, 0x3a], dtype=float)  # oklch(0.26 0.07 305)
    rows = [("as now: 32 px band, 55 %", 32, 0.55), ("Alt held: 92 %", 32, 0.92), ("a 24 px band, 55 %", 24, 0.55)]
    glyphs = [g for g in meta["glyphs"] if "px" not in g]
    W = 40 + len(glyphs) * B + 40
    H = 30 + len(rows) * (B + 70)
    img = Image.new("RGB", (W, H), (0xf0, 0xee, 0xea))
    d = ImageDraw.Draw(img)
    t = np.linspace(0, 1, B)[:, None, None]
    shade = np.array([0xfb, 0xfa, 0xf8]) * (1 - t) + np.array([0xe6, 0xe4, 0xdf]) * t
    shade = np.broadcast_to(shade, (B, B, 3))
    for r, (title, band, alpha) in enumerate(rows):
        y = 30 + r * (B + 70)
        d.text((40, y - 4), title, font=label, fill=(60, 56, 64))
        y += 30
        for i, g in enumerate(glyphs):
            x = 40 + i * B
            tile = render(atlas, meta, g, B, shade).astype(float)
            # Lines between neighbours: light at the left, dark at the right (2 px).
            tile[:, 0:2] = 255
            tile[:, B - 2:B] *= 0.78
            # The fade.
            inset = 2
            top, y1 = B - band - inset, B - inset
            ramp = np.zeros(B)
            ramp[top:y1] = np.linspace(0, alpha, y1 - top)
            a = ramp[:, None, None]
            tile[:, inset:B - inset] = tile[:, inset:B - inset] * (1 - a) + fade_ink * a
            im = Image.fromarray(tile.clip(0, 255).astype(np.uint8))
            dd = ImageDraw.Draw(im)
            k = keys.get(g["icon"], "?")
            l, tp, rr, bt = dd.textbbox((0, 0), k, font=font)
            dd.text(((B - (rr - l)) / 2 - l, B - KEY_MARGIN - bt), k, font=font, fill=(255, 255, 255))
            img.paste(im, (x, y))
    img.save(out_path)
    print(f"ribbon into {out_path}")


def hints(json_path, out_path, names=None, zoom=6):
    """Before and after hinting: each icon at each of HINT_SIZES, from its
    free cell and from its hinted one, on the ribbon key's shade (its middle), at size
    and enlarged `zoom` times (pixels as squares)."""
    import numpy as np
    from PIL import Image, ImageDraw, ImageFont

    meta = json.load(open(json_path))
    atlas = np.array(Image.open(os.path.join(os.path.dirname(json_path), "graven.png")).convert("RGBA"))
    free = {g["icon"]: g for g in meta["glyphs"] if "px" not in g}
    hinted = {(g["icon"], g["px"]): g for g in meta["glyphs"] if "px" in g}
    names = names or list(free)
    label = ImageFont.truetype(os.path.join(HERE, "..", "apps", "gui", "uifont", "DejaVuSans.ttf"), 18)
    gap = 14
    big = sum(px * zoom * 2 + gap * 3 for px in HINT_SIZES)
    small = sum(px * 2 + gap for px in HINT_SIZES)
    left = 210
    W = left + small + 30 + big
    rowh = max(HINT_SIZES) * zoom + gap * 2
    H = 50 + rowh * len(names)
    img = Image.new("RGB", (W, H), (0xf0, 0xee, 0xea))
    d = ImageDraw.Draw(img)
    x = left
    for px in HINT_SIZES:
        d.text((x, 12), f"{px}", font=label, fill=(60, 56, 64))
        x += px * 2 + gap
    x += 30
    for px in HINT_SIZES:
        d.text((x, 12), f"{px} px, x{zoom}: free | hinted", font=label, fill=(60, 56, 64))
        x += px * zoom * 2 + gap * 3
    for r, name in enumerate(names):
        y = 50 + r * rowh
        d.text((10, y + rowh // 2 - 12), name, font=label, fill=(40, 40, 40))
        tiles = []
        for px in HINT_SIZES:
            shade = (0xf1, 0xf0, 0xec)  # the key's shade, half way down
            a = render(atlas, meta, free[name], px, shade)
            b = render(atlas, meta, hinted.get((name, px), free[name]), px, shade)
            tiles.append((px, a, b))
        x = left
        for px, a, b in tiles:
            img.paste(Image.fromarray(a), (x, y))
            img.paste(Image.fromarray(b), (x + px, y))
            x += px * 2 + gap
        x += 30
        for px, a, b in tiles:
            for k, im in enumerate((a, b)):
                e = Image.fromarray(im).resize((px * zoom, px * zoom), Image.NEAREST)
                img.paste(e, (x + k * (px * zoom + gap), y))
            x += px * zoom * 2 + gap * 3
    img.save(out_path)
    print(f"hints into {out_path}")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "svg"
    if cmd == "svg":
        write_svgs()
    elif cmd == "build":
        write_svgs()
        build()
    elif cmd == "ribbon":
        ribbon(sys.argv[2], sys.argv[3])
    elif cmd == "hints":
        hints(sys.argv[2], sys.argv[3], sys.argv[4].split(",") if len(sys.argv) > 4 else None)
    elif cmd == "sheet":
        sheet(sys.argv[2], sys.argv[3])
    else:
        sys.exit(__doc__)
