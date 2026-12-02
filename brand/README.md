# Orbit brand · Satelit

The mark is one thick ring with a gap — the same ring the app draws for CPU and GPU — with a cyan satellite riding in the gap.
The wordmark is `orbit`, drawn from scratch with round-capped strokes; the dot of the **i** is the satellite.

![brand sheet](brand-sheet.png)

## Regenerate everything

```sh
python3 brand/make_icons.py                      # all app icons, vectors, PNGs, brand sheet, contact sheet
python3 brand/make_icons.py --only ios,mac       # groups: ios app watch mac tv windows vector sheet
python3 brand/make_icons.py --contact /tmp/orbit-brand/contact.png
```

Needs Python 3 with `numpy` and `Pillow` (no other dependencies). Everything is drawn from the same signed-distance
geometry (`sdf.py`, `marks.py`, `brand.py`); `vector.py` records those same shapes to write SVG and PDF, so raster and vector
can't drift apart. `contact.png` is a read-back of every icon as it sits in the asset catalogs.

| File | What it is |
|---|---|
| `make_icons.py` | One command that rewrites every asset below |
| `brand.py` | Colours, the mark, the colourways, the macOS shape, tvOS layers, lockups |
| `vector.py` | SVG / PDF export (hand-written PDF, strokes with round caps) |
| `sdf.py`, `marks.py` | The approved renderer and wordmark from the logo exploration (unchanged) |
| `vector/` | `orbit-{mark,wordmark,lockup}-on-{dark,light}.{svg,pdf}` — "on-dark" has white ink, "on-light" black ink |
| `png/` | 1024 px icons of every colourway, dark and tinted variants, transparent and opaque lockups, wordmarks |
| `legacy/` | The pre-brand artwork (planet and ring), kept verbatim; the Classic icons in the app come from it |
| `reference/` | The approved direction-A board and the original exploration scripts |

### Where the assets land

| Platform | Location |
|---|---|
| iPhone / iPad | `Orbit-iOS/Orbit/Assets.xcassets/AppIcon.appiconset` (light, dark, tinted 1024) and `AppIcon-{Neon,Gold,Crimson,Matrix,Minimal}.appiconset` |
| Classic icons (static) | `AppIcon-Classic*.appiconset` — not regenerated |
| Icon picker thumbnails | `Assets.xcassets/IconPreviews/` |
| In-app logo | `OrbitMark.imageset` (tile), `OrbitLogo.imageset`, `OrbitWordmark.imageset` (PDF, light and dark) and the SwiftUI `OrbitBrandMark` view |
| macOS | `Orbit-iOS/OrbitMac/Assets.xcassets/AppIcon.appiconset` (16–1024) |
| watchOS | `Orbit-iOS/OrbitWatch/Assets.xcassets/AppIcon.appiconset` |
| tvOS | `Orbit-iOS/OrbitTV/Assets.xcassets/AppIcon.brandassets` (layered icons, App Store icon, Top Shelf and Top Shelf Wide) |
| Windows | `Orbit-Windows-Agent/orbit.ico` (16, 20, 24, 32, 40, 48, 64, 128, 256) and the copy inside `Orbit-Windows-Agent.zip` |

## Colour

| Name | Hex | Use |
|---|---|---|
| Satellite cyan (on dark) | `#64D2FF` | The satellite on dark tiles and backgrounds |
| Satellite cyan (on light) | `#0A7EA8` | The satellite on light backgrounds |
| Ring white | `#FFFFFF` | The ring and wordmark on dark |
| Ink black | `#0E0E10` | The ring and wordmark on light |
| Tile top / bottom | `#1E1E22` → `#0A0A0C` | The icon tile's vertical gradient |
| Paper | `#F5F5F7` | Light backgrounds |

Pro colourways (ring · satellite · tile top → bottom): Cyber Neon `#FF2FBF` · `#35E8FF` · `#2B0B45`→`#0C0216`;
Solar Gold `#F5C242` · `#FFF2CC` · `#262016`→`#0B0905`; Crimson `#FF3B52` · `#FFB39A` · `#2A0C12`→`#0B0305`;
Matrix `#26E868` · `#D4FFE2` · `#08201A`→`#020A07`; Titanium (light) `#1B1C20` · `#5D6270` · `#F7F7F9`→`#CDD0D8`.
iOS tinted variant: ring `#B9B9B9`, satellite `#FFFFFF` on a grey gradient (the system recolours it).

## Geometry

Relative to `u`, the side of the icon: ring centreline radius `0.300 u`, stroke `0.088 u` with round caps, a 58° gap centred at
−45° (upper right), satellite radius `0.060 u` centred on the ring's centreline in the middle of the gap. The mark's bounding box is
`±0.344 u` around the centre. The default iOS icon is drawn at `u` = the full 1024 px; watchOS uses 1.10 × (the circle crop leaves room),
macOS draws inside the 824 px shape of the 1024 grid.

## Clear space

Keep at least **half the mark's radius** free on every side of the mark or lockup. Nothing — text, edges, other marks — enters that space.

## Minimum sizes

* Mark on its own: 16 px (digital), 6 mm (print). Below 72 px the generator thickens the strokes slightly (optical sizing); do the same by hand — don't just scale the 1024 artwork down.
* Lockup (mark + wordmark): 24 px high. Wordmark alone: 12 px x-height.
* App icons: use the generated sizes only.

## Do

* Use white ring + `#64D2FF` satellite on dark, black ring + `#0A7EA8` on light.
* Keep the gap in the upper right; the satellite always sits in the gap.
* Use the SVG/PDF files for anything bigger than 256 px.

## Don't

* Stretch, skew or rotate the mark; the gap stays at the upper right.
* Recolour the satellite outside the published colourways, or give ring and satellite the same colour.
* Add glows, shadows, outlines or gradients to the mark itself (the macOS shadow belongs to the icon shape).
* Close the gap or move the satellite onto the ring.
* Re-typeset the wordmark in a font.
