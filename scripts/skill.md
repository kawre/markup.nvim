---
name: mochi
user-invocable: false
description: (mochi.nvim) Build reactive user interfaces inside Neovim with mochi.nvim - elements with CSS-like props (block, inline, button, flex, grid, text inputs), signals, views, floating windows and popups, animations, pickers and images. Use when writing, changing or debugging Lua code that calls require("mochi"), Mochi.view, Mochi.window, Mochi.picker or Mochi.animate, or when asked to build a UI, menu, dashboard, popup or picker in Neovim with mochi.nvim.
metadata:
  version: "{{version}}" # x-release-please-version
---

# mochi.nvim

For mochi.nvim {{version}}. <!-- x-release-please-version -->

A Neovim plugin for building reactive UIs. You describe the UI as elements
with CSS-like props. A layout engine in Rust lays them out and draws them into
a buffer. Signals update only the parts that read them.

## Before you build

### 1. Check that `mochi.nvim` is installed

Before writing a UI, inspect the user's Neovim config files first
(`vim.fn.stdpath("config")`, usually `~/.config/nvim` — check `init.lua` and
`lua/plugins/`). Do this **before** running a headless Neovim command, because
starting Neovim against a `lazy.nvim` config can auto-clone missing specs and
write `lazy-lock.json`.

If `mochi.nvim` is **not** in their config:

- Tell the user it is missing, offer to add it using whichever plugin manager
  their config already uses, and **wait for confirmation before installing or
  writing UI code**:
  - **lazy.nvim**: `{ "kawre/mochi.nvim", version = "*" }` (lazy.nvim runs
    `build.lua` automatically to download the release engine).
  - **vim.pack (Neovim 0.12+)**: add a `PackChanged` autocmd that runs
    `vim.system({ "nvim", "-l", "build.lua" }, { cwd = ev.data.path }):wait()`
    when `ev.data.spec.name == "mochi.nvim"` and `ev.data.kind ~= "delete"`,
    before `vim.pack.add({ { src = "https://github.com/kawre/mochi.nvim", version = vim.version.range("*") } })`.
  - **Other plugin managers**: add `kawre/mochi.nvim` and run
    `nvim -l build.lua` in the plugin directory.

Once `mochi.nvim` is configured, verify that both the plugin and its native
engine load (without `-u NONE`, so plugins load):

```sh
nvim --headless -c 'lua local ok, err = pcall(function() require("mochi"); require("mochi.core") end); print(ok and "OK" or err)' -c q
```

If `mochi` loads but `mochi.core` fails, the native engine has not been
fetched or built yet: tell the user to run `nvim -l build.lua` in the plugin
directory (or `:Lazy build mochi.nvim`) and check with `:checkhealth mochi`.

### 2. Decide where the UI files go

Do not drop Neovim UI files into an unrelated project's working directory. Pick
the directory from what the user is building:

- **Personal Neovim UI** (dashboard, git/docker TUI, menu, launcher — even when
  invoked from another repo): place the module in `<config>/lua/ui/<name>.lua`
  (where `<config>` is `vim.fn.stdpath("config")`, usually `~/.config/nvim`;
  follow an existing namespace like `lua/custom/` if the config already uses
  one). Register a user command or keymap in `<config>/plugin/<name>.lua`
  (auto-loaded by Neovim) or in the config's existing keymaps/lazy spec so the
  user can open it right away.
- **Neovim plugin repo** (the workspace is a plugin with `lua/<plugin>/`): place
  UI modules under `lua/<plugin>/ui/<name>.lua` (matching the repo's layout)
  and wire commands where the plugin defines them.
- **One-off prototype** (only when the user explicitly asks for a standalone
  script): write it where requested and show `:luafile <path>` to run it.

### 3. Check for a plugin that already does this

Before writing code, look in the same config files for a plugin that already
does what the user asked for, such as a dashboard, a git or file UI, a picker,
a statusline or notifications. Do not run Neovim to find out. Some examples:

- A start screen or dashboard: `alpha-nvim`, `dashboard-nvim`, `mini.starter`,
  `vim-startify`, or the `dashboard` of `snacks.nvim`.
- A git UI: `neogit`, `lazygit.nvim`, `vim-fugitive`, `diffview.nvim`.
- A file explorer: `neo-tree.nvim`, `nvim-tree.lua`, `oil.nvim`, `mini.files`.
- A picker or launcher: `telescope.nvim`, `fzf-lua`, `mini.pick`, or the
  `picker` of `snacks.nvim`.

These are examples, not a list to match against: judge by what the plugin does.
Some plugins bundle several features, such as `snacks.nvim`. Look at which of
them the config turns on, and name the feature, not only the plugin.

If one overlaps, **tell the user which plugin and which feature, and ask
whether they want to disable it. Wait for the answer before writing UI code
or changing their config.** Two things that both open on `VimEnter`, or both
bind the same key, fight, and the user may not know why. Offer the choices:

- **Disable only the overlapping feature**, for example turn off `dashboard` in
  the options of `snacks.nvim`, or set `enabled = false` on the spec of a plugin
  the user no longer needs. Keep the plugin in their config, so undoing it is
  one line.
- **Keep both**, and tell them what to change so they do not collide, such as a
  different key, or a command to open yours.

Never uninstall a plugin or delete its config on your own. After they answer,
say exactly what you changed and how to undo it. If the user already asked to
replace or disable it, do that and say so; there is nothing to ask. If nothing
overlaps, carry on without mentioning it. Ask this together with the question
about installing `mochi.nvim` when both apply, so the user is asked once.

## Mental model

```
signals -> elements (m.block, m.inline, ...) -> view:render() -> engine (Rust) -> buffer
```

- `local m = require("mochi")` gives the element constructors, signals and
  components. Requiring it also sets the global `Mochi`, which loads modules
  on first use: `Mochi.window`, `Mochi.view`, `Mochi.picker`,
  `Mochi.animate`, `Mochi.util`, ...
- A **window** (`Mochi.window(opts)`) is a float or split with a buffer.
- A **view** (`Mochi.view(win, opts)`) draws elements into that window.
  Call `view:render(element)` once. After that the UI updates by itself when
  the signals it reads change. Do not render again to update it.

## Minimal example

```lua
local m = require("mochi")

local count = m.signal(0)

local win = Mochi.window({ width = 30, height = 5, border = "rounded", enter = true })
local view = Mochi.view(win)

view:render(m.block({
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
-- A click or <CR> presses the button.
```

## Design it

Before you design a screen, read `design.md`: how to make a UI functional and
striking rather than pale. It starts every UI from the `Mochi*` groups,
a palette mixed from the colorscheme (several background shades, one accent, a
color per state), and covers the order of importance, layout, symbols,
visible state and motion, with a checklist to finish with. It has no code to
copy, on purpose: design each screen for what the user asked for. Groups such as `Title` and `Comment` alone give flat text on one
background.

Look at what you built, not only at its text: `Mochi.devkit.screenshot`
writes a PNG of the UI as Neovim draws it. Show it to the user when the first
screen stands, and ask whether it is going the right way, unless they said not
to ask; `design.md` says when and how.

## Start from a recipe

**All code in this skill is for reference only:** `recipes.md`,
`example.lua`, the examples here and in the reference show how the API works.
They are not designs. Do not let their layout, colors, symbols or words decide
how your UI looks; that comes from `design.md` and what the user asked for.

Use the recipes for how to build a piece, not for how it looks. Do not
assemble a mechanism from props one at a time: find the pattern in
`recipes.md` and change it: full-screen app, card with a title, list moved with
keys, buttons focused with keys, toast, live data from a timer, pages that
slide, a line that ends in an ellipsis, a border that lights up, a popup over a
dimmed screen, an animated bar, and a script that checks a UI without a
screen. Each is complete and runs as it is. The ones with a trap are worth
reading before you build something like them: a footer pinned to the bottom,
a start screen centered in the window,
fullscreen for one panel, a popup that changes its parent, a line cursor and a
range of lines, a canvas animation inside a layout, live data from a command,
entrances one after another, and colors from the colorscheme. `example.lua` is
a whole app in one file: read it once before building one.

## Elements

`m.<tag>(props, style?)` builds an element. `props` is a table: its list part
holds the children and its keys are props. Shorthands: `m.inline("text")`,
`m.inline("text", "HlGroup")`, `m.block("text")`.

| Tag | What it is |
| --- | --- |
| `m.block` | Starts on a new line and takes the full width, like a CSS block |
| `m.inline` | A run of text in the line, like a CSS inline span |
| `m.button` | A block as wide as its content, interactive, pressed by `on_press` |
| `m.flex` | Flexbox, a row by default, `direction = "column"` for a column |
| `m.grid` | CSS grid, with `columns` and `rows` |
| `m.code` | Code, colored by tree-sitter when given `lang` (`display = "block"` for a block) |
| `m.newl` | An empty line |
| `m.fragment` | Children without a box of their own |
| `m.input` | A text input, edited with Vim's own keys (see Text input below) |
| `m.canvas` | Cells you draw yourself, each frame (see Animation, loaders, canvas, images, picker) |
| `m.image` | An image, where the terminal can show one |

These are all the tags. Control flow and helpers (`m.each`, `m.show`,
`m.component`, `m.loader`, `m.progress`, `m.animated`, `m.frames`, `m.use_key`,
`m.use_view`) are below. Any other `m.` name, such as `m.vflex` or `m.text`, is
an error.

Children can be strings, numbers, elements, lists of them, or **functions**
(including signals). A function child is re-read when the signals it reads
change, and only that part updates.

Props (all of them are in `reference/elements.md` under `mochi.node.props`):

- Box: `width`, `height`, `min_*`, `max_*` (cells, `"auto"`, `"fit"`, `"full"`),
  `margin`, `padding` (one number, or CSS order such as `{ y, x }`),
  `border` (`"single"`, `"rounded"`, `"double"`, `"heavy"`, `"half"`),
  `border_style`, `border_sides`, `overflow`, `overflow_x`, `overflow_y`,
  `text_overflow`, `white_space`.
- Flex and grid: `direction`, `reverse`, `wrap`, `justify`,
  `align`, `align_self`, `gap`, `grow`, `shrink`, `basis`, `columns`, `rows`,
  `column`, `row`, `column_span`, `row_span`.
- Position: `position` (`"static"`, `"relative"`, `"absolute"`, `"fixed"`),
  `top`, `right`, `bottom`, `left`, `inset`, `z`, `overlay`.
- Look: `style` is a highlight group name, or a table of attributes such as
  `{ fg = "#ff0000", bold = true }`.
- Interaction: `on_press`, `click` (`"single"`, `"double"`, `false`),
  `on_hover(hovered)`, `interactive`, `snap`.
- **Any prop can be a function**, re-read when the signals it reads change:
  `style = function() return active() and "Visual" or nil end`.
- Props whose type in `reference/elements.md` has no `fun():` form do not take a
  function: `display`, `click`, `overlay` and `position = "fixed"`.

### Text input

`m.input` is a box like any other, with the props of `m.block`, that turns
into an editor when it is pressed (`<CR>` or a click). The user types with
Vim's own keys: Insert mode, motions, registers, counts.

```lua
local name = m.signal("")

m.block({
  m.input({
    value = name, -- a signal: it holds what is typed, and setting it changes the input
    placeholder = "Your name",
    border = "rounded",
    width = 30,
    focus_border_style = "MochiAccent",
    on_submit = function(value) vim.notify("Hello, " .. value) end,
  }),
  m.block(function() return "Typed: " .. name() end),
})
```

- `value` is a signal for an input you control, or a string to start from;
  `default_value` starts it without one. `on_change(value)` follows each edit.
- `on_submit(value)` runs on `<CR>`, `on_cancel(value)` on `<Esc>` or
  `<C-c>`. `esc = "blur"` makes one `<Esc>` leave the input. By default it
  goes to Normal mode inside it first.
- `placeholder`, `mask = true` for a password, `max_length`, `disabled`, and
  `white_space = "pre-wrap"` for several lines (`<C-CR>` submits there).
- `focus_style`, `focus_border_style`, `placeholder_style`, `disabled_style`
  and `cursor_style` style its states.
- `auto_focus = true` focuses it when it mounts. `ref = function(handle) end`
  gives a handle with `focus()`, `blur()`, `value()` and `set_cursor()`.

Every prop is in `reference/elements.md` under `mochi.input.props`.

## Styles and layout

- `style` is a highlight group name or a table such as `{ fg = "#ff0000" }`.
  Build your groups from the colorscheme, as `design.md` shows, so the UI
  follows it; the recipes use groups every colorscheme has (`Title`,
  `Comment`, `Visual`, `DiffAdd`) only to stay short.
- A child's style adds to its parent's: a child that sets only `fg` keeps the
  parent's `bg`; one that sets `bg` replaces it under its text.
- A full-screen float is `width = 0, height = 0`: every column and the full
  editor height (leaving the command line on Neovim 0.12+). Content taller than
  the window is cut off at the bottom, so count rows; a border adds two rows
  and two columns.
- Reserve the size of what appears later with `m.show(when, content,
  placeholder)`, so the layout does not jump.
- Always render and inspect your UI headlessly after writing or changing it:
  see *Verify and inspect your UI* below.

## Reactivity

```lua
local count = m.signal(0)   -- create
count()                     -- read (and subscribe, inside an effect or render)
count(5)                    -- write
count(function(n) return n + 1 end) -- update from the previous value

local double = m.memo(function() return count() * 2 end) -- cached, derived
m.effect(function() print(count()) end) -- runs again when count changes
m.on_cleanup(function() ... end)        -- when the owner unmounts
m.untrack(fn)                           -- read without subscribing
```

Updates are batched and applied on the next turn of the event loop. In tests,
call `require("mochi.reactive").flush()` to apply them at once.

## Components and control flow

```lua
local Todo = m.component(function(props)
  local done = m.signal(false) -- state of its own, per instance
  return m.button({
    function() return (done() and "[x] " or "[ ] ") .. props.title() end,
    on_press = function() done(not done()) end,
  })
end)

view:render(m.block({
  m.each(items, function(title) return Todo({ title = title }) end),
  m.show(function() return #items() == 0 end, m.inline("nothing to do", "Comment")),
}))
```

- `m.show(when, content, fallback?)` renders `content` while `when()` is truthy.
- `m.each(list, render, { key = fn }?)` renders a keyed list and keeps the UI
  of items that stay. The render callback receives item and one-based index
  accessors. Read them in dynamic children or props to follow updates.
- `m.motion.collapse(when, content, { duration? }?)` is like `show`, but the
  height animates (`duration` in ms). A preset of `transition` (see Animation).
- `m.motion.slide(key, render, { duration?, forward? }?)` slides between pages
  as `key()` changes (`forward` is `fun(from, to): boolean`). Also a preset.
- `m.use_view()` gives the view of the current component, and
  `m.use_key(lhs, fn, opts?)` binds a key while the component is mounted.
- `m.provide` / `m.inject` pass values down without props.
- `Mochi.list(items)` wraps a plain table with list methods:
  `Mochi.list(names):map(function(name) return m.block(name) end)` builds
  children once. For a list that changes, use `m.each`, which keeps the rows
  that stay.

## Windows

```lua
local win = Mochi.window({
  width = 0.5, height = 0.4, -- a fraction of the editor, or cells
  border = "rounded",
  enter = true,
  dim = true, -- dim everything under the popup; or a number from 0 to 1
})
win:close()
```

`position` (such as `"current"`, `"bottom"`, `"right"`) and `relative` make
splits and windows relative to others. `Mochi.window` also takes Neovim float
options (`title`, `title_pos`, `footer`, `footer_pos`), `keys`, and
`win:on(event, cb, opts)` (`{ buf = true }` scopes to the window's buffer;
`{ win = true }` scopes `WinClosed` to catch `:q`/`:close`; omitting `opts`
registers a global autocmd). Update options dynamically via `win.opts.*` +
`win:update()`.

For multi-window layouts, call `Mochi.layout({ wins = { ... }, layout = { ... } })`
and then `layout:show()` (and destroy every view before `layout:close()`).
`mochi.overflow` has no `"scroll"` value: to scroll a long log or list
natively with `j`/`k`/`G`/`gg`, render it in its own `Mochi.window`. See
`reference/window.md` and `reference/layout.md`.

## Animation, loaders, canvas, images, picker

Any element animates its props as CSS transitions do:

```lua
m.show(open, function()
  return m.block({
    height = "auto",
    overflow_y = "clip",
    transition = { height = 150 },  -- ms; or { duration, easing, delay }
    starting = { height = 0 },      -- as CSS @starting-style: where it enters from
    leaving = { height = 0 },       -- where it goes before show/each unmounts it
    content,
  })
end)
```

- `transition` is ms for every prop, or a table by prop, by family (`margin`,
  `padding`, `inset`, `gap`) or `all`. Props in whole cells move: sizes,
  `top`/`right`/`bottom`/`left`, margins, paddings, gaps. `height = "auto"` and
  `width = "fit"` move to the content's size. Other props change at once.
- Changing a prop (a signal) moves it from where it is now, even midway.
- `starting` and `leaving` only act under `m.show` and `m.each`, and
  `starting` not on their first run. Coming back while leaving turns around.
  Either may be `fun(box)`: `starting` gets the space it enters
  (`{ width, height }`), `leaving` its own box, as in
  `leaving = function(box) return { position = "absolute", left = -box.width } end`.
- `on_transition_end = function(prop) ... end` runs when a prop arrives.
- `m.animated(value, opts)` is a number that animates towards each value
  written to it. `m.frames(list, opts)` cycles through values. Create both
  inside `m.component` so they dispose automatically on `view:destroy()`.
- `m.loader(props)` is a spinner (`name`: `"dots"`, `"bounce"`, `"pulse"`,
  `"orbit"`, `"ripple"`, `"shade"`, `"snake"`, `"hourglass"`, `"moon"`,
  `"moon_alt"`, `"bloom"`, `"fill"`, `"flip"`, `"grow"`, `"poppy"`,
  `"quadrant"`, `"sand"`, `"sprout"`, `"twinkle"`), `m.progress(props)` is a
  bar.
- `m.canvas({ width, height, display = "block", draw = function(ctx) ... end })`
  draws directly onto a 2D cell grid (`ctx.width`, `ctx.height`, `ctx:clear`,
  `ctx:set`, `ctx:text`, `ctx:fill`, `ctx:line`, `ctx:rect`). **`display`
  defaults to `"inline"`**: pass `display = "block"` for a block surface. See
  `reference/misc.md` (`mochi.canvas.props` / `mochi.canvas.context`).
- `m.image({ data = png_bytes, width = 20, height?, alt? })` draws an image
  over its box; `alt` (string, function or element) renders when terminal image
  support is unavailable.
- `Mochi.picker({ title, items = { { label, value } }, on_select })` is a
  fuzzy picker.
- `Mochi.animate.set_fps(n)` changes the frame rate (60 by default).

## Verify and inspect your UI

Always test and visually inspect a UI after writing or editing it — do not
hand back code you have not rendered. Because mochi.nvim draws into real
Neovim buffers, you can inspect the exact rendered frame, highlights and key
interactions headlessly:

```sh
# Against the user's Neovim config (loads lazy.nvim / vim.pack and lua/ui/*):
nvim --headless -c 'luafile /tmp/check_ui.lua' -c 'qa!'
```

Do not pass `nvim -l` or `-u NONE` when testing a UI in the user's config, as
those skip plugins. (Inside a plugin repo without user config, use
`nvim --headless -u NONE --cmd 'set rtp+=.' -c 'luafile /tmp/check_ui.lua' -c 'qa!'`.)

In the check script (see the full helper in `recipes.md`, last recipe):

1. **Size the screen first:** set `vim.o.columns, vim.o.lines = 100, 30` before
   opening the UI (and check a smaller size like `80, 24` for full-screen apps).
2. **Dump every open view line by line:** call `require("mochi.reactive").flush()`,
   loop over `for view in pairs(Mochi.views)`, and print `w x h` plus every
   line of `vim.api.nvim_buf_get_lines(view.win.buf, 0, -1, false)`. Read the
   printed frame to check borders, alignment, padding, spacing and truncation.
3. **Catch clipping and overflow:** check `#lines > h` (rows cut off at the
   bottom) and `vim.fn.strdisplaywidth(line) > w` (lines overflowing right).
4. **Inspect highlights:** read `view:highlights()` — each entry is
   `{ id, row, col, { end_col, hl_group } }` (0-based) — and check that
   selection (`Visual`), titles, borders and status styles land on the right
   text.
5. **Drive interactions:** send keys with
   `vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("j<CR>", true, false, true), "tx", false)`,
   flush and dump again. Use `vim.wait(ms, function() return false end)` to
   check timers, toasts or animations. In headless `-c 'luafile ...'` scripts,
   `nvim_feedkeys` does not fire `CursorMoved`, so test `snap = true` and
   `on_hover` with `vim.api.nvim_exec_autocmds("CursorMoved", { buffer = view.win.buf })`
   (or `view:snap_cursor()` for `snap` alone), and test clicks with
   `view:click({ line = row, wincol = col }, "single" | "double")` (1-based
   `line` and `wincol`, as `getmousepos()` returns). To test live resizes
   headlessly, change `vim.o.columns, vim.o.lines`, fire
   `vim.api.nvim_exec_autocmds("VimResized", {})` so `Mochi.window` resizes the
   float and the view lays out for it, then flush.
6. **Verify cleanup:** send the close key (such as `q`), then check that no
   `Mochi.views` remain open, `Mochi.animate.count() == 0`, and no `vim.uv`
   timers leaked. If the UI used `m.loader` or `m.animated`, wait one frame
   (`vim.wait(30, function() return false end)`) before counting `vim.uv`
   timers, since the shared animation clock closes itself on its next tick.

For interactive debugging inside a live Neovim session, `:Mochi inspect` (or
`Mochi.devkit.inspect()`) opens the live element tree and box model inspector.

## Pitfalls

- **`<CR>` presses, like a click.** The view binds it to `view:press()`. Choose
  other keys with `Mochi.view(win, { press_key = { "<CR>", "<Space>" } })`, or
  none with `press_key = false`. A component's `m.use_key("<CR>", ...)` takes it
  over while mounted. Do not bind `<CR>` to `view:press()` yourself.
- **`width` is the content box.** Padding and border are added around it, as
  in CSS `box-sizing: content-box`. `width = 8, padding = { 0, 2 }` takes 12 cells.
- **`text_overflow` needs the text cut off.** As in CSS, it marks single-line
  text where its width is cut off: give `white_space = "nowrap"` and
  `overflow_x = "hidden"`, or `"clip"` for a box whose width is fixed.
  `hidden` on either axis cuts off both and lets a flex item shrink.
- **`m.code({ lang = ... })` needs a tree-sitter parser for `lang`.** Without
  one installed on the runtimepath, it falls back silently to plain text in the
  `MochiCode` style.
- **The API changes between releases** before 1.0. When code written for
  another version does not work, `reference/migration.md` lists the breaking
  changes of each release.
- **Render once.** Change signals to update the UI. Do not call
  `view:render()` again for every change.
- **A view's window is drawn in `NormalFloat`**, through `MochiNormal`, even
  when it is a split.
- **The engine must be in place.** `nvim -l build.lua` in the plugin
  directory downloads the release engine (or builds it with
  `cargo build --release` when there is no release). `:checkhealth mochi`
  reports whether it loads.
- Neovim 0.10 or newer.
- **Closing a window does not stop its view.** Timers and `m.on_cleanup`
  callbacks keep running, and `view:unmount()` alone leaves the view registered
  in `Mochi.views`: call `view:destroy()`, then `win:close()`.
- **`m.each` rows keep what they were made with.** Read `item()` inside a
  function child, or a row shows its first value after the item changes.
- **`nowrap` text pushes the rest of its row out.** Give its box
  `overflow_x = "hidden"` and `text_overflow`, with `grow = 1, basis = 0`. In a
  nested layout (such as a card in a two-column flex row or a `"1fr"` grid
  column), give the card `min_width = 0` (or `overflow_x = "hidden"`) too:
  without it, a long line widens its column and the columns come out unequal.
- **Vertical margins collapse, as in CSS.** A first child's `margin_top`
  passes through a parent with no top padding or border, so in a root with
  `height = view:rows()` it pushes the whole root down: the buffer gets one
  line more than the window and the bottom row is cut off. Space the top with
  the root's `padding_top`, not a child's `margin_top`.
- **`width = "full"` plus horizontal `padding` overflows its container.**
  Because `width` is `content-box`, `m.button({ width = "full", padding = { 0, 1 } })`
  bleeds onto a parent's right border. Use `m.block` with default `width = "auto"`
  for padded full-width rows.
- **Timer callbacks run where most of the Neovim API is not allowed.** Wrap
  them in `vim.schedule_wrap` before writing a signal.
- **`snap = true` moves by columns.** `j`/`k` keep to the card the cursor is
  in, and `h`/`l` cross to the nearest button in the card beside it, so cards
  side by side need no keys of your own. After every frame a cursor on no
  button moves onto the nearest one in sight, hovered: on open, and when
  buttons come in later (loaded rows, an entrance). Do not move it there
  yourself.
- **Not every reactive helper is on `m`.** `scope` and `dispose` live on
  `require("mochi.reactive")`; `m.scope(...)` is an error, as is any other
  name `m` does not have.
- **`position = "absolute"` is placed against the nearest `position = "relative"`
  ancestor**, or the root when there is none, so give the card it belongs to
  `position = "relative"`. Its origin is that box's border box: inside a
  bordered parent, `top = 0` or `bottom = 0` sits on the border row (use `1`
  for inside the border). `overlay = true` is for
  `position = "fixed"`; `position = "absolute"` + `z` layers inside the buffer.

## Reference

Generated from the annotations in the code: every class, field and function
with its full signature. Read only the file for what you are working on;
`reference/README.md` lists the classes in each.

| File | What is in it |
| --- | --- |
| `recipes.md` | complete, tested patterns for the UIs asked for most |
| `design.md` | how a UI should look and feel: the palette, layout, motion and a checklist |
| `example.lua` | a whole app in one file |
| `reference/elements.md` | `require("mochi")`, element constructors, every prop and its type |
| `reference/reactive.md` | signals, memos, effects, owners |
| `reference/view.md` | `Mochi.view`, components, loaders, progress |
| `reference/window.md` | `Mochi.window` and its options, backdrop, dim |
| `reference/animate.md` | `Mochi.animate`, easings |
| `reference/picker.md` | `Mochi.picker` |
| `reference/image.md` | images |
| `reference/layout.md` | `Mochi.layout`, boxes of windows |
| `reference/misc.md` | config, commands, logging, utilities |
| `reference/devkit.md` | the inspector, screenshots of a UI, and the stress test |
| `reference/internals.md` | engine bindings and view internals, rarely needed |
| `reference/migration.md` | the breaking changes of each release, for code written against an older one |
