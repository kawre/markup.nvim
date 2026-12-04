"""Compose the showcase video: title, 3x (real Claude Code prompt -> TUI), end card.

compose.py OUT.mp4 | compose.py --still T OUT.png  (reads out/*.pkl from capture.py)
"""
import os, subprocess, sys, bisect, pickle
import scenes
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import gridrender as g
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
def make_bg():
    bg = Image.new("RGB", (W, H), (11, 11, 18))
    glow = Image.new("RGB", (W, H), (0, 0, 0))
    d = ImageDraw.Draw(glow)
    d.ellipse((-300, -400, 900, 500), fill=(70, 48, 110))
    d.ellipse((1200, 600, 2300, 1500), fill=(30, 60, 110))
    glow = glow.filter(ImageFilter.GaussianBlur(220))
    return Image.blend(bg, glow, 0.55)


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
    d.rectangle((0, 0, WIN_W, TB), fill=(24, 24, 37))
    for i, col in enumerate([(243, 139, 168), (249, 226, 175), (166, 227, 161)]):
        d.ellipse((18 + i * 24, TB // 2 - 7, 32 + i * 24, TB // 2 + 7), fill=col)
    f = ImageFont.truetype(MONO_R, 17)
    d.text((WIN_W // 2, TB // 2), title, font=f, fill=(166, 173, 200), anchor="mm")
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


def render_claude(clip, t, typing_end):
    i, f = clip.frame(t)
    grid = [list(r) for r in f[2]]
    # hide the account notice ("login expires") the CLI prints at startup
    for r, row in enumerate(grid):
        if "login expires" in "".join(c for c, _ in row):
            grid[r] = [(" ", 0)] * len(row)
    img = gb.render(grid, clip.hl, f[1])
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
            d.rectangle((x + 1, y + 3, x + g.CW - 1, y + g.CH - 3), fill=(205, 214, 244))
    return img, f[1]["bg"]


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


GRAD = [(137, 180, 250), (116, 199, 236), (148, 226, 213), (166, 227, 161)]


def with_alpha(layer, a):
    if a >= 1:
        return layer
    r, g_, b, al = layer.split()
    al = al.point(lambda v: int(v * a))
    return Image.merge("RGBA", (r, g_, b, al))


def title_card(t, dur):
    img = BG.copy()
    a_in = ease(t / 0.7)
    a_out = 1 - ease((t - (dur - 0.35)) / 0.35)
    a = min(a_in, a_out)
    big = gradient_text("markup.nvim", inter(150, "ExtraBold"), GRAD)
    y = int(330 + (1 - a_in) * 30)
    img.paste(with_alpha(big, a), ((W - big.width) // 2, y), with_alpha(big, a))
    sub_a = min(ease((t - 0.35) / 0.6), a_out)
    lay = text_layer(lambda d, l: d.text((W // 2, 590 + (1 - sub_a) * 20), "Any TUI you can imagine. One prompt away.", font=inter(52, "SemiBold"), fill=(205, 214, 244, int(255 * sub_a)), anchor="mm"))
    img.paste(lay, (0, 0), lay)
    tag_a = min(ease((t - 0.8) / 0.6), a_out)
    lay = text_layer(lambda d, l: d.text((W // 2, 680), "Claude Code  +  the /markup-nvim:build skill", font=ImageFont.truetype(MONO, 30), fill=(203, 166, 247, int(255 * tag_a)), anchor="mm"))
    img.paste(lay, (0, 0), lay)
    return img


def end_card(t, dur):
    img = BG.copy()
    a = ease(t / 0.6)
    l1 = text_layer(lambda d, l: d.text((W // 2, 360), "Describe it.", font=inter(110, "ExtraBold"), fill=(205, 214, 244, int(255 * a)), anchor="mm"))
    img.paste(l1, (0, 0), l1)
    a2 = ease((t - 0.45) / 0.6)
    big = gradient_text("See it in Neovim.", inter(110, "ExtraBold"), GRAD)
    img.paste(with_alpha(big, a2), ((W - big.width) // 2, 440), with_alpha(big, a2))
    a3 = ease((t - 1.0) / 0.6)
    mono = ImageFont.truetype(MONO, 34)

    def d3(d, l):
        d.text((W // 2, 700), "github.com/kawre/markup.nvim", font=mono, fill=(205, 214, 244, int(255 * a3)), anchor="mm")
        d.text((W // 2, 760), "npx skills add kawre/markup.nvim", font=ImageFont.truetype(MONO_R, 28), fill=(203, 166, 247, int(255 * a3)), anchor="mm")

    l3 = text_layer(d3)
    img.paste(l3, (0, 0), l3)
    return img


def caption(img, label, tag, tag_color, a=1.0, tag_a=1.0):
    lay = text_layer(lambda d, l: (
        d.text((WX + 4, 100), label, font=inter(54, "Bold"), fill=(205, 214, 244, int(255 * a)), anchor="ls"),
    ))
    img.paste(lay, (0, 0), lay)
    f = ImageFont.truetype(MONO, 24)
    tw = f.getlength(tag)
    pill = text_layer(lambda d, l: (
        d.rounded_rectangle((WX + WIN_W - tw - 44, 58, WX + WIN_W, 106), 24, fill=tag_color + (int(46 * tag_a),), outline=tag_color + (int(160 * tag_a),), width=2),
        d.text((WX + WIN_W - 22, 83), tag, font=f, fill=tag_color + (int(255 * tag_a),), anchor="rm"),
    ))
    img.paste(pill, (0, 0), pill)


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


CLAUDE_TAG = ("Claude Code · /markup-nvim:build", (215, 119, 87))
NVIM_TAG = ("Neovim · markup.nvim", (166, 227, 161))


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
    key, label = data[0], data[1]
    first = segments[i - 1][2] in ("title", "nvim") if kind == "claude" else False
    if kind == "claude":
        _, _, cc_from, m = data
        fade = ease(lt / 0.45) if first else 1
        caption(img, label, *CLAUDE_TAG, a=fade, tag_a=fade)
        place_window(img, claude_window(key, cc_from + lt, m), scale=0.97 + 0.03 * fade, alpha=fade)
    elif kind == "trans":
        _, _, cc_at, m = data
        p = ease_io(lt / dur)
        caption(img, label, *(CLAUDE_TAG if p < 0.5 else NVIM_TAG), tag_a=abs(1 - 2 * p))
        a = claude_window(key, cc_at, m)
        b = nvim_window(key, NV_START + lt * 0.5)
        place_window(img, b, scale=0.97 + 0.03 * p)
        place_window(img, a, scale=1 + 0.04 * p, alpha=1 - p)
    elif kind == "nvim":
        nxt = segments[i + 1][2] if i + 1 < len(segments) else None
        out = 1 - ease((lt - (dur - GAP)) / GAP)
        tag_in = 1
        caption(img, label, *NVIM_TAG, a=out, tag_a=out)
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
