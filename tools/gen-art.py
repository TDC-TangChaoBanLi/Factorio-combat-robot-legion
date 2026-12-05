#!/usr/bin/env python3
r"""Generate every hand-made CRO-TDC sprite with Pillow (no external art files).

Outputs
-------
graphics/icons/*.png              item / entity / technology / GUI icons
graphics/entity/drone-port/*.png  the 2x2 drone port picture + shadow
graphics/generated-manifest.txt   list of generated files (checked by check-assets.ps1)
.harness/art-preview/sheet.png    contact sheet for humans (not shipped)

Everything is drawn procedurally on a 4x supersampled canvas and downsampled
with Lanczos, so the result is crisp at 32 / 64 / 256 px.

Usage
-----
    powershell -ExecutionPolicy Bypass -File tools\gen-art.ps1
or directly
    .harness\tools\pyenv\Scripts\python.exe tools\gen-art.py
"""

from __future__ import annotations

import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
ICON_DIR = ROOT / "graphics" / "icons"
ENTITY_DIR = ROOT / "graphics" / "entity" / "drone-port"
PREVIEW_DIR = ROOT / ".harness" / "art-preview"
MANIFEST = ROOT / "graphics" / "generated-manifest.txt"

SS = 4  # supersampling factor
LANCZOS = Image.Resampling.LANCZOS

# ---------------------------------------------------------------- palette
BASE_TOP = (48, 53, 62)
BASE_BOTTOM = (24, 27, 33)
BASE_EDGE = (15, 17, 21)
STEEL = (204, 214, 224)
STEEL_MID = (150, 162, 176)
STEEL_DARK = (92, 103, 116)
WHITE = (238, 243, 248)

ACCENT = {
    "blue": (74, 163, 255),
    "violet": (176, 107, 255),
    "orange": (240, 180, 90),
    "red": (255, 107, 107),
    "green": (111, 191, 115),
    "cyan": (89, 193, 214),
    "gold": (232, 200, 92),
}

GENERATED: list[str] = []


# ---------------------------------------------------------------- helpers
def _rgba(color, alpha=255):
    if len(color) == 4:
        return color
    return (color[0], color[1], color[2], alpha)


def mix(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def rounded_mask(size, box, radius):
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=radius, fill=255)
    return mask


def vertical_gradient(size, top, bottom):
    column = Image.new("RGBA", (1, size))
    for y in range(size):
        t = y / max(1, size - 1)
        column.putpixel((0, y), _rgba(mix(top, bottom, t)))
    return column.resize((size, size), Image.NEAREST)


def plate(size, accent, margin=0.055, radius=0.17, grid=True):
    """Dark rounded plate used by item / tech / GUI icons."""
    s = size * SS
    m = int(s * margin)
    r = int(s * radius)
    box = (m, m, s - m - 1, s - m - 1)
    mask = rounded_mask(s, box, r)

    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    img.alpha_composite(Image.composite(vertical_gradient(s, BASE_TOP, BASE_BOTTOM),
                                        Image.new("RGBA", (s, s), (0, 0, 0, 0)), mask))

    # inner grid, clipped to the plate
    if grid:
        layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        step = s / 8.0
        for i in range(1, 8):
            x = int(step * i)
            d.line([(x, m), (x, s - m)], fill=(255, 255, 255, 16), width=max(1, SS // 2))
            d.line([(m, x), (s - m, x)], fill=(255, 255, 255, 16), width=max(1, SS // 2))
        layer.putalpha(Image.composite(layer.getchannel("A"),
                                       Image.new("L", (s, s), 0), mask))
        img.alpha_composite(layer)

    d = ImageDraw.Draw(img)
    # bevel: outer dark edge, accent rim, inner highlight
    d.rounded_rectangle(box, radius=r, outline=_rgba(BASE_EDGE), width=max(2, int(s * 0.012)))
    inset = max(1, int(s * 0.012))
    rim = (box[0] + inset, box[1] + inset, box[2] - inset, box[3] - inset)
    d.rounded_rectangle(rim, radius=max(2, r - inset), outline=_rgba(accent, 235),
                        width=max(1, int(s * 0.011)))
    hi = (rim[0] + inset, rim[1] + inset, rim[2] - inset, rim[3] - inset)
    d.rounded_rectangle(hi, radius=max(2, r - 2 * inset), outline=(255, 255, 255, 46),
                        width=max(1, SS // 2))
    return img


def glow(layer, color, radius, alpha=140):
    """A soft coloured halo drawn underneath a glyph layer."""
    blur = layer.filter(ImageFilter.GaussianBlur(radius))
    flat = Image.new("RGBA", layer.size, (0, 0, 0, 0))
    flat.paste(_rgba(color), (0, 0, layer.size[0], layer.size[1]),
               blur.getchannel("A").point(lambda v: min(255, int(v * alpha / 255))))
    return flat


def finish(img, size):
    return img.resize((size, size), LANCZOS)


def save_icon(name, img, size):
    ICON_DIR.mkdir(parents=True, exist_ok=True)
    path = ICON_DIR / name
    finish(img, size).save(path)
    GENERATED.append(f"graphics/icons/{name}")


def save_entity(name, img, size):
    ENTITY_DIR.mkdir(parents=True, exist_ok=True)
    path = ENTITY_DIR / name
    finish(img, size).save(path)
    GENERATED.append(f"graphics/entity/drone-port/{name}")


# ---------------------------------------------------------------- glyphs
def drone_glyph(s, accent, guns=0, scale=0.30, body_only=False):
    layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    c = s / 2.0
    R = s * scale

    if not body_only:
        # six legs with foot pads
        for angle in (30, 90, 150, 210, 270, 330):
            rad = math.radians(angle)
            x1 = c + math.cos(rad) * R * 0.62
            y1 = c + math.sin(rad) * R * 0.62
            x2 = c + math.cos(rad) * R * 1.02
            y2 = c + math.sin(rad) * R * 1.02
            d.line([(x1, y1), (x2, y2)], fill=_rgba(STEEL_DARK, 255),
                   width=max(2, int(s * 0.022)))
            for dx, dy in ((x2, y2),):
                fr = max(2, int(s * 0.017))
                d.ellipse([dx - fr, dy - fr, dx + fr, dy + fr],
                          fill=_rgba(STEEL_MID, 255))

    # hexagonal chassis
    hexagon = []
    for i in range(6):
        rad = math.radians(60 * i - 30)
        hexagon.append((c + math.cos(rad) * R * 0.98, c + math.sin(rad) * R * 0.98))
    d.polygon(hexagon, fill=_rgba(STEEL_MID, 255), outline=_rgba(STEEL_DARK, 255))
    inner = [(c + (x - c) * 0.62, c + (y - c) * 0.62) for x, y in hexagon]
    d.polygon(inner, fill=_rgba((226, 234, 242), 255))

    # core
    core = R * 0.46
    d.ellipse([c - core, c - core, c + core, c + core], fill=_rgba(accent, 255))
    d.ellipse([c - core * 0.46, c - core * 0.46, c + core * 0.46, c + core * 0.46],
              fill=_rgba(WHITE, 235))

    # gun barrels pointing right
    if guns:
        bw = max(2, int(s * 0.030))
        bl = R * (0.55 + 0.16 * guns)
        for i in range(guns):
            off = (i - (guns - 1) / 2.0) * s * 0.052
            y = c + off
            d.rounded_rectangle([c + R * 0.55, y - bw / 2, c + R * 0.55 + bl, y + bw / 2],
                                radius=bw // 2, fill=_rgba(STEEL, 255),
                                outline=_rgba(STEEL_DARK, 255))
    return layer


def capsule_glyph(s, accent, scale=1.0):
    layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    w = s * 0.32 * scale
    h = s * 0.64 * scale
    x0, y0 = (s - w) / 2.0, (s - h) / 2.0
    x1, y1 = x0 + w, y0 + h
    r = w / 2.0
    d.rounded_rectangle([x0, y0, x1, y1], radius=r, fill=_rgba(STEEL_MID, 255),
                        outline=_rgba(STEEL_DARK, 255), width=max(2, int(s * 0.018)))
    # metal top cap
    d.rounded_rectangle([x0 + w * 0.16, y0 + h * 0.06, x1 - w * 0.16, y0 + h * 0.24],
                        radius=r * 0.6, fill=_rgba(STEEL, 255))
    # accent window band
    d.rounded_rectangle([x0 + w * 0.16, y0 + h * 0.36, x1 - w * 0.16, y0 + h * 0.56],
                        radius=r * 0.4, fill=_rgba(accent, 255))
    d.rounded_rectangle([x0 + w * 0.30, y0 + h * 0.40, x1 - w * 0.30, y0 + h * 0.44],
                        radius=r * 0.2, fill=_rgba(WHITE, 220))
    # bottom nozzle
    d.polygon([(x0 + w * 0.28, y1 - 2), (x1 - w * 0.28, y1 - 2),
               (x1 - w * 0.40, y1 + h * 0.09), (x0 + w * 0.40, y1 + h * 0.09)],
              fill=_rgba(STEEL_DARK, 255))
    return layer


def gun_glyph(s, kind, accent):
    layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    c = s / 2.0

    if kind == "mg":
        # receiver
        d.rounded_rectangle([c - s * 0.32, c - s * 0.10, c + s * 0.06, c + s * 0.10],
                            radius=s * 0.03, fill=_rgba(STEEL_MID, 255),
                            outline=_rgba(STEEL_DARK, 255), width=max(2, int(s * 0.02)))
        # magazine
        d.rounded_rectangle([c - s * 0.20, c + s * 0.10, c - s * 0.06, c + s * 0.28],
                            radius=s * 0.02, fill=_rgba(STEEL_DARK, 255))
        # twin barrels
        for y in (-s * 0.045, s * 0.045):
            d.rounded_rectangle([c + s * 0.04, c + y - s * 0.026,
                                 c + s * 0.36, c + y + s * 0.026],
                                radius=s * 0.02, fill=_rgba(STEEL, 255))
            d.rectangle([c + s * 0.36, c + y - s * 0.038,
                         c + s * 0.40, c + y + s * 0.038], fill=_rgba(accent, 255))
    elif kind == "laser":
        # emitter body
        d.rounded_rectangle([c - s * 0.34, c - s * 0.16, c - s * 0.02, c + s * 0.16],
                            radius=s * 0.05, fill=_rgba(STEEL_MID, 255),
                            outline=_rgba(STEEL_DARK, 255), width=max(2, int(s * 0.02)))
        # lens
        lens = s * 0.115
        d.ellipse([c - s * 0.02 - lens, c - lens, c - s * 0.02 + lens, c + lens],
                  fill=_rgba(accent, 255), outline=_rgba(WHITE, 200),
                  width=max(2, int(s * 0.015)))
        # beam
        d.polygon([(c + s * 0.10, c - s * 0.10), (c + s * 0.46, c - s * 0.26),
                   (c + s * 0.46, c + s * 0.26), (c + s * 0.10, c + s * 0.10)],
                  fill=_rgba(accent, 110))
        d.line([(c + s * 0.10, c), (c + s * 0.46, c)], fill=_rgba(WHITE, 220),
               width=max(2, int(s * 0.018)))
    else:  # arc
        # coil rings
        for i, rr in enumerate((0.30, 0.23, 0.16)):
            box = [c - s * rr, c - s * rr, c + s * rr, c + s * rr]
            d.arc(box, start=200, end=430, fill=_rgba(STEEL_MID, 235),
                  width=max(2, int(s * 0.035)))
        # lightning bolt
        bolt = [(c + s * 0.10, c - s * 0.30), (c - s * 0.10, c + s * 0.02),
                (c + s * 0.02, c + s * 0.02), (c - s * 0.08, c + s * 0.32),
                (c + s * 0.16, c - s * 0.04), (c + s * 0.03, c - s * 0.04)]
        d.polygon(bolt, fill=_rgba(accent, 255), outline=_rgba(WHITE, 200))
        # emitter electrodes
        for sx in (-1, 1):
            d.ellipse([c + sx * s * 0.30 - s * 0.06, c - s * 0.06,
                       c + sx * s * 0.30 + s * 0.06, c + s * 0.06],
                      fill=_rgba(STEEL, 255))
    return layer


def mode_glyph(s, mode, accent):
    layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    c = s / 2.0
    w = max(2, int(s * 0.075))

    if mode == "follow":
        # small drone + arrow chasing it
        for angle in (90, 210, 330):
            rad = math.radians(angle)
            d.line([(c + s * 0.12 + math.cos(rad) * s * 0.10,
                     c - s * 0.10 + math.sin(rad) * s * 0.10),
                    (c + s * 0.12 + math.cos(rad) * s * 0.19,
                     c - s * 0.10 + math.sin(rad) * s * 0.19)],
                   fill=_rgba(STEEL_DARK, 255), width=w // 2)
        d.ellipse([c + s * 0.02, c - s * 0.20, c + s * 0.22, c + s * 0.00],
                  fill=_rgba(STEEL, 255))
        d.ellipse([c + s * 0.08, c - s * 0.16, c + s * 0.16, c - s * 0.08],
                  fill=_rgba(accent, 255))
        # arrow from lower-left
        d.line([(c - s * 0.30, c + s * 0.22), (c - s * 0.06, c + s * 0.06)],
               fill=_rgba(STEEL, 255), width=w)
        d.polygon([(c - s * 0.02, c + s * 0.02), (c - s * 0.20, c + s * 0.04),
                   (c - s * 0.06, c + s * 0.18)], fill=_rgba(accent, 255))

    elif mode == "defend":
        shield = [(c, c - s * 0.30), (c + s * 0.25, c - s * 0.18),
                  (c + s * 0.18, c + s * 0.12), (c, c + s * 0.30),
                  (c - s * 0.18, c + s * 0.12), (c - s * 0.25, c - s * 0.18)]
        d.polygon(shield, fill=_rgba(STEEL, 255), outline=_rgba(STEEL_DARK, 255))
        d.polygon([(c, c - s * 0.22), (c + s * 0.17, c - s * 0.13),
                   (c + s * 0.12, c + s * 0.08), (c, c + s * 0.20),
                   (c - s * 0.12, c + s * 0.08), (c - s * 0.17, c - s * 0.13)],
                  fill=_rgba(mix(STEEL, accent, 0.35), 255))
        d.line([(c - s * 0.08, c + s * 0.00), (c - s * 0.01, c + s * 0.07),
                (c + s * 0.10, c - s * 0.08)], fill=_rgba(WHITE, 240), width=w)

    elif mode == "attack":
        r = s * 0.28
        d.ellipse([c - r, c - r, c + r, c + r], outline=_rgba(STEEL, 255), width=w)
        for sx, sy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            d.line([(c + sx * s * 0.34, c + sy * s * 0.34),
                    (c + sx * s * 0.20, c + sy * s * 0.20)],
                   fill=_rgba(STEEL, 255), width=w)
        d.ellipse([c - s * 0.055, c - s * 0.055, c + s * 0.055, c + s * 0.055],
                  fill=_rgba(accent, 255), outline=_rgba(WHITE, 220))

    elif mode == "patrol":
        pts = [(c - s * 0.28, c + s * 0.18), (c - s * 0.06, c - s * 0.10),
               (c + s * 0.26, c - s * 0.24)]
        # dashed path
        for i in range(len(pts) - 1):
            x1, y1 = pts[i]
            x2, y2 = pts[i + 1]
            steps = 6
            for k in range(0, steps, 2):
                t0, t1 = k / steps, (k + 1) / steps
                d.line([(x1 + (x2 - x1) * t0, y1 + (y2 - y1) * t0),
                        (x1 + (x2 - x1) * t1, y1 + (y2 - y1) * t1)],
                       fill=_rgba(STEEL_MID, 255), width=max(2, w // 2))
        for i, (x, y) in enumerate(pts):
            rr = s * (0.075 if i != 0 else 0.065)
            d.ellipse([x - rr, y - rr, x + rr, y + rr],
                      fill=_rgba(accent if i else STEEL, 255),
                      outline=_rgba(WHITE, 160))
        d.polygon([(c + s * 0.30, c - s * 0.30), (c + s * 0.30, c - s * 0.15),
                   (c + s * 0.17, c - s * 0.225)], fill=_rgba(accent, 255))

    elif mode == "recall":
        box = [c - s * 0.26, c - s * 0.26, c + s * 0.26, c + s * 0.26]
        d.arc(box, start=200, end=470, fill=_rgba(STEEL, 255), width=w)
        tip = math.radians(200)
        tx, ty = c + math.cos(tip) * s * 0.26, c + math.sin(tip) * s * 0.26
        d.polygon([(tx - s * 0.10, ty - s * 0.02), (tx + s * 0.10, ty - s * 0.02),
                   (tx, ty - s * 0.15)], fill=_rgba(accent, 255))
        d.ellipse([c - s * 0.09, c - s * 0.09, c + s * 0.09, c + s * 0.09],
                  fill=_rgba(STEEL, 255))
        d.ellipse([c - s * 0.045, c - s * 0.045, c + s * 0.045, c + s * 0.045],
                  fill=_rgba(accent, 255))
    return layer


def pad_glyph(s, accent):
    """Drone-port landing pad glyph used by the item/tech icons."""
    layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    c = s / 2.0
    # pad body
    d.rounded_rectangle([c - s * 0.34, c - s * 0.30, c + s * 0.34, c + s * 0.30],
                        radius=s * 0.06, fill=_rgba(STEEL_MID, 255),
                        outline=_rgba(STEEL_DARK, 255), width=max(2, int(s * 0.02)))
    # inner recessed pad
    d.rounded_rectangle([c - s * 0.26, c - s * 0.22, c + s * 0.26, c + s * 0.22],
                        radius=s * 0.04, fill=_rgba((40, 44, 52), 255),
                        outline=_rgba(accent, 230), width=max(2, int(s * 0.016)))
    # chevrons pointing inwards
    for sx, sy in ((-1, 0), (1, 0), (0, -1), (0, 1)):
        px, py = c + sx * s * 0.20, c + sy * s * 0.17
        if sx:
            d.polygon([(px, py - s * 0.05), (px + sx * s * 0.06, py),
                       (px, py + s * 0.05)], fill=_rgba(accent, 255))
        else:
            d.polygon([(px - s * 0.05, py), (px, py + sy * s * 0.06),
                       (px + s * 0.05, py)], fill=_rgba(accent, 255))
    # parked drone
    drone = drone_glyph(s, accent, guns=0, scale=0.135)
    layer.alpha_composite(drone)
    return layer


# ---------------------------------------------------------------- icon builders
def scaled_glyph(glyph_fn, s, zoom):
    if zoom <= 1.0001:
        return glyph_fn(s)
    big = int(s * zoom)
    layer = glyph_fn(big)
    off = (big - s) // 2
    return layer.crop((off, off, off + s, off + s))


def icon_with_glyph(size, accent, glyph_fn, margin=0.055, zoom=1.0, grid=True):
    img = plate(size, accent, margin=margin, grid=grid)
    s = img.size[0]
    layer = scaled_glyph(glyph_fn, s, zoom)
    img.alpha_composite(glow(layer, accent, max(2, int(s * 0.012)), 120))
    img.alpha_composite(layer)
    return img


def capacity_glyph(s, tier, accent, infinite=False):
    layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    c = s / 2.0
    rr = s * 0.24
    segments = 6
    lit = segments if infinite else min(segments, max(1, tier))
    for i in range(segments):
        a0 = -90 + i * (360 / segments)
        box = [c - rr, c - rr, c + rr, c + rr]
        color = accent if i < lit else (86, 94, 106)
        d.arc(box, start=a0 + 6, end=a0 + 360 / segments - 6,
              fill=_rgba(color, 255), width=max(3, int(s * 0.045)))
    if infinite:
        # infinity mark
        for sx in (-1, 1):
            box = [c + sx * s * 0.115 - s * 0.115, c - s * 0.10,
                   c + sx * s * 0.115 + s * 0.115, c + s * 0.10]
            d.arc(box, start=0, end=360, fill=_rgba(STEEL, 255),
                  width=max(2, int(s * 0.035)))
    else:
        # tier pips
        for i in range(tier):
            x = c + (i - (tier - 1) / 2.0) * s * 0.075
            d.rounded_rectangle([x - s * 0.022, c - s * 0.05,
                                 x + s * 0.022, c + s * 0.05],
                                radius=s * 0.012, fill=_rgba(accent, 255))
    # small drone in the middle
    layer.alpha_composite(drone_glyph(s, accent, guns=0, scale=0.085))
    return layer


def upgrade_glyph(s, level, accent):
    layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    c = s / 2.0
    # stacked chevrons
    for i in range(level):
        y = c + s * 0.10 - i * s * 0.17
        color = accent if i == 0 else STEEL_MID
        d.line([(c - s * 0.22, y + s * 0.07), (c, y - s * 0.09), (c + s * 0.22, y + s * 0.07)],
               fill=_rgba(color, 255), width=max(3, int(s * 0.055)), joint="curve")
    # level bar
    for i in range(level):
        x = c + (i - (level - 1) / 2.0) * s * 0.085
        d.rounded_rectangle([x - s * 0.021, c + s * 0.22,
                             x + s * 0.021, c + s * 0.31],
                            radius=s * 0.011, fill=_rgba(accent, 255))
    return layer


def commander_glyph(s, accent):
    """Handheld remote control with an antenna and signal arcs."""
    layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    c = s / 2.0
    # body (slightly tilted look via rounded rects)
    d.rounded_rectangle([c - s * 0.26, c - s * 0.02, c + s * 0.10, c + s * 0.32],
                        radius=s * 0.055, fill=_rgba(STEEL_MID, 255),
                        outline=_rgba(STEEL_DARK, 255), width=max(2, int(s * 0.022)))
    # screen
    d.rounded_rectangle([c - s * 0.19, c + s * 0.06, c + s * 0.03, c + s * 0.17],
                        radius=s * 0.02, fill=_rgba((30, 33, 39), 255),
                        outline=_rgba(accent, 200), width=max(1, int(s * 0.012)))
    d.line([(c - s * 0.16, c + s * 0.115), (c - s * 0.04, c + s * 0.115)],
           fill=_rgba(accent, 255), width=max(1, int(s * 0.016)))
    # buttons
    for i in range(2):
        x = c - s * 0.17 + i * s * 0.12
        d.ellipse([x - s * 0.028, c + s * 0.225 - s * 0.028,
                   x + s * 0.028, c + s * 0.225 + s * 0.028],
                  fill=_rgba(STEEL, 255), outline=_rgba(STEEL_DARK, 255))
    # antenna
    ax0, ay0 = c + s * 0.03, c + s * 0.0
    ax1, ay1 = c + s * 0.20, c - s * 0.30
    d.line([(ax0, ay0), (ax1, ay1)], fill=_rgba(STEEL, 255),
           width=max(2, int(s * 0.026)))
    d.ellipse([ax1 - s * 0.045, ay1 - s * 0.045, ax1 + s * 0.045, ay1 + s * 0.045],
              fill=_rgba(accent, 255), outline=_rgba(WHITE, 190))
    # signal arcs
    for k in range(3):
        rr = s * (0.11 + k * 0.075)
        d.arc([ax1 - rr, ay1 - rr, ax1 + rr, ay1 + rr], start=280, end=360,
              fill=_rgba(accent, 220 - k * 50), width=max(2, int(s * 0.018)))
    return layer


def port_tech_glyph(s, accent):
    return pad_glyph(s, accent)


def minimap_glyph(s, accent):
    """Top-down silhouette for the minimap (no plate)."""
    layer = drone_glyph(s, accent, guns=0, scale=0.44)
    return layer


# ---------------------------------------------------------------- port entity
def port_picture(size=128):
    s = size * SS
    c = s / 2.0
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    body = (int(s * 0.02), int(s * 0.02), int(s * 0.98), int(s * 0.98))
    mask = rounded_mask(s, body, int(s * 0.10))
    img.alpha_composite(Image.composite(vertical_gradient(s, (58, 64, 74), (28, 31, 37)),
                                        Image.new("RGBA", (s, s), (0, 0, 0, 0)), mask))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle(body, radius=int(s * 0.10), outline=_rgba((12, 14, 18), 255),
                        width=max(2, int(s * 0.014)))
    bevel = (body[0] + int(s * 0.012), body[1] + int(s * 0.012),
             body[2] - int(s * 0.012), body[3] - int(s * 0.012))
    d.rounded_rectangle(bevel, radius=int(s * 0.095), outline=_rgba((92, 102, 114), 210),
                        width=max(1, int(s * 0.008)))
    top = (bevel[0] + int(s * 0.010), bevel[1] + int(s * 0.010),
           bevel[2] - int(s * 0.010), bevel[3] - int(s * 0.010))
    d.rounded_rectangle(top, radius=int(s * 0.09), outline=(255, 255, 255, 38),
                        width=max(1, int(s * 0.006)))

    # corner bolts + brackets
    for px in (0.085, 0.915):
        for py in (0.085, 0.915):
            cx, cy = s * px, s * py
            r = s * 0.034
            d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=_rgba((78, 86, 98), 255),
                      outline=_rgba((14, 16, 20), 255), width=max(1, int(s * 0.007)))
            r2 = s * 0.016
            d.ellipse([cx - r2, cy - r2, cx + r2, cy + r2],
                      fill=_rgba((170, 180, 192), 255))
            # L bracket pointing to the centre
            sx = 1 if px < 0.5 else -1
            sy = 1 if py < 0.5 else -1
            d.line([(cx + sx * s * 0.045, cy), (cx + sx * s * 0.085, cy)],
                   fill=_rgba((150, 160, 172), 230), width=max(2, int(s * 0.010)))
            d.line([(cx, cy + sy * s * 0.045), (cx, cy + sy * s * 0.085)],
                   fill=_rgba((150, 160, 172), 230), width=max(2, int(s * 0.010)))

    # side vents
    for side in (-1, 1):
        for k in range(3):
            y = s * (0.38 + k * 0.045)
            x0 = c + side * s * 0.415
            d.line([(x0, y), (x0 + side * s * 0.045, y)],
                   fill=_rgba((110, 120, 132), 220), width=max(1, int(s * 0.008)))

    # hazard stripes on the bottom edge
    stripe_h = int(s * 0.055)
    y0 = int(s * 0.86)
    clip = Image.new("L", (s, s), 0)
    ImageDraw.Draw(clip).rectangle([int(s * 0.06), y0, int(s * 0.94), y0 + stripe_h], fill=255)
    stripe_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    sd = ImageDraw.Draw(stripe_layer)
    sd.rectangle([int(s * 0.06), y0, int(s * 0.94), y0 + stripe_h],
                 fill=_rgba((26, 28, 32), 220))
    step = s * 0.075
    x = s * 0.04
    while x < s:
        sd.polygon([(x, y0 + stripe_h), (x + step * 0.5, y0),
                    (x + step, y0), (x + step * 0.5, y0 + stripe_h)],
                   fill=_rgba((226, 186, 74), 235))
        x += step
    stripe_layer.putalpha(Image.composite(stripe_layer.getchannel("A"),
                                          Image.new("L", (s, s), 0), clip))
    img.alpha_composite(stripe_layer)

    # inner recessed frame around the landing circle
    frame_box = [c - s * 0.36, c - s * 0.36, c + s * 0.36, c + s * 0.36]
    d.rounded_rectangle(frame_box, radius=int(s * 0.05),
                        outline=_rgba((120, 130, 142), 210), width=max(1, int(s * 0.008)))
    inner_box = (frame_box[0] + s * 0.012, frame_box[1] + s * 0.012,
                 frame_box[2] - s * 0.012, frame_box[3] - s * 0.012)
    d.rounded_rectangle(inner_box, radius=int(s * 0.045),
                        outline=(0, 0, 0, 90), width=max(1, int(s * 0.006)))

    # landing circle
    R = s * 0.315
    circle = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    cd = ImageDraw.Draw(circle)
    cd.ellipse([c - R, c - R, c + R, c + R], fill=_rgba((30, 33, 39), 255),
               outline=_rgba(ACCENT["cyan"], 255), width=max(2, int(s * 0.012)))
    for i in range(12):
        a0 = i * 30
        cd.arc([c - R * 0.86, c - R * 0.86, c + R * 0.86, c + R * 0.86],
               start=a0 + 4, end=a0 + 16, fill=_rgba(ACCENT["cyan"], 150),
               width=max(1, int(s * 0.008)))
    # inward chevrons
    for k in range(4):
        ang = math.radians(45 + 90 * k)
        px = c + math.cos(ang) * R * 0.62
        py = c + math.sin(ang) * R * 0.62
        size_c = s * 0.045
        left = (px - math.cos(ang) * size_c + math.sin(ang) * size_c,
                py - math.sin(ang) * size_c - math.cos(ang) * size_c)
        tip = (px + math.cos(ang) * size_c, py + math.sin(ang) * size_c)
        right = (px - math.cos(ang) * size_c - math.sin(ang) * size_c,
                 py - math.sin(ang) * size_c + math.cos(ang) * size_c)
        cd.polygon([left, tip, right], fill=_rgba((200, 212, 224), 235))
    img.alpha_composite(circle)

    # parked drone silhouette
    glyph = drone_glyph(s, ACCENT["cyan"], guns=0, scale=0.125)
    img.alpha_composite(glow(glyph, ACCENT["cyan"], max(2, int(s * 0.012)), 150))
    img.alpha_composite(glyph)

    # beacon glow at the top
    beacon = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    bd = ImageDraw.Draw(beacon)
    bx, by = c, s * 0.115
    br = s * 0.016
    bd.ellipse([bx - br, by - br, bx + br, by + br], fill=_rgba(ACCENT["cyan"], 255))
    img.alpha_composite(glow(beacon, ACCENT["cyan"], max(2, int(s * 0.02)), 160))
    return img


def port_shadow(width=160, height=80):
    s = max(width, height) * SS
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    pad = int(s * 0.12)
    d.ellipse([pad, pad, s - pad, s - pad], fill=(0, 0, 0, 150))
    img = img.filter(ImageFilter.GaussianBlur(int(s * 0.03)))
    return img.resize((width, height), LANCZOS)


# ---------------------------------------------------------------- main
def build_all():
    # GUI mode icons (32 px)
    mode_specs = [
        ("follow", "cyan"),
        ("defend", "green"),
        ("attack", "red"),
        ("patrol", "orange"),
        ("recall", "violet"),
    ]
    preview = []
    for mode, accent_name in mode_specs:
        accent = ACCENT[accent_name]
        img = icon_with_glyph(32, accent, lambda s, m=mode, a=accent: mode_glyph(s, m, a),
                              margin=0.035, zoom=1.35, grid=False)
        save_icon(f"crot-mode-{mode}.png", img, 32)
        preview.append((f"mode-{mode}", img, 32))

    # drone / capsule / minimap icons (64 px)
    drone_specs = [
        ("defender", "blue", 1),
        ("sentry", "violet", 2),
        ("destroyer", "orange", 3),
    ]
    for model, accent_name, guns in drone_specs:
        accent = ACCENT[accent_name]
        img = icon_with_glyph(64, accent, lambda s, a=accent, g=guns: drone_glyph(s, a, guns=g, scale=0.30))
        save_icon(f"crot-drone-{model}.png", img, 64)
        preview.append((f"drone-{model}", img, 64))

        cap = icon_with_glyph(64, accent, lambda s, a=accent: capsule_glyph(s, a))
        save_icon(f"crot-capsule-{model}.png", cap, 64)
        preview.append((f"capsule-{model}", cap, 64))

        mini = Image.new("RGBA", (64 * SS, 64 * SS), (0, 0, 0, 0))
        g = minimap_glyph(64 * SS, accent)
        mini.alpha_composite(glow(g, accent, max(2, int(64 * SS * 0.012)), 160))
        mini.alpha_composite(g)
        name = "defender-icon.png" if model == "defender" else (
            "sentry-icon.png" if model == "sentry" else "destroyer-icon.png")
        save_icon(name, mini, 64)
        preview.append((f"map-{model}", mini, 64))

    # guns / ammo / commander (64 px)
    gun_specs = [("mg", "gold"), ("laser", "red"), ("arc", "cyan")]
    for kind, accent_name in gun_specs:
        accent = ACCENT[accent_name]
        img = icon_with_glyph(64, accent, lambda s, k=kind, a=accent: gun_glyph(s, k, a))
        save_icon(f"crot-gun-{kind}.png", img, 64)
        preview.append((f"gun-{kind}", img, 64))

    ammo = icon_with_glyph(64, ACCENT["red"],
                           lambda s: capsule_glyph(s, ACCENT["red"], scale=0.9))
    save_icon("crot-ammo-laser.png", ammo, 64)
    preview.append(("ammo-laser", ammo, 64))

    commander = icon_with_glyph(64, ACCENT["gold"],
                                lambda s: commander_glyph(s, ACCENT["gold"]), zoom=1.05)
    save_icon("crot-commander.png", commander, 64)
    preview.append(("commander", commander, 64))

    # port item icon + tech icon
    port_item = icon_with_glyph(64, ACCENT["cyan"], lambda s: pad_glyph(s, ACCENT["cyan"]))
    save_icon("crot-drone-port.png", port_item, 64)
    preview.append(("port-item", port_item, 64))

    port_tech = icon_with_glyph(256, ACCENT["cyan"], lambda s: port_tech_glyph(s, ACCENT["cyan"]))
    save_icon("crot-tech-drone-port.png", port_tech, 256)
    preview.append(("tech-port", port_tech, 256))

    # capacity technologies
    for tier in range(1, 7):
        accent = ACCENT["green"] if tier <= 4 else ACCENT["cyan"]
        img = icon_with_glyph(256, accent,
                              lambda s, t=tier, a=accent: capacity_glyph(s, t, a))
        save_icon(f"crot-capacity-{tier}.png", img, 256)
        preview.append((f"capacity-{tier}", img, 256))

    inf = icon_with_glyph(256, ACCENT["green"],
                          lambda s: capacity_glyph(s, 6, ACCENT["green"], infinite=True))
    save_icon("crot-capacity-inf.png", inf, 256)
    preview.append(("capacity-inf", inf, 256))

    # upgrade technologies
    for level, accent_name in ((2, "blue"), (3, "violet")):
        accent = ACCENT[accent_name]
        img = icon_with_glyph(256, accent,
                              lambda s, l=level, a=accent: upgrade_glyph(s, l, a))
        save_icon(f"crot-upgrade-{level}.png", img, 256)
        preview.append((f"upgrade-{level}", img, 256))

    # 2x2 drone port entity picture + shadow
    picture = port_picture(128)
    save_entity("drone-port.png", picture, 128)
    shadow = port_shadow(160, 80)
    ENTITY_DIR.mkdir(parents=True, exist_ok=True)
    shadow.save(ENTITY_DIR / "drone-port-shadow.png")
    GENERATED.append("graphics/entity/drone-port/drone-port-shadow.png")

    # manifest
    MANIFEST.parent.mkdir(parents=True, exist_ok=True)
    MANIFEST.write_text("\n".join(GENERATED) + "\n", encoding="utf-8")

    # contact sheet
    PREVIEW_DIR.mkdir(parents=True, exist_ok=True)
    sheet = build_sheet(preview, picture)
    sheet.save(PREVIEW_DIR / "sheet.png")

    print(f"generated {len(GENERATED)} files")
    print(f"preview: {PREVIEW_DIR / 'sheet.png'}")
    print(f"manifest: {MANIFEST}")


def build_sheet(preview, picture):
    cell = 150
    cols = 6
    rows = (len(preview) + cols - 1) // cols + 1
    width = cell * cols
    height = cell * rows
    sheet = Image.new("RGBA", (width, height), (18, 20, 24, 255))
    d = ImageDraw.Draw(sheet)
    font = ImageFont.load_default()
    max_icon = 96
    for index, (name, img, size) in enumerate(preview):
        col = index % cols
        row = index // cols
        x = col * cell
        y = row * cell
        icon = finish(img, size)
        scale = min(1.0, max_icon / size)
        w = max(1, int(size * scale))
        icon = icon.resize((w, w), LANCZOS)
        sheet.alpha_composite(icon, (x + (cell - w) // 2, y + 30))
        d.text((x + 8, y + 8), name, fill=(200, 210, 220, 255), font=font)
        d.rectangle([x, y, x + cell - 1, y + cell - 1], outline=(50, 56, 66, 255))

    # port picture at 2x
    y = (rows - 1) * cell
    sheet.alpha_composite(finish(picture, 128), (8, y + 18))
    d.text((8 + 128 + 12, y + 8), "drone-port 2x2 (128px, scale 0.5)", fill=(200, 210, 220, 255), font=font)
    d.text((8 + 128 + 12, y + 24), "entity picture", fill=(140, 150, 160, 255), font=font)
    return sheet


if __name__ == "__main__":
    build_all()
