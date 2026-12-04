"""The scripted scenes: Neovim clips of the TUIs, and the real Claude Code CLI
with each prompt typed into it (never submitted)."""
import random

HERE = __import__("os").path.dirname(__file__)


def _lua(t, code):
    return [t, "lua", code]


def _keys(t, keys):
    return [t, "keys", keys]


CLIPS = {
    "clip_dash": {"cols": 130, "rows": 30, "end": 12.0, "steps": [
        _lua(0.2, 'require("demos.dashboard").open()'),
        _keys(2.3, "r"), _keys(2.9, "p"), _keys(3.5, "t"),
        # open the Jira board from the Today tile, start MKP-151, log work
        _keys(4.2, "<CR>"), _keys(6.0, "m"), _keys(7.4, "w"),
        # back on the dashboard, MKP-151 is in progress in the tile too
        _keys(9.2, "<Esc>"),
    ]},
    "clip_git": {"cols": 130, "rows": 30, "end": 10.5, "steps": [
        _lua(0.2, 'require("demos.git").open({ revs = { "master", "--branches=feat/*", "--remotes=origin/feat/*" } })'),
        _keys(1.5, "j"), _keys(2.0, " "), _keys(2.6, "j"), _keys(3.0, " "), _keys(3.6, "j"), _keys(4.0, " "),
        _keys(4.8, "c"),
        _lua(5.3, 'require("demos.git").actions.type("feat(dashboard): add welcome screen", 26)'),
        _lua(7.3, 'require("demos.git").actions.confirm()'),
        _keys(8.6, "j"), _keys(9.0, "j"), _keys(9.4, "j"),
    ]},
    "clip_review": {"cols": 130, "rows": 30, "end": 16.6, "steps": [
        _lua(0.2, 'require("demos.review").open()'),
        # fullscreen on the first hunk, down to a function, and select three lines
        _keys(1.6, "f"), _keys(2.4, "j"), _keys(2.8, "j"),
        _keys(3.3, "v"), _keys(3.8, "j"), _keys(4.3, "j"),
        # comment on them: the text is typed, then posted
        _keys(5.0, "c"), _keys(7.4, "<CR>"),
        # answer the hunks from inside fullscreen: three accepted, one rejected
        _keys(8.6, "y"), _keys(9.6, "y"), _keys(10.6, "n"),
        _keys(11.7, "y"), _keys(12.6, "y"),
        # back out, and apply
        _keys(13.7, "f"), _keys(14.8, "<CR>"),
    ]},
    "clip_docker": {"cols": 130, "rows": 30, "end": 11.2, "steps": [
        _lua(0.2, 'require("demos.docker").open()'),
        _keys(1.8, "j"), _keys(2.3, "j"), _keys(2.8, "j"),
        # the actions popup: down to Stop, back to Restart, run it
        _keys(3.6, "<CR>"), _keys(4.3, "j"), _keys(4.8, "k"), _keys(5.4, "<CR>"),
        # logs fullscreen, open then closed
        _keys(7.3, "f"), _keys(9.5, "f"),
    ]},
}

# The command Claude Code gives the skill of the markup-nvim plugin: the plugin, a
# colon, and the skill's folder.
SLASH = "/markup-nvim:build"

PROMPTS = {
    "dash": "/markup-nvim:build build me a welcome dashboard with an animated logo that gives me an overview of my day: my recent projects, open pull requests and Jira sprint",
    "git": "/markup-nvim:build build me a git client where I can review my changes, stage files, write commits and browse the history, with a clear view of every diff",
    "review": "/markup-nvim:build build me a screen to review the changes an AI agent made to my code, where I can read the code in detail, leave comments on parts of it and accept or reject each change",
    "docker": "/markup-nvim:build build me a docker manager that shows my containers with live resource usage, lets me restart or stop them and follow their logs",
}

# When each prompt is fully typed, for the compositor.
META = {}

for _key, _prompt in PROMPTS.items():
    # a seed per prompt, so adding or removing one keeps the others' timing
    _rng = random.Random(_key)
    _launch = open(f"{HERE}/claude_launch.lua").read()
    _t, _steps = 7.0, [_lua(0.2, _launch)]
    for _i, _ch in enumerate(_prompt):
        _steps.append(_keys(round(_t, 3), "<lt>" if _ch == "<" else _ch))
        # a pause after the slash command, so its menu entry shows
        _t += 0.9 if _i == len(SLASH) - 1 else _rng.uniform(0.006, 0.016)
    META[_key] = {"start": 6.6, "typed": _t, "end": _t + 1.6}
    CLIPS["cc_" + _key] = {"cols": 96, "rows": 22, "end": _t + 1.8, "steps": _steps}
