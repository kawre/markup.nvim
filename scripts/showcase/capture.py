"""Drive a real `nvim --embed` through its UI protocol and record every flush.

Usage: capture.py NAME, one of `scenes.CLIPS`; writes out/NAME.pkl.
Each step is [t, kind, arg]: "lua" runs Lua without waiting, "keys" types.
"""
import os, pickle, subprocess, sys, threading, time
import msgpack
import scenes

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
NAME = sys.argv[1]
scene = scenes.CLIPS[NAME]
os.makedirs(os.path.join(HERE, "out"), exist_ok=True)
env = dict(os.environ, MARKUP_REPO=REPO, SHOWCASE_DIR=HERE)
env.setdefault("SHOWCASE_CLAUDE_CWD", os.path.expanduser("~/projects/nvim"))
# The plugin Claude Code loads, with the skill: this repository, as it is installed.
env.setdefault("SHOWCASE_PLUGIN_DIR", REPO)
COLS, ROWS = scene["cols"], scene["rows"]

proc = subprocess.Popen(
    ["nvim", "--embed", "--clean", "-n", "-i", "NONE"],
    stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd=REPO, env=env,
)
packer = msgpack.Packer()
msgid = 0
lock = threading.Lock()


def request(method, *args):
    global msgid
    with lock:
        msgid += 1
        proc.stdin.write(packer.pack([0, msgid, method, list(args)]))
        proc.stdin.flush()


grid = [[(" ", 0)] * COLS for _ in range(ROWS)]
hl = {0: {}}
defaults = {"fg": 0xE0E2EA, "bg": 0x14161B}
frames = []  # (t, defaults, grid snapshot)


def scrub(grid):
    """A copy of the grid without Claude Code's account notices, such as the usage
    warning, which belong to whoever records and are not part of the demo."""
    out = []
    for r in grid:
        text = "".join(c[0] for c in r).strip()
        out.append([(" ", c[1]) for c in r] if text.startswith("You've used") else list(r))
    return out
hl_snapshots = {}
cursor = [0, 0]
errors = []
t0 = None


def handle_redraw(batches):
    global grid
    for batch in batches:
        name, *calls = batch
        for a in calls:
            if name == "grid_resize":
                _, w, h = a
                grid = [[(" ", 0)] * w for _ in range(h)]
            elif name == "default_colors_set":
                defaults["fg"], defaults["bg"] = a[0], a[1]
            elif name == "hl_attr_define":
                hl[a[0]] = a[1]
            elif name == "grid_clear":
                grid = [[(" ", 0)] * len(grid[0]) for _ in grid]
            elif name == "grid_line":
                _, row, col, cells = a[:4]
                line = grid[row]
                cur = 0
                for c in cells:
                    text = c[0]
                    if len(c) > 1:
                        cur = c[1]
                    rep = c[2] if len(c) > 2 else 1
                    for _ in range(rep):
                        if col < len(line):
                            line[col] = (text, cur)
                        col += 1
            elif name == "grid_scroll":
                _, top, bot, left, right, rows, _cols = a
                if rows > 0:
                    for r in range(top, bot - rows):
                        grid[r][left:right] = grid[r + rows][left:right]
                else:
                    for r in range(bot - 1, top - rows - 1, -1):
                        grid[r][left:right] = grid[r + rows][left:right]
            elif name == "grid_cursor_goto":
                cursor[0], cursor[1] = a[1], a[2]
            elif name == "flush":
                if t0 is not None:
                    frames.append((time.monotonic() - t0, dict(defaults), scrub(grid), tuple(cursor)))


def reader():
    unpacker = msgpack.Unpacker(raw=False)
    while True:
        data = proc.stdout.read1(65536)
        if not data:
            return
        unpacker.feed(data)
        for msg in unpacker:
            if msg[0] == 2 and msg[1] == "redraw":
                handle_redraw(msg[2])
            elif msg[0] == 1 and msg[2] is not None:
                errors.append(msg[2])
            elif msg[0] == 0:  # request from nvim: answer nil
                with lock:
                    proc.stdin.write(packer.pack([1, msg[1], None, None]))
                    proc.stdin.flush()


threading.Thread(target=reader, daemon=True).start()
request("nvim_ui_attach", COLS, ROWS, {"rgb": True, "ext_linegrid": True})
request("nvim_exec_lua", open(os.path.join(HERE, "init.lua")).read(), [])
time.sleep(scene.get("settle", 1.0))
t0 = time.monotonic()
for t, kind, arg in scene["steps"]:
    while time.monotonic() - t0 < t:
        time.sleep(0.002)
    if kind == "lua":
        request("nvim_exec_lua", arg, [])
    elif kind == "keys":
        request("nvim_input", arg)
while time.monotonic() - t0 < scene["end"]:
    time.sleep(0.01)
end = time.monotonic() - t0
request("nvim_command", "qa!")
time.sleep(0.3)
proc.kill()
for e in errors:
    print("ERR", e, file=sys.stderr)
pickle.dump({"cols": COLS, "rows": ROWS, "hl": hl, "frames": frames, "end": end}, open(os.path.join(HERE, "out", NAME + ".pkl"), "wb"))
print(f"{len(frames)} flushes over {end:.1f}s, {len(errors)} errors")
