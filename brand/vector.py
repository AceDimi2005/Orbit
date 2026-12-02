"""SVG and PDF export of the Orbit mark and wordmark.

The geometry is NOT duplicated: marks.wordmark() and brand.draw_mark() are run against a recording canvas, so
the vector files are made of exactly the same arcs, capsules and discs the raster renderer paints.
PDF files are written by hand (no dependencies): strokes with round caps, so they stay vector in Xcode asset catalogs.
"""
import math
from contextlib import contextmanager

import marks
import sdf
import brand


class Recorder:
    """Stands in for sdf.Canvas: collects (shape, colour) instead of painting."""
    x = y = None

    def __init__(self):
        self.ops = []

    def paint(self, shape, color, alpha=1.0, soft=1.0):
        self.ops.append((shape, tuple(float(v) for v in color), alpha))


@contextmanager
def recording():
    """Temporarily make the sdf shape functions return plain descriptions."""
    saved = {n: getattr(sdf, n) for n in ("arc", "capsule", "ring", "disc", "union")}
    sdf.arc = lambda x, y, cx, cy, r, w, start, sweep, caps="round": ("arc", cx, cy, r, w, start, sweep)
    sdf.capsule = lambda x, y, ax, ay, bx, by, w: ("line", ax, ay, bx, by, w)
    sdf.ring = lambda x, y, cx, cy, r, w: ("ring", cx, cy, r, w)
    sdf.disc = lambda x, y, cx, cy, r: ("disc", cx, cy, r)
    sdf.union = lambda *ds: ("union", ds)
    try:
        yield
    finally:
        for n, f in saved.items():
            setattr(sdf, n, f)


def flatten(ops):
    out = []
    for shape, color, alpha in ops:
        if shape[0] == "union":
            out += [(s, color, alpha) for s in shape[1]]
        else:
            out.append((shape, color, alpha))
    return out


def mark_ops(cx, cy, u, ring, sat):
    rec = Recorder()
    with recording():
        brand.draw_mark(rec, cx, cy, u, ring, sat)
    return flatten(rec.ops)


def wordmark_ops(x0, base, h, fg, acc):
    rec = Recorder()
    with recording():
        right = marks.wordmark(rec, x0, base, h, fg, acc)
    return flatten(rec.ops), right


# ------------------------------------------------------------------------------------------- scenes

def mark_scene(dark=True, pad=0.03):
    """Mark only, cropped to its bounding box plus `pad` (fraction). Returns (ops, width, height)."""
    u = 1000.0
    half = brand.MARK_EXTENT * u * (1 + pad)
    ring, sat = (marks.INK["white"], marks.INK["cyan"]) if dark else (marks.INK["black"], marks.INK["cyan_light"])
    return mark_ops(half, half, u, ring, sat), 2 * half, 2 * half


def wordmark_scene(dark=True, margin=0.12):
    h = 1000.0
    fg, acc = (marks.INK["white"], marks.INK["cyan"]) if dark else (marks.INK["black"], marks.INK["cyan_light"])
    m = margin * h
    asc = 1.45 * h
    ops, right = wordmark_ops(m, m + asc, h, fg, acc)
    return ops, right + m, asc + 0.15 * h + 2 * m


def lockup_scene(dark=True):
    """Mark + wordmark with the proportions of the approved board."""
    H = 1000.0
    fg, acc = (marks.INK["white"], marks.INK["cyan"]) if dark else (marks.INK["black"], marks.INK["cyan_light"])
    u = H * 0.95
    ops = mark_ops(H / 2, H / 2, u, fg, acc)
    xh = H * 0.36
    w_ops, right = wordmark_ops(H * 1.02, H / 2 + xh * 0.62, xh, fg, acc)
    left_pad = H / 2 - brand.MARK_EXTENT * u
    return ops + w_ops, right + left_pad, H


# ------------------------------------------------------------------------------------------- SVG

def _hex(c):
    return "#%02X%02X%02X" % tuple(int(round(v * 255)) for v in c)


def svg_shape(shape, color):
    col = _hex(color)
    k = shape[0]
    if k == "disc":
        _, cx, cy, r = shape
        return f'<circle cx="{cx:.2f}" cy="{cy:.2f}" r="{r:.2f}" fill="{col}"/>'
    if k == "ring":
        _, cx, cy, r, w = shape
        return f'<circle cx="{cx:.2f}" cy="{cy:.2f}" r="{r:.2f}" fill="none" stroke="{col}" stroke-width="{w:.2f}"/>'
    if k == "line":
        _, ax, ay, bx, by, w = shape
        return (f'<path d="M{ax:.2f} {ay:.2f}L{bx:.2f} {by:.2f}" fill="none" stroke="{col}" '
                f'stroke-width="{w:.2f}" stroke-linecap="round"/>')
    if k == "arc":
        _, cx, cy, r, w, start, sweep = shape
        a0, a1 = math.radians(start), math.radians(start + sweep)
        x0, y0 = cx + r * math.cos(a0), cy + r * math.sin(a0)
        x1, y1 = cx + r * math.cos(a1), cy + r * math.sin(a1)
        large = 1 if sweep > 180 else 0
        return (f'<path d="M{x0:.2f} {y0:.2f}A{r:.2f} {r:.2f} 0 {large} 1 {x1:.2f} {y1:.2f}" fill="none" '
                f'stroke="{col}" stroke-width="{w:.2f}" stroke-linecap="round"/>')
    raise ValueError(k)


def to_svg(scene, background=None):
    ops, W, H = scene
    body = "".join("\n  " + svg_shape(s, c) for s, c, _ in ops)
    bg = f'\n  <rect width="{W:.2f}" height="{H:.2f}" fill="{background}"/>' if background else ""
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W:.2f} {H:.2f}" '
            f'width="{W:.0f}" height="{H:.0f}">{bg}{body}\n</svg>\n')


# ------------------------------------------------------------------------------------------- PDF

def _arc_beziers(cx, cy, r, a0, a1):
    """Bezier segments for an arc from angle a0 to a1 (radians, a1 > a0), ≤ 90 degrees each."""
    n = max(1, int(math.ceil((a1 - a0) / (math.pi / 2) - 1e-9)))
    step = (a1 - a0) / n
    k = 4.0 / 3.0 * math.tan(step / 4)
    segs = []
    for i in range(n):
        t0, t1 = a0 + i * step, a0 + (i + 1) * step
        p0 = (cx + r * math.cos(t0), cy + r * math.sin(t0))
        p3 = (cx + r * math.cos(t1), cy + r * math.sin(t1))
        p1 = (p0[0] - k * r * math.sin(t0), p0[1] + k * r * math.cos(t0))
        p2 = (p3[0] + k * r * math.sin(t1), p3[1] - k * r * math.cos(t1))
        segs.append((p0, p1, p2, p3))
    return segs


def _pdf_path(segs):
    out = [f"{segs[0][0][0]:.3f} {segs[0][0][1]:.3f} m"]
    for _, p1, p2, p3 in segs:
        out.append(f"{p1[0]:.3f} {p1[1]:.3f} {p2[0]:.3f} {p2[1]:.3f} {p3[0]:.3f} {p3[1]:.3f} c")
    return "\n".join(out)


def pdf_shape(shape, color):
    r, g, b = color
    k = shape[0]
    if k == "disc":
        _, cx, cy, rad = shape
        path = _pdf_path(_arc_beziers(cx, cy, rad, 0, 2 * math.pi))
        return f"{r:.4f} {g:.4f} {b:.4f} rg\n{path}\nh f"
    stroke = f"{r:.4f} {g:.4f} {b:.4f} RG\n1 J 1 j\n"
    if k == "ring":
        _, cx, cy, rad, w = shape
        path = _pdf_path(_arc_beziers(cx, cy, rad, 0, 2 * math.pi))
        return f"{stroke}{w:.3f} w\n{path}\nh S"
    if k == "line":
        _, ax, ay, bx, by, w = shape
        return f"{stroke}{w:.3f} w\n{ax:.3f} {ay:.3f} m {bx:.3f} {by:.3f} l S"
    if k == "arc":
        _, cx, cy, rad, w, start, sweep = shape
        path = _pdf_path(_arc_beziers(cx, cy, rad, math.radians(start), math.radians(start + sweep)))
        return f"{stroke}{w:.3f} w\n{path}\nS"
    raise ValueError(k)


def to_pdf(scene):
    ops, W, H = scene
    # SVG-style coordinates (y down) -> PDF (y up)
    content = f"q\n1 0 0 -1 0 {H:.3f} cm\n" + "\n".join(pdf_shape(s, c) for s, c, _ in ops) + "\nQ\n"
    stream = content.encode("latin-1")
    objs = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {W:.3f} {H:.3f}] /Contents 4 0 R /Resources << >> >>".encode(),
        b"<< /Length %d >>\nstream\n" % len(stream) + stream + b"endstream",
    ]
    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for i, o in enumerate(objs, 1):
        offsets.append(len(out))
        out += f"{i} 0 obj\n".encode() + o + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode()
    for off in offsets:
        out += f"{off:010d} 00000 n \n".encode()
    out += f"trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)
