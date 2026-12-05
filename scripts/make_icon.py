"""Draws the app icon and writes Support/AppIcon.png plus the Xcode asset catalog.

A light glass tile with a bold K made of three overlapping ribbons in
blue-violet, pink-orange and amber-green gradients, with a folded page
corner at the top right.
Run with Pillow installed: python3 scripts/make_icon.py
"""
import json
import math
import os

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCALE = 3                      # supersampling factor
S = 1024 * SCALE


def s(v):
    return int(round(v * SCALE))


def vertical_gradient(size, stops):
    """stops: list of (position 0...1, (r, g, b, a))."""
    w, h = size
    column = Image.new("RGBA", (1, h))
    px = column.load()
    for y in range(h):
        t = y / (h - 1)
        for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
            if p0 <= t <= p1:
                f = 0 if p1 == p0 else (t - p0) / (p1 - p0)
                px[0, y] = tuple(int(c0[i] + (c1[i] - c0[i]) * f) for i in range(4))
                break
    return column.resize((w, h))


def rounded_polygon(vertices, radius, steps=24):
    """Closed polyline through `vertices` with each corner rounded."""
    points = []
    n = len(vertices)
    for i in range(n):
        prev, cur, nxt = vertices[i - 1], vertices[i], vertices[(i + 1) % n]
        v1 = (prev[0] - cur[0], prev[1] - cur[1])
        v2 = (nxt[0] - cur[0], nxt[1] - cur[1])
        l1, l2 = math.hypot(*v1), math.hypot(*v2)
        u1, u2 = (v1[0] / l1, v1[1] / l1), (v2[0] / l2, v2[1] / l2)
        angle = math.acos(max(-1, min(1, u1[0] * u2[0] + u1[1] * u2[1])))
        r = min(radius, l1 / 2.2, l2 / 2.2)
        d = r / math.tan(angle / 2)
        a = (cur[0] + u1[0] * d, cur[1] + u1[1] * d)
        b = (cur[0] + u2[0] * d, cur[1] + u2[1] * d)
        # Quadratic Bezier from a to b with the vertex as control point.
        for k in range(steps + 1):
            t = k / steps
            x = (1 - t) ** 2 * a[0] + 2 * (1 - t) * t * cur[0] + t ** 2 * b[0]
            y = (1 - t) ** 2 * a[1] + 2 * (1 - t) * t * cur[1] + t ** 2 * b[1]
            points.append((x, y))
    return points


def page_vertices(cx, cy, w, h, fold):
    left, top, right, bottom = cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2
    return [(left, top), (right - fold, top), (right, top + fold), (right, bottom), (left, bottom)]


def linear_gradient(size, start, end, stops):
    """Gradient along the line from `start` to `end` (pixel coordinates)."""
    w, h = size
    small = 256
    sx, sy = w / small, h / small
    img = Image.new("RGBA", (small, small))
    px = img.load()
    x0, y0 = start[0] / sx, start[1] / sy
    x1, y1 = end[0] / sx, end[1] / sy
    dx, dy = x1 - x0, y1 - y0
    length = dx * dx + dy * dy
    for y in range(small):
        for x in range(small):
            t = max(0.0, min(1.0, ((x - x0) * dx + (y - y0) * dy) / length))
            for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
                if p0 <= t <= p1:
                    f = 0 if p1 == p0 else (t - p0) / (p1 - p0)
                    px[x, y] = tuple(int(c0[i] + (c1[i] - c0[i]) * f) for i in range(4))
                    break
    return img.resize((w, h), Image.BICUBIC)


def ribbon_mask(a, b, width):
    """A thick line from a to b with round caps."""
    mask = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(mask)
    d.line([a, b], fill=255, width=width)
    r = width / 2
    for (x, y) in (a, b):
        d.ellipse((x - r, y - r, x + r, y + r), fill=255)
    return mask


canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
body = (s(100), s(100), s(924), s(924))
radius = s(185)

tile_mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(tile_mask).rounded_rectangle(body, radius=radius, fill=255)

# Folded corner: cut the top-right corner off the tile and draw the flap.
fold = s(200)
cut = Image.new("L", (S, S), 0)
ImageDraw.Draw(cut).polygon([(body[2] - fold, body[1] - s(2)), (body[2] + s(2), body[1] - s(2)), (body[2] + s(2), body[1] + fold)], fill=255)
tile_mask = ImageChops.subtract(tile_mask, cut)

# Drop shadow under the tile.
shadow = Image.new("RGBA", (S, S), (20, 24, 60, 255))
shadow.putalpha(ImageChops.offset(tile_mask, 0, s(14)).filter(ImageFilter.GaussianBlur(s(18))).point(lambda v: int(v * 0.45)))
canvas.alpha_composite(shadow)

# Frosted white glass with a cool tint toward the bottom.
glass = vertical_gradient((S, S), [(0.0, (255, 255, 255, 255)), (0.55, (244, 246, 252, 255)), (1.0, (226, 231, 244, 255))])
canvas.paste(glass, (0, 0), tile_mask)

# Soft colored glow behind the letter, as if light passes through the glass.
glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
gd = ImageDraw.Draw(glow)
gd.ellipse((s(180), s(220), s(620), s(700)), fill=(90, 110, 255, 70))
gd.ellipse((s(430), s(160), s(860), s(560)), fill=(255, 90, 140, 55))
gd.ellipse((s(440), s(470), s(860), s(880)), fill=(255, 190, 60, 55))
glow = glow.filter(ImageFilter.GaussianBlur(s(90)))
glow.putalpha(ImageChops.multiply(glow.getchannel("A"), tile_mask))
canvas.alpha_composite(glow)

# Rim light around the tile.
rim = Image.new("L", (S, S), 0)
ImageDraw.Draw(rim).rounded_rectangle(body, radius=radius, outline=255, width=s(4))
rim = ImageChops.multiply(rim, tile_mask)
rim_color = Image.new("RGBA", (S, S), (200, 208, 230, 255))
rim_color.putalpha(rim.point(lambda a: int(a * 0.8)))
canvas.alpha_composite(rim_color)

# The page flap, shaded like the back of the sheet, with a shadow on the tile.
flap = [(body[2] - fold, body[1]), (body[2], body[1] + fold), (body[2] - fold, body[1] + fold)]
flap_shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(flap_shadow).polygon([(x - s(6), y + s(10)) for x, y in flap], fill=(30, 40, 90, 90))
flap_shadow = flap_shadow.filter(ImageFilter.GaussianBlur(s(14)))
flap_shadow.putalpha(ImageChops.multiply(flap_shadow.getchannel("A"), tile_mask))
canvas.alpha_composite(flap_shadow)
flap_mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(flap_mask).polygon(rounded_polygon(flap, s(22)), fill=255)
flap_fill = linear_gradient((S, S), (body[2] - fold, body[1] + fold), (body[2] - fold / 2, body[1] + fold / 2),
                            [(0.0, (206, 214, 236, 255)), (1.0, (246, 248, 253, 255))])
canvas.paste(flap_fill, (0, 0), flap_mask)

# The K: a stem and two ribbons that overlap it.
width = s(132)
stem_top, stem_bottom = (s(352), s(282)), (s(352), s(742))
arm = ((s(430), s(548)), (s(668), s(296)))
leg = ((s(500), s(520)), (s(690), s(742)))
ribbons = [
    (leg, ((s(500), s(520)), (s(690), s(742))), [(0.0, (255, 176, 32, 255)), (1.0, (46, 204, 113, 255))]),
    (arm, ((s(430), s(548)), (s(668), s(296))), [(0.0, (255, 64, 129, 255)), (1.0, (255, 140, 60, 255))]),
    ((stem_top, stem_bottom), ((s(352), s(282)), (s(352), s(742))), [(0.0, (124, 77, 255, 255)), (1.0, (37, 99, 235, 255))]),
]
for (a, b), (g0, g1), stops in ribbons:
    mask = ribbon_mask(a, b, width)
    # Shadow under each ribbon so the overlaps read as layers.
    layer_shadow = Image.new("RGBA", (S, S), (25, 30, 80, 255))
    layer_shadow.putalpha(mask.filter(ImageFilter.GaussianBlur(s(16))).point(lambda v: int(v * 0.35)))
    canvas.alpha_composite(layer_shadow, (0, s(10)))
    fill = linear_gradient((S, S), g0, g1, stops)
    fill.putalpha(mask.point(lambda v: int(v * 0.96)))
    canvas.alpha_composite(fill)
    # Glassy highlight along the top edge of the ribbon.
    highlight = ImageChops.subtract(mask, ImageChops.offset(mask, 0, s(14)))
    shine = Image.new("RGBA", (S, S), (255, 255, 255, 255))
    shine.putalpha(highlight.filter(ImageFilter.GaussianBlur(s(4))).point(lambda v: int(v * 0.45)))
    canvas.alpha_composite(shine)

icon = canvas.resize((1024, 1024), Image.LANCZOS)
support = os.path.join(ROOT, "Support")
icon.save(os.path.join(support, "AppIcon.png"))

# Xcode asset catalog with every macOS size.
catalog = os.path.join(support, "Assets.xcassets")
iconset = os.path.join(catalog, "AppIcon.appiconset")
os.makedirs(iconset, exist_ok=True)
with open(os.path.join(catalog, "Contents.json"), "w") as f:
    json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)
images = []
for points in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        pixels = points * scale
        name = f"icon_{points}x{points}{'@2x' if scale == 2 else ''}.png"
        icon.resize((pixels, pixels), Image.LANCZOS).save(os.path.join(iconset, name))
        images.append({"filename": name, "idiom": "mac", "scale": f"{scale}x", "size": f"{points}x{points}"})
with open(os.path.join(iconset, "Contents.json"), "w") as f:
    json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, f, indent=2)
print("wrote", os.path.join(support, "AppIcon.png"))
