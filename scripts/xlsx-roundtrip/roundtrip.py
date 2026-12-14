#!/usr/bin/env python3
"""The .xlsx round trip through Graven, checked (Mnemopyx, 2026-12-14:
"Import then export should preserve enough to be able to regenerate
something semantically equivalent to the original file").

For each file (one per feature from features.py, made afresh, and any
.xlsx in --corpus): `graven import` it into a workbook, `graven export` that
back, then compare the two files
  - property by property, as openpyxl reads them (values, formulas, cell
    styles, merges, sizes, panes, names, conditional formats, validations,
    links, comments, filters, print setup, tables, charts, images), and
  - value by value after LibreOffice (headless) has calculated both.
The report (Markdown, printed and written to <out>/report.md) gives each
feature `same` or what differs: the list of what Graven still loses.

    python3 scripts/xlsx-roundtrip/roundtrip.py [--graven zig-out/bin/graven]
        [--out /tmp/xlsx-roundtrip] [--corpus DIR] [--only NAME …] [--no-calc]

Run on demand (it takes a minute: LibreOffice starts once per file), not
on every change.
"""

import argparse
import csv
import glob
import math
import os
import re
import shutil
import subprocess
import sys

import openpyxl

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import features  # noqa: E402

# What a default cell has: left out of the comparison on both sides.
DEFAULT_FONT = {"name": "Calibri", "size": 11.0}


def colour(c):
    """A colour as RRGGBB, or None for automatic / the theme's text."""
    if c is None:
        return None
    if c.type == "rgb" and isinstance(c.rgb, str):
        return c.rgb[-6:].upper()
    if c.type == "indexed" and c.indexed in (64, 8):
        return None
    if c.type == "theme" and c.theme in (1,) and not c.tint:
        return None
    return f"{c.type}:{c.value}:{c.tint}"


def formula_text(v):
    if isinstance(v, openpyxl.worksheet.formula.ArrayFormula):
        return "{" + norm_formula(v.text) + "}"
    return norm_formula(v)


def norm_formula(f):
    f = f[1:] if f.startswith("=") else f
    # Quoted sheet names only where needed; spaces inside strings kept.
    out, q = [], False
    for ch in f:
        if ch == '"':
            q = not q
        if not q and ch == " ":
            # A space between names is Excel's intersection: kept as one.
            if out and out[-1] != " ":
                out.append(" ")
            continue
        out.append(ch if q else ch.upper())
    s = "".join(out).strip()
    s = re.sub(r" ?([-+*/^&=<>,():]) ?", r"\1", s)
    s = re.sub(r"'([A-Za-z_][A-Za-z0-9_]*)'!", r"\1!", s)
    return s


def cell_facts(c):
    f = {}
    v = c.value
    if v is not None:
        if c.data_type == "f" or isinstance(v, openpyxl.worksheet.formula.ArrayFormula):
            f["formula"] = formula_text(v)
        else:
            f["value"] = v
    if c.number_format and c.number_format != "General":
        # An escaped character reads as itself: yyyy\-mm\-dd is yyyy-mm-dd.
        f["number format"] = re.sub(r"\\(.)", r"\1", c.number_format)
    fo = c.font
    font = {"name": fo.name, "size": float(fo.sz) if fo.sz else None, "bold": bool(fo.b), "italic": bool(fo.i), "underline": fo.u, "strike": bool(fo.strike), "colour": colour(fo.color)}
    for k, d in DEFAULT_FONT.items():
        if font[k] == d:
            del font[k]
    font = {k: v for k, v in font.items() if v not in (None, False)}
    if font:
        f["font"] = font
    fi = c.fill
    if fi is not None and fi.fill_type not in (None, "none"):
        f["fill"] = {"pattern": fi.fill_type, "colour": colour(fi.fgColor)}
    b = c.border
    sides = {}
    # The four sides go to the sheet's lines (`lines`): a line between
    # two cells is the same whichever cell's side holds it.
    for s in ("diagonal",):
        side = getattr(b, s)
        if side is not None and side.style:
            sides[s] = side.style + ("" if colour(side.color) is None else " " + colour(side.color))
    if sides and (b.diagonalUp or b.diagonalDown):
        sides["diagonal direction"] = ("up" if b.diagonalUp else "") + ("down" if b.diagonalDown else "")
    if "diagonal" in sides and not (b.diagonalUp or b.diagonalDown):
        del sides["diagonal"]
    if sides:
        f["border"] = sides
    a = c.alignment
    al = {"horizontal": a.horizontal, "vertical": a.vertical if a.vertical != "bottom" else None, "wrap": bool(a.wrap_text), "indent": a.indent or None, "rotation": a.text_rotation or None}
    al = {k: v for k, v in al.items() if v not in (None, False, "general")}
    if al:
        f["alignment"] = al
    if c.protection is not None and (c.protection.locked is False or c.protection.hidden):
        f["protection"] = {"locked": c.protection.locked, "hidden": c.protection.hidden}
    if c.hyperlink is not None:
        f["hyperlink"] = c.hyperlink.target or c.hyperlink.location
    if c.comment is not None:
        f["comment"] = c.comment.text
    return f


def snapshot(path):
    wb = openpyxl.load_workbook(path)
    snap = {"sheets": [(ws.title, ws.sheet_state) for ws in wb.worksheets]}
    snap["defined names"] = {n: wb.defined_names[n].attr_text for n in wb.defined_names}
    for ws in wb.worksheets:
        s = {}
        lines = {}
        # The cells an array formula spills over: their values are its
        # results (cached), not the file's own.
        spilled = set()
        for row in ws.iter_rows():
            for c in row:
                if isinstance(c.value, openpyxl.worksheet.formula.ArrayFormula) and c.value.ref and ":" in c.value.ref:
                    for rr in ws[c.value.ref]:
                        for x in rr:
                            if x.coordinate != c.coordinate:
                                spilled.add(x.coordinate)
        for row in ws.iter_rows():
            for c in row:
                f = cell_facts(c)
                if c.coordinate in spilled:
                    f.pop("value", None)
                if f:
                    s[f"cell {c.coordinate}"] = f
                for side, key in (("top", ("above", c.row, c.column)), ("bottom", ("above", c.row + 1, c.column)), ("left", ("left of", c.row, c.column)), ("right", ("left of", c.row, c.column + 1))):
                    sd = getattr(c.border, side)
                    if sd is not None and sd.style:
                        name = f"{key[0]} {openpyxl.utils.get_column_letter(key[2])}{key[1]}"
                        lines[name] = sd.style + ("" if colour(sd.color) is None else " " + colour(sd.color))
        s["lines"] = lines
        s["merges"] = sorted(str(r) for r in ws.merged_cells.ranges)
        s["column widths"] = {k: round(d.width, 1) for k, d in ws.column_dimensions.items() if d.customWidth and d.width}
        s["row heights"] = {k: round(d.height, 1) for k, d in ws.row_dimensions.items() if d.customHeight and d.height}
        s["hidden columns"] = sorted(k for k, d in ws.column_dimensions.items() if d.hidden)
        s["hidden rows"] = sorted(k for k, d in ws.row_dimensions.items() if d.hidden)
        s["frozen at"] = ws.freeze_panes
        s["tab colour"] = colour(ws.sheet_properties.tabColor)
        s["conditional formats"] = sorted((str(cf.sqref), r.type, r.operator, tuple(r.formula or ())) for cf in ws.conditional_formatting for r in cf.rules)
        s["validations"] = sorted((str(dv.sqref), dv.type, dv.formula1) for dv in ws.data_validations.dataValidation)
        s["autofilter"] = ws.auto_filter.ref
        s["print area"] = ws.print_area
        s["orientation"] = ws.page_setup.orientation
        s["tables"] = sorted((t.displayName, t.ref) for t in ws.tables.values())
        s["charts"] = len(ws._charts)
        s["images"] = len(ws._images)
        snap[f"sheet {ws.title}"] = s
    return snap


def same(a, b):
    if isinstance(a, float) or isinstance(b, float):
        try:
            return math.isclose(float(a), float(b), rel_tol=1e-9, abs_tol=1e-12)
        except (TypeError, ValueError):
            return False
    return a == b


def diff(a, b, path=""):
    """What differs from `a` (the original) in `b` (back from Graven)."""
    out = []
    if isinstance(a, dict) and isinstance(b, dict):
        for k in a:
            if k not in b:
                if a[k] not in ({}, [], None, 0, ""):
                    out.append(f"{path}{k}: lost ({short(a[k])})")
            else:
                out += diff(a[k], b[k], f"{path}{k} › ")
        for k in b:
            if k not in a and b[k] not in ({}, [], None, 0, ""):
                out.append(f"{path}{k}: added ({short(b[k])})")
        return out
    if not same(a, b):
        out.append(f"{path.rstrip(' ›')}: {short(a)} → {short(b)}")
    return out


def short(v):
    t = repr(v)
    return t if len(t) <= 70 else t[:67] + "…"


def calc(soffice, path, out_dir):
    """`path`'s sheets as LibreOffice calculates them: {sheet: rows}."""
    os.makedirs(out_dir, exist_ok=True)
    subprocess.run([soffice, "--headless", "--convert-to", "csv:Text - txt - csv (StarCalc):44,34,76,1,,0,false,true,false,false,false,-1", "--outdir", out_dir, path], capture_output=True, timeout=120)
    stem = os.path.splitext(os.path.basename(path))[0]
    sheets = {}
    for f in glob.glob(os.path.join(out_dir, stem + "*.csv")):
        name = os.path.basename(f)[len(stem):-4].lstrip("-") or "(only)"
        with open(f, newline="", encoding="utf-8", errors="replace") as h:
            sheets[name] = list(csv.reader(h))
    return sheets


def calc_diff(a, b):
    out = []
    for name, rows in a.items():
        other = b.get(name)
        if other is None:
            out.append(f"calculated sheet {name}: missing")
            continue
        for r, row in enumerate(rows):
            for c, v in enumerate(row):
                w = other[r][c] if r < len(other) and c < len(other[r]) else ""
                if v == w:
                    continue
                try:
                    if math.isclose(float(v), float(w), rel_tol=1e-9):
                        continue
                except ValueError:
                    pass
                out.append(f"calculated {name}!{openpyxl.utils.get_column_letter(c + 1)}{r + 1}: {v!r} → {w!r}")
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--graven", default=os.path.join(os.path.dirname(__file__), "..", "..", "zig-out", "bin", "graven"))
    ap.add_argument("--out", default="/tmp/xlsx-roundtrip")
    ap.add_argument("--corpus", help="a folder of .xlsx files to run too")
    ap.add_argument("--only", nargs="*", help="only these features (names from features.py)")
    ap.add_argument("--no-calc", action="store_true", help="skip LibreOffice's calculation")
    ap.add_argument("--soffice", default=shutil.which("soffice") or "soffice")
    args = ap.parse_args()
    graven = os.path.abspath(args.graven)
    out = os.path.abspath(args.out)
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(os.path.join(out, "in"))
    os.makedirs(os.path.join(out, "back"))
    cases = []
    for name, (group, _) in features.FEATURES.items():
        if args.only and name not in args.only:
            continue
        p = os.path.join(out, "in", name + ".xlsx")
        features.make(name, p)
        cases.append((group, name, p))
    if args.corpus:
        for p in sorted(glob.glob(os.path.join(args.corpus, "*.xlsx"))):
            cases.append(("corpus", os.path.splitext(os.path.basename(p))[0], p))
    lines = ["| Group | Feature | Result | What differs |", "|---|---|---|---|"]
    counts = {"same": 0, "differs": 0, "failed": 0}
    for group, name, src in cases:
        gnf = os.path.join(out, "back", name + ".gnf")
        back = os.path.join(out, "back", name + ".xlsx")
        r1 = subprocess.run([graven, "import", src, gnf], capture_output=True, text=True)
        r2 = subprocess.run([graven, "export", gnf, back], capture_output=True, text=True) if r1.returncode == 0 else r1
        if r1.returncode != 0 or r2.returncode != 0 or not os.path.exists(back):
            counts["failed"] += 1
            why = (r1.stderr or r2.stderr).strip().splitlines()[-1:] or ["?"]
            lines.append(f"| {group} | {name} | failed | {why[0]} |")
            continue
        try:
            d = diff(snapshot(src), snapshot(back))
        except Exception as e:  # noqa: BLE001 (a file openpyxl cannot read is a finding)
            d = [f"openpyxl could not compare: {e}"]
        if not args.no_calc:
            d += calc_diff(calc(args.soffice, src, os.path.join(out, "calc", "in")), calc(args.soffice, back, os.path.join(out, "calc", "back")))
        if d:
            counts["differs"] += 1
            shown = "; ".join(x.replace("|", "\\|") for x in d[:4]) + (f"; and {len(d) - 4} more" if len(d) > 4 else "")
            lines.append(f"| {group} | {name} | differs | {shown} |")
        else:
            counts["same"] += 1
            lines.append(f"| {group} | {name} | same | |")
    report = "\n".join([f"# .xlsx round trip through Graven", "", f"{counts['same']} same, {counts['differs']} differ, {counts['failed']} failed, of {len(cases)}.", ""] + lines) + "\n"
    with open(os.path.join(out, "report.md"), "w") as h:
        h.write(report)
    print(report)


if __name__ == "__main__":
    main()
