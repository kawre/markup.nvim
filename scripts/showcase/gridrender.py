"""Render a captured Neovim grid to a PIL image, cell by cell."""
from functools import lru_cache
from PIL import Image, ImageDraw, ImageFont

FONT_DIR = "/usr/share/fonts/TTF/"
CW, CH = 14, 28
FONT_SIZE = 23
FONTS = {
    (False, False): ImageFont.truetype(FONT_DIR + "JetBrainsMonoNerdFontMono-Regular.ttf", FONT_SIZE),
    (True, False): ImageFont.truetype(FONT_DIR + "JetBrainsMonoNerdFontMono-Bold.ttf", FONT_SIZE),
    (False, True): ImageFont.truetype(FONT_DIR + "JetBrainsMonoNerdFontMono-Italic.ttf", FONT_SIZE),
    (True, True): ImageFont.truetype(FONT_DIR + "JetBrainsMonoNerdFontMono-BoldItalic.ttf", FONT_SIZE),
}
ASC = FONTS[(False, False)].getmetrics()[0]
BASELINE = (CH - (ASC + FONTS[(False, False)].getmetrics()[1])) // 2 + ASC


def rgb(n):
    return ((n >> 16) & 255, (n >> 8) & 255, n & 255)


def set_cell(cw, ch, font_size):
    """Change the cell size (used for the smaller GIF)."""
    global CW, CH, BASELINE, ASC
    CW, CH = cw, ch
    for k in list(FONTS):
        b, i = k
        name = "JetBrainsMonoNerdFontMono-" + {(0, 0): "Regular", (1, 0): "Bold", (0, 1): "Italic", (1, 1): "BoldItalic"}[(int(b), int(i))]
        FONTS[k] = ImageFont.truetype(FONT_DIR + name + ".ttf", font_size)
    a, d = FONTS[(False, False)].getmetrics()
    ASC = a
    BASELINE = (CH - (a + d)) // 2 + a
    glyph_mask.cache_clear()
    block_mask.cache_clear()


from fontTools.ttLib import TTFont

_CMAP = set(TTFont(FONT_DIR + "JetBrainsMonoNerdFontMono-Regular.ttf").getBestCmap().keys())
FALLBACK_PATH = FONT_DIR + "IosevkaNerdFontMono-Regular.ttf"


@lru_cache(maxsize=None)
def fallback_font(size):
    return ImageFont.truetype(FALLBACK_PATH, size)


@lru_cache(maxsize=None)
def glyph_mask(ch, bold, italic):
    img = Image.new("L", (CW * 2, CH), 0)
    font = FONTS[(bold, italic)]
    if len(ch) == 1 and ord(ch) not in _CMAP:
        font = fallback_font(font.size + 2)
    ImageDraw.Draw(img).text((0, BASELINE), ch, font=font, fill=255, anchor="ls")
    return img


# Block elements and box drawing are drawn as geometry so they tile seamlessly.
def _blocks():
    w, h = 8, 8  # eighths
    B = {}
    B["█"] = [(0, 0, 8, 8)]
    B["▀"] = [(0, 0, 8, 4)]
    B["▄"] = [(0, 4, 8, 8)]
    B["▌"] = [(0, 0, 4, 8)]
    B["▐"] = [(4, 0, 8, 8)]
    for i, c in enumerate("▁▂▃▄▅▆▇"):
        B[c] = [(0, 8 - (i + 1), 8, 8)]
    for i, c in enumerate("▏▎▍▌▋▊▉"):
        B[c] = [(0, 0, i + 1, 8)]
    B["▔"] = [(0, 0, 8, 1)]
    B["▕"] = [(7, 0, 8, 8)]
    B["▖"] = [(0, 4, 4, 8)]
    B["▗"] = [(4, 4, 8, 8)]
    B["▘"] = [(0, 0, 4, 4)]
    B["▝"] = [(4, 0, 8, 4)]
    B["▚"] = B["▘"] + B["▗"]
    B["▞"] = B["▝"] + B["▖"]
    B["▙"] = B["▌"] + B["▄"]
    B["▛"] = B["▌"] + B["▀"]
    B["▜"] = B["▐"] + B["▀"]
    B["▟"] = B["▐"] + B["▄"]
    return B


BLOCKS = _blocks()
SHADES = {"░": 64, "▒": 128, "▓": 192}
# box drawing: (up, down, left, right) weight 1=light 2=heavy 3=double
BOX = {}
for c, v in {
    "─": (0, 0, 1, 1), "│": (1, 1, 0, 0), "┌": (0, 1, 0, 1), "┐": (0, 1, 1, 0), "└": (1, 0, 0, 1), "┘": (1, 0, 1, 0),
    "├": (1, 1, 0, 1), "┤": (1, 1, 1, 0), "┬": (0, 1, 1, 1), "┴": (1, 0, 1, 1), "┼": (1, 1, 1, 1),
    "━": (0, 0, 2, 2), "┃": (2, 2, 0, 0), "┏": (0, 2, 0, 2), "┓": (0, 2, 2, 0), "┗": (2, 0, 0, 2), "┛": (2, 0, 2, 0),
    "╭": "arc", "╮": "arc", "╰": "arc", "╯": "arc",
}.items():
    BOX[c] = v


@lru_cache(maxsize=None)
def block_mask(ch):
    img = Image.new("L", (CW, CH), 0)
    d = ImageDraw.Draw(img)
    if ch in BLOCKS:
        for x0, y0, x1, y1 in BLOCKS[ch]:
            d.rectangle((round(x0 * CW / 8), round(y0 * CH / 8), round(x1 * CW / 8) - 1, round(y1 * CH / 8) - 1), fill=255)
    elif ch in SHADES:
        d.rectangle((0, 0, CW, CH), fill=SHADES[ch])
    elif 0x2800 <= ord(ch) <= 0x28FF:
        bits = ord(ch) - 0x2800
        dots = [(0, 0), (0, 1), (0, 2), (1, 0), (1, 1), (1, 2), (0, 3), (1, 3)]
        r = max(1, CW // 6)
        for i, (dx, dy) in enumerate(dots):
            if bits >> i & 1:
                cx = CW * (1 + 2 * dx) / 4
                cy = CH * (1 + 2 * dy) / 8
                d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=255)
    elif ch in BOX:
        v = BOX[ch]
        mx, my = CW // 2, CH // 2
        t = max(2, CW // 7)
        if v == "arc":
            rad = CW // 2
            # quarter arc connecting two edges
            if ch == "╭":
                d.arc((mx, my, mx + 2 * rad, my + 2 * rad), 180, 270, fill=255, width=t)
                d.line((mx, my + rad, mx, CH), fill=255, width=t)
                d.line((mx + rad, my, CW, my), fill=255, width=t)
            elif ch == "╮":
                d.arc((mx - 2 * rad, my, mx, my + 2 * rad), 270, 360, fill=255, width=t)
                d.line((mx, my + rad, mx, CH), fill=255, width=t)
                d.line((0, my, mx - rad, my), fill=255, width=t)
            elif ch == "╰":
                d.arc((mx, my - 2 * rad, mx + 2 * rad, my), 90, 180, fill=255, width=t)
                d.line((mx, 0, mx, my - rad), fill=255, width=t)
                d.line((mx + rad, my, CW, my), fill=255, width=t)
            elif ch == "╯":
                d.arc((mx - 2 * rad, my - 2 * rad, mx, my), 0, 90, fill=255, width=t)
                d.line((mx, 0, mx, my - rad), fill=255, width=t)
                d.line((0, my, mx - rad, my), fill=255, width=t)
        else:
            up, down, left, right = v
            for on, box in ((up, (mx, 0, mx, my)), (down, (mx, my, mx, CH)), (left, (0, my, mx, my)), (right, (mx, my, CW, my))):
                if on:
                    d.line(box, fill=255, width=t * on)
    else:
        return None
    return img


def is_geom(ch):
    return ch in BLOCKS or ch in SHADES or ch in BOX or (len(ch) == 1 and 0x2800 <= ord(ch) <= 0x28FF)


def render(grid, hl, defaults, cursor=None):
    rows, cols = len(grid), len(grid[0])
    dfg, dbg = defaults["fg"], defaults["bg"]
    img = Image.new("RGB", (cols * CW, rows * CH), rgb(dbg))
    draw = ImageDraw.Draw(img)
    for r, line in enumerate(grid):
        y = r * CH
        # backgrounds in runs
        c = 0
        while c < cols:
            a = hl.get(line[c][1], {})
            bg = a.get("foreground", dfg) if a.get("reverse") else a.get("background", dbg)
            e = c + 1
            while e < cols:
                b = hl.get(line[e][1], {})
                if (b.get("foreground", dfg) if b.get("reverse") else b.get("background", dbg)) != bg:
                    break
                e += 1
            if bg != dbg:
                draw.rectangle((c * CW, y, e * CW - 1, y + CH - 1), fill=rgb(bg))
            c = e
        for c, (ch, hid) in enumerate(line):
            if ch == " " or ch == "":
                continue
            a = hl.get(hid, {})
            fg = a.get("background", dbg) if a.get("reverse") else a.get("foreground", dfg)
            x = c * CW
            if is_geom(ch):
                m = block_mask(ch)
            else:
                m = glyph_mask(ch, bool(a.get("bold")), bool(a.get("italic")))
            img.paste(rgb(fg), (x, y, x + m.width, y + m.height), m)
            if a.get("underline") or a.get("undercurl"):
                draw.line((x, y + CH - 3, x + CW, y + CH - 3), fill=rgb(a.get("special", fg)), width=1)
    return img
