"""Orbit brand marks (three directions) and the custom 'orbit' wordmark, drawn with sdf.py."""
import math

import numpy as np

import sdf
from sdf import rgb

INK = {
    "black": rgb("#0E0E10"),
    "tile_top": rgb("#1E1E22"),
    "tile_bottom": rgb("#0A0A0C"),
    "white": rgb("#FFFFFF"),
    "paper": rgb("#F5F5F7"),
    "cyan": rgb("#64D2FF"),
    "cyan_light": rgb("#0A7EA8"),
}


# ------------------------------------------------------------------------------------------- marks

def mark_satellite(c, cx, cy, u, fg, accent, bg=None, gap=58.0, head=-45.0):
    """A: one thick ring (the app's metric ring) with a gap, and a satellite riding in the gap."""
    R, w = 0.300 * u, 0.088 * u
    c.paint(sdf.arc(c.x, c.y, cx, cy, R, w, head + gap / 2, 360 - gap), fg)
    sx, sy = cx + R * math.cos(math.radians(head)), cy + R * math.sin(math.radians(head))
    c.paint(sdf.disc(c.x, c.y, sx, sy, 0.060 * u), accent)


def mark_tilted(c, cx, cy, u, fg, accent, bg, tilt=-24.0):
    """B: a solid planet with a thin tilted orbit passing behind and in front of it."""
    a, b, w = 0.390 * u, 0.112 * u, 0.034 * u
    Rp = 0.190 * u
    ell, yr = sdf.ellipse_ring(c.x, c.y, cx, cy, a, b, tilt, w)
    front = yr > 0
    c.paint(np.where(front, 1e4, ell), fg)                                   # far side
    planet = sdf.disc(c.x, c.y, cx, cy, Rp)
    c.paint(planet, fg)
    gap = 0.024 * u                                                          # knock-out where the near side crosses
    ell_wide, _ = sdf.ellipse_ring(c.x, c.y, cx, cy, a, b, tilt, w + 2 * gap)
    c.paint(np.where(front, np.maximum(ell_wide, planet), 1e4), bg)
    c.paint(np.where(front, ell, 1e4), fg)                                   # near side
    sx, sy = sdf.ellipse_point(cx, cy, a, b, tilt, -18)
    c.paint(sdf.disc(c.x, c.y, sx, sy, 0.050 * u), accent)


def mark_eclipse(c, cx, cy, u, fg, accent, bg, disc_color=None):
    """C: a dark planet lit from behind (a clean crescent of light) and a small satellite on a hairline orbit."""
    R = 0.240 * u
    off = 0.085 * u
    orbit_r = 0.355 * u
    sat_deg = 142
    c.paint(sdf.ring(c.x, c.y, cx, cy, orbit_r, 0.010 * u), fg, alpha=0.22)
    disc = sdf.disc(c.x, c.y, cx, cy, R)
    shadow = sdf.disc(c.x, c.y, cx - off * 0.80, cy + off * 0.60, R)
    if disc_color is not None:
        c.paint(disc, disc_color)
    c.paint(sdf.subtract(disc, shadow), fg)
    sx, sy = cx + orbit_r * math.cos(math.radians(sat_deg)), cy + orbit_r * math.sin(math.radians(sat_deg))
    c.paint(sdf.disc(c.x, c.y, sx, sy, 0.034 * u), accent)


MARKS = {"A": mark_satellite, "B": mark_tilted, "C": mark_eclipse}


# ------------------------------------------------------------------------------------------- wordmark

def wordmark(c, x0, base, h, fg, accent, s_ratio=0.205, tracking=0.20):
    """Lowercase 'orbit' built from round-capped strokes. x0 = left edge, base = baseline, h = x-height.
    The dot of the i is the satellite, in the accent colour. Returns the right edge."""
    s = s_ratio * h
    ro = (h - s) / 2                       # centreline radius of round bowls
    gap = tracking * h
    x, y = c.x, c.y
    shapes = []

    # o
    ocx = x0 + h / 2
    shapes.append(sdf.ring(x, y, ocx, base - h / 2, ro, s))
    x1 = x0 + h + gap

    # r
    stem = x1 + s / 2
    shapes.append(sdf.capsule(x, y, stem, base - s / 2, stem, base - h + s / 2, s))
    rr = ro * 0.95
    shapes.append(sdf.arc(x, y, stem + rr, base - h + s / 2 + rr, rr, s, 180, 100))
    r_right = stem + rr + rr * math.cos(math.radians(280)) + s / 2
    x1 = max(r_right, stem + rr * 0.95) + gap * 0.85

    # b
    stem = x1 + s / 2
    asc = 1.42 * h
    shapes.append(sdf.capsule(x, y, stem, base - s / 2, stem, base - asc + s / 2, s))
    shapes.append(sdf.ring(x, y, stem + ro, base - h / 2, ro, s))
    x1 = stem + 2 * ro + s / 2 + gap

    # i
    stem = x1 + s / 2
    shapes.append(sdf.capsule(x, y, stem, base - s / 2, stem, base - h + s / 2, s))
    dot = (stem, base - h - 0.30 * h - s * 0.5, s * 0.62)
    x1 = stem + s / 2 + gap

    # t
    stem = x1 + s / 2 + 0.16 * h
    rh = 0.40 * h - s / 2
    hook_cy = base - s / 2 - rh
    shapes.append(sdf.capsule(x, y, stem, base - 1.28 * h + s / 2, stem, hook_cy, s))
    shapes.append(sdf.arc(x, y, stem + rh, hook_cy, rh, s, 90, 90))
    bar_y = base - h + s / 2
    shapes.append(sdf.capsule(x, y, stem - 0.30 * h + s / 2, bar_y, stem + 0.36 * h - s / 2, bar_y, s))
    right = stem + rh + 0.06 * h

    c.paint(sdf.union(*shapes), fg)
    c.paint(sdf.disc(x, y, *dot), accent)
    return right


def wordmark_width(h, **kw):
    probe = sdf.Canvas(8, 8)
    return wordmark(probe, 0, 0, h, INK["white"], INK["cyan"], **kw)


# ------------------------------------------------------------------------------------------- tiles

def icon_tile(direction, size, *, tint="dark", full_bleed=True, accent=None):
    """Square icon art. tint: 'dark' (black tile, default), 'light' (paper tile), 'clear' (transparent,
    for the iOS dark icon), 'mono' (grayscale on transparent, for the tinted icon)."""
    c = sdf.Canvas(size, size)
    u = size
    if tint == "dark":
        c.px[..., :3] = c.vertical(INK["tile_top"], INK["tile_bottom"])
        c.px[..., 3] = 1
        fg, acc, bg = INK["white"], INK["cyan"] if accent is None else accent, None
    elif tint == "light":
        c.px[..., :3] = c.vertical(rgb("#FFFFFF"), rgb("#E9E9EE"))
        c.px[..., 3] = 1
        fg, acc, bg = INK["black"], INK["cyan_light"] if accent is None else accent, None
    elif tint == "clear":
        fg, acc, bg = INK["white"], INK["cyan"] if accent is None else accent, None
    else:  # mono
        fg, acc, bg = INK["white"], rgb("#B8B8B8"), None
    if bg is None:
        bg = INK["tile_top"] * 0.5 + INK["tile_bottom"] * 0.5 if tint in ("dark", "clear", "mono") else rgb("#F2F2F5")
    if direction == "C":
        disc = rgb("#26262B") if tint != "light" else rgb("#D9D9DF")
        mark_eclipse(c, size / 2, size / 2, u, fg, acc, bg, disc_color=disc)
    else:
        MARKS[direction](c, size / 2, size / 2, u, fg, acc, bg)
    return c
