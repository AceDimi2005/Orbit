"""Boards for the three logo directions (output/brand-2026-11/directions/)."""
import sys
sys.path.insert(0, '.')
import numpy as np
from PIL import Image, ImageDraw
import marks, sdf
from sdf import rgb
INK = marks.INK

def squircle_mask(size, ss=3):
    c = sdf.Canvas(size * ss, size * ss)
    c.paint(sdf.squircle(c.x, c.y, size * ss / 2, size * ss / 2, size * ss / 2 - 0.5, n=5.0), INK['white'])
    return c.image().getchannel('A').resize((size, size), Image.LANCZOS)

def ios_icon(d, size, tint='dark'):
    art = marks.icon_tile(d, size * 2, tint=tint).image(True).resize((size, size), Image.LANCZOS).convert('RGBA')
    art.putalpha(squircle_mask(size))
    return art

def watch_icon(d, size):
    art = marks.icon_tile(d, size * 2).image(True).resize((size, size), Image.LANCZOS).convert('RGBA')
    m = Image.new('L', (size * 4, size * 4), 0); ImageDraw.Draw(m).ellipse((0, 0, size * 4 - 1, size * 4 - 1), fill=255)
    art.putalpha(m.resize((size, size), Image.LANCZOS))
    return art

def lockup(d, h_px, dark=True, ss=2):
    H = h_px * ss
    W = int(H * 4.3)
    c = sdf.Canvas(W, H)
    fg = INK['white'] if dark else INK['black']
    acc = INK['cyan'] if dark else INK['cyan_light']
    bg = INK['black'] if dark else INK['paper']
    c.fill(bg)
    u = H * 0.95
    if d == 'C':
        marks.mark_eclipse(c, H / 2, H / 2, u, fg, acc, bg, disc_color=rgb('#26262B') if dark else rgb('#D9D9DF'))
    else:
        marks.MARKS[d](c, H / 2, H / 2, u, fg, acc, bg)
    xh = H * 0.36
    marks.wordmark(c, H * 1.02, H / 2 + xh * 0.62, xh, fg, acc)
    return c.image(True).resize((W // ss, H // ss), Image.LANCZOS)

def board(d):
    B = Image.new('RGB', (1600, 1000), (22, 22, 25))
    B.paste(ios_icon(d, 420), (60, 60), ios_icon(d, 420))
    li = ios_icon(d, 200, 'light'); B.paste(li, (520, 60), li)
    w = watch_icon(d, 200); B.paste(w, (520, 280), w)
    x = 760
    for s in (180, 120, 87, 60, 40, 29):
        ic = ios_icon(d, s); B.paste(ic, (x, 60 + (180 - s)), ic); x += s + 26
    # macOS-ish small (16/32 px) on a light menu strip
    strip = Image.new('RGB', (420, 60), (236, 236, 240)); B.paste(strip, (760, 300))
    x = 780
    for s in (16, 32):
        ic = ios_icon(d, s); B.paste(ic, (x, 330 - s // 2), ic); x += s + 30
    for s in (16, 32):
        ic = ios_icon(d, s, 'light'); B.paste(ic, (x, 330 - s // 2), ic); x += s + 30
    B.paste(lockup(d, 150, True), (60, 520))
    B.paste(lockup(d, 150, False), (60, 700))
    return B

for d in 'ABC':
    board(d).save(f'directions/direction-{d}.png', optimize=True)
    print('saved', d)
