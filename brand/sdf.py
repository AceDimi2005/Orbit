"""Tiny signed-distance renderer: crisp, analytically anti-aliased shapes with numpy (no blur, no glow).

Every shape function takes a coordinate grid (x, y in pixels) and returns the signed distance in pixels
(negative inside). `paint` turns a distance into coverage and composites a flat colour over a canvas.
"""
import math

import numpy as np
from PIL import Image

F = np.float32


def grid(W, H):
    yy, xx = np.mgrid[0:H, 0:W].astype(F)
    return xx + F(0.5), yy + F(0.5)


def rgb(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)], dtype=F)


def coverage(d, soft=1.0):
    return np.clip(0.5 - d / soft, 0, 1)


def disc(x, y, cx, cy, r):
    return np.sqrt((x - cx) ** 2 + (y - cy) ** 2) - r


def ring(x, y, cx, cy, r, w):
    return np.abs(np.sqrt((x - cx) ** 2 + (y - cy) ** 2) - r) - w / 2


def capsule(x, y, ax, ay, bx, by, w):
    """Segment a→b with round caps, total width w."""
    px, py = x - ax, y - ay
    vx, vy = bx - ax, by - ay
    t = np.clip((px * vx + py * vy) / max(vx * vx + vy * vy, 1e-9), 0, 1)
    return np.sqrt((px - vx * t) ** 2 + (py - vy * t) ** 2) - w / 2


def arc(x, y, cx, cy, r, w, start_deg, sweep_deg, caps="round"):
    """Arc of a circle, centreline radius r, stroke width w. Angles in degrees, screen space (0 = +x, 90 = down),
    from start, sweeping clockwise on screen by sweep (positive)."""
    dx, dy = x - cx, y - cy
    phi = np.degrees(np.arctan2(dy, dx))
    rel = np.mod(phi - start_deg, 360.0)
    inside = rel <= sweep_deg
    dr = np.abs(np.sqrt(dx * dx + dy * dy) - r) - w / 2
    a0, a1 = math.radians(start_deg), math.radians(start_deg + sweep_deg)
    e0 = (cx + r * math.cos(a0), cy + r * math.sin(a0))
    e1 = (cx + r * math.cos(a1), cy + r * math.sin(a1))
    if caps == "round":
        de = np.minimum(np.sqrt((x - e0[0]) ** 2 + (y - e0[1]) ** 2), np.sqrt((x - e1[0]) ** 2 + (y - e1[1]) ** 2)) - w / 2
        return np.where(inside, dr, de)
    return np.where(inside, dr, 1e4)


def ellipse_ring(x, y, cx, cy, a, b, tilt_deg, w):
    """Approximate distance to a tilted ellipse outline (good near the curve, which is all AA needs)."""
    t = math.radians(tilt_deg)
    ca, sa = math.cos(t), math.sin(t)
    dx, dy = x - cx, y - cy
    xr, yr = dx * ca + dy * sa, -dx * sa + dy * ca
    rho = np.sqrt((xr / a) ** 2 + (yr / b) ** 2) + 1e-9
    grad = np.sqrt((xr / a ** 2) ** 2 + (yr / b ** 2) ** 2) / rho + 1e-9
    return np.abs((rho - 1) / grad) - w / 2, yr


def ellipse_point(cx, cy, a, b, tilt_deg, deg):
    t, p = math.radians(tilt_deg), math.radians(deg)
    x, y = a * math.cos(p), b * math.sin(p)
    return cx + x * math.cos(t) - y * math.sin(t), cy + x * math.sin(t) + y * math.cos(t)


def rounded_rect(x, y, x0, y0, x1, y1, r):
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    hx, hy = (x1 - x0) / 2 - r, (y1 - y0) / 2 - r
    qx, qy = np.abs(x - cx) - hx, np.abs(y - cy) - hy
    return np.sqrt(np.maximum(qx, 0) ** 2 + np.maximum(qy, 0) ** 2) + np.minimum(np.maximum(qx, qy), 0) - r


def squircle(x, y, cx, cy, half, n=5.0):
    """Superellipse |x|^n + |y|^n = half^n (iOS-like continuous corners). Approximate distance."""
    u, v = np.abs(x - cx) / half, np.abs(y - cy) / half
    f = (u ** n + v ** n) ** (1 / n) + 1e-6
    # scale so the gradient is ~1 near the outline
    gu = u ** (n - 1) * f ** (1 - n)
    gv = v ** (n - 1) * f ** (1 - n)
    g = np.sqrt(gu * gu + gv * gv) + 1e-9
    return (f - 1) * half / g


def union(*ds):
    out = ds[0]
    for d in ds[1:]:
        out = np.minimum(out, d)
    return out


def subtract(d, cut):
    return np.maximum(d, -cut)


class Canvas:
    """Premultiplied float RGBA canvas."""

    def __init__(self, W, H, bg=None):
        self.W, self.H = W, H
        self.x, self.y = grid(W, H)
        self.px = np.zeros((H, W, 4), F)
        if bg is not None:
            self.fill(bg)

    def fill(self, color, alpha=1.0):
        self.px[..., :3] = color * alpha
        self.px[..., 3] = alpha

    def paint(self, d, color, alpha=1.0, soft=1.0):
        a = (coverage(d, soft) * alpha)[..., None]
        if np.ndim(color) == 3:
            col = color
        else:
            col = np.asarray(color, F)[None, None, :]
        self.px[..., :3] = col * a + self.px[..., :3] * (1 - a)
        self.px[..., 3:4] = a + self.px[..., 3:4] * (1 - a)

    def vertical(self, top, bottom, y0=0, y1=None):
        y1 = self.H if y1 is None else y1
        t = np.clip((self.y - y0) / max(y1 - y0, 1), 0, 1)[..., None]
        return top * (1 - t) + bottom * t

    def image(self, opaque=False):
        if opaque:
            return Image.fromarray((np.clip(self.px[..., :3], 0, 1) * 255 + 0.5).astype(np.uint8), "RGB")
        a = np.clip(self.px[..., 3:4], 0, 1)
        col = np.where(a > 1e-6, self.px[..., :3] / np.maximum(a, 1e-6), 0)
        return Image.fromarray((np.concatenate([np.clip(col, 0, 1), a], 2) * 255 + 0.5).astype(np.uint8), "RGBA")
