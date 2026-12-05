#!/usr/bin/env python3
"""Writes docs/sample.pdf, the document CI opens for the README screenshot.

Two Letter pages with headings, body text, a bar chart, a table and a few
annotations (highlight, note, rectangle) so the editor has something to show.
Run from the repository root: python3 scripts/make_sample.py
"""
import os
import zlib

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
W, H = 612, 792

# Helvetica advance widths (per 1000 em) for the characters used here.
WIDTHS = {c: 556 for c in "abcdeghnopqu0123456789$"}
WIDTHS.update({" ": 278, "f": 278, "i": 222, "j": 222, "l": 222, "t": 278, "r": 333, "s": 500, "k": 500,
               "m": 833, "v": 500, "w": 722, "x": 500, "y": 500, "z": 500, ",": 278, ".": 278, "-": 333,
               ":": 278, "%": 889, "(": 333, ")": 333, "'": 191, "/": 278})


def width(text, size):
    total = 0
    for c in text:
        if c.isupper():
            total += 667
        else:
            total += WIDTHS.get(c, 556)
    return total * size / 1000


def escape(text):
    return text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")


def wrap(text, size, max_width):
    lines, line = [], ""
    for word in text.split():
        candidate = (line + " " + word).strip()
        if width(candidate, size) > max_width and line:
            lines.append(line)
            line = word
        else:
            line = candidate
    if line:
        lines.append(line)
    return lines


class Page:
    def __init__(self):
        self.ops = []
        self.annots = []

    def text(self, x, y, text, size=11, font="F1", color="0.15 0.16 0.2"):
        self.ops.append(f"BT /{font} {size} Tf {color} rg {x:.2f} {y:.2f} Td ({escape(text)}) Tj ET")

    def paragraph(self, x, y, text, size=11, leading=16, max_width=W - 144):
        for line in wrap(text, size, max_width):
            self.text(x, y, line, size)
            y -= leading
        return y

    def rect(self, x, y, w, h, fill):
        self.ops.append(f"{fill} rg {x:.2f} {y:.2f} {w:.2f} {h:.2f} re f")

    def line(self, x0, y0, x1, y1, color="0.8 0.82 0.86", w=0.6):
        self.ops.append(f"{color} RG {w} w {x0:.2f} {y0:.2f} m {x1:.2f} {y1:.2f} l S")


def page_one():
    p = Page()
    p.rect(0, H - 120, W, 120, "0.16 0.36 0.92")
    p.text(72, H - 70, "Riverside Library Renovation", 26, "F2", "1 1 1")
    p.text(72, H - 96, "Project summary, spring term", 13, "F1", "0.86 0.9 1")
    y = H - 165
    p.text(72, y, "Overview", 16, "F2")
    y -= 24
    first = ("The renovation adds a quiet reading floor, a children's room with its own entrance, "
             "and a study commons that stays open until midnight during exams.")
    p.annots.append(("highlight", 72, y - 3, width(wrap(first, 11, W - 144)[0], 11), 14))
    y = p.paragraph(72, y, first)
    y = p.paragraph(72, y - 6, "Work started in January and is scheduled in three phases so that "
                    "the building never fully closes. Phase one replaced the roof and the heating "
                    "system; phase two, now under way, rebuilds the ground floor.")
    y -= 18
    p.text(72, y, "Visitors per month (thousands)", 16, "F2")
    y -= 30
    base = y - 170
    p.line(72, base, W - 72, base, "0.55 0.58 0.65", 0.8)
    values = [("Jan", 18), ("Feb", 21), ("Mar", 26), ("Apr", 24), ("May", 31), ("Jun", 35)]
    colors = ["0.49 0.30 1", "0.38 0.36 0.98", "0.27 0.45 0.96", "0.18 0.55 0.93", "0.13 0.66 0.85", "0.14 0.74 0.6"]
    bar_w, gap = 50, 28
    for i, ((label, value), color) in enumerate(zip(values, colors)):
        x = 96 + i * (bar_w + gap)
        h = value * 4.4
        p.rect(x, base, bar_w, h, color)
        p.text(x + bar_w / 2 - width(str(value), 10) / 2, base + h + 6, str(value), 10, "F2")
        p.text(x + bar_w / 2 - width(label, 10) / 2, base - 16, label, 10)
    p.annots.append(("square", 96 + 5 * (bar_w + gap) - 8, base - 4, bar_w + 16, 35 * 4.4 + 26))
    y = base - 50
    p.text(72, y, "Budget", 16, "F2")
    y -= 26
    rows = [("Item", "Planned", "Spent"), ("Roof and heating", "$410,000", "$398,500"),
            ("Ground floor", "$620,000", "$214,000"), ("Furniture", "$95,000", "$0")]
    for r, row in enumerate(rows):
        font = "F2" if r == 0 else "F1"
        if r % 2 == 1:
            p.rect(72, y - 6, W - 144, 22, "0.95 0.96 0.99")
        p.text(80, y, row[0], 11, font)
        p.text(330, y, row[1], 11, font)
        p.text(450, y, row[2], 11, font)
        y -= 22
    p.annots.append(("note", W - 66, H - 200, 22, 22))
    return p


def page_two():
    p = Page()
    y = H - 80
    p.text(72, y, "Next steps", 16, "F2")
    y -= 24
    for item in ["Confirm the furniture order before the end of the month.",
                 "Schedule the electrical inspection for the reading floor.",
                 "Publish the temporary opening hours on the library website.",
                 "Collect feedback from the children's room pilot sessions."]:
        p.rect(76, y + 2, 5, 5, "0.16 0.36 0.92")
        y = p.paragraph(90, y, item, max_width=W - 162)
        y -= 4
    y -= 14
    p.text(72, y, "Contacts", 16, "F2")
    y -= 24
    y = p.paragraph(72, y, "Facilities office, room 104. Project questions go to the facilities "
                    "office; press requests go to the communications team.")
    return p


def build():
    pages = [page_one(), page_two()]
    objects = {}
    next_id = [7]

    def new(body):
        number = next_id[0]
        next_id[0] += 1
        objects[number] = body
        return number

    page_ids = []
    for page in pages:
        content = zlib.compress("\n".join(page.ops).encode("latin-1"), 9)
        content_id = new(b"<< /Length %d /Filter /FlateDecode >>\nstream\n" % len(content) + content + b"\nendstream")
        annot_ids = []
        for kind, x, y, w, h in page.annots:
            if kind == "highlight":
                quad = f"{x:.2f} {y + h:.2f} {x + w:.2f} {y + h:.2f} {x:.2f} {y:.2f} {x + w:.2f} {y:.2f}"
                annot_ids.append(new(f"<< /Type /Annot /Subtype /Highlight /Rect [{x:.2f} {y:.2f} {x + w:.2f} {y + h:.2f}] "
                                     f"/QuadPoints [{quad}] /C [1 0.85 0.2] /CA 0.6 /T (Alex) /Contents (Key change) >>".encode()))
            elif kind == "square":
                annot_ids.append(new(f"<< /Type /Annot /Subtype /Square /Rect [{x:.2f} {y:.2f} {x + w:.2f} {y + h:.2f}] "
                                     f"/C [0.9 0.28 0.3] /BS << /W 2 >> /T (Alex) /Contents (Record month) >>".encode()))
            elif kind == "note":
                annot_ids.append(new(f"<< /Type /Annot /Subtype /Text /Rect [{x:.2f} {y:.2f} {x + w:.2f} {y + h:.2f}] "
                                     f"/C [1 0.8 0.2] /Name /Comment /T (Sam) /Contents (Add the opening date once it is confirmed.) >>".encode()))
        annots = (" /Annots [" + " ".join(f"{i} 0 R" for i in annot_ids) + "]") if annot_ids else ""
        page_ids.append(new(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {W} {H}] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> "
                            f"/Contents {content_id} 0 R{annots} >>".encode()))
    objects[1] = b"<< /Type /Catalog /Pages 2 0 R >>"
    objects[2] = f"<< /Type /Pages /Kids [{' '.join(f'{i} 0 R' for i in page_ids)}] /Count {len(page_ids)} >>".encode()
    objects[3] = b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"
    objects[4] = b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>"
    objects[5] = b"<< /Title (Riverside Library Renovation) /Author (KPDF sample) /Producer (KPDF scripts/make_sample.py) >>"
    objects[6] = b"<< >>"

    out = bytearray(b"%PDF-1.6\n%\xe2\xe3\xcf\xd3\n")
    offsets = {}
    for number in sorted(objects):
        offsets[number] = len(out)
        out += f"{number} 0 obj\n".encode() + objects[number] + b"\nendobj\n"
    size = max(objects) + 1
    xref = len(out)
    out += f"xref\n0 {size}\n0000000000 65535 f \n".encode()
    for number in range(1, size):
        out += f"{offsets[number]:010d} 00000 n \n".encode()
    out += f"trailer\n<< /Size {size} /Root 1 0 R /Info 5 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    os.makedirs(os.path.join(ROOT, "docs"), exist_ok=True)
    with open(os.path.join(ROOT, "docs", "sample.pdf"), "wb") as handle:
        handle.write(out)


if __name__ == "__main__":
    build()
