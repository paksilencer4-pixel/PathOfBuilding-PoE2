"""Render text exactly the way the patched r_font.cpp does, for checking without Windows."""
import re, sys
from PIL import Image
FONTDIR = "/home/claude/pob2/runtime/SimpleGraphic/Fonts"
UPPER = {0x0E31, 0x0E34, 0x0E35, 0x0E36, 0x0E37, 0x0E47, 0x0E4D}
TONES = set(range(0x0E48, 0x0E4D))
PADY = 6
TALL = {0x0E1B, 0x0E1D, 0x0E1F, 0x0E2C}
def load(path, ext=False):
    hs = {}; cur = None
    for line in open(path):
        m = re.match(r"HEIGHT (\d+);", line)
        if m: cur = {"h": int(m.group(1)), "g": {}, "low": 0, "left": 0, "n": 0}; hs[cur["h"]] = cur; continue
        m = re.match(r"THAI (-?\d+) (-?\d+) (-?\d+);", line)
        if m and cur: cur["plain"], cur["upper"], cur["left"] = map(int, m.groups()); continue
        m = re.match(r"UGLYPH ([0-9A-Fa-f]+) (\d+) (\d+) (\d+) (-?\d+) (-?\d+) (-?\d+) (-?\d+);", line)
        if m and cur: cur["g"][int(m.group(1), 16)] = tuple(map(int, m.groups()[1:])); continue
        m = re.match(r"GLYPH\s+(\d+)\s+(\d+)\s+(\d+)\s+(-?\d+)\s+(-?\d+);", line)
        if m and cur and cur["n"] < 128: cur["g"][cur["n"]] = tuple(map(int, m.groups())) + (0, cur["h"]); cur["n"] += 1
    base = path[:-4]
    for h, c in hs.items(): c["tex"] = Image.open(f"{base}.{h}.tga").convert("RGBA")
    return hs
main = load(f"{FONTDIR}/{sys.argv[3] if len(sys.argv)>3 else 'Liberation Sans'}.tgf")
thai = load("/home/claude/thai-font/out/Thai.tgf")
def adjust(s, i, th):
    cp = s[i]; prev = s[i-1] if i else 0; nxt = s[i+1] if i+1 < len(s) else 0
    dx = dy = 0
    base = prev
    if cp in TONES:
        if prev in UPPER: base = s[i-2] if i >= 2 else 0; dy = th["upper"]
        elif nxt == 0x0E33: dy = th["upper"]
        else: dy = th["plain"]
    if (cp in TONES or cp in UPPER) and base in TALL: dx = th["left"]
    return dx, dy
def render(text, height, out):
    fh = main[min(main, key=lambda k: abs(k - height))]
    th = thai[min(thai, key=lambda k: abs(k - fh["h"]))]
    s = [ord(c) for c in text]
    img = Image.new("RGBA", (len(s) * height, height + 2 * PADY), (20, 20, 28, 255))
    x = 2.0
    for i, cp in enumerate(s):
        if cp < fh["n"]: f, g, dx, dy = fh, fh["g"][cp], 0, 0
        elif cp in th["g"]: f, g = th, th["g"][cp]; dx, dy = adjust(s, i, th)
        else: continue
        gx, gy, w, sl, sr, top, bottom = g
        scale = height / f["h"]
        x += sl * scale
        if w:
            glyph = f["tex"].crop((gx, gy, gx + w, gy + bottom - top))
            if scale != 1: glyph = glyph.resize((max(1, round(w * scale)), max(1, round((bottom - top) * scale))))
            img.alpha_composite(glyph, (int(round(x + dx * scale)), PADY + int(round((top + dy) * scale))))
        x += w * scale + sr * scale
        import math; x = math.ceil(x)
    img = img.crop((0, 0, int(x) + 4, height + 2 * PADY))
    img.save(out)
if __name__ == "__main__":
    render(sys.argv[1], int(sys.argv[2]), "/tmp/sim.png")
