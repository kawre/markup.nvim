"""The scripted scenes: Neovim clips of the TUIs, and the real Claude Code CLI
with each prompt typed into it (never submitted)."""
import random

HERE = __import__("os").path.dirname(__file__)


def _lua(t, code):
    return [t, "lua", code]


def _keys(t, keys):
    return [t, "keys", keys]


CLIPS = {
    "clip_dash": {"cols": 130, "rows": 30, "end": 7.5, "steps": [
        _lua(0.2, 'require("demos.dashboard").open()'),
        _keys(2.6, "j"), _keys(3.0, "j"), _keys(3.4, "j"), _keys(4.4, "j"), _keys(5.6, "k"),
    ]},
    "clip_git": {"cols": 130, "rows": 30, "end": 10.5, "steps": [
        _lua(0.2, 'require("demos.git").open()'),
        _keys(1.5, "j"), _keys(2.0, " "), _keys(2.6, "j"), _keys(3.0, " "), _keys(3.6, "j"), _keys(4.0, " "),
        _keys(4.8, "c"),
        _lua(5.3, 'require("demos.git").actions.type("feat(dashboard): add welcome screen", 26)'),
        _lua(7.3, 'require("demos.git").actions.confirm()'),
        _keys(8.6, "j"), _keys(9.0, "j"), _keys(9.4, "j"),
    ]},
    "clip_docker": {"cols": 130, "rows": 30, "end": 9.0, "steps": [
        _lua(0.2, 'require("demos.docker").open()'),
        _keys(2.2, "j"), _keys(2.7, "j"), _keys(3.2, "j"), _keys(4.6, "j"), _keys(5.0, "j"), _keys(5.8, "r"),
    ]},
}

# Wrapped: each page gets time for its reveals before the next one slides in.
WRAPPED_PAGE = [2.6, 3.4, 3.4, 3.2, 3.2, 3.4, 3.5]
_t, _steps = 0.2, [_lua(0.2, 'require("demos.wrapped").open()')]
for _d in WRAPPED_PAGE[:-1]:
    _t += _d
    _steps.append(_keys(round(_t, 2), "l"))
CLIPS["clip_wrapped"] = {"cols": 130, "rows": 30, "end": _t + WRAPPED_PAGE[-1], "steps": _steps}

PROMPTS = {
    "wrapped": "/markup-nvim make me a Neovim 2026 Wrapped: story pages that slide in, my sessions, top languages, most used motion, a streak calendar, my editor personality and a share card",
    "dash": "/markup-nvim build me a welcome dashboard with a big header, quick actions, recent projects with git status, my open PRs and a commit heatmap",
    "git": "/markup-nvim make a git TUI: staged and unstaged files, a commit graph, a diff preview and a popup to write the commit message",
    "docker": "/markup-nvim build a docker TUI with live CPU and memory per container, a CPU chart and streaming logs",
}

# When each prompt is fully typed, for the compositor.
META = {}

_rng = random.Random(3)
for _key, _prompt in PROMPTS.items():
    _launch = open(f"{HERE}/claude_launch.lua").read()
    _t, _steps = 7.0, [_lua(0.2, _launch)]
    for _i, _ch in enumerate(_prompt):
        _steps.append(_keys(round(_t, 3), "<lt>" if _ch == "<" else _ch))
        # a pause after the slash command, so its menu entry shows
        _t += 0.9 if _i == len("/markup-nvim") - 1 else _rng.uniform(0.018, 0.05)
    META[_key] = {"start": 6.6, "typed": _t, "end": _t + 1.6}
    CLIPS["cc_" + _key] = {"cols": 96, "rows": 22, "end": _t + 1.8, "steps": _steps}
