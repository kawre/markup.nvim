"""Compose the showcase video: title, 3x (real Claude Code prompt -> TUI), end card.

compose.py OUT.mp4 | compose.py --still T OUT.png  (reads out/*.pkl from capture.py)
"""
import os, subprocess, sys, bisect, pickle
import scenes
from PIL import ImageChops, Image, ImageDraw, ImageFont, ImageFilter
import gridrender as g
import mascot
import wordmark
import importlib.util as _iu

HERE = os.path.dirname(os.path.abspath(__file__))
_spec = _iu.spec_from_file_location("gridrender_big", os.path.join(HERE, "gridrender.py"))
gb = _iu.module_from_spec(_spec)
_spec.loader.exec_module(gb)
gb.set_cell(19, 38, 31)

W, H = 1920, 1080
FPS = 30
INTER = "/usr/share/fonts/inter/Inter.ttc"
MONO = "/usr/share/fonts/TTF/JetBrainsMonoNerdFontMono-Bold.ttf"
MONO_R = "/usr/share/fonts/TTF/JetBrainsMonoNerdFontMono-Regular.ttf"


def inter(size, w="Bold"):
    return ImageFont.truetype(INTER, size, index={"Bold": 32, "SemiBold": 30, "Medium": 28, "Regular": 20, "ExtraBold": 34}[w])


def ease(x):
    x = max(0.0, min(1.0, x))
    return 1 - (1 - x) ** 3


def ease_io(x):
    x = max(0.0, min(1.0, x))
    return 3 * x * x - 2 * x * x * x


# ---------- background ----------
# A pixel art night at hanami: a dithered dusk sky, stars, a full moon, and
# hills with sakura trees, drawn at one pixel per petal pixel and scaled up so
# it reads as the same pixel art as the mascot. The middle stays calm for the
# windows and the titles.
PETAL = 6  # the size of one petal pixel, and of one background pixel

BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
SKY = [(17, 12, 22), (24, 15, 30), (34, 19, 38), (48, 24, 46), (66, 31, 54), (88, 40, 62)]
HILL_FAR, HILL_NEAR = (38, 22, 40), (24, 15, 27)
BLOSSOM = [(120, 58, 88), (150, 74, 106), (176, 96, 126)]
TRUNK = (58, 34, 50)
MOON, MOON_SHADE = (246, 232, 214), (222, 200, 186)


def make_bg():
    import math
    import random

    w, h = W // PETAL, H // PETAL
    px = Image.new("RGB", (w, h))
    p = px.load()
    rng = random.Random(11)
    horizon = int(h * 0.78)

    # Sky: bands of plum to dusk rose, dithered into each other.
    for y in range(h):
        f = min(1.0, y / horizon) ** 2.6 * (len(SKY) - 1)
        band, frac = int(f), f - int(f)
        for x in range(w):
            b = band + (1 if frac * 16 > BAYER[y % 4][x % 4] else 0)
            p[x, y] = SKY[min(b, len(SKY) - 1)]

    # Moon, top right, with a dithered halo.
    # In the strip above the window, between the scene title and its tag.
    mx, my, mr = int(w * 0.63), 12, 7
    for y in range(max(0, my - 3 * mr), my + 3 * mr):
        for x in range(mx - 3 * mr, min(w, mx + 3 * mr)):
            d = math.hypot(x - mx, y - my)
            if d <= mr:
                shade = (x - mx) + (y - my) * 0.6 > mr * 0.55
                p[x, y] = MOON_SHADE if shade else MOON
            elif d <= mr * 2.4 and (mr * 2.4 - d) / (mr * 1.4) * 10 > BAYER[y % 4][x % 4]:
                r, g_, b = p[x, y]
                p[x, y] = (r + 18, g_ + 12, b + 16)
    for cx, cy in ((-3, -2), (-2, -2), (-3, -1), (2, 1), (-1, 3), (0, 3)):
        p[mx + cx, my + cy] = MOON_SHADE

    # Stars, fewer towards the horizon, a few with a cross.
    for _ in range(70):
        x, y = rng.randrange(w), int(rng.random() ** 1.8 * horizon * 0.85)
        if math.hypot(x - mx, y - my) < mr * 2.6:
            continue
        bright = rng.random() < 0.12
        col = (226, 204, 214) if bright else (112, 82, 110)
        p[x, y] = col
        if bright:
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                if 0 <= x + dx < w and 0 <= y + dy < h:
                    p[x + dx, y + dy] = (120, 86, 118)

    # Hills: a far ridge and a near one.
    def ridge(base, amp, k, ph):
        return [int(base + amp * math.sin(x * k + ph) + amp * 0.5 * math.sin(x * k * 2.3 + ph * 1.7)) for x in range(w)]

    far, near = ridge(horizon - 4, 5, 0.035, 0.8), ridge(horizon + 8, 6, 0.028, 2.4)
    for x in range(w):
        for y in range(far[x], h):
            p[x, y] = HILL_FAR
        for y in range(near[x], h):
            p[x, y] = HILL_NEAR

    # Sakura trees on the near hill, at the sides only: a trunk, and a canopy
    # of a few round clumps, lit from the moon, shaded below.
    def tree(tx, size):
        ty = near[tx]
        cy = int(ty - size * 1.5)
        for y in range(cy, ty + 1):
            p[tx, y] = TRUNK
            if y > cy + size // 3:
                p[tx + 1, y] = TRUNK
        clumps = [(0, 0, size * 0.75)] + [
            (rng.uniform(-1.1, 1.1) * size, rng.uniform(-0.5, 0.3) * size, rng.uniform(0.4, 0.6) * size)
            for _ in range(4)
        ]
        x0, x1 = int(tx - size * 2), int(tx + size * 2)
        y0, y1 = int(cy - size * 1.4), int(cy + size)
        for y in range(y0, y1):
            for x in range(x0, x1):
                if not (0 <= x < w and 0 <= y < h):
                    continue
                inside = [(cx, cyy, r) for cx, cyy, r in clumps if math.hypot(x - tx - cx, (y - cy - cyy) * 1.3) <= r]
                if not inside:
                    continue
                cx, cyy, r = inside[0]
                # light from the upper right, where the moon is
                lit = ((x - tx - cx) - (y - cy - cyy) * 1.3) / r
                if lit > 0.55:
                    col = BLOSSOM[2]
                elif lit < -0.5 or y - cy > size * 0.4:
                    col = BLOSSOM[0]
                else:
                    col = BLOSSOM[1]
                p[x, y] = col
        for _ in range(size):
            x, y = int(tx + rng.uniform(-1.4, 1.4) * size), int(cy + rng.uniform(-1, 0.6) * size)
            if 0 <= x < w and 0 <= y < h and p[x, y] in BLOSSOM:
                p[x, y] = (206, 132, 160)

    for tx, size in ((16, 7), (40, 5), (w - 22, 8), (w - 46, 5), (w - 64, 3)):
        tree(tx, size)

    return px.resize((W, H), Image.Resampling.NEAREST)


# Petals drifting down: (x, y, speed, sway phase, shape), from a fixed seed
_rng = __import__("random").Random(7)
PETALS = [(_rng.uniform(0, W), _rng.uniform(0, H), _rng.uniform(18, 40), _rng.uniform(0, 6.3), _rng.randrange(2)) for _ in range(26)]
PETAL_SHAPES = [[".S.", "Sss", ".s."], ["Ss", "ss"]]


def petals(img, t, alpha=1.0):
    import math
    lay = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(lay)
    for x0, y0, v, ph, shape in PETALS:
        y = (y0 + v * t) % (H + 60) - 30
        x = (x0 + 40 * math.sin(t * 0.6 + ph)) % W
        x, y = int(x) // PETAL * PETAL, int(y) // PETAL * PETAL
        for r, row in enumerate(PETAL_SHAPES[shape]):
            for c, ch in enumerate(row):
                if ch != ".":
                    col = (255, 200, 216) if ch == "S" else (244, 143, 177)
                    d.rectangle((x + c * PETAL, y + r * PETAL, x + (c + 1) * PETAL - 1, y + (r + 1) * PETAL - 1), fill=col + (int(110 * alpha),))
    img.paste(lay, (0, 0), lay)


def mascot_img(t, scale):
    """The mascot at time t: it hops every two seconds and blinks now and then."""
    if t % 2.0 < 0.15:
        art = mascot.FRAMES["squash"]
    elif t % 3.5 > 3.35:
        art = mascot.FRAMES["blink"]
    else:
        art = mascot.FRAMES["idle"]
    return mascot.to_image(art, scale)


BG = make_bg()

# ---------- window chrome ----------
WX, WY = 50, 156
GW, GH = 130 * g.CW, 30 * g.CH
TB = 38
WIN_W, WIN_H = GW, GH + TB


def window_mask():
    m = Image.new("L", (WIN_W, WIN_H), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, WIN_W - 1, WIN_H - 1), 16, fill=255)
    return m


WMASK = window_mask()
SHADOW = Image.new("L", (W, H), 0)
ImageDraw.Draw(SHADOW).rounded_rectangle((WX + 10, WY + 24, WX + WIN_W - 10, WY + WIN_H + 20), 20, fill=200)
SHADOW = SHADOW.filter(ImageFilter.GaussianBlur(28))
BG_SHADOWED = Image.composite(Image.new("RGB", (W, H), (0, 0, 0)), BG, SHADOW)


def window(grid_img, title, bg_rgb):
    win = Image.new("RGB", (WIN_W, WIN_H), bg_rgb)
    d = ImageDraw.Draw(win)
    d.rectangle((0, 0, WIN_W, TB), fill=(28, 22, 26))
    for i, col in enumerate([(243, 139, 168), (249, 226, 175), (166, 227, 161)]):
        d.ellipse((18 + i * 24, TB // 2 - 7, 32 + i * 24, TB // 2 + 7), fill=col)
    f = ImageFont.truetype(MONO_R, 17)
    d.text((WIN_W // 2, TB // 2), title, font=f, fill=(188, 171, 168), anchor="mm")
    win.paste(grid_img, ((WIN_W - grid_img.width) // 2, TB + (GH - grid_img.height) // 2))
    return win


# ---------- clips ----------
class Clip:
    def __init__(self, path):
        d = pickle.load(open(path, "rb"))
        self.hl, self.frames = d["hl"], d["frames"]
        self.times = [f[0] for f in self.frames]
        self.cache = {}

    def frame(self, t):
        i = max(0, bisect.bisect_right(self.times, t) - 1)
        return i, self.frames[i]


def render_nvim(clip, t):
    i, f = clip.frame(t)
    key = i
    if key not in clip.cache:
        clip.cache = {key: g.render(f[2], clip.hl, f[1])}
    return clip.cache[key], f[1]["bg"]


# Claude Code in the mochi palette, as a terminal color scheme would give it:
# its default colors, grays and slash commands move to the theme's, and its
# orange stays.
CLAUDE_COLORS = {
    0x14161B: 0x211B1F,  # background: base
    0xE0E2EA: 0xF3E7DC,  # text: cream
    0x888888: 0x8F7F85,  # dim gray: overlay
    0x999999: 0xBCABA8,  # gray: subtext
    0xB1B9F9: 0xF29BB7,  # slash commands: sakura
    0x000000: 0x211B1F,  # black behind the logo: base
}


def claude_theme(clip, defaults):
    """The clip's highlights and default colors in the mochi palette."""
    if not hasattr(clip, "themed_hl"):
        clip.themed_hl = {
            a: {k: CLAUDE_COLORS.get(v, v) if k in ("foreground", "background", "special") else v for k, v in attrs.items()}
            for a, attrs in clip.hl.items()
        }
    return clip.themed_hl, {k: CLAUDE_COLORS.get(v, v) if k in ("fg", "bg") else v for k, v in defaults.items()}


def render_claude(clip, t, typing_end):
    i, f = clip.frame(t)
    grid = [list(r) for r in f[2]]
    # hide the account notice ("login expires") the CLI prints at startup
    for r, row in enumerate(grid):
        if "login expires" in "".join(c for c, _ in row):
            grid[r] = [(" ", 0)] * len(row)
    hl, defaults = claude_theme(clip, f[1])
    img = gb.render(grid, hl, defaults)
    g = gb
    # the input line: the row between the two rules that holds the prompt marker
    d = ImageDraw.Draw(img)
    rules = [r for r, row in enumerate(grid) if sum(1 for c, _ in row if c == "─") > 80]
    if len(rules) >= 2:
        top, bot = rules[-2], rules[-1]
        last_r, last_c = top + 1, 2
        for r in range(top + 1, bot):
            line = "".join(c for c, _ in grid[r]).rstrip()
            if line.strip():
                last_r, last_c = r, len(line)
        blink = t < typing_end or int(t * 2) % 2 == 0
        if blink:
            x, y = last_c * g.CW, last_r * g.CH
            d.rectangle((x + 1, y + 3, x + g.CW - 1, y + g.CH - 3), fill=(243, 231, 220))
    return img, defaults["bg"]


# ---------- text helpers ----------
def text_layer(draw_fn):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    draw_fn(ImageDraw.Draw(layer), layer)
    return layer


def gradient_text(text, font, colors):
    bbox = font.getbbox(text)
    w, h = bbox[2], bbox[3]
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).text((0, 0), text, font=font, fill=255)
    grad = Image.new("RGB", (w, h))
    gd = ImageDraw.Draw(grad)
    for x in range(w):
        p = x / max(1, w - 1) * (len(colors) - 1)
        a, b = colors[int(p)], colors[min(len(colors) - 1, int(p) + 1)]
        fr = p - int(p)
        gd.line((x, 0, x, h), fill=tuple(int(a[k] + (b[k] - a[k]) * fr) for k in range(3)))
    out = Image.new("RGBA", (w, h))
    out.paste(grad, (0, 0), mask)
    return out


# Hanami dango: sakura, cream, matcha
GRAD = [(242, 155, 183), (247, 185, 203), (243, 231, 220), (201, 217, 166), (174, 203, 138)]


def with_alpha(layer, a):
    if a >= 1:
        return layer
    r, g_, b, al = layer.split()
    al = al.point(lambda v: int(v * a))
    return Image.merge("RGBA", (r, g_, b, al))


CREAM = (243, 231, 220)
SAKURA = (255, 186, 208)


JB = "/usr/share/fonts/TTF/JetBrainsMono-{}.ttf"


def jb(text, size, color, weight="ExtraBold"):
    """A line in JetBrains Mono, cut to its ink, in one color or a gradient."""
    font = ImageFont.truetype(JB.format(weight), size)
    if not isinstance(color[0], int):
        return gradient_text(text, font, color)
    l, t, r, b = font.getbbox(text)
    out = Image.new("RGBA", (r - l, b - t), (0, 0, 0, 0))
    ImageDraw.Draw(out).text((-l, -t), text, font=font, fill=tuple(color) + (255,))
    return out


def paste_center(img, part, y, a=1.0):
    part = with_alpha(part, a)
    img.paste(part, ((W - part.width) // 2, int(y)), part)


def stack(parts, gaps, bottom=760):
    """The y of each part, the whole stack centered in the sky above the hills."""
    total = sum(p.height for p in parts) + sum(gaps)
    y = (bottom - total) // 2 + 20
    ys = []
    for i, p in enumerate(parts):
        ys.append(y)
        y += p.height + (gaps[i] if i < len(gaps) else 0)
    return ys


def title_card(t, dur):
    img = BG.copy()
    a_in = ease(t / 0.7)
    a_out = 1 - ease((t - (dur - 0.35)) / 0.35)
    a = min(a_in, a_out)
    petals(img, t, a)
    mo = mascot_img(t, 14)
    big = wordmark.to_image(wordmark.art("mochi.nvim"), 12)
    sub = jb("Any TUI you can imagine. One prompt away.", 58, CREAM)
    tag = jb("Claude Code + the /mochi:build skill", 38, SAKURA, "Bold")
    y_mo, y_big, y_sub, y_tag = stack([mo, big, sub, tag], [36, 72, 30])
    paste_center(img, mo, y_mo + (1 - ease(t / 0.5)) * 40, a)
    paste_center(img, big, y_big + (1 - a_in) * 30, a)
    sub_a = min(ease((t - 0.35) / 0.6), a_out)
    paste_center(img, sub, y_sub + (1 - sub_a) * 20, sub_a)
    paste_center(img, tag, y_tag, min(ease((t - 0.8) / 0.6), a_out))
    return img


def end_card(t, dur):
    img = BG.copy()
    a = ease(t / 0.6)
    petals(img, t + 3.0, a)
    mo = mascot_img(t, 10)
    l1 = jb("Describe it.", 120, CREAM)
    l2 = jb("See it in Neovim.", 120, GRAD)
    url = jb("github.com/kawre/mochi.nvim", 46, CREAM, "Bold")
    npx = jb("npx skills add kawre/mochi.nvim", 36, SAKURA, "Medium")
    ys = stack([mo, l1, l2, url, npx], [36, 12, 56, 22])
    paste_center(img, mo, ys[0], a)
    paste_center(img, l1, ys[1], a)
    paste_center(img, l2, ys[2], ease((t - 0.45) / 0.6))
    a3 = ease((t - 1.0) / 0.6)
    paste_center(img, url, ys[3], a3)
    paste_center(img, npx, ys[4], a3)
    return img


def tag_chip(tag, color, t, a):
    """The tag at the top right: a pixel chip with a live dot that beats and a
    band of light that sweeps across it now and then."""
    import math
    s = 4  # one pixel of the chip
    text = jb(tag, 28, color, "Bold")
    pad_x, pad_y, dot = 4 * s, 3 * s, 2 * s
    gap = 4 * s  # room for the ring the dot sends out
    w = pad_x + dot + gap + text.width + pad_x
    h = pad_y * 2 + text.height
    chip = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(chip)
    fill = tuple(int(c * 0.18 + 22 * 0.82) for c in color)
    edge = tuple(int(c * 0.55 + 22 * 0.45) for c in color)
    # pixel corners: the border steps in by one pixel at each corner
    d.rectangle((s, 0, w - s - 1, h - 1), fill=edge)
    d.rectangle((0, s, w - 1, h - s - 1), fill=edge)
    d.rectangle((s, s, w - s - 1, h - s - 1), fill=fill)
    # the sweep: a slanted band of light, every 3.2 seconds
    phase = (t % 3.2) / 0.8
    if phase < 1:
        band = Image.new("L", (w, h), 0)
        bd = ImageDraw.Draw(band)
        x0 = -h + phase * (w + 2 * h)
        for y in range(s, h - s, s):
            x = int(x0 + (h - y) * 0.6) // s * s
            bd.rectangle((x, y, x + 4 * s - 1, y + s - 1), fill=40)
            bd.rectangle((x + s, y, x + 3 * s - 1, y + s - 1), fill=70)
        inner = Image.new("L", (w, h), 0)
        ImageDraw.Draw(inner).rectangle((s, s, w - s - 1, h - s - 1), fill=255)
        chip.paste((255, 255, 255), (0, 0), ImageChops.multiply(band, inner))
    # the live dot beats, and a ring of light leaves it on each beat
    p = (t % 1.4) / 1.4
    dy = (h - dot) // 2
    lit = tuple(int(c + (255 - c) * 0.4 * (1 - p)) for c in color)
    if p < 0.5:
        r = int(p * 2 * 2 + 1) * s
        ring = tuple(int(c * (1 - p * 2) + fill[i] * p * 2) for i, c in enumerate(color))
        d.rectangle((pad_x - r, dy - r, pad_x + dot + r - 1, dy + dot + r - 1), outline=ring, width=s)
    d.rectangle((pad_x, dy, pad_x + dot - 1, dy + dot - 1), fill=lit)
    chip.alpha_composite(text, (pad_x + dot + gap, pad_y))
    return with_alpha(chip, a)


def caption(img, label, tag, tag_color, a=1.0, tag_a=1.0, t=0.0):
    lay = with_alpha(jb(label, 60, CREAM), a)
    top = 112 - lay.height
    img.paste(lay, (WX + 4, top), lay)
    chip = tag_chip(tag, tag_color, t, tag_a)
    img.paste(chip, (WX + WIN_W - chip.width, top + (lay.height - chip.height) // 2), chip)


def place_window(img, win, scale=1.0, alpha=1.0):
    if scale != 1.0:
        sw, sh = int(WIN_W * scale), int(WIN_H * scale)
        win = win.resize((sw, sh), Image.BILINEAR)
        mask = WMASK.resize((sw, sh), Image.BILINEAR)
    else:
        sw, sh, mask = WIN_W, WIN_H, WMASK
    if alpha < 1:
        mask = mask.point(lambda v: int(v * alpha))
    x = WX + (WIN_W - sw) // 2
    y = WY + (WIN_H - sh) // 2
    img.paste(win, (x, y), mask)


# ---------- timeline ----------
meta = scenes.META
# The scenes of the video, in order. The git client (demos/git.lua) is not in it for
# now: add ("git", "Git client", 9.9) back after the dashboard to show it.
SCENES = [
    ("dash", "Welcome dashboard", 11.1),
    ("review", "Agent diff review", 15.8),
    ("docker", "Docker manager", 10.6),
]
NV_START = 0.3
TITLE = 2.8
END = 4.0
TRANS = 0.7  # claude -> nvim
GAP = 0.45  # nvim -> next claude

segments = []  # (start, dur, kind, data)
t = 0
segments.append((t, TITLE, "title", None)); t += TITLE
for key, label, nv_len in SCENES:
    m = meta[key]
    cc_from = 6.75
    cc_len = (m["typed"] + 0.9) - cc_from
    segments.append((t, cc_len, "claude", (key, label, cc_from, m)))
    t += cc_len
    segments.append((t, TRANS, "trans", (key, label, cc_from + cc_len, m)))
    t += TRANS
    segments.append((t, nv_len, "nvim", (key, label)))
    t += nv_len
segments.append((t, END, "end", None)); t += END
TOTAL = t

clips = {}


def clip(name):
    if name not in clips:
        clips[name] = Clip(os.path.join(HERE, "out", name))
    return clips[name]


CLAUDE_TAG = ("Claude Code · /mochi:build", (215, 119, 87))
NVIM_TAG = ("Neovim · mochi.nvim", (174, 203, 138))


def claude_window(key, t_clip, m):
    gi, bg = render_claude(clip(f"cc_{key}.pkl"), t_clip, m["typed"])
    return window(gi, "claude — ~/projects/nvim", g.rgb(bg))


def nvim_window(key, t_clip):
    gi, bg = render_nvim(clip(f"clip_{key}.pkl"), t_clip)
    return window(gi, "nvim — ~/projects/nvim", g.rgb(bg))


def frame_at(T):
    i = max(0, bisect.bisect_right([s[0] for s in segments], T) - 1)
    start, dur, kind, data = segments[i]
    lt = T - start
    if kind == "title":
        return title_card(lt, dur)
    if kind == "end":
        return end_card(lt, dur)
    img = BG_SHADOWED.copy()
    petals(img, T)
    key, label = data[0], data[1]
    first = segments[i - 1][2] in ("title", "nvim") if kind == "claude" else False
    if kind == "claude":
        _, _, cc_from, m = data
        fade = ease(lt / 0.45) if first else 1
        caption(img, label, *CLAUDE_TAG, a=fade, tag_a=fade, t=T)
        place_window(img, claude_window(key, cc_from + lt, m), scale=0.97 + 0.03 * fade, alpha=fade)
    elif kind == "trans":
        _, _, cc_at, m = data
        p = ease_io(lt / dur)
        caption(img, label, *(CLAUDE_TAG if p < 0.5 else NVIM_TAG), tag_a=abs(1 - 2 * p), t=T)
        a = claude_window(key, cc_at, m)
        b = nvim_window(key, NV_START + lt * 0.5)
        place_window(img, b, scale=0.97 + 0.03 * p)
        place_window(img, a, scale=1 + 0.04 * p, alpha=1 - p)
    elif kind == "nvim":
        nxt = segments[i + 1][2] if i + 1 < len(segments) else None
        out = 1 - ease((lt - (dur - GAP)) / GAP)
        tag_in = 1
        caption(img, label, *NVIM_TAG, a=out, tag_a=out, t=T)
        place_window(img, nvim_window(key, NV_START + TRANS * 0.5 + lt), alpha=out, scale=1 - 0.03 * (1 - out))
    return img


def main():
    args = sys.argv[1:]
    if args and args[0] == "--still":
        frame_at(float(args[1])).save(args[2])
        return
    out = args[0]
    fps = FPS
    n = int(TOTAL * fps)
    print(f"{TOTAL:.1f}s, {n} frames", file=sys.stderr)
    ff = subprocess.Popen([
        "ffmpeg", "-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(fps), "-i", "-",
        "-c:v", "libx264", "-preset", "slow", "-crf", "16", "-pix_fmt", "yuv420p", "-movflags", "+faststart", out,
    ], stdin=subprocess.PIPE)
    for k in range(n):
        ff.stdin.write(frame_at(k / fps).tobytes())
        if k % 150 == 0:
            print(f"{k}/{n}", file=sys.stderr)
    ff.stdin.close()
    ff.wait()


if __name__ == "__main__":
    main()
