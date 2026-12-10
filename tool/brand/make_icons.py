#!/usr/bin/env python3
"""Generate every platform icon from the Hajira Khata logo geometry.

The logo is three stacked rounded pages with ledger lines on the front page
(master: assets/brand/hajira_khata_logo.svg, 150x150 units). Everything is
rounded rectangles, so Pillow draws it directly at 4x and downsamples.

Run from the repo root:  python tool/brand/make_icons.py
Writes (overwrites) the committed icon files for Windows, Android and web.
Needs Pillow (pip install pillow).
"""
from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]

TILE = "#4C42C9"      # app hero start
PAGE_BACK = "#6A5BE0"  # app hero end
PAGE_MID = "#B3ACF6"   # light accent tint
PAGE_FRONT = "#F6F5F1"  # app paper
LINE = "#DDDAD0"
GOLD = "#F2B866"       # app amber

# (x0, y0, x1, y1, radius, colour) in 150-unit space.
PAGES = [
    (33, 33, 91, 91, 15, PAGE_BACK),
    (46, 46, 104, 104, 15, PAGE_MID),
    (59, 59, 117, 117, 15, PAGE_FRONT),
]
LINES = [
    (69, 74, 107, 79, 2.5, LINE),
    (69, 85, 107, 90, 2.5, LINE),
    (69, 96, 93, 101, 2.5, GOLD),
]
SS = 4  # supersampling factor


def _rr(d: ImageDraw.ImageDraw, box, r, fill, s: float, dx: float = 0, dy: float = 0) -> None:
    x0, y0, x1, y1 = box
    d.rounded_rectangle(
        [(x0 * s + dx, y0 * s + dy), (x1 * s + dx, y1 * s + dy)],
        radius=r * s,
        fill=fill,
    )


def logo(size: int, *, lines: bool | None = None, tile: bool = True) -> Image.Image:
    """The full logo (rounded tile + pages) at [size] px, transparent corners."""
    if lines is None:
        lines = size > 24
    big = size * SS
    s = big / 150
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if tile:
        _rr(d, (0, 0, 150, 150), 34, TILE, s)
    for x0, y0, x1, y1, r, c in PAGES:
        _rr(d, (x0, y0, x1, y1), r, c, s)
    if lines:
        for x0, y0, x1, y1, r, c in LINES:
            _rr(d, (x0, y0, x1, y1), r, c, s)
    return img.resize((size, size), Image.LANCZOS)


def pages_only(size: int, content: float, *, mono: bool = False, bg: str | None = None) -> Image.Image:
    """Pages (no tile) centred in a [size] canvas, the page group spanning
    [content] of the canvas width. [mono]: one white silhouette with gaps
    between pages and cut-out lines (Android themed icon). [bg]: full-bleed
    background colour (web maskable icons)."""
    big = size * SS
    group = 84.0  # pages span 33..117 in logo units
    s = big * content / group
    off = big / 2 - 75 * s  # centre the logo's 75,75 point
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0) if bg is None else bg)
    d = ImageDraw.Draw(img)
    if mono:
        white, clear = (255, 255, 255, 255), (0, 0, 0, 0)
        gap = 4
        for i, (x0, y0, x1, y1, r, _) in enumerate(PAGES):
            if i > 0:
                _rr(d, (x0 - gap, y0 - gap, x1 + gap, y1 + gap), r + gap, clear, s, off, off)
            _rr(d, (x0, y0, x1, y1), r, white, s, off, off)
        for x0, y0, x1, y1, r, _ in LINES:
            _rr(d, (x0, y0, x1, y1), r, clear, s, off, off)
    else:
        for x0, y0, x1, y1, r, c in PAGES:
            _rr(d, (x0, y0, x1, y1), r, c, s, off, off)
        for x0, y0, x1, y1, r, c in LINES:
            _rr(d, (x0, y0, x1, y1), r, c, s, off, off)
    return img.resize((size, size), Image.LANCZOS)


def save(img: Image.Image, rel: str) -> None:
    path = ROOT / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path)
    print("wrote", rel)


def main() -> None:
    # Windows: multi-size .ico (small sizes without the ledger lines).
    sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
    imgs = [logo(n) for n in sizes]
    ico = ROOT / "windows/runner/resources/app_icon.ico"
    imgs[-1].save(ico, format="ICO", sizes=[(n, n) for n in sizes], append_images=imgs[:-1])
    print("wrote windows/runner/resources/app_icon.ico")

    # Android legacy launcher icons.
    dens = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
    for name, k in dens.items():
        save(logo(round(48 * k)), f"android/app/src/main/res/mipmap-{name}/ic_launcher.png")
        # Adaptive layers: 108 dp canvas, pages within the 66 dp safe zone.
        fg = round(108 * k)
        save(pages_only(fg, 0.56), f"android/app/src/main/res/mipmap-{name}/ic_launcher_foreground.png")
        save(pages_only(fg, 0.56, mono=True), f"android/app/src/main/res/mipmap-{name}/ic_launcher_monochrome.png")

    # Web.
    save(logo(32), "web/favicon.png")
    save(logo(192), "web/icons/Icon-192.png")
    save(logo(512), "web/icons/Icon-512.png")
    save(pages_only(192, 0.62, bg=TILE), "web/icons/Icon-maskable-192.png")
    save(pages_only(512, 0.62, bg=TILE), "web/icons/Icon-maskable-512.png")

    # Brand PNG for docs / store listings.
    save(logo(1024), "assets/brand/hajira_khata_logo_1024.png")


if __name__ == "__main__":
    main()
