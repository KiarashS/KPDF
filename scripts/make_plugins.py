#!/usr/bin/env python3
"""Builds the downloadable plugins in plugins/ and their index.

KPDF downloads plugins from this repository when a feature needs one:
  plugins/index.json              catalog with every file's size and SHA-256
  plugins/<id>/plugin.json        name, summary, version and kind of one plugin
  plugins/<id>/...                the plugin's files

Run from the repository root after changing a plugin:
  python3 scripts/make_plugins.py
"""
import hashlib
import json
import math
import os
import zlib

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "plugins")

# ---------------------------------------------------------------- fonts

SIGNATURE_FONTS = {
    "id": "signature-fonts",
    "name": "Signature Fonts",
    "summary": "Eleven handwriting and script typefaces for typed signatures and text boxes.",
    "version": "1.0",
    "kind": "fonts",
    "systemImage": "signature",
    "license": "SIL Open Font License 1.1 (see licenses/)",
    "fonts": [
        "DancingScript-Regular", "GreatVibes-Regular", "Sacramento-Regular", "Allura-Regular",
        "AlexBrush-Regular", "PinyonScript-Regular", "MrDafoe-Regular", "HerrVonMuellerhoff-Regular",
        "MonsieurLaDoulaise-Regular", "Caveat-Regular", "Kalam-Regular",
    ],
}

# ---------------------------------------------------------------- stamps

BLUE, CYAN, GREEN, RED, YELLOW, PURPLE, ORANGE, GRAY = (
    "#3B82F6", "#06B6D4", "#16A34A", "#E5484D", "#EAB308", "#8B5CF6", "#F97316", "#64748B")

STAMPS = [
    ("paid", "PAID", GREEN, "stadium", True, "date"),
    ("unpaid", "UNPAID", RED, "stadium", False, "none"),
    ("invoice", "INVOICE", BLUE, "banner", False, "date"),
    ("overdue", "OVERDUE", RED, "seal", True, "none"),
    ("urgent", "URGENT", ORANGE, "pill", True, "none"),
    ("accepted", "ACCEPTED", GREEN, "ticket", False, "authorAndDate"),
    ("rejected", "REJECTED", RED, "ticket", False, "authorAndDate"),
    ("pending", "PENDING", YELLOW, "pill", False, "date"),
    ("on-hold", "ON HOLD", ORANGE, "pill", False, "none"),
    ("verified", "VERIFIED", GREEN, "seal", False, "author"),
    ("checked", "CHECKED", CYAN, "stadium", False, "authorAndDate"),
    ("shipped", "SHIPPED", BLUE, "banner", True, "date"),
    ("received-goods", "GOODS RECEIVED", CYAN, "banner", False, "authorAndDate"),
    ("original", "ORIGINAL", BLUE, "stadium", True, "none"),
    ("copy", "COPY", GRAY, "stadium", False, "none"),
    ("cancelled", "CANCELLED", RED, "pill", True, "date"),
    ("expired", "EXPIRED", GRAY, "pill", True, "none"),
    ("top-secret", "TOP SECRET", RED, "ticket", True, "none"),
    ("internal", "INTERNAL USE ONLY", PURPLE, "pill", False, "none"),
    ("as-is", "AS IS", GRAY, "seal", False, "none"),
    ("sample", "SAMPLE", PURPLE, "seal", True, "none"),
    ("entered", "ENTERED", BLUE, "tagRight", False, "date"),
]

BUSINESS_STAMPS = {
    "id": "business-stamps",
    "name": "Business Stamps",
    "summary": "Paid, Overdue, Shipped, Verified and 18 more stamps for invoices and paperwork.",
    "version": "1.0",
    "kind": "stamps",
    "systemImage": "seal.fill",
}

# ---------------------------------------------------------------- paper templates

MM = 72 / 25.4
PAPERS = {"letter": (612, 792), "a4": (595.28, 841.89)}
LIGHT = "0.62 0.74 0.90"   # pale blue rules
MARGIN_RED = "0.90 0.45 0.45"


def ruled(spacing, top=1.1 * 72, left_margin=True):
    def draw(w, h):
        out = [f"{LIGHT} RG 0.5 w"]
        y = h - top
        while y > 0.5 * 72:
            out.append(f"0 {y:.2f} m {w:.2f} {y:.2f} l S")
            y -= spacing
        if left_margin:
            out.append(f"{MARGIN_RED} RG 0.75 w {1.25 * 72:.2f} 0 m {1.25 * 72:.2f} {h:.2f} l S")
        return out
    return draw


def grid(spacing, major=0):
    def draw(w, h):
        out = []
        count_x = int(w // spacing)
        count_y = int(h // spacing)
        ox = (w - count_x * spacing) / 2
        oy = (h - count_y * spacing) / 2
        for i in range(count_x + 1):
            x = ox + i * spacing
            heavy = major and i % major == 0
            out.append(f"{LIGHT} RG {0.8 if heavy else 0.3} w {x:.2f} {oy:.2f} m {x:.2f} {h - oy:.2f} l S")
        for j in range(count_y + 1):
            y = oy + j * spacing
            heavy = major and j % major == 0
            out.append(f"{LIGHT} RG {0.8 if heavy else 0.3} w {ox:.2f} {y:.2f} m {w - ox:.2f} {y:.2f} l S")
        return out
    return draw


def dots(spacing, radius=0.6):
    def draw(w, h):
        out = ["0.55 0.60 0.68 rg"]
        count_x = int(w // spacing)
        count_y = int(h // spacing)
        ox = (w - count_x * spacing) / 2
        oy = (h - count_y * spacing) / 2
        k = 0.5523 * radius
        for i in range(1, count_x):
            for j in range(1, count_y):
                x, y = ox + i * spacing, oy + j * spacing
                out.append(
                    f"{x + radius:.2f} {y:.2f} m "
                    f"{x + radius:.2f} {y + k:.2f} {x + k:.2f} {y + radius:.2f} {x:.2f} {y + radius:.2f} c "
                    f"{x - k:.2f} {y + radius:.2f} {x - radius:.2f} {y + k:.2f} {x - radius:.2f} {y:.2f} c "
                    f"{x - radius:.2f} {y - k:.2f} {x - k:.2f} {y - radius:.2f} {x:.2f} {y - radius:.2f} c "
                    f"{x + k:.2f} {y - radius:.2f} {x + radius:.2f} {y - k:.2f} {x + radius:.2f} {y:.2f} c f")
        return out
    return draw


def isometric(spacing):
    def draw(w, h):
        out = [f"{LIGHT} RG 0.3 w"]
        # The two slanted families cross every spacing * sqrt(3) / 2 horizontally.
        x = 0.0
        while x <= w:
            out.append(f"{x:.2f} 0 m {x:.2f} {h:.2f} l S")
            x += spacing * math.sqrt(3) / 2
        # Lines at +30 and -30 degrees
        slope = math.tan(math.radians(30))
        start = -w * slope
        y = start
        while y <= h + w * slope:
            out.append(f"0 {y:.2f} m {w:.2f} {y + w * slope:.2f} l S")
            out.append(f"0 {y + w * slope:.2f} m {w:.2f} {y:.2f} l S")
            y += spacing
        return out
    return draw


def music(staves=12):
    def draw(w, h):
        out = ["0.25 0.25 0.25 RG 0.45 w"]
        left, right = 0.6 * 72, w - 0.6 * 72
        top, bottom = h - 0.8 * 72, 0.6 * 72
        line_gap = 7.0
        staff_height = 4 * line_gap
        gap = (top - bottom - staves * staff_height) / (staves - 1)
        y = top
        for _ in range(staves):
            for line in range(5):
                ly = y - line * line_gap
                out.append(f"{left:.2f} {ly:.2f} m {right:.2f} {ly:.2f} l S")
            out.append(f"{left:.2f} {y:.2f} m {left:.2f} {y - staff_height:.2f} l S")
            out.append(f"{right:.2f} {y:.2f} m {right:.2f} {y - staff_height:.2f} l S")
            y -= staff_height + gap
        return out
    return draw


def cornell(w, h):
    out = ruled(9 / 32 * 72, top=1.6 * 72, left_margin=False)(w, h)
    cue = 2.5 * 72
    summary = 2.0 * 72
    out.append(f"1 1 1 rg 0 0 {w:.2f} {summary:.2f} re f")
    out.append(f"0.35 0.45 0.60 RG 1.2 w {cue:.2f} {summary:.2f} m {cue:.2f} {h - 1.2 * 72:.2f} l S")
    out.append(f"0 {summary:.2f} m {w:.2f} {summary:.2f} l S")
    out.append(f"0 {h - 1.2 * 72:.2f} m {w:.2f} {h - 1.2 * 72:.2f} l S")
    out += label(0.4 * 72, h - 0.75 * 72, "Topic")
    out += label(w / 2, h - 0.75 * 72, "Date")
    out += label(0.4 * 72, h - 1.5 * 72, "Cues")
    out += label(cue + 0.2 * 72, h - 1.5 * 72, "Notes")
    out += label(0.4 * 72, summary - 0.35 * 72, "Summary")
    return out


def checklist(w, h):
    out = []
    spacing = 0.42 * 72
    y = h - 1.2 * 72
    out += label(0.75 * 72, h - 0.75 * 72, "To Do")
    while y > 0.7 * 72:
        out.append(f"0.45 0.52 0.62 RG 0.8 w {0.75 * 72:.2f} {y:.2f} 10 10 re S")
        out.append(f"{LIGHT} RG 0.5 w {0.75 * 72 + 20:.2f} {y:.2f} m {w - 0.75 * 72:.2f} {y:.2f} l S")
        y -= spacing
    return out


def storyboard(w, h):
    out = []
    cols, rows = 2, 3
    margin = 0.6 * 72
    gap = 0.3 * 72
    caption = 0.75 * 72
    cell_w = (w - 2 * margin - (cols - 1) * gap) / cols
    cell_h = (h - 2 * margin - (rows - 1) * gap) / rows
    for r in range(rows):
        for c in range(cols):
            x = margin + c * (cell_w + gap)
            y = h - margin - (r + 1) * cell_h - r * gap
            out.append(f"0.3 0.3 0.3 RG 1 w {x:.2f} {y + caption:.2f} {cell_w:.2f} {cell_h - caption:.2f} re S")
            for k in range(1, 3):
                ly = y + caption - k * caption / 3
                out.append(f"{LIGHT} RG 0.5 w {x:.2f} {ly:.2f} m {x + cell_w:.2f} {ly:.2f} l S")
    return out


def label(x, y, text):
    return [f"BT /F1 9 Tf 0.35 0.45 0.60 rg {x:.2f} {y:.2f} Td ({text}) Tj ET"]


TEMPLATES = [
    ("lined-wide", "Wide Ruled", "line.3.horizontal", ruled(11 / 32 * 72)),
    ("lined-college", "College Ruled", "line.3.horizontal", ruled(9 / 32 * 72)),
    ("lined-narrow", "Narrow Ruled", "line.3.horizontal", ruled(0.25 * 72)),
    ("grid-5mm", "Grid 5 mm", "squareshape.split.3x3", grid(5 * MM, major=0)),
    ("grid-engineering", "Engineering Grid", "squareshape.split.3x3", grid(0.2 * 72, major=5)),
    ("dots-5mm", "Dot Grid 5 mm", "circle.grid.3x3", dots(5 * MM)),
    ("isometric", "Isometric", "triangle", isometric(5 * MM)),
    ("music", "Music Staff", "music.note.list", music()),
    ("cornell", "Cornell Notes", "rectangle.split.2x1", cornell),
    ("checklist", "Checklist", "checklist", checklist),
    ("storyboard", "Storyboard", "rectangle.split.2x2", storyboard),
]

PAPER_TEMPLATES = {
    "id": "paper-templates",
    "name": "Paper Templates",
    "summary": "Ruled, grid, dot, isometric, music, Cornell, checklist and storyboard pages in Letter and A4.",
    "version": "1.0",
    "kind": "templates",
    "systemImage": "doc.richtext",
}


def pdf(width, height, commands):
    content = zlib.compress("\n".join(commands).encode("latin-1"), 9)
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        (f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {width:.2f} {height:.2f}] "
         f"/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>").encode(),
        b"<< /Length " + str(len(content)).encode() + b" /Filter /FlateDecode >>\nstream\n" + content + b"\nendstream",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        b"<< /Producer (KPDF paper templates) >>",
    ]
    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f"{number} 0 obj\n".encode() + body + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    for offset in offsets:
        out += f"{offset:010d} 00000 n \n".encode()
    out += f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R /Info 6 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


# ---------------------------------------------------------------- writing

def write_json(path, value):
    with open(path, "w") as handle:
        json.dump(value, handle, indent=2, ensure_ascii=False)
        handle.write("\n")


def build_stamps():
    folder = os.path.join(ROOT, "business-stamps")
    os.makedirs(folder, exist_ok=True)
    designs = [
        {"id": f"business-{sid}", "title": title, "colorHex": color, "shape": shape, "filled": filled, "detail": detail}
        for sid, title, color, shape, filled, detail in STAMPS
    ]
    write_json(os.path.join(folder, "stamps.json"), designs)
    write_json(os.path.join(folder, "plugin.json"), BUSINESS_STAMPS)


def build_templates():
    folder = os.path.join(ROOT, "paper-templates")
    os.makedirs(folder, exist_ok=True)
    manifest = []
    for tid, title, symbol, draw in TEMPLATES:
        files = {}
        for paper, (w, h) in PAPERS.items():
            name = f"{tid}-{paper}.pdf"
            with open(os.path.join(folder, name), "wb") as handle:
                handle.write(pdf(w, h, draw(w, h)))
            files[paper] = name
        manifest.append({"id": tid, "title": title, "systemImage": symbol, "files": files})
    write_json(os.path.join(folder, "templates.json"), manifest)
    write_json(os.path.join(folder, "plugin.json"), PAPER_TEMPLATES)


def build_fonts():
    write_json(os.path.join(ROOT, "signature-fonts", "plugin.json"), SIGNATURE_FONTS)


def build_index():
    plugins = []
    for plugin_id in sorted(os.listdir(ROOT)):
        folder = os.path.join(ROOT, plugin_id)
        manifest_path = os.path.join(folder, "plugin.json")
        if not os.path.isfile(manifest_path):
            continue
        with open(manifest_path) as handle:
            manifest = json.load(handle)
        files = []
        for directory, _, names in os.walk(folder):
            for name in sorted(names):
                full = os.path.join(directory, name)
                relative = os.path.relpath(full, folder).replace(os.sep, "/")
                with open(full, "rb") as handle:
                    data = handle.read()
                files.append({"path": relative, "size": len(data), "sha256": hashlib.sha256(data).hexdigest()})
        files.sort(key=lambda item: item["path"])
        manifest["files"] = files
        manifest["size"] = sum(item["size"] for item in files)
        plugins.append(manifest)
    write_json(os.path.join(ROOT, "index.json"), {"format": 1, "plugins": plugins})
    for plugin in plugins:
        print(f"{plugin['id']}: {len(plugin['files'])} files, {plugin['size'] / 1024:.0f} KB")


if __name__ == "__main__":
    build_fonts()
    build_stamps()
    build_templates()
    build_index()
