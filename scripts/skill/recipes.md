# markup.nvim recipes

Patterns for the UIs people ask for most. Each code block is complete: it
creates its own window and view, uses only highlight groups every colorscheme
has, and runs as it is with `:luafile` or `:lua`. Copy one and change it.

The blocks are run by `tests/test_skill_examples.lua`, so they do what they
say. For a whole app in one file, read `example.lua`.

Contents: full-screen app · card with a title · list moved with keys ·
buttons focused with keys · toast · live data from a timer · pages that slide ·
one line that ends in an ellipsis · border that lights up · popup over a
dimmed screen · animated progress bar · check a UI without looking at it

## Full-screen app

A float as big as the editor. `0` fills all columns and the editor height
(leaving the command line on Neovim 0.12+), so the UI covers whatever is under
it. `hide_cursor` is for views that show their own selection, and
`press_key = false` frees `<CR>` when you bind it yourself.

```lua
local m = require("markup")

local win = Markup.window({
  position = "float",
  width = 0,
  height = 0,
  border = "none",
  minimal = true,
  enter = true,
  backdrop = false,
})
local view = Markup.view(win, { hide_cursor = true, press_key = false })

view:render(m.block({
  padding = { 1, 2 },
  m.block("My app", "Title"),
  m.block("press q to close", "Comment"),
}))

-- Closing a window does not stop its view: timers and `m.on_cleanup` callbacks
-- inside it would run on, and `view:unmount()` leaves it in `Markup.views`.
-- Destroy the view first.
win:map("n", "q", function()
  view:destroy()
  win:close()
end)
```

Count the rows: content taller than the window is cut off at the bottom, so
the last row, often a key bar, is the one that goes missing. A border adds two
rows and two columns.

## Card with a title

There is no `title` prop on a bordered block: put the title in the first row.
A function makes it a card you can use again.

```lua
local m = require("markup")

local function Card(title, children)
  return m.block({
    border = "rounded",
    border_style = "FloatBorder",
    padding = { 0, 1 },
    m.flex({
      justify = "between",
      m.inline(title, "Title"),
      m.inline("2 items", "Comment"),
    }),
    m.newl(),
    children,
  })
end

local win = Markup.window({ width = 40, height = 8, border = "rounded", enter = true })
Markup.view(win):render(m.block({
  Card("Projects", {
    m.block("markup.nvim"),
    m.block("dotfiles"),
  }),
}))
```

## List moved with keys

A component keeps the selection in a signal and binds keys with `m.use_key`,
which stops binding them when the component unmounts. Each row reads the
signal in its `style` function, so moving the selection restyles two rows and
lays nothing out.

```lua
local m = require("markup")

local List = m.component(function(props)
  local selected = m.signal(1)

  local function move(step)
    selected((selected() - 1 + step) % #props.items + 1)
  end
  m.use_key("j", function()
    move(1)
  end)
  m.use_key("k", function()
    move(-1)
  end)
  m.use_key("<CR>", function()
    props.on_select(props.items[selected()])
  end)

  local rows = {}
  for i, item in ipairs(props.items) do
    rows[i] = m.block({
      " " .. item,
      style = function()
        return selected() == i and "Visual" or nil
      end,
    })
  end
  return m.block(rows)
end)

local win = Markup.window({ width = 30, height = 6, border = "rounded", enter = true })
Markup.view(win, { hide_cursor = true }):render(List({
  items = { "Files", "Git", "Docker" },
  on_select = function(item)
    vim.notify("open " .. item)
  end,
}))
```

## Buttons focused with keys

A button runs `on_press` when it is clicked or pressed with `<CR>` under the
cursor. To focus one from a key, keep the focus in a signal, style the button
from it, and bind the keys yourself: there is no call that moves focus to an
element.

```lua
local m = require("markup")

local items = {
  { key = "f", label = "Files" },
  { key = "g", label = "Git" },
  { key = "d", label = "Docker" },
}
local focus = m.signal(1)

local function open(i)
  vim.notify("open " .. items[i].label)
end

local buttons = {}
for i, item in ipairs(items) do
  buttons[i] = m.button({
    on_press = function()
      focus(i)
      open(i)
    end,
    style = function()
      return focus() == i and "Visual" or "CursorLine"
    end,
    padding = { 0, 1 },
    m.inline(item.label .. " "),
    m.inline(item.key, "Special"),
  })
end

local win = Markup.window({ width = 44, height = 3, border = "rounded", enter = true })
local view = Markup.view(win, { hide_cursor = true, press_key = false })
view:render(m.flex({ gap = 2, buttons }))

for i, item in ipairs(items) do
  win:map("n", item.key, function()
    focus(i)
  end)
end
win:map("n", "l", function()
  focus(focus() % #items + 1)
end)
win:map("n", "h", function()
  focus((focus() - 2) % #items + 1)
end)
win:map("n", "<CR>", function()
  open(focus())
end)
```

## Toast

A box laid out apart from the flow with `position = "absolute"`, shown while a
signal holds text. Restarting a single `vim.uv` timer ensures a newer toast is
never cleared by an older one, and `m.on_cleanup` stops the timer if the view
closes while a toast is visible.

```lua
local m = require("markup")

local App = m.component(function()
  local toast = m.signal(nil)
  local timer = assert(vim.uv.new_timer())

  local function flash(text, ms)
    toast(text)
    timer:stop()
    timer:start(
      ms or 1500,
      0,
      vim.schedule_wrap(function()
        toast(nil)
      end)
    )
  end

  m.on_cleanup(function()
    timer:stop()
    timer:close()
  end)

  m.use_key("s", function()
    flash("Saved")
  end)

  return m.block({
    m.block("press s to save", "Comment"),
    m.show(
      function()
        return toast() ~= nil
      end,
      m.block({
        position = "absolute",
        top = 0,
        right = 0,
        z = 10,
        border = "rounded",
        padding = { 0, 1 },
        m.inline(function()
          return toast() or ""
        end, "DiagnosticOk"),
      })
    ),
  })
end)

local win = Markup.window({ width = 40, height = 6, border = "rounded", enter = true })
local view = Markup.view(win)
view:render(App())

win:map("n", "q", function()
  view:destroy()
  win:close()
end)
```

## Live data from a timer

Write a signal from a timer and the text that reads it updates. Stop the timer
in `m.on_cleanup`: it runs when the view is destroyed, and a timer started in a
component outlives it otherwise. Closing the window does not stop the view, so
close with `view:destroy()` first, as the full-screen app does. Timers run
outside the main loop, so wrap the callback in `vim.schedule_wrap`.

```lua
local m = require("markup")

local Clock = m.component(function()
  local now = m.signal(os.date("%H:%M:%S"))

  local timer = assert(vim.uv.new_timer())
  timer:start(
    1000,
    1000,
    vim.schedule_wrap(function()
      now(os.date("%H:%M:%S"))
    end)
  )
  m.on_cleanup(function()
    timer:stop()
    timer:close()
  end)

  return m.inline(now, "Number")
end)

local win = Markup.window({ width = 30, height = 3, border = "rounded", enter = true })
local view = Markup.view(win)
view:render(m.block({
  m.inline("It is ", "Comment"),
  Clock(),
}))

win:map("n", "q", function()
  view:destroy() -- stops the timer and unregisters the view, then the window goes
  win:close()
end)
```

## Pages that slide

`m.slide` shows the page for a key and slides when the key changes. The old
page unmounts when it is gone, so its keys and timers stop with it. `m.slide`
sizes each page to full window width (`view:columns()`), so put horizontal
`padding` and `border` inside the render callback rather than on a parent box
around `m.slide`.

```lua
local m = require("markup")

local pages = { "Overview", "Details", "Settings" }
local page = m.signal(1)

local win = Markup.window({ width = 40, height = 6, border = "rounded", enter = true })
Markup.view(win, { hide_cursor = true }):render(m.block({
  m.slide(page, function(i)
    return m.block({
      padding = { 1, 2 },
      m.block(pages[i], "Title"),
      m.block(("page %d of %d"):format(i, #pages), "Comment"),
    })
  end, { duration = 250 }),
}))

win:map("n", "l", function()
  page(math.min(#pages, page() + 1))
end)
win:map("n", "h", function()
  page(math.max(1, page() - 1))
end)
```

## One line that ends in an ellipsis

Text that must not wrap, in a row with other things. The text needs `nowrap`,
`overflow_x = "hidden"` on its own box, which also lets the flex item shrink
below its text, and a share of the row with `grow` and `basis = 0`. Without
`hidden` the text keeps its full width and pushes what follows it out of the
row. If these rows live inside a flex card in a multi-column layout, give the
outer flex item `min_width = 0` (or `overflow_x = "hidden"`) too so the card
does not expand past the window.

```lua
local m = require("markup")

local win = Markup.window({ width = 40, height = 3, border = "rounded", enter = true })
Markup.view(win):render(m.flex({
  gap = 1,
  m.inline("MKP-142", "Identifier"),
  m.block({
    "A very long title that does not fit in the row at all",
    grow = 1,
    basis = 0,
    white_space = "nowrap",
    overflow_x = "hidden",
    text_overflow = "…",
  }),
  m.inline("IN PROG", "DiffChange"),
}))
```

## Border that lights up

`border`, `border_sides` and `border_style` are read once, so a function does
not work for them. To change a border, show one of two boxes.

```lua
local m = require("markup")

local lit = m.signal(false)

local function Panel(on)
  return m.block({
    border = "rounded",
    border_style = on and "Title" or "FloatBorder",
    padding = { 0, 1 },
    "content",
  })
end

local win = Markup.window({ width = 30, height = 5, enter = true })
Markup.view(win):render(m.block({
  m.show(lit, Panel(true), Panel(false)),
}))

win:map("n", "t", function()
  lit(not lit())
end)
```

## Popup over a dimmed screen

A second window, with its own view, over the first. `dim` darkens everything
under it. Close it from its own keys.

```lua
local m = require("markup")

local function open_actions(name)
  local pop = Markup.window({
    width = 32,
    height = 5,
    border = "rounded",
    title = " " .. name .. " ",
    title_pos = "center",
    enter = true,
    dim = 0.5,
  })
  local view = Markup.view(pop, { snap = true })

  local function close()
    view:destroy()
    pop:close()
  end

  local function action(label, run)
    return m.button({
      on_press = function()
        close()
        run()
      end,
      " " .. label,
    })
  end

  view:render(m.block({
    action("Restart", function()
      vim.notify("restart " .. name)
    end),
    action("Stop", function()
      vim.notify("stop " .. name)
    end),
    action("Remove", function()
      vim.notify("remove " .. name)
    end),
  }))
  pop:map("n", "q", close)
end

open_actions("api")
```

With `snap = true` the cursor stays on the buttons, `j` and `k` move between
them and `<CR>` presses.

## Animated progress bar

`m.animated` is a number that moves to what you write to it, and reads like a
signal, so it goes straight to a `value`. Create it inside `m.component` so the
animation stops cleanly when the view is destroyed.

```lua
local m = require("markup")

local Bar = m.component(function()
  local value = m.animated(0, { duration = 800, easing = "out_cubic" })
  value(0.7)

  return m.flex({
    gap = 1,
    m.progress({ value = value, width = 30, style = "DiffAdd", track = "CursorLine" }),
    m.inline(function()
      return ("%d%%"):format(math.floor(value() * 100 + 0.5))
    end),
  })
end)

local win = Markup.window({ width = 40, height = 3, border = "rounded", enter = true })
local view = Markup.view(win)
view:render(Bar())

win:map("n", "q", function()
  view:destroy()
  win:close()
end)
```

## Check a UI without looking at it

You cannot see the screen, but every view draws into a Neovim buffer: set a
realistic terminal size, render, `flush`, and print every open view in
`Markup.views` line by line along with overflow checks and `view:highlights()`.
Then feed real keys with `nvim_feedkeys` and inspect again to verify state
changes, popups and cleanup.

Run it against the user's Neovim config with
`nvim --headless -c 'luafile check.lua' -c 'qa!'` (or with
`-u NONE --cmd 'set rtp+=.'` inside the plugin's own folder).

```lua
local m = require("markup")
local reactive = require("markup.reactive")

vim.o.columns, vim.o.lines = 100, 30

local count = m.signal(0)

local win = Markup.window({ position = "float", width = 30, height = 5, border = "rounded", enter = true })
local view = Markup.view(win)
view:render(m.block({
  padding = { 0, 1 },
  m.block({ m.inline("count: ", "Title"), m.inline(count, "Number") }),
  m.button({
    "[ add (+) ]",
    style = "Visual",
    on_press = function()
      count(count() + 1)
    end,
  }),
}))
win:map("n", "+", function()
  count(count() + 1)
end)

local function inspect(label)
  reactive.flush()
  print("=== " .. label .. " ===")
  for v in pairs(Markup.views) do
    local w, buf = v.win.win, v.win.buf
    if w and vim.api.nvim_win_is_valid(w) then
      local cols, rows = vim.api.nvim_win_get_width(w), vim.api.nvim_win_get_height(w)
      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      print(string.format("-- view %dx%d (%d lines, %d highlights) --", cols, rows, #lines, #v:highlights()))
      if #lines > rows then
        print("WARN: clipped vertically (" .. #lines .. " > " .. rows .. ")")
      end
      for i, line in ipairs(lines) do
        local dw = vim.fn.strdisplaywidth(line)
        local flag = dw > cols and ("  <-- OVERFLOW (" .. dw .. " > " .. cols .. ")") or ""
        print(string.format("%2d | %s%s", i, line, flag))
      end
      for _, mark in ipairs(v:highlights()) do
        local line = lines[mark[2] + 1] or ""
        local text = vim.trim(line:sub(mark[3] + 1, mark[4].end_col))
        if text ~= "" then
          print(string.format("   hl %-14s %q", mark[4].hl_group, text))
        end
      end
    end
  end
end

inspect("initial")
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("+++", true, false, true), "tx", false)
inspect("after +++")
```

A mistake in a prop, such as a function for `border_style`, stops
`view:render` with an error and a traceback, so a script that reaches the dump
has rendered cleanly. `:checkhealth markup` checks whether the engine loads,
and `:MarkupInspect` opens the live element-tree inspector inside Neovim.
