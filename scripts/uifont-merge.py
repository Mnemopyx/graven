#!/usr/bin/env python3
"""Builds the interface's font, Graven UI: Manrope (OFL), its weights 500
and 700 instanced from the variable font, with every character it lacks
taken from DejaVu Sans (scaled to Manrope's units, unhinted), so labels in
Manrope still show the symbols legends use (DVUI has no fallback between
fonts).

  python3 scripts/uifont-merge.py Manrope[wght].ttf apps/gui/uifont

needs fontTools (pip install fonttools).
"""
import sys, os, tempfile
from fontTools.ttLib import TTFont
from fontTools.ttLib.scaleUpem import scale_upem
from fontTools.varLib.instancer import instantiateVariableFont
from fontTools import subset
from fontTools.merge import Merger

var_path, out_dir = sys.argv[1], sys.argv[2]
here = os.path.join(out_dir)
pairs = [(500, "DejaVuSans.ttf", "GravenUI-Regular.ttf", "Regular"),
         (700, "DejaVuSans-Bold.ttf", "GravenUI-Bold.ttf", "Bold")]
tmp = tempfile.mkdtemp()
for wght, dejavu, out, style in pairs:
    m = instantiateVariableFont(TTFont(var_path), {"wght": wght}, updateFontNames=False)
    for t in ("STAT", "fvar", "avar", "gvar", "HVAR", "MVAR", "cvar"):
        if t in m: del m[t]
    have = set(m.getBestCmap())
    mp = os.path.join(tmp, "m.ttf"); m.save(mp)
    d = TTFont(os.path.join(out_dir, dejavu))
    want = [c for c in d.getBestCmap() if c not in have and c > 0x20]
    opts = subset.Options()
    opts.hinting = False
    opts.layout_features = []
    opts.drop_tables += ["GSUB", "GPOS", "GDEF", "MATH", "kern", "fpgm", "prep", "cvt ", "gasp", "hdmx", "VDMX", "LTSH"]
    opts.name_IDs = ["*"]
    opts.notdef_outline = True
    s = subset.Subsetter(opts)
    s.populate(unicodes=want)
    s.subset(d)
    scale_upem(d, m["head"].unitsPerEm)
    dp = os.path.join(tmp, "d.ttf"); d.save(dp)
    # Manrope's layout only: DejaVu's glyphs added unshaped.
    mo = subset.Options(); mo.drop_tables += ["fpgm", "prep", "cvt ", "gasp"]; mo.hinting = False
    merged = Merger(options=mo).merge([mp, dp])
    for rec in merged["name"].names:
        if rec.nameID in (1, 16): rec.string = "Graven UI"
        elif rec.nameID in (2, 17): rec.string = style
        elif rec.nameID == 4: rec.string = "Graven UI " + style
        elif rec.nameID == 6: rec.string = "GravenUI-" + style
    merged.save(os.path.join(out_dir, out))
    print(out, len(merged.getBestCmap()), "characters,", len(want), "from DejaVu")
