---@module 'mini.test'

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality
local child = MiniTest.new_child_neovim()

local T = new_set({
	hooks = {
		pre_case = function()
			child.restart({ "-u", "scripts/minimal_init.lua" })
			child.o.lines, child.o.columns = 20, 60
			child.lua([[
				m = require("markup")
				reactive = require("markup.reactive")
				win = Markup.window({ position = "current", hijack = true, show = false, minimal = false })
				win.buf = vim.api.nvim_get_current_buf()
				win:show()
				view = Markup.view(win)
				function lines()
					local result = vim.api.nvim_buf_get_lines(win.buf, 0, -1, false)
					return vim.tbl_map(function(line)
						return (line:gsub("%s+$", ""))
					end, result)
				end
			]])
		end,
		post_once = function()
			child.stop()
		end,
	},
})

local function run(code)
	child.lua(code)
end

local function lines()
	return child.lua_get("lines()")
end

local function marks()
	return child.lua_get([[vim.tbl_map(function(mark)
		return { mark[2], mark[3], mark[4].end_col, mark[4].hl_group }
	end, view:highlights())]])
end

T["border_style"] = new_set()

T["border_style"]["switches highlight groups without relayout and clears to nil"] = function()
	run([[
		hl_sig = m.signal("FloatBorder")
		view:render(m.block({
			m.block({
				"ab",
				width = 2,
				border = "single",
				border_style = hl_sig,
			}),
		}))
	]])
	eq(lines(), { "┌──┐", "│ab│", "└──┘" })
	local initial = marks()
	eq(#initial, 4)
	for _, mark in ipairs(initial) do
		eq(mark[4], "FloatBorder")
	end

	-- Switch highlight group: paint-only (zero layouts), inner content unchanged.
	run([[
		hl_sig("Title")
		reactive.flush()
	]])
	eq(lines(), { "┌──┐", "│ab│", "└──┘" })
	eq(child.lua_get("view.stats.layouts"), 0)
	local lit = marks()
	eq(#lit, 4)
	for _, mark in ipairs(lit) do
		eq(mark[4], "Title")
	end

	-- Clearing to nil reverts to default/inherited highlight, still zero layouts.
	run([[
		hl_sig(nil)
		reactive.flush()
	]])
	eq(lines(), { "┌──┐", "│ab│", "└──┘" })
	eq(child.lua_get("view.stats.layouts"), 0)
	eq(marks(), {})
end

T["border_style"]["supports table styles and switches cleanly"] = function()
	run([[
		vim.o.termguicolors = true
		hl_sig = m.signal({ fg = "#ff0000", bold = true })
		view:render(m.block({
			m.block({
				"a",
				width = 1,
				border = "rounded",
				border_style = hl_sig,
			}),
		}))
	]])
	local first = marks()
	eq(#first, 4)
	local generated = first[1][4]
	eq(child.lua_get("vim.api.nvim_get_hl(0, { name = ... }).fg", { generated }), 0xff0000)
	eq(child.lua_get("vim.api.nvim_get_hl(0, { name = ... }).bold", { generated }), true)

	run([[
		hl_sig("Title")
		reactive.flush()
	]])
	eq(child.lua_get("view.stats.layouts"), 0)
	for _, mark in ipairs(marks()) do
		eq(mark[4], "Title")
	end

	run([[
		hl_sig({ fg = "#00ff00" })
		reactive.flush()
	]])
	eq(child.lua_get("view.stats.layouts"), 0)
	local second_name = marks()[1][4]
	eq(child.lua_get("vim.api.nvim_get_hl(0, { name = ... }).fg", { second_name }), 0x00ff00)
end

T["border_style"]["reverts to half-border edge when cleared to nil"] = function()
	run([[
		vim.api.nvim_set_hl(0, "CardA", { bg = "#123456" })
		vim.api.nvim_set_hl(0, "CardB", { bg = "#654321" })
		card = m.signal("CardA")
		bstyle = m.signal("Title")
		view:render(m.block({
			m.block({
				"ab",
				width = 2,
				border = "half",
				style = card,
				border_style = bstyle,
			}),
		}))
	]])
	eq(lines(), { "▄▄", "ab", "▀▀" })
	eq(marks()[1][4], "Title")

	-- Clearing border_style falls back to the half-border edge of `style`.
	run([[
		bstyle(nil)
		reactive.flush()
	]])
	eq(child.lua_get("view.stats.layouts"), 0)
	eq(marks()[1][4], "MarkupEdge_CardA")

	-- Changing `style` now updates the half-border edge too.
	run([[
		card("CardB")
		reactive.flush()
	]])
	eq(child.lua_get("view.stats.layouts"), 0)
	eq(marks()[1][4], "MarkupEdge_CardB")
end

T["border_style"]["updates canvas border highlight without leaking surrounding style"] = function()
	run([[
		bstyle = m.signal("Title")
		view:render(m.block({
			m.canvas({
				width = 2,
				height = 1,
				border = "single",
				border_style = bstyle,
				draw = function(ctx)
					ctx:set(0, 0, "ok")
				end,
			}),
		}))
	]])
	eq(marks()[1][4], "MarkupCanvas_Title")

	run([[
		bstyle(nil)
		reactive.flush()
	]])
	eq(child.lua_get("view.stats.layouts"), 0)
	eq(marks()[1][4], "MarkupCanvas")
end

T["border"] = new_set()

T["border"]["switches presets and toggles borderless with reflow"] = function()
	run([[
		border = m.signal("rounded")
		view:render(m.block({
			m.block({ "ab", width = 2, border = border }),
			m.block("after"),
		}))
	]])
	eq(lines(), { "╭──╮", "│ab│", "╰──╯", "after" })

	-- Same-thickness preset changes skip layout.
	run([[
		border("double")
		reactive.flush()
	]])
	eq(child.lua_get("view.stats.layouts"), 0)
	eq(lines(), { "╔══╗", "║ab║", "╚══╝", "after" })

	run([[
		border("single")
		reactive.flush()
	]])
	eq(child.lua_get("view.stats.layouts"), 0)
	eq(lines(), { "┌──┐", "│ab│", "└──┘", "after" })

	run([[
		border("heavy")
		reactive.flush()
	]])
	eq(child.lua_get("view.stats.layouts"), 0)
	eq(lines(), { "┏━━┓", "┃ab┃", "┗━━┛", "after" })

	-- Switching to "half" changes sides (4 -> 2) and triggers reflow.
	run([[
		border("half")
		reactive.flush()
	]])
	eq(child.lua_get("view.stats.layouts > 0"), true)
	eq(lines(), { "▄▄", "ab", "▀▀", "after" })

	-- Toggling off with "none" reflows sibling up.
	run([[
		border("none")
		reactive.flush()
	]])
	eq(child.lua_get("view.stats.layouts > 0"), true)
	eq(lines(), { "ab", "after" })

	-- Back to custom table chars.
	run([[
		border({ chars = "+-+|+-+|" })
		reactive.flush()
	]])
	eq(child.lua_get("view.stats.layouts > 0"), true)
	eq(lines(), { "+--+", "|ab|", "+--+", "after" })

	-- Toggling off with nil and false.
	run([[
		border(nil)
		reactive.flush()
	]])
	eq(lines(), { "ab", "after" })

	run([[
		border("rounded")
		reactive.flush()
		border(false)
		reactive.flush()
	]])
	eq(lines(), { "ab", "after" })
end

T["border"]["can start borderless and enable later"] = function()
	run([[
		border = m.signal(nil)
		view:render(m.block({
			m.block({ "ab", width = 2, border = border }),
			m.block("below"),
		}))
	]])
	eq(lines(), { "ab", "below" })

	run([[
		border("single")
		reactive.flush()
	]])
	eq(lines(), { "┌──┐", "│ab│", "└──┘", "below" })
end

T["border"]["accepts static none and false as borderless"] = function()
	run([[view:render(m.block({
		m.block({ "a", width = 2, border = "none" }),
		m.block({ "b", width = 2, border = false }),
	}))]])
	eq(lines(), { "a", "b" })
end

T["border"]["rejects unknown values reactively and recovers"] = function()
	run([[
		notices = {}
		vim.notify = function(msg)
			notices[#notices + 1] = msg
		end
		border = m.signal("wavy")
		sides = m.signal(nil)
		view:render(m.block({
			m.block({ "ab", width = 2, border = border, border_sides = sides }),
		}))
		vim.wait(50, function() return #notices >= 1 end)
	]])
	eq(child.lua_get("notices[1]:find('invalid border', 1, true) ~= nil"), true)

	run([[
		border("single")
		sides({ "up" })
		reactive.flush()
		vim.wait(50, function() return #notices >= 2 end)
	]])
	eq(child.lua_get("notices[2]:find('invalid border side', 1, true) ~= nil"), true)

	-- Recovering to valid values renders the border cleanly.
	run([[
		sides({ "top", "bottom" })
		reactive.flush()
	]])
	eq(lines(), { "──", "ab", "──" })
end

T["border_sides"] = new_set()

T["border_sides"]["updates sides and box dimensions dynamically"] = function()
	run([[
		sides = m.signal({ "left" })
		view:render(m.block({
			m.block({ "ab", width = 2, border = "single", border_sides = sides }),
			m.block("next"),
		}))
	]])
	eq(lines(), { "│ab", "next" })
	eq(child.lua_get("view.engine:describe(3).outer_width"), 3)
	eq(child.lua_get("view.engine:describe(3).outer_height"), 1)

	run([[
		sides({ "top", "bottom" })
		reactive.flush()
	]])
	eq(lines(), { "──", "ab", "──", "next" })
	eq(child.lua_get("view.engine:describe(3).outer_width"), 2)
	eq(child.lua_get("view.engine:describe(3).outer_height"), 3)

	-- nil restores all four sides.
	run([[
		sides(nil)
		reactive.flush()
	]])
	eq(lines(), { "┌──┐", "│ab│", "└──┘", "next" })
	eq(child.lua_get("view.engine:describe(3).outer_width"), 4)
	eq(child.lua_get("view.engine:describe(3).outer_height"), 3)

	-- Empty table draws no sides and takes zero border cells.
	run([[
		sides({})
		reactive.flush()
	]])
	eq(lines(), { "ab", "next" })
	eq(child.lua_get("view.engine:describe(3).outer_width"), 2)
	eq(child.lua_get("view.engine:describe(3).outer_height"), 1)

	-- Duplicate sides do not corrupt the bitmask.
	run([[
		sides({ "top", "top" })
		reactive.flush()
	]])
	eq(lines(), { "──", "ab", "next" })
	eq(child.lua_get("view.engine:describe(3).outer_width"), 2)
	eq(child.lua_get("view.engine:describe(3).outer_height"), 2)
end

T["combined"] = new_set()

T["combined"]["works inside flex and grid layouts"] = function()
	run([[
		border = m.signal("single")
		sides = m.signal(nil)
		bstyle = m.signal("FloatBorder")
		view:render(m.block({
			m.flex({
				width = 12,
				gap = 1,
				m.block({
					"aaaa bbbb",
					border = border,
					border_sides = sides,
					border_style = bstyle,
					grow = 1,
				}),
				m.block({ "x", border = "single", shrink = 0 }),
			}),
			m.grid({
				width = 10,
				columns = { "1fr", "1fr" },
				m.block({
					"hi",
					border = border,
					border_sides = sides,
					border_style = bstyle,
				}),
				m.block("ok"),
			}),
		}))
	]])
	eq(lines(), {
		"┌──────┐ ┌─┐",
		"│aaaa  │ │x│",
		"│bbbb  │ │ │",
		"└──────┘ └─┘",
		"┌───┐ok",
		"│hi │",
		"└───┘",
	})

	-- Removing left/right sides lets "aaaa bbbb" fit on fewer lines inside flex.
	run([[
		sides({ "top", "bottom" })
		bstyle("Title")
		reactive.flush()
	]])
	eq(lines(), {
		"──────── ┌─┐",
		"aaaa     │x│",
		"bbbb     │ │",
		"──────── └─┘",
		"─────ok",
		"hi",
		"─────",
	})
	eq(marks()[1][4], "Title")

	-- Turning off border completely reflows both flex and grid.
	run([[
		border(false)
		reactive.flush()
	]])
	eq(lines(), {
		"aaaa     ┌─┐",
		"bbbb     │x│",
		"         └─┘",
		"hi   ok",
	})
end

T["combined"]["disposes reactive border effects cleanly on unmount and destroy"] = function()
	run([[
		base = reactive.stats().effects
		runs = 0
		shown = m.signal(true)
		border = m.signal("single")
		sides = m.signal({ "top" })
		bstyle = m.signal("Title")
		view:render(m.block({
			m.show(shown, function()
				return m.block({
					"hi",
					width = 2,
					border = function()
						runs = runs + 1
						return border()
					end,
					border_sides = sides,
					border_style = bstyle,
				})
			end),
		}))
	]])
	eq(child.lua_get("runs"), 1)

	run([[
		bstyle("FloatBorder")
		reactive.flush()
	]])
	eq(child.lua_get("runs"), 2)

	-- Hiding via `show` disposes the inner effect.
	run([[
		shown(false)
		reactive.flush()
		border("rounded")
		sides({ "left" })
		bstyle("Title")
		reactive.flush()
	]])
	eq(child.lua_get("runs"), 2)

	-- Unmounting and destroying the view leaves no leaked effects.
	run([[
		shown(true)
		reactive.flush()
		view:destroy()
		border("double")
		sides(nil)
		bstyle("Comment")
		reactive.flush()
	]])
	eq(child.lua_get("runs"), 3)
	eq(child.lua_get("reactive.stats().effects"), child.lua_get("base"))
end

return T
