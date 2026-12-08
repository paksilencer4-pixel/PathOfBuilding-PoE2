#!/usr/bin/env python3
"""Generate Thai glyph atlases for PoB's SimpleGraphic font renderer.

Writes <out>/Thai.tgf and <out>/Thai.<h>.tga for every height PoB's fonts use.
Format (read by the patched r_font.cpp; unknown to old builds, which ignore it):
  HEIGHT h;
  THAI dyPlain dyUpper leftDx;  // per-height tone-mark adjustments in atlas pixels:
      // dyPlain after a bare consonant, dyUpper after an upper vowel (or before SARA AM),
      // leftDx for upper marks over tall consonants (ป ฝ ฟ ฬ)
  UGLYPH cp x y w sl sr top bottom;
      // cp in hex; the glyph bitmap is w x (bottom-top) at (x,y) in the texture and covers
      // rows top..bottom relative to the top of the text line (top may be negative: Thai
      // stacked marks rise above the line box). Baseline matches PoB's Latin fonts.
"""
import sys, os
from PIL import Image, ImageDraw, ImageFont

FONT = sys.argv[1] if len(sys.argv) > 1 else "NotoSansThai.ttf"
OUT = sys.argv[2] if len(sys.argv) > 2 else "out"
WEIGHT = int(sys.argv[3]) if len(sys.argv) > 3 else 500
NAME = sys.argv[4] if len(sys.argv) > 4 else "Thai"
HEIGHTS = [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 32, 36, 40, 48, 56, 64]
CPS = list(range(0x0E01, 0x0E3B)) + list(range(0x0E3F, 0x0E5C))
EM_RATIO = 0.88      # font em size relative to line height (PoB Latin cap height ~0.6h)
BASELINE = 0.78      # baseline row relative to line height, matches Liberation Sans atlases

os.makedirs(OUT, exist_ok=True)
tgf = []
for h in HEIGHTS:
    em = max(6, round(h * EM_RATIO))
    font = ImageFont.truetype(FONT, em, layout_engine=ImageFont.Layout.BASIC)
    try:
        font.set_variation_by_axes([WEIGHT, 100])  # axes: wght, wdth
    except Exception:
        pass
    base = round(h * BASELINE)
    glyphs = []
    for cp in CPS:
        ch = chr(cp)
        l, t, r, b = font.getbbox(ch, anchor="ls")
        adv = font.getlength(ch)
        if r <= l:
            l, r = 0, 0
        glyphs.append((cp, ch, l, r, adv))
    # render each glyph into a tall scratch cell, then keep only its ink rows
    PAD = h
    cells = []
    for cp, ch, l, r, adv in glyphs:
        w = r - l
        top = bottom = 0
        bmp = None
        if w > 0:
            cell = Image.new("L", (w, h + 2 * PAD), 0)
            ImageDraw.Draw(cell).text((-l, base + PAD), ch, font=font, fill=255, anchor="ls")
            bb = cell.getbbox()
            if bb:
                top, bottom = bb[1] - PAD, bb[3] - PAD
                bmp = cell.crop((0, bb[1], w, bb[3]))
        cells.append((cp, l, r, adv, w, top, bottom, bmp))
    tex_w = 256 if h <= 24 else 512
    x = y = 0
    row_h = 0
    places = []
    for c in cells:
        cp, l, r, adv, w, top, bottom, bmp = c
        gh = bottom - top
        if x + w + 1 > tex_w:
            x = 0; y += row_h + 1; row_h = 0
        places.append((c, x, y))
        x += w + 1
        row_h = max(row_h, gh)
    tex_h = 1
    while tex_h < y + row_h + 1:
        tex_h *= 2
    img = Image.new("RGBA", (tex_w, tex_h), (255, 255, 255, 0))
    mask = Image.new("L", (tex_w, tex_h), 0)
    tgf.append(f"HEIGHT {h};")
    for (cp, l, r, adv, w, top, bottom, bmp), gx, gy in places:
        if bmp is not None:
            mask.paste(bmp, (gx, gy))
        sl = l if w > 0 else 0
        sr = round(adv) - (r if w > 0 else 0)
        tgf.append(f"UGLYPH {cp:04X} {gx} {gy} {w} {sl} {sr} {top} {bottom};")
    img.putalpha(mask)
    img.save(os.path.join(OUT, f"{NAME}.{h}.tga"))
    # mark adjustments: lower tone marks onto plain consonants, shift marks left of tall consonants
    def ink_rows(ch):
        cell = Image.new("L", (em * 2, h * 2), 0)
        ImageDraw.Draw(cell).text((em // 2, base + h // 2), ch, font=font, fill=255, anchor="ls")
        bb = cell.getbbox()
        return (bb[1] - h // 2, bb[3] - h // 2) if bb else (0, 0)
    kor_top = ink_rows("\u0E01")[0]
    tone_top, tone_bot = ink_rows("\u0E48")
    upper_top = min(ink_rows("\u0E35")[0], ink_rows("\u0E34")[0], ink_rows("\u0E31")[0])
    gap = 1 if h < 24 else 2
    dy_plain = max(0, kor_top - gap - tone_bot)
    dy_upper = min(0, upper_top - gap - tone_bot)
    left_dx = -max(1, round(em * 0.13))
    tgf.insert(len(tgf) - len(places), f"THAI {dy_plain} {dy_upper} {left_dx};")
open(os.path.join(OUT, f"{NAME}.tgf"), "w").write("\n".join(tgf) + "\n")
print("wrote", OUT)
