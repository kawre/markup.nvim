"""The mochi.nvim wordmark: "mochi.nvim" in a chunky pixel font that matches
the mascot, rice cake letters with a red bean outline and a shaded bottom.

wordmark.py writes media/wordmark.png and media/wordmark-<scale>.png. Edit the
glyphs here and run it again. It takes the palette from mascot.py.
"""
import os
from PIL import Image

from mascot import MEDIA, PALETTE, hex_rgba

# Each glyph is 9 rows: 3 for ascenders and dots, then the 6-row x-height.
# "#" is the cake; the outline and the shade are added around it.
GLYPHS = {
    "m": [
        "........",
        "........",
        "........",
        "#######.",
        "########",
        "##.##.##",
        "##.##.##",
        "##.##.##",
        "##.##.##",
    ],
    "o": [
        "......",
        "......",
        "......",
        ".####.",
        "######",
        "##..##",
        "##..##",
        "######",
        ".####.",
    ],
    "c": [
        "......",
        "......",
        "......",
        ".#####",
        "######",
        "##....",
        "##....",
        "######",
        ".#####",
    ],
    "h": [
        "##....",
        "##....",
        "##....",
        "#####.",
        "######",
        "##..##",
        "##..##",
        "##..##",
        "##..##",
    ],
    "i": [
        "##",
        "##",
        "..",
        "##",
        "##",
        "##",
        "##",
        "##",
        "##",
    ],
    ".": [
        "..",
        "..",
        "..",
        "..",
        "..",
        "..",
        "..",
        "##",
        "##",
    ],
    "n": [
        "......",
        "......",
        "......",
        "#####.",
        "######",
        "##..##",
        "##..##",
        "##..##",
        "##..##",
    ],
    "v": [
        "......",
        "......",
        "......",
        "##..##",
        "##..##",
        "##..##",
        "##..##",
        ".####.",
        "..##..",
    ],
}

TEXT = "mochi.nvim"
GAP = 3  # empty columns between letters, so each keeps its own outline
PAD = 1  # room for the outline around the whole word


def layout(text):
    """The cake pixels of the word, as a set of (x, y)."""
    cake, x = set(), PAD
    for ch in text:
        glyph = GLYPHS[ch]
        width = len(glyph[0])
        for y, row in enumerate(glyph):
            assert len(row) == width, (ch, y, row)
            for gx, px in enumerate(row):
                if px == "#":
                    cake.add((x + gx, PAD + y))
        x += width + GAP
    return cake, x - GAP + PAD, len(GLYPHS["h"]) + 2 * PAD


def art(text):
    cake, width, height = layout(text)
    grid = [["."] * width for _ in range(height)]
    for x, y in cake:
        # The shade sits on the bottom edge of a stroke, as on the mascot, and
        # not above a hole in the letter.
        below = any((x, yy) in cake for yy in range(y + 1, height))
        grid[y][x] = "w" if below else "c"
    for x, y in cake:
        # The shine on the top-left corner of a stroke.
        if (x - 1, y) not in cake and (x, y - 1) not in cake and (x, y + 1) in cake:
            grid[y][x] = "h"
    for y in range(height):
        for x in range(width):
            if grid[y][x] == "." and any(
                (x + dx, y + dy) in cake for dx in (-1, 0, 1) for dy in (-1, 0, 1)
            ):
                grid[y][x] = "o"
    return ["".join(row) for row in grid]


def to_image(rows, scale):
    img = Image.new("RGBA", (len(rows[0]), len(rows)), (0, 0, 0, 0))
    for y, row in enumerate(rows):
        for x, ch in enumerate(row):
            if ch != ".":
                img.putpixel((x, y), hex_rgba(PALETTE[ch]))
    return img.resize((img.width * scale, img.height * scale), Image.Resampling.NEAREST)


if __name__ == "__main__":
    rows = art(TEXT)
    to_image(rows, 1).save(os.path.join(MEDIA, "wordmark.png"))
    for s in (6, 12):
        to_image(rows, s).save(os.path.join(MEDIA, f"wordmark-{s}x.png"))
