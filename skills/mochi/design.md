# Designing TUIs with mochi.nvim

How to make a UI that is quick to use and a pleasure to look at. The recipes
show how to build each piece; this guide is about how it should look and feel.
Read it before you design a screen, and check the list at the end before you
call it done.

A UI looks pale when it uses one text color on the editor's background, puts
a border around everything, and never moves. It comes alive with backgrounds
in several shades, one accent color, a clear order of what matters, symbols
that carry meaning, and motion that shows what changed.

The two blocks of code here are complete and run as they are: a palette to
start every UI from, and a dashboard that applies all of this. They are run by
`tests/test_skill_examples.lua`.

## 1. Start from a palette, not from single groups

Groups such as `Title` and `Comment` only color text, so a UI built from them
is text on a flat background. Build a small palette instead: shades between
the background and the text of the colorscheme, one accent, and a color for
each state. Mix them from the colorscheme, so the UI follows it, and define
them again when it changes.

| Role | What it is for | Made from |
| --- | --- | --- |
| base | the window | `Normal` background |
| surface | cards, panels, the key bar | base, 6% towards the text |
| raised | the selected row, a hovered button, empty bar | base, 12% towards the text |
| border | borders and separators | base, 22% towards the text |
| faint | what is there but not active | base, 35% towards the text |
| muted | labels, metadata, units | base, 60% towards the text |
| text | content | `Normal` foreground |
| accent | titles, the selection, the main key | `Function` |
| ok / warn / err / info | states | `DiagnosticOk`, `DiagnosticWarn`, `DiagnosticError`, `DiagnosticInfo` |

Color lives in backgrounds as much as in text: a key is a chip with the
accent behind it, a state is a badge, the selected row is a stripe of the
raised shade with a bar of accent at its edge. A UI with three or four
backgrounds reads as depth; one with a single background reads as a log.

```lua
local m = require("mochi")

--- A color of a highlight group, after links, or `fallback` when it has none.
local function color(group, attr, fallback)
  return vim.api.nvim_get_hl(0, { name = group, link = false })[attr] or fallback
end

--- `a` moved `t` of the way towards `b`, channel by channel.
local function mix(a, b, t)
  local out = 0
  for shift = 16, 0, -8 do
    local x = bit.band(bit.rshift(a, shift), 255)
    local y = bit.band(bit.rshift(b, shift), 255)
    out = bit.bor(out, bit.lshift(math.floor(x + (y - x) * t + 0.5), shift))
  end
  return out
end

local function palette()
  local base = color("Normal", "bg", 0x1e1e2e)
  local text = color("Normal", "fg", 0xcdd6f4)
  local p = {
    base = base,
    surface = mix(base, text, 0.06),
    raised = mix(base, text, 0.12),
    border = mix(base, text, 0.22),
    faint = mix(base, text, 0.35),
    muted = mix(base, text, 0.6),
    text = text,
    accent = color("Function", "fg", 0x89b4fa),
    ok = color("DiagnosticOk", "fg", 0xa6e3a1),
    warn = color("DiagnosticWarn", "fg", 0xf9e2af),
    err = color("DiagnosticError", "fg", 0xf38ba8),
    info = color("DiagnosticInfo", "fg", 0x89dceb),
  }
  local function set(name, value)
    vim.api.nvim_set_hl(0, name, value)
  end
  set("AppTitle", { fg = p.accent, bold = true })
  set("AppText", { fg = p.text })
  set("AppStrong", { fg = p.text, bold = true })
  set("AppMuted", { fg = p.muted })
  set("AppFaint", { fg = p.faint })
  set("AppBorder", { fg = p.border })
  set("AppSurface", { bg = p.surface })
  set("AppSelected", { bg = p.raised })
  set("AppSelectedBar", { fg = p.accent, bg = p.raised })
  set("AppKey", { fg = p.base, bg = p.accent, bold = true })
  set("AppKeyLabel", { fg = p.muted, bg = p.surface })
  set("AppTrack", { fg = p.raised })
  for _, state in ipairs({ "ok", "warn", "err", "info" }) do
    local name = state:sub(1, 1):upper() .. state:sub(2)
    set("App" .. name, { fg = p[state] })
    set("App" .. name .. "Badge", { fg = p.base, bg = p[state], bold = true })
  end
  return p
end

palette()
-- A new colorscheme clears every group defined here: define them again.
vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("app-palette", { clear = true }),
  callback = palette,
})

local win = Mochi.window({ width = 44, height = 5, border = "rounded", enter = true })
local view = Mochi.view(win)
view:render(m.block({
  padding = { 0, 1 },
  m.block({ m.inline("Palette ", "AppTitle"), m.inline("from your colorscheme", "AppMuted") }),
  m.block({
    m.inline(" ok ", "AppOkBadge"),
    " ",
    m.inline(" warn ", "AppWarnBadge"),
    " ",
    m.inline(" err ", "AppErrBadge"),
    " ",
    m.inline(" info ", "AppInfoBadge"),
  }),
  m.block({ m.inline(" q ", "AppKey"), m.inline(" quit ", "AppKeyLabel") }),
}))

win:map("n", "q", function()
  view:destroy()
  win:close()
end)
```

Use one accent. Two colors that both shout cancel each other out; the state
colors are for states only, never for decoration.

## 2. An order of importance, in three levels

Every row has at most three levels, and the eye should find them at once:

1. **What it is**: the title or the value, in `AppStrong` or `AppTitle`. One
   per card, one per row.
2. **What it says**: content, in `AppText`.
3. **What it is about**: labels, units, times, counts, paths, in `AppMuted`.
   Most of the text on a good screen is muted.

Numbers that matter are bold and large in their context: a stat tile shows
`1,284` in `AppStrong` with `commits` muted beside it, not `Commits: 1284` in
one color. Keep the unit and the number apart, and right-align columns of
numbers so they line up.

## 3. Layout: space, cards, alignment

- **Space before borders.** A blank row between sections, `padding = { 0, 1 }`
  inside boxes and `gap = 2` between columns separate things better than lines
  do. Borders are for cards, and a card's border is in `AppBorder`, a shade
  close to the background, never in the text color.
- **Cards** have a header row: an icon and the title on the left, a count or a
  badge on the right (`m.flex({ justify = "between", ... })`), then content.
- **Columns** use the grid: `m.grid({ columns = { "1fr", "1fr", "1fr" }, gap =
  { 0, 2 } })` shares the width, so the screen fills 80 columns and 200 alike.
- **Rows** in a list have the same shape: a fixed-width column for the state,
  the name taking the rest (`grow = 1, basis = 0`, `white_space = "nowrap"`,
  `overflow_x = "hidden"`, `text_overflow = "…"`), and a right-aligned column
  for the number. Truncate long text; never let it wrap a row in two.
- **A header and a key bar** frame a full-screen app: the header names the app
  and the context (the project, the branch, the time), the key bar at the
  bottom lists what the keys do. Pin it with `position = "absolute"`, as the
  footer recipe does.

## 4. Symbols that carry meaning

Text is the slowest way to say a state. Use a symbol, and color it:

| Meaning | Symbols |
| --- | --- |
| state | `●` `○` `◐` `✓` `✗` `!` |
| selection, focus | `▎` at the edge of the row, `›` `▸` `▾` |
| trend | `↑` `↓` `→`, a sparkline `▁▂▃▄▅▆▇█` |
| amount | `m.progress`, or `▰▱`, `■ ` cells for a heatmap |
| busy | `m.loader({ name = "dots" })`, never a static "Loading..." |
| separator | `·` between items, `│` between columns, `─` under a header |

Nerd Font icons give each card and each kind of item its own face, and most
users of Neovim UIs have them. Write them by code point, which survives being
copied: `vim.fn.nr2char(0xf233)` is a server, `0xf071` a warning, `0xf0e7` a
bolt, `0xf126` a branch. Keep an icon to one cell, a
space after it, and the same icon for the same thing everywhere.

## 5. State you can see

- **Selection**: the row gets the raised background across its full width and
  a `▎` in the accent at its left edge. Inverting the colors (`Visual`) is
  loud and hides the colors of the row.
- **Focus**: the focused card's border turns to the accent
  (`border_style = function() ... end`), the others stay quiet.
- **Hover** on a button raises it, as selection does.
- **Disabled or done**: `AppFaint`, or strikethrough for a finished task.
- **Empty**: a centered icon, one muted line that says what goes here, and the
  key that adds the first one. An empty card is never blank.
- **Errors** say what happened and what to do, with the state badge, inside
  the UI: a toast, not `vim.notify` alone.

## 6. Motion that says what changed

Motion is how a terminal UI feels alive, and each movement should explain
something:

- **Entrances**: rows and cards arrive one after another, 40 to 80 ms apart,
  with `m.show` keeping their place so nothing jumps.
- **Numbers count up** to their value with `m.animated`, and bars fill.
- **Panels open and close** with `transition` and `m.motion.collapse`; pages
  slide with `m.motion.slide`; new rows grow in with `starting`, removed ones
  shrink out with `leaving`.
- **Live data moves**: a sparkline shifts, a clock ticks, a spinner turns while
  something works.

Keep movements short, 120 to 300 ms, eased out (`"out_cubic"`). Something
that moves all the time draws the eye away from the content: let ambient
motion be small (a spinner, a shine across a logo drawn on `m.canvas`), and
stop timers in `m.on_cleanup`.

## 7. Functional first

Beauty is what makes a fast UI pleasant, not a replacement for one:

- The first screen answers the question the UI exists for, without a key
  press: the failing check, the number that changed, the next meeting.
- Every action has a key, the key is on screen, and the common ones are single
  letters: `j`/`k` move, `<CR>` opens, `q` closes, `?` shows the rest.
- Feedback comes at once: a pressed key changes something in the same frame,
  or a spinner says it is on its way.
- It works at 80 columns and 24 rows, and uses the room of a large window
  rather than leaving it empty. Check both with the script in *Check a UI
  without looking at it* (`vim.o.columns, vim.o.lines = 80, 24`, then 160, 45).

## A whole dashboard

A full-screen service monitor that uses all of the above: the palette, a
header with the context and a live clock, stat tiles whose numbers count up,
a list of services with a selection bar, state symbols, a spinner for the one
deploying and a sparkline of its latency, and a key bar pinned to the bottom.
The tiles and rows arrive one after another.

```lua
local m = require("mochi")

-- The palette of section 1, shortened: the same roles and groups.
local function color(group, attr, fallback)
  return vim.api.nvim_get_hl(0, { name = group, link = false })[attr] or fallback
end
local function mix(a, b, t)
  local out = 0
  for shift = 16, 0, -8 do
    local x, y = bit.band(bit.rshift(a, shift), 255), bit.band(bit.rshift(b, shift), 255)
    out = bit.bor(out, bit.lshift(math.floor(x + (y - x) * t + 0.5), shift))
  end
  return out
end
local function palette()
  local base, text = color("Normal", "bg", 0x1e1e2e), color("Normal", "fg", 0xcdd6f4)
  local accent = color("Function", "fg", 0x89b4fa)
  local states = {
    Ok = color("DiagnosticOk", "fg", 0xa6e3a1),
    Warn = color("DiagnosticWarn", "fg", 0xf9e2af),
    Err = color("DiagnosticError", "fg", 0xf38ba8),
  }
  local set = vim.api.nvim_set_hl
  set(0, "AppTitle", { fg = accent, bold = true })
  set(0, "AppText", { fg = text })
  set(0, "AppStrong", { fg = text, bold = true })
  set(0, "AppMuted", { fg = mix(base, text, 0.6) })
  set(0, "AppFaint", { fg = mix(base, text, 0.35) })
  set(0, "AppBorder", { fg = mix(base, text, 0.22) })
  set(0, "AppSurface", { bg = mix(base, text, 0.06) })
  set(0, "AppSelected", { bg = mix(base, text, 0.12) })
  set(0, "AppSelectedBar", { fg = accent, bg = mix(base, text, 0.12) })
  set(0, "AppKey", { fg = base, bg = accent, bold = true })
  set(0, "AppKeyLabel", { fg = mix(base, text, 0.6), bg = mix(base, text, 0.06) })
  set(0, "AppTrack", { fg = mix(base, text, 0.12) })
  set(0, "AppAccent", { fg = accent })
  for name, value in pairs(states) do
    set(0, "App" .. name, { fg = value })
    set(0, "App" .. name .. "Badge", { fg = base, bg = value, bold = true })
  end
end
palette()
vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("app-palette", { clear = true }),
  callback = palette,
})

local SERVICES = {
  {
    name = "api-gateway",
    state = "up",
    region = "eu-west",
    ms = { 42, 40, 44, 41, 39, 43, 40, 38 },
  },
  { name = "auth", state = "up", region = "eu-west", ms = { 18, 19, 18, 21, 20, 19, 18, 18 } },
  {
    name = "billing",
    state = "deploying",
    region = "us-east",
    ms = { 88, 91, 97, 120, 140, 110, 95, 90 },
  },
  {
    name = "search",
    state = "degraded",
    region = "us-east",
    ms = { 210, 260, 300, 280, 330, 360, 340, 390 },
  },
  {
    name = "notifications",
    state = "down",
    region = "ap-south",
    ms = { 60, 64, 70, 0, 0, 0, 0, 0 },
  },
}
local STATE = {
  up = { "●", "AppOk", " up ", "AppOkBadge" },
  deploying = { nil, "AppWarn", " deploying ", "AppWarnBadge" },
  degraded = { "◐", "AppWarn", " degraded ", "AppWarnBadge" },
  down = { "✗", "AppErr", " down ", "AppErrBadge" },
}
local BARS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local icon = vim.fn.nr2char -- a Nerd Font icon by its code point

--- Values as bars from the lowest to the highest, so a change shows.
local function sparkline(values)
  local low, high = math.min(unpack(values)), math.max(unpack(values))
  local out = {}
  for i, v in ipairs(values) do
    local level = high > low and (v - low) / (high - low) or 0.5
    out[i] = BARS[1 + math.floor(level * (#BARS - 1) + 0.5)]
  end
  return table.concat(out)
end

local win = Mochi.window({
  position = "float",
  width = 0,
  height = 0,
  border = "none",
  minimal = true,
  enter = true,
  backdrop = false,
})
local view = Mochi.view(win, { hide_cursor = true, press_key = false })

local function Tile(shown, icon, label, value, unit, delta, delta_hl)
  local number = m.animated(0, { duration = 900, easing = "out_cubic" })
  vim.defer_fn(function()
    number(value)
  end, 150)
  return m.show(
    shown,
    m.block({
      border = "rounded",
      border_style = "AppBorder",
      padding = { 0, 1 },
      m.block({ m.inline(icon .. " ", "AppAccent"), m.inline(label, "AppMuted") }),
      m.block({
        m.inline(function()
          return tostring(math.floor(number() + 0.5))
        end, "AppStrong"),
        m.inline(" " .. unit, "AppMuted"),
      }),
      m.block(delta, delta_hl),
    }),
    m.block({ height = 5 })
  )
end

local App = m.component(function()
  local selected = m.signal(1)
  local shown = m.signal(0)
  local now = m.signal(os.date("%H:%M:%S"))

  -- The entrance: one more tile or row every 60 ms, then the timer stops.
  local entrance = assert(vim.uv.new_timer())
  entrance:start(
    60,
    60,
    vim.schedule_wrap(function()
      shown(shown() + 1)
      if shown() >= 3 + #SERVICES then
        entrance:stop()
      end
    end)
  )
  local clock = assert(vim.uv.new_timer())
  clock:start(
    1000,
    1000,
    vim.schedule_wrap(function()
      now(os.date("%H:%M:%S"))
    end)
  )
  m.on_cleanup(function()
    for _, timer in ipairs({ entrance, clock }) do
      timer:stop()
      timer:close()
    end
  end)

  m.use_key("j", function()
    selected(selected() % #SERVICES + 1)
  end)
  m.use_key("k", function()
    selected((selected() - 2) % #SERVICES + 1)
  end)
  m.use_key("q", function()
    view:destroy()
    win:close()
  end)

  local function after(n)
    return function()
      return shown() >= n
    end
  end

  local rows = {}
  for i, s in ipairs(SERVICES) do
    local state = STATE[s.state]
    local on = function()
      return selected() == i
    end
    rows[i] = m.show(
      after(3 + i),
      m.flex({
        gap = 2,
        style = function()
          return on() and "AppSelected" or nil
        end,
        m.inline(function()
          return on() and "▎" or " "
        end, function()
          return on() and "AppSelectedBar" or nil
        end),
        state[1] and m.inline(state[1], state[2]) or m.loader({ name = "dots", style = state[2] }),
        m.block({
          s.name,
          style = function()
            return on() and "AppStrong" or "AppText"
          end,
          grow = 1,
          basis = 0,
          white_space = "nowrap",
          overflow_x = "hidden",
          text_overflow = "…",
        }),
        m.inline(s.region, "AppMuted"),
        m.inline(sparkline(s.ms), state[2]),
        m.block({ width = 7, m.inline(("%5dms"):format(s.ms[#s.ms]), "AppMuted") }),
        m.block({ width = 12, m.inline(state[3], state[4]) }),
      }),
      m.newl()
    )
  end

  -- As tall as the window, so the key bar can sit on its last row. Padding
  -- here would add to that height and push the key bar out of sight: it goes
  -- on the block inside.
  return m.block({
    height = function()
      return view:rows()
    end,
    m.block({
      padding = { 1, 2 },
      -- Header: the app and its context on the left, the live state on the right.
      m.flex({
        justify = "between",
        m.inline({
          m.inline(" ◆ fleet ", "AppKey"),
          m.inline("  production", "AppStrong"),
          m.inline(" · 5 services · 3 regions", "AppMuted"),
        }),
        m.inline({ m.inline("● ", "AppOk"), m.inline(now, "AppMuted") }),
      }),
      m.newl(),
      m.grid({
        columns = { "1fr", "1fr", "1fr" },
        gap = { 0, 2 },
        Tile(after(1), icon(0xf0e7), "Requests", 1284, "/min", "↑ 12% from last hour", "AppOk"),
        Tile(after(2), icon(0xf0e4), "Latency p95", 142, "ms", "↑ 38ms since deploy", "AppWarn"),
        Tile(after(3), icon(0xf071), "Incidents", 2, "open", "1 needs you", "AppErr"),
      }),
      m.newl(),
      m.block({
        border = "rounded",
        border_style = "AppBorder",
        padding = { 0, 1 },
        m.flex({
          justify = "between",
          m.inline({ m.inline(icon(0xf233) .. " ", "AppAccent"), m.inline("Services", "AppTitle") }),
          m.inline(function()
            return ("%d of %d"):format(selected(), #SERVICES)
          end, "AppMuted"),
        }),
        m.newl(),
        rows,
      }),
    }),
    -- The key bar, pinned to the bottom row.
    m.flex({
      position = "absolute",
      bottom = 0,
      left = 0,
      right = 0,
      gap = 2,
      padding = { 0, 2 },
      style = "AppSurface",
      m.inline({ m.inline(" j/k ", "AppKey"), m.inline(" move ", "AppKeyLabel") }),
      m.inline({ m.inline(" ⏎ ", "AppKey"), m.inline(" logs ", "AppKeyLabel") }),
      m.inline({ m.inline(" r ", "AppKey"), m.inline(" restart ", "AppKeyLabel") }),
      m.inline({ m.inline(" q ", "AppKey"), m.inline(" quit ", "AppKeyLabel") }),
    }),
  })
end)

view:render(App())
```

## Before you call it done

Render it headlessly with the check script and read the frame and its
highlights:

- [ ] There are at least three background shades: the window, cards or the key
      bar, and the selection.
- [ ] There is one accent, and the state colors appear only on states.
- [ ] Most text is muted; titles and values stand out by weight and color.
- [ ] Borders are in a shade near the background, and space separates more
      than lines do.
- [ ] States are symbols with color; anything that waits has a spinner.
- [ ] Something moves when the UI opens, and when the data changes.
- [ ] Every key is on screen, `q` closes, and timers stop on close.
- [ ] Nothing overflows or wraps at 80×24, and a large window is filled.
