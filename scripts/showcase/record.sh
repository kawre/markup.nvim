#!/usr/bin/env bash
# Records the showcase and writes media/showcase.mp4 and media/showcase.gif.
#
# Needs: nvim, python3 with msgpack, Pillow, numpy and fontTools, ffmpeg, the
# JetBrains Mono and Iosevka Nerd Fonts and Inter, and the `claude` CLI.
# SHOWCASE_CLAUDE_CWD (default ~/projects/nvim) must be a folder Claude Code
# trusts: an empty one will do. Claude Code loads this repository as a plugin
# from SHOWCASE_PLUGIN_DIR (default: the repository), so the skill is typed as
# /markup-nvim:build.
# The prompts are only typed into Claude Code, never sent.
set -euo pipefail
cd "$(dirname "$0")"
media=../../media

# clip_git and cc_git are left out with the git scene, see SCENES in compose.py
for name in clip_dash clip_review clip_docker cc_dash cc_review cc_docker; do
	python3 capture.py "$name"
done
python3 compose.py "$media/showcase.mp4"

# The README GIF: only the window, without the title and end cards.
read -r start length < <(python3 -c "import compose as c; print(c.TITLE, c.TOTAL - c.TITLE - c.END)")
filters="fps=12,crop=1820:876:50:156,scale=1000:-1:flags=lanczos"
ffmpeg -loglevel error -y -ss "$start" -t "$length" -i "$media/showcase.mp4" \
	-vf "$filters,palettegen=max_colors=128:stats_mode=diff" out/palette.png
ffmpeg -loglevel error -y -ss "$start" -t "$length" -i "$media/showcase.mp4" -i out/palette.png \
	-lavfi "$filters [x]; [x][1:v] paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
	"$media/showcase.gif"
