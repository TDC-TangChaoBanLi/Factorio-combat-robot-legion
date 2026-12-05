#!/usr/bin/env python3
r"""Generate the CRO-TDC *custom* sprites with Pillow.

Design rule (vanilla first):
  * Item / entity / technology icons are vanilla base icons (referenced at the
    prototype stage via `__base__/...`, never copied into this repo) with one
    of our small "drone badge" overlays layered on top.
  * Only the things vanilla has no equivalent for are drawn here: the drone
    badge overlay, the four mode icons (GUI), the minimap silhouettes and the
    2x2 drone port building picture.

Outputs
-------
graphics/icons/crot-badge-*.png       drone / mk2 / mk3 overlays (32px)
graphics/icons/crot-badge-big.png     overlay for 256px technology icons
graphics/icons/crot-mode-*.png        transparent GUI glyphs (32px)
graphics/icons/<model>-icon.png       minimap silhouettes (64px)
graphics/entity/drone-port/*.png      vanilla-style 2x2 building + shadow
graphics/generated-manifest.txt       checked by tools/check-assets.ps1
.harness/art-preview/sheet.png        contact sheet for humans (not shipped)

Usage
-----
    powershell -ExecutionPolicy Bypass -File tools\gen-art.ps1
"""

from __future__ import annotations

import math
import random
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
ICON_DIR = ROOT / "graphics" / "icons"
ENTITY_DIR = ROOT / "graphics" / "entity" / "drone-port"
PREVIEW_DIR = ROOT / ".harness" / "art-preview"
MANIFEST = ROOT / "graphics" / "generated-manifest.txt"

SS = 4  # supersampling factor
LANCZOS = Image.Resampling.LANCZOS

# Vanilla-leaning palette: warm desaturated steel, brass and rust.
STEEL_LIGHT = (226, 222, 210)
STEEL = (176, 174, 164)
STEEL_DARK = (108, 108, 100)
IRON = (62, 63, 58)
IRON_DARK = (37, 38, 34)
BRASS = (188, 156, 84)
HAZARD = (206, 170, 74)
RUST = (132, 84, 52)
BEACON = (206, 92, 62)
OUTLINE = (24, 24, 21)

GENERATED: list[str] = []


# ---------------------------------------------------------------- helpers
def _rgba(color, alpha=255):
    if len(color) == 4:
        return color
    return (color[0], color[1], color[2], alpha)


def mix(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def vertical_gradient(size, top, bottom):
    column = Image.new("RGBA", (1, size))
    for y in range(size):
        t = y / max(1, size - 1)
        column.putpixel((0, y), _rgba(mix(top, bottom, t)))
    return column.resize((size, size), Image.NEAREST)


def finish(img, size):
    return img.resize((size, size), LANCZOS)


def save_icon(name, img, size):
    ICON_DIR.mkdir(parents=True, exist_ok=True)
    finish(img, size).save(ICON_DIR / name)
    GENERATED.append(f"graphics/icons/{name}")


def save_entity(name, img, size):
    ENTITY_DIR.mkdir(parents=True, exist_ok=True)
    finish(img, size).save(ENTITY_DIR / name)
    GENERATED.append(f"graphics/entity/drone-port/{name}")


# ---------------------------------------------------------------- badges
def _drone_silhouette(d, s, c, radius, body_color, core_color, outline=OUTLINE):
    """Top-down drone glyph: hex chassis, six legs, accent core."""
    c = (s / 2.0, s / 2.0) if c is None else c

    # legs
    for angle in (30, 90, 150, 210, 270, 330):
        rad = math.radians(angle)
        x1 = c[0] + math.cos(rad) * radius * 0.66
        y1 = c[1] + math.sin(rad) * radius * 0.66
        x2 = c[0] + math.cos(rad) * radius * 1.06
        y2 = c[1] + math.sin(rad) * radius * 1.06
        d.line([(x1, y1), (x2, y2)], fill=_rgba(body_color),
               width=max(2, int(radius * 0.28)))

    # chassis
    points = []
    for i in range(6):
        rad = math.radians(60 * i - 30)
        points.append((c[0] + math.cos(rad) * radius,
                       c[1] + math.sin(rad) * radius))
    d.polygon(points, fill=_rgba(body_color), outline=_rgba(outline))
    inner = [(c[0] + (x - c[0]) * 0.58, c[1] + (y - c[1]) * 0.58) for x, y in points]
    d.polygon(inner, fill=_rgba(mix(body_color, (255, 255, 255), 0.35)))

    # core
    core = radius * 0.55
    d.ellipse([c[0] - core, c[1] - core, c[0] + core, c[1] + core],
              fill=_rgba(core_color), outline=_rgba(outline))


def badge(size, pips=0, big=False):
    """Round 'drone' medal used as the corner overlay on vanilla icons."""
    s = size * SS
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    c = s / 2.0
    R = s * 0.46

    # soft drop shadow
    shadow = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.ellipse([c - R * 0.95, c - R * 0.85, c + R * 1.0, c + R * 1.05],
               fill=(0, 0, 0, 110))
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(s * 0.025)))

    d = ImageDraw.Draw(img)
    # dark disc + steel bevel + brass rim
    d.ellipse([c - R, c - R, c + R, c + R], fill=_rgba(IRON_DARK))
    d.ellipse([c - R * 0.93, c - R * 0.93, c + R * 0.93, c + R * 0.93],
              fill=_rgba(mix(IRON, STEEL_DARK, 0.35)))
    d.ellipse([c - R * 0.93, c - R * 0.93, c + R * 0.93, c + R * 0.93],
              outline=_rgba(BRASS, 230), width=max(2, int(s * 0.030)))
    d.ellipse([c - R * 0.70, c - R * 0.70, c + R * 0.70, c + R * 0.70],
              fill=_rgba((44, 45, 41)))
    # top highlight
    d.arc([c - R * 0.88, c - R * 0.88, c + R * 0.88, c + R * 0.88],
          start=200, end=340, fill=(255, 255, 255, 70),
          width=max(1, int(s * 0.014)))

    # drone glyph
    _drone_silhouette(d, s, (c, c * 0.98), R * 0.44,
                      STEEL_LIGHT, BRASS if not big else BEACON)

    # mk pips along the bottom
    if pips:
        pip_w = s * 0.055
        pip_h = s * 0.075
        gap = s * 0.030
        total = pips * pip_w + (pips - 1) * gap
        x = c - total / 2.0
        y = c + R * 0.58
        for _ in range(pips):
            d.rectangle([x, y, x + pip_w, y + pip_h], fill=_rgba(BRASS))
            x += pip_w + gap

    return img


# ---------------------------------------------------------------- mode icons
def _mode_glyph(d, s, mode, color, width_scale=1.0):
    """Draw a mode glyph in `color`; called twice (dark outline, light fill)."""
    c = s / 2.0
    w = max(2, int(s * 0.075 * width_scale))

    if mode == "follow":
        # small drone chased by an arrow
        _drone_silhouette(d, s, (c + s * 0.10, c - s * 0.10), s * 0.115,
                          color, color, outline=color)
        ax0, ay0 = c - s * 0.30, c + s * 0.24
        ax1, ay1 = c - s * 0.04, c + s * 0.04
        d.line([(ax0, ay0), (ax1, ay1)], fill=_rgba(color), width=w)
        ux, uy = (ax1 - ax0), (ay1 - ay0)
        ln = math.hypot(ux, uy) or 1
        ux, uy = ux / ln, uy / ln
        px, py = -uy, ux
        d.polygon([(ax1, ay1),
                   (ax1 - ux * s * 0.16 + px * s * 0.11,
                    ay1 - uy * s * 0.16 + py * s * 0.11),
                   (ax1 - ux * s * 0.16 - px * s * 0.11,
                    ay1 - uy * s * 0.16 - py * s * 0.11)],
                  fill=_rgba(color))

    elif mode == "defend":
        shield = [(c, c - s * 0.30), (c + s * 0.25, c - s * 0.17),
                  (c + s * 0.17, c + s * 0.13), (c, c + s * 0.30),
                  (c - s * 0.17, c + s * 0.13), (c - s * 0.25, c - s * 0.17)]
        d.polygon(shield, fill=_rgba(color), outline=_rgba(color))
        d.line([(c - s * 0.09, c + s * 0.00), (c - s * 0.01, c + s * 0.08),
                (c + s * 0.11, c - s * 0.09)],
               fill=_rgba((30, 30, 27)), width=w)

    elif mode == "attack":
        r = s * 0.27
        d.ellipse([c - r, c - r, c + r, c + r], outline=_rgba(color), width=w)
        for sx, sy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            d.line([(c + sx * s * 0.36, c + sy * s * 0.36),
                    (c + sx * s * 0.21, c + sy * s * 0.21)],
                   fill=_rgba(color), width=w)
        d.ellipse([c - s * 0.06, c - s * 0.06, c + s * 0.06, c + s * 0.06],
                  fill=_rgba(color))

    elif mode == "patrol":
        pts = [(c - s * 0.28, c + s * 0.18), (c - s * 0.05, c - s * 0.10),
               (c + s * 0.26, c - s * 0.24)]
        for i in range(len(pts) - 1):
            x1, y1 = pts[i]
            x2, y2 = pts[i + 1]
            steps = 6
            for k in range(0, steps, 2):
                t0, t1 = k / steps, (k + 1) / steps
                d.line([(x1 + (x2 - x1) * t0, y1 + (y2 - y1) * t0),
                        (x1 + (x2 - x1) * t1, y1 + (y2 - y1) * t1)],
                       fill=_rgba(color), width=max(2, w // 2))
        for i, (x, y) in enumerate(pts):
            rr = s * (0.085 if i != 0 else 0.07)
            d.ellipse([x - rr, y - rr, x + rr, y + rr], fill=_rgba(color))
        d.polygon([(c + s * 0.31, c - s * 0.31), (c + s * 0.31, c - s * 0.14),
                   (c + s * 0.16, c - s * 0.225)], fill=_rgba(color))

    elif mode == "recall":
        box = [c - s * 0.26, c - s * 0.26, c + s * 0.26, c + s * 0.26]
        d.arc(box, start=200, end=470, fill=_rgba(color), width=w)
        tip = math.radians(200)
        tx, ty = c + math.cos(tip) * s * 0.26, c + math.sin(tip) * s * 0.26
        d.polygon([(tx - s * 0.11, ty - s * 0.01), (tx + s * 0.11, ty - s * 0.01),
                   (tx, ty - s * 0.16)], fill=_rgba(color))
        d.ellipse([c - s * 0.055, c - s * 0.055, c + s * 0.055, c + s * 0.055],
                  fill=_rgba(color))


def mode_icon(mode, size=32):
    s = size * SS
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))

    outline_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    _mode_glyph(ImageDraw.Draw(outline_layer), s, mode, OUTLINE, width_scale=1.9)

    fill_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    _mode_glyph(ImageDraw.Draw(fill_layer), s, mode, STEEL_LIGHT, width_scale=1.0)

    img.alpha_composite(outline_layer)
    img.alpha_composite(fill_layer)
    return img


# ---------------------------------------------------------------- minimap
def minimap_icon(model, accent, size=64):
    s = size * SS
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    _drone_silhouette(d, s, None, s * 0.38, STEEL_LIGHT, accent, outline=OUTLINE)

    outline = layer.filter(ImageFilter.MaxFilter(5))
    img.alpha_composite(outline)
    img.alpha_composite(layer)
    return img


# ---------------------------------------------------------------- port building
def port_picture(size=128):
    """Vanilla-style 2x2 industrial pad, drawn in a slight top-down perspective."""
    s = size * SS
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    # --- top face (bevelled octagon)
    top = [(s * 0.10, s * 0.06), (s * 0.90, s * 0.06),
           (s * 0.96, s * 0.12), (s * 0.96, s * 0.68),
           (s * 0.90, s * 0.74), (s * 0.10, s * 0.74),
           (s * 0.04, s * 0.68), (s * 0.04, s * 0.12)]
    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).polygon(top, fill=255)
    img.alpha_composite(Image.composite(
        vertical_gradient(s, (124, 124, 114), (86, 87, 80)),
        Image.new("RGBA", (s, s), (0, 0, 0, 0)), mask))

    d = ImageDraw.Draw(img)
    d.polygon(top, outline=_rgba(OUTLINE), width=max(2, int(s * 0.010)))

    # front face
    front = [(s * 0.04, s * 0.68), (s * 0.10, s * 0.74),
             (s * 0.90, s * 0.74), (s * 0.96, s * 0.68),
             (s * 0.96, s * 0.90), (s * 0.90, s * 0.95),
             (s * 0.10, s * 0.95), (s * 0.04, s * 0.90)]
    d.polygon(front, fill=_rgba((64, 65, 59)), outline=_rgba(OUTLINE),
              width=max(2, int(s * 0.010)))

    # panel seams on the top face
    seam = _rgba((58, 59, 53), 220)
    d.line([(s * 0.10, s * 0.30), (s * 0.90, s * 0.30)], fill=seam,
           width=max(1, int(s * 0.008)))
    d.line([(s * 0.10, s * 0.64), (s * 0.90, s * 0.64)], fill=seam,
           width=max(1, int(s * 0.008)))
    for x in (0.20, 0.80):
        d.line([(s * x, s * 0.08), (s * x, s * 0.72)], fill=seam,
               width=max(1, int(s * 0.007)))

    # rivets
    for x in (0.09, 0.91):
        for y in (0.115, 0.705):
            r = s * 0.016
            d.ellipse([s * x - r, s * y - r, s * x + r, s * y + r],
                      fill=_rgba((94, 94, 86)), outline=_rgba(OUTLINE))
            d.ellipse([s * x - r * 0.45, s * y - r * 0.45,
                       s * x + r * 0.45, s * y + r * 0.45],
                      fill=_rgba((150, 148, 136)))

    # vents on both sides of the top face
    for side in (0.13, 0.87):
        for k in range(3):
            y = s * (0.38 + k * 0.045)
            d.rectangle([s * side - s * 0.035, y, s * side + s * 0.035, y + s * 0.016],
                        fill=_rgba((40, 41, 37)))

    # landing hatch (recessed circle with a metal rim)
    c = (s * 0.50, s * 0.45)
    R = s * 0.235
    d.ellipse([c[0] - R * 1.12, c[1] - R * 1.12, c[0] + R * 1.12, c[1] + R * 1.12],
              fill=_rgba((73, 74, 67)), outline=_rgba(OUTLINE),
              width=max(2, int(s * 0.009)))
    d.ellipse([c[0] - R, c[1] - R, c[0] + R, c[1] + R],
              fill=_rgba((50, 51, 46)), outline=_rgba(BRASS, 220),
              width=max(2, int(s * 0.012)))
    d.ellipse([c[0] - R * 0.80, c[1] - R * 0.80, c[0] + R * 0.80, c[1] + R * 0.80],
              outline=(255, 255, 255, 45), width=max(1, int(s * 0.008)))

    # inward chevrons (landing markings)
    for k in range(4):
        ang = math.radians(45 + 90 * k)
        px = c[0] + math.cos(ang) * R * 0.66
        py = c[1] + math.sin(ang) * R * 0.66
        size_c = s * 0.030
        left = (px - math.cos(ang) * size_c + math.sin(ang) * size_c,
                py - math.sin(ang) * size_c - math.cos(ang) * size_c)
        tip = (px + math.cos(ang) * size_c, py + math.sin(ang) * size_c)
        right = (px - math.cos(ang) * size_c - math.sin(ang) * size_c,
                 py - math.sin(ang) * size_c + math.cos(ang) * size_c)
        d.polygon([left, tip, right], fill=_rgba(STEEL, 235))

    # parked drone decal
    decal = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    _drone_silhouette(ImageDraw.Draw(decal), s, (c[0], c[1] + s * 0.005),
                      R * 0.46, STEEL_LIGHT, HAZARD)
    img.alpha_composite(decal)

    # hazard stripe band on the front face
    stripe_h = int(s * 0.050)
    y0 = int(s * 0.845)
    clip = Image.new("L", (s, s), 0)
    ImageDraw.Draw(clip).polygon(
        [(s * 0.10, s * 0.78), (s * 0.90, s * 0.78),
         (s * 0.90, s * 0.92), (s * 0.10, s * 0.92)], fill=255)
    stripes = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    sd = ImageDraw.Draw(stripes)
    sd.rectangle([s * 0.10, y0, s * 0.90, y0 + stripe_h],
                 fill=_rgba((48, 48, 43), 235))
    step = s * 0.070
    x = s * 0.06
    while x < s * 0.94:
        sd.polygon([(x, y0 + stripe_h), (x + step * 0.5, y0),
                    (x + step, y0), (x + step * 0.5, y0 + stripe_h)],
                   fill=_rgba(HAZARD, 245))
        x += step
    stripes.putalpha(Image.composite(stripes.getchannel("A"),
                                     Image.new("L", (s, s), 0), clip))
    img.alpha_composite(stripes)

    # antenna + beacon on the top-left corner
    ax, ay = s * 0.14, s * 0.12
    d.line([(ax, ay), (ax + s * 0.02, ay - s * 0.075)], fill=_rgba(STEEL_DARK),
           width=max(2, int(s * 0.010)))
    beacon = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    bd = ImageDraw.Draw(beacon)
    bx, by = ax + s * 0.02, ay - s * 0.075
    br = s * 0.014
    bd.ellipse([bx - br, by - br, bx + br, by + br], fill=_rgba(BEACON))
    img.alpha_composite(beacon.filter(ImageFilter.GaussianBlur(s * 0.006)))
    img.alpha_composite(beacon)

    # weathering: fixed-seed dirt speckles + rust streaks
    rng = random.Random(20261205)
    noise = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    nd = ImageDraw.Draw(noise)
    for _ in range(int(s * 1.2)):
        x = rng.uniform(s * 0.05, s * 0.95)
        y = rng.uniform(s * 0.06, s * 0.92)
        l = rng.uniform(1, 4) * s / 512
        nd.ellipse([x, y, x + l, y + l],
                   fill=(*RUST, rng.randint(10, 40)))
    img.alpha_composite(noise)

    return img


def port_shadow(width=160, height=80):
    s = max(width, height) * SS
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    pad = int(s * 0.10)
    d.ellipse([pad, pad * 1.6, s - pad, s - pad * 1.1], fill=(0, 0, 0, 130))
    img = img.filter(ImageFilter.GaussianBlur(int(s * 0.035)))
    return img.resize((width, height), LANCZOS)


# ---------------------------------------------------------------- main

# ---------------------------------------------------------------- ammo icons (grayscale)
def ammo_icon(kind):
    """64px grayscale ammo glyphs (bullet / laser / arc). No vanilla art copied."""
    s = 64
    k = SS
    img = Image.new("RGBA", (s * k, s * k), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    light = (205, 205, 205, 255)
    mid = (152, 152, 152, 255)
    dark = (92, 92, 92, 255)
    outline = (42, 42, 42, 255)
    width = 3 * k

    def p(v):
        return int(v * k)

    if kind == "mg":
        d.rounded_rectangle([p(25), p(22), p(39), p(48)], radius=p(3),
                            fill=mid, outline=outline, width=width)
        d.polygon([(p(25), p(22)), (p(32), p(10)), (p(39), p(22))],
                  fill=light, outline=outline)
        d.rectangle([p(25), p(35), p(39), p(39)], fill=dark)
        d.rectangle([p(27), p(46), p(37), p(53)], fill=dark, outline=outline)
    elif kind == "laser":
        d.ellipse([p(12), p(12), p(52), p(52)], outline=outline, width=width,
                  fill=(128, 128, 128, 255))
        d.ellipse([p(21), p(21), p(43), p(43)], outline=light, width=2 * k)
        d.ellipse([p(28), p(28), p(36), p(36)], fill=light)
        d.line([p(34), p(32), p(60), p(32)], fill=light, width=3 * k)
    else:
        bolt = [
            (p(37), p(6)), (p(16), p(35)), (p(30), p(35)),
            (p(25), p(58)), (p(49), p(27)), (p(34), p(27)),
        ]
        d.polygon(bolt, fill=light, outline=outline)
        d.line([p(30), p(35), p(44), p(35)], fill=dark, width=2 * k)

    return img


# ---------------------------------------------------------------- weapon icons
def weapon_icon(kind):
    """64px colored gun icons drawn from scratch (no vanilla art copied)."""
    s = 64
    k = SS
    img = Image.new("RGBA", (s * k, s * k), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    steel = (150, 154, 150, 255)
    light = (210, 212, 205, 255)
    dark = (70, 72, 68, 255)
    outline = (28, 28, 25, 255)
    width = 3 * k

    def p(v):
        return int(v * k)

    if kind == "mg":
        d.rounded_rectangle([p(12), p(26), p(48), p(38)], radius=p(3),
                            fill=steel, outline=outline, width=width)
        d.rectangle([p(48), p(29), p(60), p(35)], fill=dark, outline=outline)
        d.polygon([(p(20), p(38)), (p(28), p(38)), (p(25), p(52)), (p(17), p(52))],
                  fill=(188, 156, 84, 255), outline=outline)
        d.rectangle([p(30), p(20), p(38), p(27)], fill=light, outline=outline)
        d.line([p(14), p(32), p(48), p(32)], fill=light, width=2 * k)
    elif kind == "laser":
        d.rounded_rectangle([p(10), p(28), p(42), p(40)], radius=p(4),
                            fill=steel, outline=outline, width=width)
        d.polygon([(p(42), p(30)), (p(58), p(24)), (p(58), p(44)), (p(42), p(38))],
                  fill=(78, 150, 220, 255), outline=outline)
        d.ellipse([p(44), p(27), p(56), p(39)], fill=(120, 220, 255, 255),
                  outline=outline, width=2 * k)
        d.line([p(50), p(33), p(62), p(33)], fill=(200, 245, 255, 255), width=2 * k)
        d.rectangle([p(22), p(40), p(30), p(49)], fill=dark, outline=outline)
    else:
        d.rounded_rectangle([p(14), p(30), p(40), p(42)], radius=p(4),
                            fill=steel, outline=outline, width=width)
        d.ellipse([p(28), p(18), p(50), p(40)], fill=(120, 90, 180, 255),
                  outline=outline, width=width)
        d.ellipse([p(33), p(23), p(45), p(35)], fill=(200, 160, 255, 255))
        for x in (16, 22, 28):
            d.line([p(x), p(18), p(x + 6), p(10)], fill=(180, 140, 255, 255), width=2 * k)
        d.rectangle([p(16), p(42), p(24), p(50)], fill=dark, outline=outline)

    return img

def build_all():
    preview = []

    # badges
    for name, pips, big, size in (
        ("crot-badge-drone.png", 0, False, 32),
        ("crot-badge-mk2.png", 2, False, 32),
        ("crot-badge-mk3.png", 3, False, 32),
        ("crot-badge-big.png", 0, True, 64),
    ):
        img = badge(size, pips=pips, big=big)
        save_icon(name, img, size)
        preview.append((name.replace(".png", ""), img, size))

    # grayscale badge variant for ammo (0 saturation)
    src = Image.open(ICON_DIR / "crot-badge-drone.png").convert("RGBA")
    gray = src.convert("L").convert("RGBA")
    gray.putalpha(src.getchannel("A"))
    save_icon("crot-badge-drone-gray.png", gray, 32)
    preview.append(("badge-drone-gray", gray, 32))

    # grayscale ammo glyphs
    for kind in ("mg", "laser", "arc"):
        img = ammo_icon(kind)
        save_icon(f"ammo-{kind}.png", img, 64)
        preview.append((f"ammo-{kind}", img, 64))

    # colored weapon glyphs
    for kind in ("mg", "laser", "arc"):
        img = weapon_icon(kind)
        save_icon(f"weapon-{kind}.png", img, 64)
        preview.append((f"weapon-{kind}", img, 64))

    # GUI mode icons
    for mode in ("follow", "defend", "attack", "patrol", "recall"):
        img = mode_icon(mode)
        save_icon(f"crot-mode-{mode}.png", img, 32)
        preview.append((f"mode-{mode}", img, 32))

    # minimap silhouettes
    accents = {
        "defender": (80, 170, 255),   # sky blue
        "sentry": (120, 210, 80),     # apple green
        "destroyer": (235, 70, 60),   # red
    }
    for model, accent in accents.items():
        img = minimap_icon(model, accent)
        save_icon(f"{model}-icon.png", img, 64)
        preview.append((f"map-{model}", img, 64))

    # 2x2 drone port building
    picture = port_picture(128)
    save_entity("drone-port.png", picture, 128)
    shadow = port_shadow(160, 80)
    ENTITY_DIR.mkdir(parents=True, exist_ok=True)
    shadow.save(ENTITY_DIR / "drone-port-shadow.png")
    GENERATED.append("graphics/entity/drone-port/drone-port-shadow.png")

    MANIFEST.parent.mkdir(parents=True, exist_ok=True)
    MANIFEST.write_text("\n".join(GENERATED) + "\n", encoding="utf-8")

    PREVIEW_DIR.mkdir(parents=True, exist_ok=True)
    sheet = build_sheet(preview, picture)
    sheet.save(PREVIEW_DIR / "sheet.png")

    print(f"generated {len(GENERATED)} files")
    print(f"preview: {PREVIEW_DIR / 'sheet.png'}")
    print(f"manifest: {MANIFEST}")


def build_sheet(preview, picture):
    cell = 150
    cols = 4
    rows = (len(preview) + cols - 1) // cols + 1
    width = cell * cols
    height = cell * rows
    sheet = Image.new("RGBA", (width, height), (22, 22, 20, 255))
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
        d.text((x + 8, y + 8), name, fill=(210, 205, 190, 255), font=font)
        d.rectangle([x, y, x + cell - 1, y + cell - 1], outline=(56, 55, 48, 255))

    y = (rows - 1) * cell
    sheet.alpha_composite(finish(picture, 128), (8, y + 16))
    d.text((8 + 128 + 12, y + 8), "drone-port 2x2 (128px, scale 0.5)",
           fill=(210, 205, 190, 255), font=font)
    d.text((8 + 128 + 12, y + 24), "vanilla-style building picture",
           fill=(150, 146, 132, 255), font=font)
    return sheet


if __name__ == "__main__":
    build_all()
