"""Orbit brand, direction A "Satelit": colours, the mark and every composition built from it.

Everything is drawn with the analytic SDF renderer in sdf.py (same shapes as the approved board in
reference/direction-A-approved-board.png), so any size is a fresh render, never a resize of a raster.

Geometry (all relative to u, the side of the square the mark is drawn for):
    ring      centreline radius 0.300 u, stroke 0.088 u, round caps, 58 degree gap centred at -45 degrees
    satellite disc of radius 0.060 u, centred on the ring's centreline in the middle of the gap
"""
import math
from dataclasses import dataclass, field

import numpy as np
from PIL import Image, ImageFilter

import marks
import sdf
from sdf import rgb, F

# ------------------------------------------------------------------------------------------- geometry

RING_R, RING_W, SAT_R = 0.300, 0.088, 0.060
GAP_DEG, HEAD_DEG = 58.0, -45.0
# the mark's bounding box is ±0.344 u (the ring's outer edge); the satellite sits inside it
MARK_EXTENT = RING_R + RING_W / 2


def draw_mark(c, cx, cy, u, ring, sat, weight=1.0):
    """The Satelit mark. `weight` > 1 thickens the ring and satellite for tiny sizes (optical sizing)."""
    w = RING_W * u * weight
    r = RING_R * u
    c.paint(sdf.arc(c.x, c.y, cx, cy, r, w, HEAD_DEG + GAP_DEG / 2, 360 - GAP_DEG), ring)
    sx = cx + r * math.cos(math.radians(HEAD_DEG))
    sy = cy + r * math.sin(math.radians(HEAD_DEG))
    c.paint(sdf.disc(c.x, c.y, sx, sy, SAT_R * u * (1 + (weight - 1) * 0.8)), sat)


def optical_weight(px):
    """Heavier strokes when the icon is tiny, so the ring doesn't dissolve at 16 / 32 px."""
    if px <= 20:
        return 1.45
    if px <= 40:
        return 1.28
    if px <= 72:
        return 1.12
    return 1.0


# ------------------------------------------------------------------------------------------- colours

INK = marks.INK  # black #0E0E10, white, paper #F5F5F7, cyan #64D2FF, cyan_light #0A7EA8, tile gradient #1E1E22 -> #0A0A0C

COLORS = {
    "Tile top": "#1E1E22",
    "Tile bottom": "#0A0A0C",
    "Black": "#0E0E10",
    "White": "#FFFFFF",
    "Paper": "#F5F5F7",
    "Satellite cyan (on dark)": "#64D2FF",
    "Satellite cyan (on light)": "#0A7EA8",
}


@dataclass(frozen=True)
class Style:
    """One colourway of the icon: a tile gradient plus the ring and satellite colours."""
    key: str
    title: str
    bg_top: str
    bg_bottom: str
    ring: str
    sat: str


# The default icon and the five Pro colourways. `key` matches the asset suffix (AppIcon-<Key>).
STYLES = {
    "orbit": Style("orbit", "Orbit Cyan", "#1E1E22", "#0A0A0C", "#FFFFFF", "#64D2FF"),
    "neon": Style("neon", "Cyber Neon", "#2B0B45", "#0C0216", "#FF2FBF", "#35E8FF"),
    "gold": Style("gold", "Solar Gold", "#262016", "#0B0905", "#F5C242", "#FFF2CC"),
    "crimson": Style("crimson", "Crimson", "#2A0C12", "#0B0305", "#FF3B52", "#FFB39A"),
    "matrix": Style("matrix", "Matrix", "#08201A", "#020A07", "#26E868", "#D4FFE2"),
    "minimal": Style("minimal", "Titanium", "#F7F7F9", "#CDD0D8", "#1B1C20", "#5D6270"),
}
ALT_KEYS = {"neon": "AppIcon-Neon", "gold": "AppIcon-Gold", "crimson": "AppIcon-Crimson",
            "matrix": "AppIcon-Matrix", "minimal": "AppIcon-Minimal"}


def _gradient(c, top, bottom):
    return c.vertical(rgb(top), rgb(bottom))


# ------------------------------------------------------------------------------------------- square art

def square_art(size, style="orbit", mode="normal", glyph=1.0):
    """Full-bleed square icon art (no rounded corners: the system masks it).

    mode: "normal" opaque tile, "dark" transparent (iOS dark appearance: ring + satellite over the system's
    dark backdrop), "tinted" opaque greyscale (iOS tinted appearance: the system recolours the luminance).
    """
    s = STYLES[style] if isinstance(style, str) else style
    c = sdf.Canvas(size, size)
    if mode == "normal":
        c.px[..., :3] = _gradient(c, s.bg_top, s.bg_bottom)
        c.px[..., 3] = 1
        ring, sat = rgb(s.ring), rgb(s.sat)
    elif mode == "dark":
        ring, sat = rgb(s.ring), rgb(s.sat)
    elif mode == "tinted":
        c.px[..., :3] = _gradient(c, "#2A2A2A", "#080808")
        c.px[..., 3] = 1
        ring, sat = rgb("#B9B9B9"), rgb("#FFFFFF")
    else:
        raise ValueError(mode)
    draw_mark(c, size / 2, size / 2, size * glyph, ring, sat, optical_weight(size))
    return c.image(opaque=(mode != "dark"))


def render_aa(fn, size, ss=1):
    """Render fn(size*ss) and box-filter down; ss=1 is already analytically anti-aliased."""
    img = fn(size * ss)
    return img if ss == 1 else img.resize((size, size), Image.LANCZOS)


# ------------------------------------------------------------------------------------------- macOS

MAC_SHAPE = 824 / 1024  # the shape fills 824 of the 1024 grid, the rest holds the shadow
MAC_CORNER = 0.2237     # corner radius as a fraction of the shape's side (macOS icon grid)


def mac_icon(size, style="orbit"):
    """macOS icon: squircle on Apple's 824/1024 grid, soft shadow, faint top edge light. RGBA, `size` px."""
    ss = 4 if size <= 64 else 1
    S = size * ss
    shape_half = S * MAC_SHAPE / 2
    c = sdf.Canvas(S, S)
    d = sdf.rounded_rect(c.x, c.y, S / 2 - shape_half, S / 2 - shape_half, S / 2 + shape_half, S / 2 + shape_half,
                         MAC_CORNER * 2 * shape_half)
    s = STYLES[style]
    # artwork lives inside the 824 square
    art = sdf.Canvas(S, S)
    art.px[..., :3] = art.vertical(rgb(s.bg_top), rgb(s.bg_bottom), S / 2 - shape_half, S / 2 + shape_half)
    art.px[..., 3] = 1
    draw_mark(art, S / 2, S / 2, S * MAC_SHAPE, rgb(s.ring), rgb(s.sat), optical_weight(size))
    tile = art.px.copy()
    cov = sdf.coverage(d)[..., None]
    # shadow: same shape moved down ~1.2% of the canvas, blurred
    shift = max(1, int(round(0.012 * S)))
    sh = np.zeros((S, S), F)
    sh[shift:, :] = sdf.coverage(d)[: S - shift, :]
    shadow = Image.fromarray((sh * 255).astype(np.uint8), "L").filter(ImageFilter.GaussianBlur(max(0.6, 0.014 * S)))
    sh = np.asarray(shadow, F) / 255.0 * 0.38
    out = np.zeros((S, S, 4), F)
    out[..., 3] = sh                                   # black shadow, premultiplied rgb = 0
    a = cov
    out[..., :3] = tile[..., :3] * a + out[..., :3] * (1 - a)
    out[..., 3:4] = a + out[..., 3:4] * (1 - a)
    # faint light edge on the upper part of the outline, like system icons
    edge = np.clip(1 - np.abs(d) / max(1.0, 0.0035 * S), 0, 1) * (d < 0.3)
    fade = np.clip(1 - (c.y / S - 0.1) * 2.6, 0, 1)
    hl = (edge * fade * 0.20)[..., None].astype(F)
    out[..., :3] = out[..., :3] + hl                    # additive light on the edge (premultiplied)
    out[..., 3:4] = np.maximum(out[..., 3:4], hl)
    pm = sdf.Canvas(S, S)
    pm.px = np.clip(out, 0, 1)
    img = pm.image()
    return img if ss == 1 else img.resize((size, size), Image.LANCZOS)


# ------------------------------------------------------------------------------------------- tvOS

def tv_layers(width, height, ss=2):
    """Back (opaque gradient), middle (ring), front (satellite) for the parallax icon. Same mark position in all."""
    W, H = width * ss, height * ss
    u = 0.98 * H
    cx, cy = W / 2, H / 2
    s = STYLES["orbit"]
    back = sdf.Canvas(W, H)
    back.px[..., :3] = back.vertical(rgb(s.bg_top), rgb(s.bg_bottom))
    back.px[..., 3] = 1
    # a barely-there glow behind the ring, so the layers feel separated when they move
    dx, dy = (back.x - cx) / H, (back.y - cy) / H
    glow = np.exp(-(dx * dx + dy * dy) / 0.10)[..., None].astype(F) * 0.05
    back.px[..., :3] = np.clip(back.px[..., :3] + glow * rgb(s.sat), 0, 1)
    mid = sdf.Canvas(W, H)
    r = RING_R * u
    mid.paint(sdf.arc(mid.x, mid.y, cx, cy, r, RING_W * u, HEAD_DEG + GAP_DEG / 2, 360 - GAP_DEG), rgb(s.ring))
    front = sdf.Canvas(W, H)
    sx, sy = cx + r * math.cos(math.radians(HEAD_DEG)), cy + r * math.sin(math.radians(HEAD_DEG))
    front.paint(sdf.disc(front.x, front.y, sx, sy, SAT_R * u), rgb(s.sat))
    res = lambda cv, opaque: cv.image(opaque).resize((width, height), Image.LANCZOS)
    return {"Back": res(back, True), "Middle": res(mid, False), "Front": res(front, False)}


# ------------------------------------------------------------------------------------------- lockups

def lockup_canvas(height, dark=True, bg=True, ss=2, pad=0.0):
    """Mark + 'orbit' wordmark, the way the approved board draws it. Returns an RGB(A) image `height` px high."""
    H = int(height * ss)
    W = int(H * 4.3)
    c = sdf.Canvas(W, H)
    fg = INK["white"] if dark else INK["black"]
    acc = INK["cyan"] if dark else INK["cyan_light"]
    if bg:
        c.fill(INK["black"] if dark else INK["paper"])
    u = H * 0.95
    marks.mark_satellite(c, H / 2, H / 2, u, fg, acc)
    xh = H * 0.36
    marks.wordmark(c, H * 1.02, H / 2 + xh * 0.62, xh, fg, acc)
    img = c.image(opaque=bg)
    return img.resize((W // ss, H // ss), Image.LANCZOS)


def wordmark_image(xheight, dark=True, bg=None, ss=2, margin=0.5):
    """The 'orbit' wordmark alone, tight crop with `margin` x-heights around it. Transparent unless bg is given."""
    h = xheight * ss
    right = marks.wordmark_width(h)
    asc = 1.45 * h
    W, H = int(right + 2 * margin * h), int(asc + 0.15 * h + 2 * margin * h)
    c = sdf.Canvas(W, H)
    if bg is not None:
        c.fill(bg)
    fg = INK["white"] if dark else INK["black"]
    acc = INK["cyan"] if dark else INK["cyan_light"]
    marks.wordmark(c, margin * h, margin * h + asc, h, fg, acc)
    img = c.image(opaque=bg is not None)
    return img.resize((W // ss, H // ss), Image.LANCZOS)
