"""One small .xlsx file per spreadsheet feature, made with openpyxl, for
the round trip through Graven (scripts/xlsx-roundtrip/roundtrip.py).

Each feature is a function filling a fresh workbook; the file is named after
it. Keep each file to one feature (plus the few cells it needs), so a loss
reported names its cause.
"""

import datetime
import io

import openpyxl
from openpyxl.chart import BarChart, Reference
from openpyxl.comments import Comment
from openpyxl.formatting.rule import CellIsRule, ColorScaleRule
from openpyxl.styles import Alignment, Border, Font, PatternFill, Protection, Side
from openpyxl.workbook.defined_name import DefinedName
from openpyxl.worksheet.datavalidation import DataValidation
from openpyxl.worksheet.table import Table

FEATURES = {}


def feature(group):
    def wrap(f):
        FEATURES[f.__name__] = (group, f)
        return f
    return wrap


def table(ws, rows):
    for r in rows:
        ws.append(r)


SAMPLE = [["Item", "Qty", "Each"], ["Bolt", 4, 0.25], ["Nut", 6, 0.1], ["Washer", 10, 0.05]]


# Values


@feature("values")
def numbers_and_text(wb):
    table(wb.active, [["a", 1, 2.5, -3e-7], ["text with spaces", 1e15, 0, "123 as text"]])


@feature("values")
def booleans_and_errors(wb):
    ws = wb.active
    ws["A1"] = True
    ws["B1"] = False
    ws["C1"] = "=1/0"


@feature("values")
def dates(wb):
    ws = wb.active
    ws["A1"] = datetime.date(2026, 12, 14)
    ws["A1"].number_format = "yyyy-mm-dd"
    ws["A2"] = datetime.datetime(2026, 12, 14, 15, 30)
    ws["A2"].number_format = "yyyy-mm-dd hh:mm"


@feature("values")
def unicode_text(wb):
    table(wb.active, [["café", "Ω ≥ 2", "日本語", "emoji 🙂"]])


# Formulas


@feature("formulas")
def simple_formulas(wb):
    ws = wb.active
    table(ws, SAMPLE)
    for r in range(2, 5):
        ws.cell(r, 4, f"=B{r}*C{r}")
    ws["D5"] = "=SUM(D2:D4)"


@feature("formulas")
def cross_sheet(wb):
    ws = wb.active
    ws.title = "Costs"
    table(ws, SAMPLE)
    s = wb.create_sheet("Sum up")
    s["A1"] = "='Costs'!B2*Costs!C2"


@feature("formulas")
def absolute_refs(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws["E1"] = 1.2
    ws["D2"] = "=B2*C2*$E$1"


@feature("formulas")
def newer_function(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws["E1"] = "=_xlfn.XLOOKUP(\"Nut\",A2:A4,C2:C4)"


@feature("formulas")
def array_formula(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws["E1"] = openpyxl.worksheet.formula.ArrayFormula("E1", "=SUM(B2:B4*C2:C4)")


@feature("formulas")
def array_spill(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws["E2"] = openpyxl.worksheet.formula.ArrayFormula("E2:E4", "=B2:B4*C2:C4")
    ws["F2"] = "=SUM(E2:E4)"


@feature("formulas")
def defined_name_cell(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws["E1"] = 1.2
    wb.defined_names["Rate"] = DefinedName("Rate", attr_text="Sheet!$E$1")
    ws["D2"] = "=B2*Rate"


@feature("formulas")
def defined_name_intersection(wb):
    ws = wb.active
    ws.title = "Mine"
    table(ws, [["Size", "Pitch"], ["M3", 0.5], ["M4", 0.7]])
    wb.defined_names["Mine_M4"] = DefinedName("Mine_M4", attr_text="Mine!$B$3:$B$3")
    wb.defined_names["Mine_Pitch"] = DefinedName("Mine_Pitch", attr_text="Mine!$B$2:$B$3")
    ws["C3"] = "=Mine_M4 Mine_Pitch*2"


@feature("formulas")
def defined_name_range(wb):
    ws = wb.active
    table(ws, SAMPLE)
    wb.defined_names["Quantities"] = DefinedName("Quantities", attr_text="Sheet!$B$2:$B$4")
    ws["E1"] = "=SUM(Quantities)"


# Cell styles


@feature("styles")
def bold(wb):
    ws = wb.active
    table(ws, SAMPLE)
    for c in ws[1]:
        c.font = Font(bold=True)


@feature("styles")
def italic_underline_strike(wb):
    ws = wb.active
    ws["A1"] = "italic"
    ws["A1"].font = Font(italic=True)
    ws["A2"] = "underline"
    ws["A2"].font = Font(underline="single")
    ws["A3"] = "strike"
    ws["A3"].font = Font(strike=True)


@feature("styles")
def font_name_and_size(wb):
    ws = wb.active
    ws["A1"] = "Arial 14"
    ws["A1"].font = Font(name="Arial", size=14)


@feature("styles")
def font_colour(wb):
    ws = wb.active
    ws["A1"] = "red"
    ws["A1"].font = Font(color="FFC00000")


@feature("styles")
def solid_fill(wb):
    ws = wb.active
    ws["A1"] = "yellow"
    ws["A1"].fill = PatternFill("solid", fgColor="FFFFFF00")


@feature("styles")
def pattern_fill(wb):
    ws = wb.active
    ws["A1"] = "hatched"
    ws["A1"].fill = PatternFill("lightUp", fgColor="FF0070C0")


@feature("styles")
def horizontal_alignment(wb):
    ws = wb.active
    for r, h in enumerate(["left", "center", "right"], 1):
        ws.cell(r, 1, h).alignment = Alignment(horizontal=h)


@feature("styles")
def vertical_alignment_and_wrap(wb):
    ws = wb.active
    ws["A1"] = "top, wrapped text that runs on"
    ws["A1"].alignment = Alignment(vertical="top", wrap_text=True)
    ws.row_dimensions[1].height = 40


@feature("styles")
def indent_and_rotation(wb):
    ws = wb.active
    ws["A1"] = "indented"
    ws["A1"].alignment = Alignment(indent=2)
    ws["A2"] = "turned"
    ws["A2"].alignment = Alignment(text_rotation=45)


@feature("styles")
def borders(wb):
    ws = wb.active
    table(ws, SAMPLE)
    thin, dbl = Side(style="thin"), Side(style="double")
    for c in ws[1]:
        c.border = Border(bottom=thin)
    for c in ws[4]:
        c.border = Border(bottom=dbl)


@feature("styles")
def border_colour_and_diagonal(wb):
    ws = wb.active
    ws["A1"] = "x"
    ws["A1"].border = Border(left=Side(style="thin", color="FFFF0000"), diagonal=Side(style="thin"), diagonalDown=True)


@feature("styles")
def number_formats(wb):
    ws = wb.active
    for r, (v, f) in enumerate([(1234.5, "#,##0.00"), (0.125, "0.0%"), (1234.5, '"$"#,##0.00'), (1234.5, '#,##0.00\\ "€"'), (12345.678, "0.00E+00"), (-42, "#,##0;(#,##0)"), ("text", "@")], 1):
        ws.cell(r, 1, v).number_format = f


@feature("styles")
def cell_protection(wb):
    ws = wb.active
    ws["A1"] = "unlocked"
    ws["A1"].protection = Protection(locked=False)


# Layout


@feature("layout")
def merged_cells(wb):
    ws = wb.active
    ws["A1"] = "Title over three"
    ws.merge_cells("A1:C1")


@feature("layout")
def column_widths_and_row_heights(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws.column_dimensions["A"].width = 20
    ws.row_dimensions[2].height = 30


@feature("layout")
def frozen_panes(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws.freeze_panes = "B2"


@feature("layout")
def hidden_rows_and_columns(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws.row_dimensions[3].hidden = True
    ws.column_dimensions["C"].hidden = True


@feature("layout")
def hidden_sheet(wb):
    table(wb.active, SAMPLE)
    s = wb.create_sheet("Hidden")
    s["A1"] = 1
    s.sheet_state = "hidden"


@feature("layout")
def tab_colour(wb):
    table(wb.active, SAMPLE)
    wb.active.sheet_properties.tabColor = "FF00B050"


@feature("layout")
def several_sheets_in_order(wb):
    wb.active.title = "First"
    for n in ["Second", "Third"]:
        wb.create_sheet(n)["A1"] = n


# Sheet features


@feature("sheet features")
def conditional_format(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws.conditional_formatting.add("B2:B4", CellIsRule(operator="greaterThan", formula=["5"], fill=PatternFill("solid", fgColor="FFFFC7CE")))
    ws.conditional_formatting.add("C2:C4", ColorScaleRule(start_type="min", start_color="FFFFFFFF", end_type="max", end_color="FF63BE7B"))


@feature("sheet features")
def data_validation(wb):
    ws = wb.active
    table(ws, SAMPLE)
    dv = DataValidation(type="list", formula1='"Bolt,Nut,Washer"', allow_blank=True)
    ws.add_data_validation(dv)
    dv.add("A2:A4")


@feature("sheet features")
def hyperlink(wb):
    ws = wb.active
    ws["A1"] = "example"
    ws["A1"].hyperlink = "https://example.com/"


@feature("sheet features")
def comment(wb):
    ws = wb.active
    ws["A1"] = "noted"
    ws["A1"].comment = Comment("A note on this cell", "Graven")


@feature("sheet features")
def autofilter(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws.auto_filter.ref = "A1:C4"


@feature("sheet features")
def print_setup(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws.print_area = "A1:C4"
    ws.page_setup.orientation = "landscape"


@feature("sheet features")
def excel_table(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ws.add_table(Table(displayName="Parts", ref="A1:C4"))


@feature("sheet features")
def chart(wb):
    ws = wb.active
    table(ws, SAMPLE)
    ch = BarChart()
    ch.add_data(Reference(ws, min_col=2, min_row=1, max_row=4), titles_from_data=True)
    ch.set_categories(Reference(ws, min_col=1, min_row=2, max_row=4))
    ws.add_chart(ch, "E2")


@feature("sheet features")
def image(wb):
    from PIL import Image as PILImage
    from openpyxl.drawing.image import Image
    ws = wb.active
    ws["A1"] = "picture beside"
    buf = io.BytesIO()
    PILImage.new("RGB", (40, 20), (200, 60, 20)).save(buf, "PNG")
    buf.seek(0)
    ws.add_image(Image(buf), "C2")


def make(name, path):
    wb = openpyxl.Workbook()
    wb.active.title = "Sheet"
    FEATURES[name][1](wb)
    wb.save(path)
