<div align="center">

# markup.nvim

**Reactive UIs and TUIs for Neovim, laid out like HTML and CSS.**

[![A welcome dashboard, a review of an AI agent's changes and a docker manager, all built with markup.nvim](media/showcase.gif)](media/showcase.mp4)

<sub>That is a short loop. Here is the full video, about a minute, with controls:</sub>

https://github.com/user-attachments/assets/9e8aed3f-4885-46e5-99f8-115a763a5c58

[Install](#-installation) · [Build one with an AI agent](#-build-one-with-an-ai-agent) · [A taste of the API](#-a-taste-of-the-api) · [Docs](#docs)

</div>

> [!NOTE]
> markup.nvim is still in early development, and its API may change until
> version 1.0. Breaking changes are listed in [CHANGELOG.md](CHANGELOG.md), and
> the [migration notes](skills/markup-nvim/reference/migration.md) say what code
> written for an older release has to change.

## 👋 Hi, what is this?

Ever wished building a Neovim UI felt like building a web page? That is the
idea. You describe the interface as elements, such as blocks, text, flex rows
and grids, give them CSS-like props, and a layout engine written in Rust lays
them out and draws them into a buffer. When your data changes, only the parts
that read it update. No redrawing by hand.

It follows the CSS and HTML specs closely, so what you know from the web
carries over. Boxes use the CSS box model, flexbox and grid lay out as they do
in a browser, vertical margins collapse, and `overflow`, `white-space` and
`text-overflow` mean what they mean in CSS. The tests can compare views against
Chromium, to keep it that way.

Everything in the video above is built with markup.nvim: a welcome dashboard
with a Jira board behind it, a screen to review what an AI agent changed, and a
docker manager. Dashboards, git and docker panels, menus, pickers, popups: if
you would call it a TUI, you can build it.

## ✨ What you get

- **Layout you already know**: blocks, inline text, flexbox, grid, absolute and
  fixed positioning, padding, margin, borders and text wrapping, with exact
  widths for wide characters and icons.
- **Reactivity**: signals, memos and effects, with components that update in
  place.
- **Building blocks**: windows and popups that can dim what is under them,
  animations, spinners, progress bars, slides, a canvas for drawing cell by
  cell, images and a fuzzy picker.
- **A Rust engine**: layout, painting and diffing run natively, so it stays fast
  with thousands of nodes, see [below](#-written-in-rust-and-fast).
- **A devkit**: `:Markup inspect` opens an inspector that shows the element
  tree, box model and frame times of a view, and `:Markup playground` runs your
  code as you save it.
- **Made for agents too**: a skill and an `llms.txt` that teach coding agents
  the whole API, see [below](#-build-one-with-an-ai-agent).

## ⚡ Written in Rust, and fast

Under the Lua API, markup.nvim is a native engine written in Rust. Lua owns
reactivity and everything that talks to Neovim. The engine keeps the tree of
elements and turns every change into patches for the buffer:

```text
commands -> tree -> layout -> paint -> diff -> patches
```

Only what changed is laid out, painted and written, so a signal that flips one
label does not redraw the screen. The engine is loaded into Neovim as a native
module, so there is no separate process and nothing is sent over a pipe. The
fuzzy matching of the picker runs in Rust as well. You do not need Rust to use
it: releases come with the engine built, and Rust is only needed to build it
yourself.

The repository has a stress test that runs many kinds of workloads through the
engine, and `make bench` prints what each one costs. On a recent desktop CPU,
the heaviest, which puts everything on screen at once, lays out about 3,400
nodes and writes about 1,400 buffer lines every frame in under 7 ms. A frame at
60 fps is 16.7 ms. Most workloads take 0.5 ms or less per frame. The times
depend on your machine, but the amount of work does not, so CI fails when a
workload starts doing more of it.

## 🤖 Build one with an AI agent

markup.nvim comes with an [Agent Skill](https://agentskills.io) that teaches
coding agents how to build UIs with it. Install it once, then just say what you
want, in your own words.

For Claude Code, install it as a plugin. Run these inside Claude Code:

```
/plugin marketplace add kawre/markup.nvim
```

```
/plugin install markup-nvim@markup-nvim
```

Then ask for an interface:

```
/markup-nvim:build build me a docker manager that shows my containers with live resource usage, lets me restart or stop them and follow their logs
```

The agent looks at your Neovim config first. It asks before it installs
markup.nvim, and before it turns off another plugin that already does the same
job. It also checks its own work by rendering the UI headlessly.

Other agents, such as Codex, Cursor, Gemini CLI and GitHub Copilot, read the
same skill format. Install it with:

```sh
npx skills add kawre/markup.nvim
```

Outside Claude Code the skill is called `markup-nvim`. You can also take
`markup-nvim-skill.zip` from a release, or copy `skills/markup-nvim` to where your
agent looks for skills. The skill and `llms.txt` are generated from the code,
and carry its version.

<details>
<summary><b>Step by step with npx</b></summary>

<br>

You need Node.js 22.20 or later. Run this in a terminal:

```sh
npx skills add kawre/markup.nvim
```

1. **Allow the helper.** The first time, npm asks `Ok to proceed? (y)` before it
   fetches the `skills` installer. Answer `y`, or run `npx -y skills add ...` to
   skip the question.
2. **It finds the skill.** The installer clones the repository, shows the one
   skill in it and lists the agents it detects on your machine.
3. **Pick where it goes.** *Project* installs into the folder you ran the
   command in, to be committed with that project. *Global* makes it available
   everywhere. For your own Neovim setup, pick **Global**, or you will leave
   skill files in whatever folder you happened to be in.
4. **Pick the agents.** Choose the ones you use. Many of them share one folder,
   `~/.agents/skills`, which the summary shows as `universal`.
5. **Check the summary and confirm.** It lists every place the skill will be
   written. Answer **Yes** at `Proceed with installation?`.
6. **Ask your agent.** Start the agent and describe the interface you want. Say
   that it is for markup.nvim, or name the skill, `markup-nvim`.

To skip the questions, say what you want in flags. This installs the skill
globally for Claude Code without asking anything:

```sh
npx skills add kawre/markup.nvim --skill markup-nvim -g -a claude-code -y
```

To see the skill without installing it, add `--list`. To look after it later:

```sh
npx skills list -g              # what is installed
npx skills update               # get the newest version
npx skills remove --global markup-nvim  # take it out again
```

</details>

## Requirements

- Neovim 0.10 or newer
- `curl`, to download the engine of a release; or Rust 1.85 or newer, to build it

Run `:checkhealth markup` to check them, and that the engine matches the plugin.

## 📦 Installation

The plugin runs `build.lua` on install and update. On a release it downloads
the engine for your platform (Linux and macOS on x86_64 and arm64, Windows on
x86_64) and checks its SHA-256; anywhere else, such as on `master`, it builds
the engine with `cargo build --release`.

### [lazy.nvim](https://github.com/folke/lazy.nvim)

```lua
{
  "kawre/markup.nvim",
  version = "*", -- releases, which come with a built engine
  priority = 1000,
  lazy = false,
}
```

lazy.nvim runs `build.lua` by itself.

### vim.pack (Neovim 0.12+)

```lua
-- Before vim.pack.add, so it sees the first install too.
vim.api.nvim_create_autocmd("PackChanged", {
  callback = function(ev)
    local data = ev.data
    if data.spec.name == "markup.nvim" and data.kind ~= "delete" then
      vim.system({ "nvim", "-l", "build.lua" }, { cwd = data.path }):wait()
    end
  end,
})

vim.pack.add({
  { src = "https://github.com/kawre/markup.nvim", version = vim.version.range("*") },
})
```

`vim.version.range("*")` follows releases, as `version = "*"` does in lazy.nvim.

### Other plugin managers

Run `nvim -l build.lua` in the plugin's directory after installing or updating
it.

## 🧪 A taste of the API

Run `:Markup playground`. It opens a file with a preview below it. Paste this
in and save, and the preview shows a counter with a button. Save again after
every change to see it:

```lua
local m = require("markup")

local count = m.signal(0)

Markup.playground.preview:render(m.block({
  padding = { 0, 1 },
  m.block({ m.inline("Pressed "), m.inline(count, "Number"), m.inline(" times") }),
  m.button({
    "[ press me ]",
    margin_top = 1,
    style = "Special",
    on_press = function()
      count(count() + 1)
    end,
  }),
}))
```

To put a UI in a floating window of its own, as a plugin would, make the window
and the view yourself: `Markup.view(Markup.window({ width = 30, height = 5, border = "rounded", enter = true }))`
takes the place of `Markup.playground.preview`.

A click or `<CR>` presses the button. Pass `press_key` to the view to press with
other keys, as in `Markup.view(win, { press_key = { "<CR>", "<Space>" } })`, or
`false` to bind none.

Run `:Markup inspect` with a view in the window to open the inspector. It shows
the element tree, the box model of what you pick and the frame times, so you
can see why something is laid out the way it is.

## Docs

- `:help markup` has the reference inside Neovim.
- [docs/api](docs/api) has the Lua API by topic, generated from the comments in
  the code.
- [llms.txt](llms.txt) points agents to everything, and
  [docs/recipes.md](docs/recipes.md) has tested patterns for
  the interfaces people ask for most.

## For plugin authors

Client plugins can check their supported release range before loading the UI or
the engine. For example, `^0.2` accepts stable releases from 0.2.0 up to 0.3.0
(exclusive). The function accepts the same range syntax as `vim.version.range`.

```lua
local ok, config = pcall(require, "markup.config")
if not (ok and config.supports and config.supports("^0.2")) then
  return -- missing, predates the version check, or outside the supported range
end
```

## Development

Contributions and bug reports are welcome. These are the commands you will use:

```sh
make test          # build the engine and run the Neovim tests
make test BROWSER=1 # also compare committed views against Chromium
make test_engine   # the engine's own tests
make format        # StyLua and rustfmt
make lint          # clippy
make coverage      # Lua and Rust coverage, in .tests/coverage
make bench         # the stress test's workloads: work done and time taken
make bench_check   # fail when a workload does more work than scripts/bench_counts.json
make bench_update  # keep the counts of this build as the baseline
```

Coverage checks both the overall line coverage and the coverage of added or modified executable lines. The patch minimum is 80%. `make coverage` uses `pipx` to run diff-cover. Locally it compares with `HEAD^` by default, including working tree changes. For a whole feature branch, run `make coverage COVERAGE_BASE="$(git merge-base HEAD origin/master)"`.

The video and the GIF above are recorded by `scripts/showcase`: run
`scripts/showcase/record.sh` to make them again.

## 💬 Say hi

Found a bug, or built something you like with it? Open an issue or start a
discussion, and show it off.
