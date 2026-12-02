#!/usr/bin/env python3
"""Regenerate every Orbit brand asset from the one Satelit mark (brand.py + vector.py + sdf.py + marks.py).

    python3 brand/make_icons.py            # everything below
    python3 brand/make_icons.py --only ios,mac   # groups: ios, watch, mac, tv, app, windows, vector, sheet
    python3 brand/make_icons.py --contact /tmp/orbit-brand/contact.png   # also write the contact sheet

Needs Python 3 with numpy and Pillow. Run it from anywhere; paths are relative to the repository root.

Writes (all inside the repository):
  Orbit-iOS/Orbit/Assets.xcassets/AppIcon.appiconset             iPhone/iPad icon: light, dark and tinted 1024
  Orbit-iOS/Orbit/Assets.xcassets/AppIcon-{Neon,Gold,Crimson,Matrix,Minimal}.appiconset   the five Pro icons
  Orbit-iOS/Orbit/Assets.xcassets/IconPreviews/                  thumbnails the icon picker shows (12 icons)
  Orbit-iOS/Orbit/Assets.xcassets/OrbitMark.imageset             in-app logo tile
  Orbit-iOS/Orbit/Assets.xcassets/OrbitLogo.imageset, OrbitWordmark.imageset   vector PDFs (light + dark)
  Orbit-iOS/OrbitWatch/Assets.xcassets/AppIcon.appiconset        watchOS 1024
  Orbit-iOS/OrbitMac/Assets.xcassets/AppIcon.appiconset          macOS 16..1024
  Orbit-iOS/OrbitTV/Assets.xcassets/AppIcon.brandassets          tvOS layered icons, App Store icon, Top Shelf (+Wide)
  Orbit-Windows-Agent/orbit.ico  (+ the copy inside Orbit-Windows-Agent.zip)
  brand/vector/*.svg|pdf, brand/png/*.png, brand/brand-sheet.png

The Classic icon sets (AppIcon-Classic*.appiconset, old planet-and-ring art) are static files and are not touched;
their thumbnails are rebuilt from them.
"""
import argparse
import io
import json
import math
import shutil
import struct
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import numpy as np
from PIL import Image, ImageDraw, ImageFont

import brand
import marks
import sdf
import vector
from brand import STYLES, ALT_KEYS
from sdf import rgb, F

REPO = HERE.parent
IOS = REPO / "Orbit-iOS"
MAIN_ASSETS = IOS / "Orbit/Assets.xcassets"
INFO = {"author": "xcode", "version": 1}

CLASSIC_SETS = {  # picker enum rawValue -> classic app icon set
    "AppIcon-Classic": "AppIcon-Classic",
    "AppIcon-ClassicNeon": "AppIcon-ClassicNeon",
    "AppIcon-ClassicGold": "AppIcon-ClassicGold",
    "AppIcon-ClassicCrimson": "AppIcon-ClassicCrimson",
    "AppIcon-ClassicMatrix": "AppIcon-ClassicMatrix",
    "AppIcon-ClassicMinimal": "AppIcon-ClassicMinimal",
}
SF = "/System/Library/Fonts/SFNS.ttf"


def font(size, weight=500):
    try:
        f = ImageFont.truetype(SF, size)
        try:
            f.set_variation_by_axes([100, min(96, max(17, size)), 400, weight])
        except Exception:
            pass
        return f
    except Exception:
        return ImageFont.load_default()


def write_json(path, obj):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(obj, indent=2) + "\n")


def save_png(img, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, optimize=True)


# ------------------------------------------------------------------------------------------- iOS / iPadOS

def make_ios():
    app = MAIN_ASSETS / "AppIcon.appiconset"
    for old in app.glob("OrbitIcon.png"):      # the pre-brand default lives on as AppIcon-Classic
        old.unlink()
    save_png(brand.square_art(1024, "orbit", "normal").convert("RGB"), app / "AppIcon-1024.png")
    save_png(brand.square_art(1024, "orbit", "dark"), app / "AppIcon-Dark-1024.png")
    save_png(brand.square_art(1024, "orbit", "tinted").convert("RGB"), app / "AppIcon-Tinted-1024.png")
    base = {"idiom": "universal", "platform": "ios", "size": "1024x1024"}
    write_json(app / "Contents.json", {"images": [
        {**base, "filename": "AppIcon-1024.png"},
        {"appearances": [{"appearance": "luminosity", "value": "dark"}], **base, "filename": "AppIcon-Dark-1024.png"},
        {"appearances": [{"appearance": "luminosity", "value": "tinted"}], **base, "filename": "AppIcon-Tinted-1024.png"},
    ], "info": INFO})

    for key, name in ALT_KEYS.items():
        d = MAIN_ASSETS / f"{name}.appiconset"
        for old in d.glob("*.png"):
            old.unlink()
        save_png(brand.square_art(1024, key, "normal").convert("RGB"), d / f"{name}.png")
        write_json(d / "Contents.json", {"images": [{**base, "filename": f"{name}.png"}], "info": INFO})

    # thumbnails for the picker (an app icon set cannot be loaded by name from SwiftUI)
    previews = MAIN_ASSETS / "IconPreviews"
    write_json(previews / "Contents.json", {"info": INFO})
    thumbs = {"default": brand.square_art(360, "orbit", "normal").convert("RGB")}
    for key, name in ALT_KEYS.items():
        thumbs[name] = brand.square_art(360, key, "normal").convert("RGB")
    for raw, folder in CLASSIC_SETS.items():
        src = MAIN_ASSETS / f"{folder}.appiconset" / f"{folder}.png"
        thumbs[raw] = Image.open(src).convert("RGB").resize((360, 360), Image.LANCZOS)
    for raw, img in thumbs.items():
        d = previews / f"IconPreview-{raw}.imageset"
        save_png(img, d / f"IconPreview-{raw}.png")
        write_json(d / "Contents.json", {"images": [{"filename": f"IconPreview-{raw}.png", "idiom": "universal"}], "info": INFO})

    # in-app logo tile (OnboardingView setup step): the default icon art
    mark = MAIN_ASSETS / "OrbitMark.imageset"
    for old in mark.glob("*.png"):
        old.unlink()
    save_png(brand.square_art(512, "orbit", "normal").convert("RGB"), mark / "OrbitMark.png")
    write_json(mark / "Contents.json", {"images": [{"filename": "OrbitMark.png", "idiom": "universal"}], "info": INFO})


def make_app_vectors():
    """Vector logo and wordmark for the asset catalog: ink for light mode, white + cyan for dark mode."""
    for name, scene in (("OrbitLogo", vector.mark_scene), ("OrbitWordmark", vector.wordmark_scene)):
        d = MAIN_ASSETS / f"{name}.imageset"
        d.mkdir(parents=True, exist_ok=True)
        (d / f"{name}.pdf").write_bytes(vector.to_pdf(scene(dark=False)))
        (d / f"{name}-dark.pdf").write_bytes(vector.to_pdf(scene(dark=True)))
        write_json(d / "Contents.json", {
            "images": [
                {"filename": f"{name}.pdf", "idiom": "universal"},
                {"appearances": [{"appearance": "luminosity", "value": "dark"}], "filename": f"{name}-dark.pdf", "idiom": "universal"},
            ],
            "info": INFO,
            "properties": {"preserves-vector-representation": True},
        })


# ------------------------------------------------------------------------------------------- watchOS

def make_watch():
    d = IOS / "OrbitWatch/Assets.xcassets/AppIcon.appiconset"
    for old in d.glob("*.png"):
        old.unlink()
    # watchOS crops the square to a circle: the mark is a little larger, still well inside the circle
    save_png(brand.square_art(1024, "orbit", "normal", glyph=1.10).convert("RGB"), d / "OrbitIcon.png")
    write_json(d / "Contents.json", {"images": [
        {"filename": "OrbitIcon.png", "idiom": "universal", "platform": "watchos", "size": "1024x1024"}], "info": INFO})


# ------------------------------------------------------------------------------------------- macOS

def make_mac():
    d = IOS / "OrbitMac/Assets.xcassets/AppIcon.appiconset"
    for old in d.glob("*.png"):
        old.unlink()
    images = []
    for points in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = points * scale
            name = f"icon_{points}x{points}{'@2x' if scale == 2 else ''}.png"
            save_png(brand.mac_icon(px), d / name)
            images.append({"filename": name, "idiom": "mac", "scale": f"{scale}x", "size": f"{points}x{points}"})
    write_json(d / "Contents.json", {"images": images, "info": INFO})


# ------------------------------------------------------------------------------------------- tvOS

def tv_shelf(width, scale):
    """Top Shelf image: lockup (mark + wordmark) and the tagline on the dark tile gradient. Opaque."""
    W, H = width * scale, 720 * scale
    c = sdf.Canvas(W, H)
    s = STYLES["orbit"]
    c.px[..., :3] = c.vertical(rgb(s.bg_top), rgb(s.bg_bottom))
    c.px[..., 3] = 1
    # a faint cyan bloom behind the mark, off-centre like the satellite
    dx, dy = (c.x - W * 0.40) / H, (c.y - H * 0.46) / H
    c.px[..., :3] = np.clip(c.px[..., :3] + (np.exp(-(dx * dx + dy * dy) / 0.16)[..., None] * 0.045).astype(F) * rgb(s.sat), 0, 1)
    xh = 0.205 * H
    wm_w = marks.wordmark_width(xh)
    u = 0.78 * H
    mark_d = 2 * brand.MARK_EXTENT * u
    gap = 0.07 * H
    group = mark_d + gap + wm_w
    x0 = (W - group) / 2
    cy = H * 0.47
    brand.draw_mark(c, x0 + mark_d / 2, cy, u, rgb(s.ring), rgb(s.sat))
    base = cy + xh * 0.50
    marks.wordmark(c, x0 + mark_d + gap, base, xh, rgb(s.ring), rgb(s.sat))
    img = c.image(opaque=True)
    draw = ImageDraw.Draw(img)
    tag = font(int(0.056 * H), 500)
    draw.text((x0 + mark_d + gap + 0.012 * H, base + 0.135 * H), "Your PC. Within reach.", font=tag, fill=(170, 176, 190), anchor="ls")
    return img


def make_tv():
    brandassets = IOS / "OrbitTV/Assets.xcassets/AppIcon.brandassets"
    for name, (w, h), scales in (("App Icon - App Store", (1280, 768), [1]), ("App Icon", (400, 240), [1, 2])):
        stack = brandassets / f"{name}.imagestack"
        if stack.exists():
            shutil.rmtree(stack)
        names = ["Front", "Middle", "Back"]
        write_json(stack / "Contents.json", {"info": INFO, "layers": [{"filename": f"{n}.imagestacklayer"} for n in names]})
        renders = {s: brand.tv_layers(w * s, h * s) for s in scales}
        for n in names:
            layer = stack / f"{n}.imagestacklayer"
            write_json(layer / "Contents.json", {"info": INFO})
            images = []
            for s in scales:
                fn = f"{n.lower()}@{s}x.png"
                save_png(renders[s][n].convert("RGB") if n == "Back" else renders[s][n], layer / "Content.imageset" / fn)
                images.append({"filename": fn, "idiom": "tv", "scale": f"{s}x"})
            write_json(layer / "Content.imageset" / "Contents.json", {"images": images, "info": INFO})
    for name, width in (("Top Shelf Image", 1920), ("Top Shelf Image Wide", 2320)):
        d = brandassets / f"{name}.imageset"
        shelf2 = tv_shelf(width, 2).convert("RGB")
        save_png(shelf2, d / "shelf@2x.png")
        save_png(shelf2.resize((width, 720), Image.LANCZOS), d / "shelf@1x.png")


# ------------------------------------------------------------------------------------------- Windows

def win_icon(size):
    """Rounded dark tile with the mark, transparent outside the tile (taskbar, tray, exe)."""
    ss = 4 if size <= 64 else (2 if size <= 128 else 1)
    S = size * ss
    s = STYLES["orbit"]
    c = sdf.Canvas(S, S)
    inset = 0.0
    d = sdf.rounded_rect(c.x, c.y, inset, inset, S - inset, S - inset, 0.2237 * (S - 2 * inset))
    c.paint(d, c.vertical(rgb(s.bg_top), rgb(s.bg_bottom)))
    brand.draw_mark(c, S / 2, S / 2, S * 1.04, rgb(s.ring), rgb(s.sat), brand.optical_weight(size))
    img = c.image()
    return img if ss == 1 else img.resize((size, size), Image.LANCZOS)


def ico_bytes(images):
    """A .ico with 32-bit BGRA DIB entries (PNG for 256 px), readable by csc, PyInstaller and old Explorer."""
    blobs = []
    for im in images:
        im = im.convert("RGBA")
        w, h = im.size
        if w >= 256:
            buf = io.BytesIO()
            im.save(buf, "PNG")
            blobs.append((w, h, buf.getvalue()))
            continue
        arr = np.asarray(im)
        bgra = arr[..., [2, 1, 0, 3]][::-1].tobytes()
        mask_row = ((w + 31) // 32) * 4
        header = struct.pack("<IiiHHIIiiII", 40, w, h * 2, 1, 32, 0, len(bgra) + mask_row * h, 0, 0, 0, 0)
        blobs.append((w, h, header + bgra + b"\x00" * (mask_row * h)))
    out = struct.pack("<HHH", 0, 1, len(blobs))
    offset = 6 + 16 * len(blobs)
    for w, h, data in blobs:
        out += struct.pack("<BBBBHHII", w % 256, h % 256, 0, 0, 1, 32, len(data), offset)
        offset += len(data)
    return out + b"".join(b for _, _, b in blobs)


ICO_SIZES = (16, 20, 24, 32, 40, 48, 64, 128, 256)


def make_windows():
    agent = REPO / "Orbit-Windows-Agent"
    data = ico_bytes([win_icon(s) for s in ICO_SIZES])
    (agent / "orbit.ico").write_bytes(data)
    zpath = REPO / "Orbit-Windows-Agent.zip"
    if zpath.exists():   # the release bundle ships its own copy of orbit.ico
        with zipfile.ZipFile(zpath) as zin:
            items = [(i, zin.read(i.filename)) for i in zin.infolist()]
            comment = zin.comment
        tmp = zpath.with_suffix(".zip.tmp")
        with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as zout:
            zout.comment = comment
            for info, blob in items:
                zout.writestr(info, data if info.filename == "Orbit-Windows-Agent/orbit.ico" else blob)
        tmp.replace(zpath)


# ------------------------------------------------------------------------------------------- vector + png exports

def make_vector():
    out = HERE / "vector"
    out.mkdir(exist_ok=True)
    for name, fn in (("mark", vector.mark_scene), ("wordmark", vector.wordmark_scene), ("lockup", vector.lockup_scene)):
        for dark in (True, False):
            tag = "dark" if dark else "light"      # "dark" = for dark backgrounds (white ink)
            scene = fn(dark=dark)
            (out / f"orbit-{name}-on-{tag}.svg").write_text(vector.to_svg(scene))
            (out / f"orbit-{name}-on-{tag}.pdf").write_bytes(vector.to_pdf(scene))
    png = HERE / "png"
    png.mkdir(exist_ok=True)
    for key in STYLES:
        save_png(brand.square_art(1024, key, "normal").convert("RGB"), png / f"icon-{key}-1024.png")
    save_png(brand.square_art(1024, "orbit", "dark"), png / "icon-orbit-dark-1024.png")
    save_png(brand.square_art(1024, "orbit", "tinted").convert("RGB"), png / "icon-orbit-tinted-1024.png")
    save_png(brand.mac_icon(1024), png / "icon-mac-1024.png")
    save_png(brand.lockup_canvas(300, True), png / "lockup-on-dark.png")
    save_png(brand.lockup_canvas(300, False), png / "lockup-on-light.png")
    save_png(brand.lockup_canvas(300, True, bg=False), png / "lockup-transparent-white.png")
    save_png(brand.lockup_canvas(300, False, bg=False), png / "lockup-transparent-ink.png")
    save_png(brand.wordmark_image(160, True), png / "wordmark-white.png")
    save_png(brand.wordmark_image(160, False), png / "wordmark-ink.png")


# ------------------------------------------------------------------------------------------- brand sheet + contact sheet

BG = (22, 22, 25)
PAPER = (245, 245, 247)


def paste(canvas, img, xy):
    img = img.convert("RGBA")
    canvas.alpha_composite(img, (int(xy[0]), int(xy[1])))


def round_mask(img, radius_frac=0.2237):
    S = img.size[0]
    c = sdf.Canvas(S * 2, S * 2)
    c.paint(sdf.rounded_rect(c.x, c.y, 0, 0, S * 2, S * 2, radius_frac * S * 2), rgb("#FFFFFF"))
    m = c.image().getchannel("A").resize((S, S), Image.LANCZOS)
    out = img.convert("RGBA")
    out.putalpha(m)
    return out


def circle_mask(img):
    S = img.size[0]
    m = Image.new("L", (S * 4, S * 4), 0)
    ImageDraw.Draw(m).ellipse((0, 0, S * 4 - 1, S * 4 - 1), fill=255)
    out = img.convert("RGBA")
    out.putalpha(m.resize((S, S), Image.LANCZOS))
    return out


def ios_icon(size, key="orbit", mode="normal"):
    img = brand.square_art(size * 2, key, mode).resize((size, size), Image.LANCZOS)
    if mode == "dark":
        under = Image.new("RGBA", (size, size), (14, 14, 16, 255))
        under.alpha_composite(img.convert("RGBA"))
        img = under
    return round_mask(img)


def text(draw, xy, s, size, fill, weight=500, anchor="la"):
    draw.text(xy, s, font=font(size, weight), fill=fill, anchor=anchor)


def make_sheet(path):
    W, H = 2400, 1700
    sheet = Image.new("RGBA", (W, H), BG + (255,))
    d = ImageDraw.Draw(sheet)
    text(d, (80, 60), "Orbit brand · Satelit", 54, (255, 255, 255), 700)
    text(d, (80, 128), "One ring with a gap, a cyan satellite in the gap. Generated by brand/make_icons.py.", 26, (150, 154, 166), 400)

    # hero icon + colourways
    paste(sheet, ios_icon(520), (80, 200))
    x = 640
    for i, key in enumerate(STYLES):
        paste(sheet, ios_icon(200, key), (x + (i % 3) * 232, 200 + (i // 3) * 270))
        text(d, (x + (i % 3) * 232, 200 + (i // 3) * 270 + 208), STYLES[key].title, 22, (200, 204, 214))
    paste(sheet, ios_icon(200, "orbit", "dark"), (x + 3 * 232 + 20, 200))
    text(d, (x + 3 * 232 + 20, 408), "Dark", 22, (200, 204, 214))
    paste(sheet, ios_icon(200, "orbit", "tinted"), (x + 3 * 232 + 20, 470))
    text(d, (x + 3 * 232 + 20, 678), "Tinted", 22, (200, 204, 214))

    # sizes
    x = 1560
    text(d, (x, 200), "Sizes", 26, (255, 255, 255), 600)
    xx = x
    for s in (180, 120, 87, 60, 40, 29, 20):
        ic = ios_icon(s)
        paste(sheet, ic, (xx, 250 + (180 - s)))
        xx += s + 18
    strip = Image.new("RGBA", (800, 120), (236, 236, 240, 255))
    sheet.alpha_composite(strip, (x, 470))
    xx = x + 20
    for s in (16, 32, 48, 64):
        paste(sheet, brand.mac_icon(s), (xx, 470 + 60 - s // 2))
        xx += s + 28
    paste(sheet, circle_mask(brand.square_art(110, "orbit", "normal", glyph=1.10)), (xx + 20, 475))
    text(d, (x, 610), "macOS 16–64 px (optical weight below 72 px), watchOS circle", 20, (150, 154, 166), 400)

    # lockups
    paste(sheet, brand.lockup_canvas(190, True), (80, 790))
    paste(sheet, brand.lockup_canvas(190, False), (80, 1010))

    # colours
    text(d, (1060, 790), "Colour", 26, (255, 255, 255), 600)
    sw = [("Satellite cyan", "#64D2FF", "on dark"), ("Satellite cyan", "#0A7EA8", "on light"),
          ("Ring white", "#FFFFFF", ""), ("Ink black", "#0E0E10", ""),
          ("Tile top", "#1E1E22", ""), ("Tile bottom", "#0A0A0C", ""), ("Paper", "#F5F5F7", "")]
    for i, (n, hx, note) in enumerate(sw):
        cx, cy = 1060 + (i % 4) * 300, 840 + (i // 4) * 190
        d.rounded_rectangle((cx, cy, cx + 270, cy + 100), radius=16, fill=tuple(int(hx[j:j + 2], 16) for j in (1, 3, 5)),
                            outline=(70, 70, 78), width=2)
        text(d, (cx, cy + 112), n + (" · " + note if note else ""), 20, (220, 224, 232), 500)
        text(d, (cx, cy + 138), hx, 20, (150, 154, 166), 400)

    # clear space and minimum sizes
    text(d, (80, 1230), "Clear space", 26, (255, 255, 255), 600)
    S = 360
    cs = Image.new("RGBA", (S, S), (30, 30, 34, 255))
    c = sdf.Canvas(S, S)
    u = S * 0.50
    brand.draw_mark(c, S / 2, S / 2, u, rgb("#FFFFFF"), rgb("#64D2FF"))
    cs.alpha_composite(c.image(), (0, 0))
    cd = ImageDraw.Draw(cs)
    R = brand.MARK_EXTENT * u
    cd.rectangle((S / 2 - R, S / 2 - R, S / 2 + R, S / 2 + R), outline=(100, 100, 110), width=1)
    cd.rectangle((S / 2 - 1.5 * R, S / 2 - 1.5 * R, S / 2 + 1.5 * R, S / 2 + 1.5 * R), outline=(100, 210, 255), width=2)
    sheet.alpha_composite(cs, (80, 1280))
    text(d, (470, 1300), "Keep at least half the mark's radius free on every side.", 22, (200, 204, 214), 400)
    text(d, (470, 1332), "Never put text, edges or other marks inside the cyan box.", 22, (200, 204, 214), 400)

    text(d, (1060, 1230), "Minimum sizes", 26, (255, 255, 255), 600)
    xx = 1060
    for px, label in ((16, "mark 16 px"), (24, "24"), (32, "32"), (48, "48")):
        c = sdf.Canvas(px * 4, px * 4)
        brand.draw_mark(c, px * 2, px * 2, px * 4 * 1.55, rgb("#FFFFFF"), rgb("#64D2FF"), brand.optical_weight(px))
        paste(sheet, c.image().resize((px, px), Image.LANCZOS), (xx, 1290 + (48 - px)))
        text(d, (xx, 1350), label, 18, (150, 154, 166), 400)
        xx += 120
    paste(sheet, brand.lockup_canvas(24, True), (1060, 1400))
    text(d, (1060 + 24 * 4.3 + 20, 1404), "wordmark lockup 24 px high", 18, (150, 154, 166), 400)

    # do / don't
    text(d, (1060, 1480), "Don't", 26, (255, 255, 255), 600)
    items = [("Stretch", None), ("Recolour dot", None), ("Glow/shadow", None), ("Close gap", None)]
    xx = 1060
    for i, (label, _) in enumerate(items):
        t = Image.new("RGBA", (130, 130), (30, 30, 34, 255))
        c = sdf.Canvas(130, 130)
        if i == 0:
            c2 = sdf.Canvas(130, 130)
            brand.draw_mark(c2, 65, 65, 130, rgb("#FFFFFF"), rgb("#64D2FF"))
            im = c2.image().resize((130, 80), Image.LANCZOS)
            t.alpha_composite(im, (0, 25))
        elif i == 1:
            brand.draw_mark(c, 65, 65, 130, rgb("#FFFFFF"), rgb("#FF3B52"))
            t.alpha_composite(c.image())
        elif i == 2:
            brand.draw_mark(c, 65, 65, 130, rgb("#FFFFFF"), rgb("#64D2FF"))
            im = c.image()
            sh = im.filter(__import__("PIL.ImageFilter", fromlist=["x"]).GaussianBlur(9))
            t.alpha_composite(sh); t.alpha_composite(sh); t.alpha_composite(im)
        else:
            c.paint(sdf.ring(c.x, c.y, 65, 65, 39, 11.4), rgb("#FFFFFF"))
            c.paint(sdf.disc(c.x, c.y, 65 + 39 * math.cos(math.radians(-45)), 65 + 39 * math.sin(math.radians(-45)), 7.8), rgb("#64D2FF"))
            t.alpha_composite(c.image())
        sheet.alpha_composite(t, (xx, 1530))
        text(d, (xx, 1666), label, 16, (150, 154, 166), 400)
        xx += 160
    path.parent.mkdir(parents=True, exist_ok=True)
    sheet.convert("RGB").save(path, optimize=True)


def tv_flat(stack_dir, scale_name):
    layers = []
    for n in ("Back", "Middle", "Front"):
        files = sorted((stack_dir / f"{n}.imagestacklayer/Content.imageset").glob("*.png"))
        files = [f for f in files if scale_name in f.name] or files
        layers.append(Image.open(files[-1]).convert("RGBA"))
    out = layers[0]
    for l in layers[1:]:
        out = Image.alpha_composite(out, l)
    return out


def make_contact(path):
    """Contact sheet of everything on disk: reads the generated files back, so it shows what Xcode will see."""
    tiles = []   # (label, RGBA image)

    def add(label, img):
        tiles.append((label, img.convert("RGBA")))

    app = MAIN_ASSETS / "AppIcon.appiconset"
    add("iOS default (light)", round_mask(Image.open(app / "AppIcon-1024.png")))
    dk = Image.new("RGBA", (1024, 1024), (14, 14, 16, 255))
    dk.alpha_composite(Image.open(app / "AppIcon-Dark-1024.png").convert("RGBA"))
    add("iOS default (dark)", round_mask(dk))
    add("iOS default (tinted)", round_mask(Image.open(app / "AppIcon-Tinted-1024.png")))
    for key, name in ALT_KEYS.items():
        add(f"{STYLES[key].title} (Pro)", round_mask(Image.open(MAIN_ASSETS / f"{name}.appiconset/{name}.png")))
    for raw, folder in CLASSIC_SETS.items():
        add("Classic: " + (raw.replace("AppIcon-Classic", "") or "Orbit"),
            round_mask(Image.open(MAIN_ASSETS / f"{folder}.appiconset/{folder}.png")))
    add("watchOS", circle_mask(Image.open(IOS / "OrbitWatch/Assets.xcassets/AppIcon.appiconset/OrbitIcon.png")))
    mac = IOS / "OrbitMac/Assets.xcassets/AppIcon.appiconset"
    add("macOS 1024", Image.open(mac / "icon_512x512@2x.png"))
    add("macOS 128", Image.open(mac / "icon_128x128.png"))
    add("macOS 32", Image.open(mac / "icon_32x32.png"))
    add("macOS 16", Image.open(mac / "icon_16x16.png"))
    ba = IOS / "OrbitTV/Assets.xcassets/AppIcon.brandassets"
    add("tvOS App Store 1280×768", tv_flat(ba / "App Icon - App Store.imagestack", "@1x"))
    add("tvOS 400×240 @2x", tv_flat(ba / "App Icon.imagestack", "@2x"))
    add("tvOS layer: Back", Image.open(next((ba / "App Icon.imagestack/Back.imagestacklayer/Content.imageset").glob("*@2x.png"))))
    add("tvOS layer: Middle", Image.open(next((ba / "App Icon.imagestack/Middle.imagestacklayer/Content.imageset").glob("*@2x.png"))))
    add("tvOS layer: Front", Image.open(next((ba / "App Icon.imagestack/Front.imagestacklayer/Content.imageset").glob("*@2x.png"))))
    add("Top Shelf 1920×720", Image.open(ba / "Top Shelf Image.imageset/shelf@1x.png"))
    add("Top Shelf Wide 2320×720", Image.open(ba / "Top Shelf Image Wide.imageset/shelf@1x.png"))
    ico = Image.open(REPO / "Orbit-Windows-Agent/orbit.ico")
    sizes = sorted(ico.info.get("sizes", []))
    for s in (256, 48, 32, 16):
        if (s, s) in sizes:
            ico2 = Image.open(REPO / "Orbit-Windows-Agent/orbit.ico")
            ico2.size = (s, s)
            add(f"Windows .ico {s}", ico2.convert("RGBA"))
    add("In-app OrbitMark", round_mask(Image.open(MAIN_ASSETS / "OrbitMark.imageset/OrbitMark.png")))
    pv = MAIN_ASSETS / "IconPreviews"
    add("Picker thumbnail", round_mask(Image.open(pv / "IconPreview-default.imageset/IconPreview-default.png")))

    cell, pad, cols = 260, 28, 6
    rows = math.ceil(len(tiles) / cols)
    W, H = cols * (cell + pad) + pad, rows * (cell + 62) + pad + 90
    sheet = Image.new("RGBA", (W, H), (28, 28, 32, 255))
    d = ImageDraw.Draw(sheet)
    text(d, (pad, 26), "Orbit · every generated icon, read back from the asset catalogs", 30, (255, 255, 255), 600)
    for i, (label, img) in enumerate(tiles):
        cx, cy = pad + (i % cols) * (cell + pad), 90 + (i // cols) * (cell + 62)
        scale = min(cell / img.width, cell / img.height)
        if img.width <= 128:
            scale = min(scale, max(1, 128 / img.width)) if img.width >= 64 else 4 if img.width >= 32 else 8
            scale = min(scale, cell / img.width)
        w2, h2 = max(1, int(img.width * scale)), max(1, int(img.height * scale))
        resample = Image.NEAREST if img.width < 64 else Image.LANCZOS
        sheet.alpha_composite(img.resize((w2, h2), resample), (cx + (cell - w2) // 2, cy + (cell - h2) // 2))
        text(d, (cx, cy + cell + 12), label, 20, (200, 204, 214), 500)
    path.parent.mkdir(parents=True, exist_ok=True)
    sheet.convert("RGB").save(path, optimize=True)


# ------------------------------------------------------------------------------------------- main

GROUPS = {
    "ios": make_ios, "app": make_app_vectors, "watch": make_watch, "mac": make_mac, "tv": make_tv,
    "windows": make_windows, "vector": make_vector,
}


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--only", help="comma separated groups: " + ", ".join(list(GROUPS) + ["sheet"]))
    p.add_argument("--contact", type=Path, help="also write the contact sheet PNG here (and to brand/contact.png)")
    args = p.parse_args()
    wanted = args.only.split(",") if args.only else list(GROUPS) + ["sheet"]
    for name in wanted:
        if name == "sheet":
            make_sheet(HERE / "brand-sheet.png")
        else:
            GROUPS[name]()
        print("done", name)
    if args.contact or not args.only:
        target = args.contact or HERE / "contact.png"
        make_contact(target)
        print("contact sheet", target)
        if args.contact and args.contact.resolve() != (HERE / "contact.png").resolve():
            shutil.copyfile(args.contact, HERE / "contact.png")


if __name__ == "__main__":
    main()
