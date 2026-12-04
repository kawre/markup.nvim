---@module 'mini.test'

local new_set = MiniTest.new_set
local expect, eq = MiniTest.expect, MiniTest.expect.equality
local child = MiniTest.new_child_neovim()
local Screen = dofile("tests/helpers/screen.lua")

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

local function type_keys(keys)
	child.type_keys(keys)
	child.lua("reactive.flush()")
end

local function with_screen(fn)
	local screen = Screen.attach(child)
	local ok, err = pcall(fn, screen)
	screen:detach()
	if not ok then
		error(err, 0)
	end
end

local function screen_lines(screen, count)
	local out = {}
	for r = 1, count do
		out[r] = (screen:line(r):gsub("%s+$", ""))
	end
	return out
end

-- =============================================================================
-- Rendering & Layout
-- =============================================================================

T["rendering"] = new_set()

T["rendering"]["renders empty, placeholder, initial value, and styles without opening windows"] = function()
	run([[
			before_wins = #vim.api.nvim_list_wins()
			view:render(m.block({
				m.input({ width = 12 }),
				m.input({ width = 12, placeholder = "Search...", placeholder_style = "WarningMsg" }),
				m.input({ width = 12, default_value = "initial" }, "String"),
			}))
			after_wins = #vim.api.nvim_list_wins()
			hls = vim.tbl_map(function(mark)
				return { mark[2], mark[3], mark[4].end_col, mark[4].hl_group }
			end, view:highlights())
		]])
	eq(child.lua_get("after_wins"), child.lua_get("before_wins"))
	eq(lines(), { "", "Search...", "initial" })

	local hls = child.lua_get("hls")
	local found_ph, found_val = false, false
	for _, mark in ipairs(hls) do
		if mark[1] == 1 and mark[4] == "WarningMsg" then
			found_ph = true
		end
		if mark[1] == 2 and mark[4] == "String" then
			found_val = true
		end
	end
	eq(found_ph, true)
	eq(found_val, true)
end

T["rendering"]["renders borders, padding, flex siblings, grid tracks, and inline display"] = function()
	run([[
			view:render(m.block({
				m.flex({
					align = "center",
					gap = 1,
					m.inline("Name:"),
					m.input({ width = 10, border = "rounded", padding = { 0, 1 }, default_value = "ada" }),
					m.inline("[OK]"),
				}),
				m.grid({
					columns = { 10, "1fr" },
					gap = { 0, 1 },
					m.block("Field"),
					m.input({ default_value = "gridval", border = "single" }),
				}),
				m.block({
					m.inline("pre "),
					m.input({ display = "inline", width = 6, default_value = "mid" }),
					m.inline(" post"),
				}),
			}))
		]])
	local out = lines()
	eq(out[1], "      ╭────────────╮")
	eq(out[2], "Name: │ ada        │ [OK]")
	eq(out[3], "      ╰────────────╯")
	eq(out[4]:find("Field", 1, true) ~= nil, true)
	eq(out[5]:find("gridval", 1, true) ~= nil, true)
	eq(out[7], "pre mid    post")
end

T["rendering"]["rejects invalid display"] = function()
	expect.error(function()
		run([[view:render(m.input({ display = "grid" }))]])
	end, "input display `grid` must be `block` or `inline`")
end

T["rendering"]["applies focus_style and focus_border_style while focused"] = function()
	run([[
		view:render(m.input({
			width = 10,
			border = "rounded",
			border_style = "Comment",
			focus_border_style = "DiagnosticOk",
			style = "Normal",
			focus_style = "CursorLine",
			ref = function(h) handle = h end,
		}))
		local function has_hl(group)
			for _, mark in ipairs(view:highlights()) do
				if mark[4].hl_group == group then return true end
			end
			return false
		end
		before_border = has_hl("Comment")
		before_focus = has_hl("DiagnosticOk")
		handle.focus()
		reactive.flush()
		during_focus_border = has_hl("DiagnosticOk")
		during_focus_style = has_hl("CursorLine")
		handle.blur()
		reactive.flush()
		after_border = has_hl("Comment")
		after_focus = has_hl("DiagnosticOk")
	]])
	eq(child.lua_get("before_border"), true)
	eq(child.lua_get("before_focus"), false)
	eq(child.lua_get("during_focus_border"), true)
	eq(child.lua_get("during_focus_style"), true)
	eq(child.lua_get("after_border"), true)
	eq(child.lua_get("after_focus"), false)
end

-- =============================================================================
-- Editing Operations (Insert Mode & Readline Shortcuts)
-- =============================================================================

T["editing"] = new_set()

T["editing"]["supports typing, mid-string insert, BS, Del, arrows, Home/End, C-a/C-e, C-w, C-u, C-k"] = function()
	run([[
			val = m.signal("")
			view:render(m.input({ value = val, width = 30, auto_focus = true }))
		]])
	eq(child.fn.mode(), "i")
	type_keys("hello world")
	eq(child.lua_get("val()"), "hello world")

	-- Mid-string insert & BS / Del
	type_keys("<Left><Left><Left><Left><Left>big <BS><BS><BS><BS>small ")
	eq(child.lua_get("val()"), "hello small world")
	type_keys("<Del>w")
	eq(child.lua_get("val()"), "hello small world")

	-- C-a (Home) and C-e (End)
	type_keys("<C-a>say <C-e>!")
	eq(child.lua_get("val()"), "say hello small world!")

	-- C-w (delete word backward)
	type_keys("<C-w><C-w>")
	eq(child.lua_get("val()"), "say hello small ")

	-- Home / End
	type_keys("<Home><Del><Del><Del><Del><End>cat")
	eq(child.lua_get("val()"), "hello small cat")

	-- C-k (kill to end)
	type_keys("<Home><Right><Right><Right><Right><Right><C-k>")
	eq(child.lua_get("val()"), "hello")

	-- C-u (kill to start)
	type_keys(" world<Left><Left><Left><C-u>")
	eq(child.lua_get("val()"), "rld")
end

T["editing"]["supports C-Left and C-Right word jumps in Insert mode"] = function()
	run([[
		val = m.signal("alpha beta gamma")
		view:render(m.input({ value = val, width = 30, auto_focus = true }))
	]])
	type_keys("<C-Left>X <C-Left><C-Left>Y<C-Right>Z")
	eq(child.lua_get("val()"), "alpha Ybeta ZX gamma")
end

T["editing"]["prevents Insert BS at col 0, Del at EOL, and Up/Down from corrupting surrounding lines"] = function()
	run([[
			val = m.signal("hi")
			view:render(m.block({
				m.block("TOP BORDER"),
				m.input({ value = val, width = 15, border = "rounded", auto_focus = true }),
				m.block("BOTTOM BORDER"),
			}))
		]])
	-- Try to backspace past col 0, delete past EOL, and move Up/Down onto borders.
	type_keys("<Home><BS><BS><C-h><Up><Up>A<End><Del><Del><Down><Down>B")
	eq(child.lua_get("val()"), "AhiB")
	eq(child.fn.mode(), "i")
	type_keys("<Esc><Esc>")
	eq(lines(), {
		"TOP BORDER",
		"╭───────────────╮",
		"│AhiB           │",
		"╰───────────────╯",
		"BOTTOM BORDER",
	})
end

-- =============================================================================
-- Native Neovim Modal Editing (Normal, Insert, Visual, Operators, User Maps)
-- =============================================================================

T["vim"] = new_set()

T["vim"]["supports full Normal mode motions, operators, text objects, counts, and registers"] = function()
	run([[
			val = m.signal("one two three four")
			view:render(m.block({
				m.block("header"),
				m.input({ value = val, width = 30, border = "single", auto_focus = true }),
				m.block("footer"),
			}))
		]])
	-- First <Esc> enters Normal mode while staying focused on the input!
	type_keys("<Esc>")
	eq(child.fn.mode(), "n")
	eq(child.lua_get("view.focused_input ~= nil"), true)

	-- 0, w, ciw
	type_keys("0wciwTWO<Esc>")
	eq(child.lua_get("val()"), "one TWO three four")

	-- b, x, count 2w, daw
	type_keys("02wdaw")
	eq(child.lua_get("val()"), "one TWO four")

	-- $, A, I
	type_keys("A!<Esc>I><Esc>")
	eq(child.lua_get("val()"), ">one TWO four!")

	-- Yank word and paste with p and <C-r>"
	type_keys("0wyiw$p")
	eq(child.lua_get("val()"), ">one TWO four!one")
	type_keys("a <C-r>\"<Esc>")
	eq(child.lua_get("val()"), ">one TWO four!one one")

	-- D (delete to end) and C (change to end)
	type_keys("02wD")
	eq(child.lua_get("val()"), ">one ")
	type_keys("Cdone<Esc>")
	eq(child.lua_get("val()"), ">onedone")

	-- Verify surrounding lines untouched
	type_keys("<Esc>")
	eq(child.lua_get("view.focused_input == nil"), true)
	eq(lines()[1], "header")
	eq(lines()[5], "footer")
end

T["vim"]["supports Visual mode selection with d, c, and Esc back to Normal without blurring"] = function()
	run([[
			val = m.signal("abcdef ghij")
			view:render(m.input({ value = val, width = 20, border = "rounded", auto_focus = true }))
		]])
	-- Visual select "bcd" and delete
	type_keys("<Esc>0lv2ld")
	eq(child.lua_get("val()"), "aef ghij")
	eq(child.lua_get("view.focused_input ~= nil"), true)

	-- Visual select "ghij" with viw and change with c
	type_keys("$viwcXYZ<Esc>")
	eq(child.lua_get("val()"), "aef XYZ")

	-- Entering Visual mode and pressing <Esc> returns to Normal, still focused!
	type_keys("v<Esc>")
	eq(child.fn.mode(), "n")
	eq(child.lua_get("view.focused_input ~= nil"), true)
end

T["vim"]["honors user-defined insert and normal keymaps natively"] = function()
	run([[
		vim.keymap.set("i", "jk", "<Esc>")
		vim.keymap.set("i", "<C-g>", "SNIP")
		vim.keymap.set("n", "H", "^")
		vim.keymap.set("n", "L", "$")
		val = m.signal("")
		view:render(m.input({ value = val, width = 25, auto_focus = true }))
	]])
	type_keys("hello <C-g>jkHxl")
	eq(child.fn.mode(), "n")
	eq(child.lua_get("val()"), "ello SNIP")
	type_keys("Lx")
	eq(child.lua_get("val()"), "ello SNI")
end

T["vim"]["protects surrounding view rows against dd, cc, S, J, o, O, and multiline paste"] = function()
	run([[
			val = m.signal("alpha")
			view:render(m.block({
				m.block("TOP"),
				m.input({ value = val, width = 12, border = "single", auto_focus = true }),
				m.block("BOTTOM"),
			}))
		]])
	-- cc / S clears only the input text
	type_keys("<Esc>ccbeta<Esc>")
	eq(child.lua_get("val()"), "beta")
	eq(child.lua_get("vim.api.nvim_buf_line_count(win.buf)"), 5)

	-- dd clears the input without deleting the row from the view
	type_keys("dd")
	eq(child.lua_get("val()"), "")
	eq(child.lua_get("vim.api.nvim_buf_line_count(win.buf)"), 5)

	-- Re-populate, then try J (join with bottom border) and o / O (open new line)
	type_keys("igamma<Esc>J")
	eq(child.lua_get("val()"), "gamma")
	eq(child.lua_get("vim.api.nvim_buf_line_count(win.buf)"), 5)

	type_keys("oO")
	eq(child.lua_get("vim.api.nvim_buf_line_count(win.buf)"), 5)
	eq(child.lua_get("view.focused_input ~= nil"), true)

	-- Multiline paste flattens onto single line without breaking borders
	run([[vim.fn.setreg("a", "one\ntwo\nthree", "c")]])
	type_keys("cc<C-r>a<Esc>")
	eq(child.lua_get("vim.api.nvim_buf_line_count(win.buf)"), 5)
	eq(child.lua_get("val()"), "one two three")

	type_keys("<Esc>")
	eq(lines(), {
		"TOP",
		"┌────────────┐",
		"│one two thre│",
		"└────────────┘",
		"BOTTOM",
	})
end

T["vim"]["restores neighboring rows after same-length buffer edits"] = function()
	run([[
		val = m.signal("alpha")
		view:render(m.block({
			m.input({ value = val, auto_focus = true }),
			m.block("below"),
		}))
	]])
	type_keys("<Esc>gUj")
	eq(child.lua_get("val()"), "ALPHA")
	eq(lines(), { "ALPHA", "below" })
	type_keys("<Esc>")
	eq(lines(), { "ALPHA", "below" })
end

T["vim"]["draws the empty Normal cursor inside the input and restores the native cursor on insert"] = function()
	with_screen(function(screen)
		run([[
			vim.o.guicursor = ""
			saved_cursor = vim.o.guicursor
			vim.api.nvim_set_hl(0, "MarkupInputCursor", { bg = "#123456" })
			val = m.signal("a")
			view:render(m.input({
				value = val, auto_focus = true, border = "single",
				padding_left = 2, width = 12, placeholder = "type here",
			}))
		]])

		type_keys("<Esc>x")
		screen:update(child)
		eq(child.lua_get("val()"), "")
		eq(screen:cell(2, 1).text, "│")
		eq(screen:cell(2, 4).text, "t")
		eq(screen:cell(2, 4).bg, "#123456")
		eq(child.lua_get("vim.o.guicursor:match(\"MarkupHiddenCursor$\")"), "MarkupHiddenCursor")

		type_keys("i")
		screen:update(child)
		eq(screen.cursor, { row = 2, col = 4 })
		eq(child.lua_get("vim.o.guicursor == saved_cursor"), true)
		type_keys("z")
		eq(child.lua_get("val()"), "z")

		type_keys("<Esc>dd<Esc>")
		eq(child.lua_get("view.focused_input == nil"), true)
		eq(child.lua_get("vim.o.guicursor == saved_cursor"), true)
	end)
end

-- =============================================================================
-- Unicode, Multibyte UTF-8, Wide Characters, and max_length
-- =============================================================================

T["unicode"] = new_set()

T["unicode"]["handles CJK, emoji, and combining marks across typing, deletion, and motions"] = function()
	run([[
			val = m.signal("")
			view:render(m.input({ value = val, width = 20, auto_focus = true }))
		]])
	type_keys("你好🎉")
	eq(child.lua_get("val()"), "你好🎉")
	type_keys("<Left>世界<Right><BS>")
	eq(child.lua_get("val()"), "你好世界")
	type_keys("<Esc>hx")
	eq(child.lua_get("val()"), "你好界")
end

T["unicode"]["enforces max_length by characters/graphemes rather than raw bytes"] = function()
	run([[
		val = m.signal("")
		view:render(m.input({ value = val, width = 20, max_length = 4, auto_focus = true }))
	]])
	-- 4 multibyte characters = 12 bytes, still allowed!
	type_keys("你好世界")
	eq(child.lua_get("val()"), "你好世界")
	-- 5th character rejected
	type_keys(" extra")
	eq(child.lua_get("val()"), "你好世界")
	-- Deleting one allows inserting one more (emoji)
	type_keys("<BS>🚀")
	eq(child.lua_get("val()"), "你好世🚀")
	-- Mid-string insertion at limit is rejected without chopping the end
	type_keys("<Left><Left>X")
	eq(child.lua_get("val()"), "你好世🚀")
end

T["unicode"]["allows gradual deletion after max_length decreases"] = function()
	run([[
		val, limit = m.signal("abcd"), m.signal(5)
		view:render(m.input({ value = val, max_length = limit, auto_focus = true }))
		limit(1)
		reactive.flush()
	]])
	type_keys("x")
	eq(child.lua_get("val()"), "abcd")
	type_keys("<BS>")
	eq(child.lua_get("val()"), "abc")
	type_keys("<BS><BS>")
	eq(child.lua_get("val()"), "a")
	type_keys("x")
	eq(child.lua_get("val()"), "a")
end

T["unicode"]["limits inserted graphemes without dropping existing text"] = function()
	run([[
		val = m.signal("abcd")
		view:render(m.input({ value = val, max_length = 5, auto_focus = true }))
		vim.fn.setreg("a", "XYZ")
	]])
	type_keys("<Home><Right><C-r>a")
	eq(child.lua_get("val()"), "aXbcd")
	eq(child.lua_get("vim.api.nvim_win_get_cursor(0)[2]"), 2)
end

T["unicode"]["keeps an entire flag within a one-grapheme limit"] = function()
	run([[
		val = m.signal("")
		view:render(m.input({ value = val, max_length = 1, auto_focus = true }))
		vim.fn.setreg("a", "🇺🇸x")
	]])
	type_keys("<C-r>a")
	eq(child.lua_get("val()"), "🇺🇸")
end

T["unicode"]["keeps combining labels intact and conceals characters wider than the viewport"] = function()
	with_screen(function(screen)
		run([[
			view:render(m.flex({
				m.inline("é"),
				m.input({ value = "a", width = 2, ref = function(h) handle = h end }),
			}))
			handle.focus({ insert = false, cursor = 0 })
		]])
		screen:update(child)
		eq(screen_lines(screen, 1)[1], "éa")

		run([[
			handle.blur()
			view:render(m.input({
				value = "a界", width = 1, border = "single",
				ref = function(h) handle = h end,
			}))
			handle.focus({ insert = false, cursor = 1 })
		]])
		screen:update(child)
		eq(screen_lines(screen, 3), { "┌─┐", "│ │", "└─┘" })
	end)
end

T["unicode"]["expands tabs the same way when painting and editing"] = function()
	with_screen(function(screen)
		run([[
			val = m.signal("a\tb")
			view:render(m.input({ value = val, width = 6, border = "single", ref = function(h) handle = h end }))
		]])
		eq(lines()[2], "│a    b│")
		run([[handle.focus({ insert = false, cursor = 1 }); reactive.flush()]])
		screen:update(child)
		eq(screen_lines(screen, 3)[2], "│a    b│")
		eq(child.lua_get("handle.value()"), "a    b")
	end)
end

T["unicode"]["scrolls wide CJK characters cleanly on Screen without splitting or shifting borders"] = function()
	run([[
			val = m.signal("")
			view:render(m.flex({
				align = "center",
				gap = 1,
				m.input({ value = val, width = 5, border = "rounded", auto_focus = true }),
				m.inline("END"),
			}))
		]])
	with_screen(function(screen)
		type_keys("你好世界")
		screen:update(child)
		local row = screen_lines(screen, 3)[2]
		-- Right border │ and sibling END must remain at exact column (1 + 5 + 1 + 1 = col 9)
		eq(row, "│世界 │ END")
		eq(vim.fn.strdisplaywidth(row), 11)

		-- Move to start in Normal mode: shows "你好 " (4 cells + 1 pad = 5 cells)
		type_keys("<Esc>0")
		screen:update(child)
		local row_start = screen_lines(screen, 3)[2]
		eq(row_start, "│你好 │ END")
		eq(vim.fn.strdisplaywidth(row_start), 11)
	end)
end

-- =============================================================================
-- Masking (Password Inputs)
-- =============================================================================

T["mask"] = new_set()

T["mask"]["keeps plaintext out of shared splits even with invalid custom masks"] = function()
	run([[
		other = vim.api.nvim_open_win(win.buf, false, { split = "right", win = win.win })
		mask = m.signal("\t")
		view:render(m.input({ value = "sample", mask = mask, width = 8, auto_focus = true }))
	]])
	eq(lines(), { "••••••" })
	eq(child.lua_get("vim.api.nvim_win_get_buf(other) == win.buf"), true)
	eq(child.lua_get("vim.api.nvim_get_current_buf() ~= win.buf"), true)
	run([[mask("界"); reactive.flush()]])
	eq(lines(), { "••••••" })
end

T["mask"]["masks display with default bullet and custom char while editing real underlying value"] = function()
	run([[
			secret = m.signal("pass")
			masked = m.signal(true)
			submitted = nil
			view:render(m.block({
				m.input({
					value = secret,
					mask = masked,
					width = 10,
					border = "rounded",
					auto_focus = true,
					on_submit = function(v) submitted = v end,
				}),
			}))
		]])
	with_screen(function(screen)
		screen:update(child)
		eq(screen_lines(screen, 3)[2], "│••••      │")

		type_keys("word<CR>")
		screen:update(child)
		eq(child.lua_get("secret()"), "password")
		eq(child.lua_get("submitted"), "password")
		eq(screen_lines(screen, 3)[2], "│••••••••  │")

		-- Vim ciw edits real underlying text while staying masked on screen
		type_keys("<Esc>ciwabc<Esc>")
		screen:update(child)
		eq(child.lua_get("secret()"), "abc")
		eq(screen_lines(screen, 3)[2], "│•••       │")

		-- Custom mask character
		run([[masked("*"); reactive.flush()]])
		screen:update(child)
		eq(screen_lines(screen, 3)[2], "│***       │")

		-- Unmask reactively while focused
		run([[masked(false); reactive.flush()]])
		screen:update(child)
		eq(screen_lines(screen, 3)[2], "│abc       │")

		-- Blur still shows masked when re-enabled
		run([[masked(true); reactive.flush()]])
		type_keys("<Esc>")
		screen:update(child)
		eq(lines()[2], "│•••       │")
	end)
end

-- =============================================================================
-- Disabled State
-- =============================================================================

T["disabled"] = new_set()

T["disabled"]["prevents focus when disabled and blurs cleanly if disabled reactively while focused"] = function()
	run([[
			is_off = m.signal(true)
			focuses, blurs = 0, 0
			view:render(m.input({
				width = 12,
				default_value = "locked",
				disabled = is_off,
				disabled_style = "DiagnosticError",
				auto_focus = true,
				ref = function(h) handle = h end,
				on_focus = function() focuses = focuses + 1 end,
				on_blur = function() blurs = blurs + 1 end,
			}))
		]])
	-- auto_focus and imperative focus ignored while disabled
	eq(child.lua_get("view.focused_input == nil"), true)
	run([[handle.focus(); view:press(); reactive.flush()]])
	eq(child.lua_get("view.focused_input == nil"), true)
	eq(child.lua_get("focuses"), 0)

	-- Enable, focus, type, then disable reactively while actively editing!
	run([[is_off(false); reactive.flush(); handle.focus(); reactive.flush()]])
	eq(child.lua_get("focuses"), 1)
	eq(child.fn.mode(), "i")
	type_keys("!")
	eq(child.lua_get("handle.value()"), "locked!")

	run([[is_off(true); reactive.flush()]])
	eq(child.lua_get("view.focused_input == nil"), true)
	eq(child.fn.mode(), "n")
	eq(child.lua_get("blurs"), 1)
	eq(lines(), { "locked!" })
end

-- =============================================================================
-- Horizontal Scrolling
-- =============================================================================

T["scroll"] = new_set()

T["scroll"]["pre-wrap wraps words inside a fixed content height while editing"] = function()
	with_screen(function(screen)
		run([[
			value, height = m.signal("one two three"), m.signal(2)
			view:render(m.block({
				m.input({
					value = value, white_space = "pre-wrap", width = 8, height = height,
					border = "single", ref = function(h) handle = h end,
					on_submit = function(text) submitted = text end,
				}),
				m.block("AFTER"),
			}))
		]])
		local initial = {
			"┌────────┐",
			"│one two │",
			"│three   │",
			"└────────┘",
			"AFTER",
		}
		eq(lines(), initial)
		run([[handle.focus(); reactive.flush()]])
		screen:update(child)
		eq(screen_lines(screen, 5), initial)

		type_keys("<CR>four")
		eq(child.lua_get("value()"), "one two three\nfour")
		screen:update(child)
		eq(
			vim.list_slice(screen_lines(screen, 5), 3),
			{ "│four    │", "└────────┘", "AFTER" }
		)
		type_keys("<Esc><CR>")
		eq(child.lua_get("submitted"), "one two three\nfour")

		run([[height(3); reactive.flush()]])
		screen:update(child)
		eq(screen_lines(screen, 6)[6], "AFTER")
		run([[handle.blur(); reactive.flush()]])
		eq(lines(), {
			"┌────────┐",
			"│one two │",
			"│three   │",
			"│four    │",
			"└────────┘",
			"AFTER",
		})
		eq(child.lua_get("#vim.api.nvim_list_wins()"), 1)
	end)
end

T["scroll"]["pre-wrap with auto height grows for value and placeholder lines"] = function()
	with_screen(function(screen)
		run([[
			value, next_value = m.signal(""), m.signal("")
			view:render(m.block({
				m.input({
					value = value, white_space = "pre-wrap", width = 7,
					placeholder = "one two three", auto_focus = true,
				}),
				m.input({ value = next_value, placeholder = "AFTER" }),
			}))
		]])
		screen:update(child)
		eq(screen_lines(screen, 3), { "one two", "three", "AFTER" })
		run([[value("a  b\nc\nd"); reactive.flush()]])
		screen:update(child)
		eq(screen_lines(screen, 4), { "a  b", "c", "d", "AFTER" })

		type_keys("<Tab>okay")
		eq(child.lua_get("next_value()"), "okay")
		eq(child.lua_get("#vim.api.nvim_list_wins()"), 1)
		type_keys("<S-Tab>!")
		eq(child.lua_get("value()"), "a  b\nc\nd!")
		eq(child.lua_get("#vim.api.nvim_list_wins()"), 2)
	end)
end

T["scroll"]["keeps every character visible as a wrapped field reaches its width"] = function()
	with_screen(function(screen)
		run([[
			value = m.signal("1234567")
			view:render(m.block({
				m.flex({
					align = "center",
					m.input({
						auto_focus = true, value = value, white_space = "pre-wrap",
						width = 8, border = "single",
					}),
					m.loader({ name = "dots" }),
				}),
				m.block("AFTER"),
			}))
		]])

		local function rows(expected)
			screen:update(child)
			for row, line in ipairs(expected) do
				eq(screen:line(row):sub(1, #line), line)
			end
		end
		screen:update(child)
		eq(screen.cursor, { row = 2, col = 9 })
		child.type_keys("8")
		rows({
			"┌────────┐",
			"│12345678│",
			"│        │",
			"└────────┘",
			"AFTER",
		})
		eq(screen.cursor, { row = 3, col = 2 })
		child.type_keys("a")
		rows({
			"┌────────┐",
			"│12345678│",
			"│a       │",
			"└────────┘",
			"AFTER",
		})
		eq(screen.cursor, { row = 3, col = 3 })
		child.type_keys("b")
		rows({
			"┌────────┐",
			"│12345678│",
			"│ab      │",
			"└────────┘",
			"AFTER",
		})
		eq(screen.cursor, { row = 3, col = 4 })
		eq(child.lua_get("value()"), "12345678ab")
		child.type_keys("<BS><BS>")
		screen:update(child)
		eq(screen.cursor, { row = 3, col = 2 })
		eq(child.lua_get("value()"), "12345678")
	end)
end

T["scroll"]["focuses a clicked wrapped row and cleans up when the view changes"] = function()
	run([[
		value = m.signal("one two three\nlast")
		view:render(m.input({
			value = value, white_space = "pre-wrap", width = 8, height = 4,
			border = "single", ref = function(h) handle = h end,
		}))
		view:click({ line = 3, wincol = 4 })
		reactive.flush()
	]])
	type_keys("X")
	eq(child.lua_get("value()"), "one two thXree\nlast")
	run([[view:render(m.block("replacement"))]])
	eq(lines(), { "replacement" })
	eq(child.lua_get("#vim.api.nvim_list_wins()"), 1)
end

T["scroll"]["places the editor at the visible column in a horizontally scrolled view"] = function()
	run([[
		vim.wo.wrap = false
		view:render(m.input({
			value = "example", position = "absolute", left = 8, top = 0,
			white_space = "pre-wrap", width = 12, ref = function(h) handle = h end,
		}))
		vim.api.nvim_win_set_cursor(win.win, { 1, 12 })
		vim.fn.winrestview({ leftcol = 4 })
		handle.focus({ insert = false })
	]])
	eq(child.lua_get("vim.api.nvim_win_get_config(view.focused_input.edit_win).col"), 4)
end

T["scroll"]["keeps the window fixed while editing a value wider than the whole window"] = function()
	run([[
		vim.wo.wrap = false
		vim.keymap.set("i", "<F6>", "!", { buffer = win.buf })
		val = m.signal("")
		focuses, blurs = 0, 0
		view:render(m.block({
			m.block("HEADER"),
			m.flex({
				align = "center", gap = 1,
				m.inline("Search:"),
				m.input({
					value = val, width = 8, border = "single", auto_focus = true,
					on_focus = function() focuses = focuses + 1 end,
					on_blur = function() blurs = blurs + 1 end,
				}),
				m.inline("RESULTS"),
			}),
			m.block("FOOTER"),
		}))
	]])
	with_screen(function(screen)
		type_keys("<F6>")
		eq(child.lua_get("val()"), "!")
		type_keys("<BS>")
		local value = "abcdefgh" .. ("f"):rep(240) .. "0123456789"
		type_keys(value)
		screen:update(child)
		eq(child.lua_get("val()"), value)
		eq(screen_lines(screen, 5), {
			"HEADER",
			"        ┌────────┐",
			"Search: │3456789 │ RESULTS",
			"        └────────┘",
			"FOOTER",
		})
		eq(screen.cursor, { row = 3, col = 17 })
		eq(child.lua_get("{focuses, blurs}"), { 1, 0 })

		type_keys("<Esc>v2h")
		screen:update(child)
		eq(child.fn.mode(), "v")
		eq(screen_lines(screen, 5)[3], "Search: │23456789│ RESULTS")
		eq(screen_lines(screen, 5)[5], "FOOTER")

		type_keys("<Esc>0")
		screen:update(child)
		eq(screen_lines(screen, 5)[3], "Search: │abcdefgh│ RESULTS")
		type_keys("i<F6>")
		eq(child.lua_get("val()"), "!" .. value)
		type_keys("<Esc>")
		type_keys("<Esc>")
		eq(child.lua_get("vim.wo.wrap"), false)
		eq(child.lua_get("{focuses, blurs, #vim.api.nvim_list_wins()}"), { 1, 1, 1 })
	end)
end

T["scroll"]["scrolls smoothly past width and back without ever shifting right border or sibling"] = function()
	run([[
			val = m.signal("")
			view:render(m.flex({
				align = "center",
				gap = 1,
				m.input({ value = val, width = 6, border = "rounded", auto_focus = true }),
				m.inline("RIGHT"),
			}))
		]])
	with_screen(function(screen)
		type_keys("abcdefghij")
		screen:update(child)
		-- Width 6, Insert mode at end reserves 1 cell: shows "fghij " (5 + 1)
		eq(screen_lines(screen, 3)[2], "│fghij │ RIGHT")

		-- Normal mode at end shows all 6 cells "efghij"
		type_keys("<Esc>")
		screen:update(child)
		eq(screen_lines(screen, 3)[2], "│efghij│ RIGHT")

		-- Jump to start: shows "abcdef"
		type_keys("0")
		screen:update(child)
		eq(screen_lines(screen, 3)[2], "│abcdef│ RIGHT")

		-- Delete back to 3 chars: unscrolls completely
		type_keys("A<BS><BS><BS><BS><BS><BS><BS>")
		screen:update(child)
		eq(child.lua_get("val()"), "abc")
		eq(screen_lines(screen, 3)[2], "│abc   │ RIGHT")
	end)
end

-- =============================================================================
-- Focus Lifecycle, Mouse Clicks, Multiple Inputs, Callbacks, Controlled Mode
-- =============================================================================

T["focus"] = new_set()

T["focus"]["supports press-to-focus, multiple inputs, Tab/S-Tab cycling, and side-by-side inputs"] = function()
	run([[
			events = {}
			a, b, c = m.signal("aaa"), m.signal("bbb"), m.signal("ccc")
			view:render(m.block({
				m.flex({
					gap = 2,
					m.input({
						width = 8,
						value = a,
						on_focus = function() events[#events + 1] = "focus:a" end,
						on_blur = function() events[#events + 1] = "blur:a" end,
					}),
					m.input({
						width = 8,
						value = b,
						disabled = true,
						on_focus = function() events[#events + 1] = "focus:b" end,
					}),
					m.input({
						width = 8,
						value = c,
						on_focus = function() events[#events + 1] = "focus:c" end,
						on_blur = function() events[#events + 1] = "blur:c" end,
					}),
				}),
			}))
		]])
	-- Press <CR> on first input to focus it
	run([[vim.api.nvim_win_set_cursor(win.win, { 1, 0 })]])
	type_keys("<CR>1")
	eq(child.lua_get("a()"), "aaa1")
	eq(child.lua_get("events"), { "focus:a" })

	-- <Tab> skips disabled input B and moves to C on the SAME row!
	type_keys("<Tab>2")
	eq(child.lua_get("c()"), "ccc2")
	eq(child.lua_get("events"), { "focus:a", "blur:a", "focus:c" })

	-- <S-Tab> cycles back to A
	type_keys("<S-Tab>3")
	eq(child.lua_get("a()"), "aaa13")
	eq(child.lua_get("events"), { "focus:a", "blur:a", "focus:c", "blur:c", "focus:a" })

	-- Blur restores full row with all three inputs intact
	type_keys("<Esc><Esc>")
	eq(lines(), { "aaa13     bbb       ccc2" })
end

T["focus"]["click focuses, positions caret accurately, switches inputs, and clicks outside blur"] = function()
	run([[
			a, b = m.signal("abcdef"), m.signal("xyz")
			clicked_btn = nil
			view:render(m.block({
				m.input({ width = 10, border = "rounded", value = a }),
				m.input({ width = 10, border = "rounded", value = b }),
				m.button({ "Submit", on_press = function() clicked_btn = a() .. ":" .. b() end }),
			}))
		]])
	with_screen(function(screen)
		screen:update(child)
		-- Input A content is on screen row 2 (0-idx 1), col 2..11 (0-idx 1..10):
		-- 'a'=1, 'b'=2, 'c'=3, 'd'=4
		child.api.nvim_input_mouse("left", "press", "", 0, 1, 3)
		child.api.nvim_input_mouse("left", "release", "", 0, 1, 3)
		run([[vim.wait(40, function() return false end, 5); reactive.flush()]])
		eq(child.fn.mode(), "i")
		type_keys("X")
		eq(child.lua_get("a()"), "abXcdef")

		-- Click on Input B (row 5 -> 0-idx 4, col 2 -> 0-idx 1 = 'x')
		child.api.nvim_input_mouse("left", "press", "", 0, 4, 1)
		child.api.nvim_input_mouse("left", "release", "", 0, 4, 1)
		run([[vim.wait(40, function() return false end, 5); reactive.flush()]])
		eq(child.fn.mode(), "i")
		type_keys("Y")
		eq(child.lua_get("b()"), "Yxyz")

		-- Click Submit button (row 7 -> 0-idx 6, col 1 -> 0-idx 0): blurs B and submits!
		child.api.nvim_input_mouse("left", "press", "", 0, 6, 0)
		child.api.nvim_input_mouse("left", "release", "", 0, 6, 0)
		run([[vim.wait(40, function() return false end, 5); reactive.flush()]])
		eq(child.lua_get("view.focused_input == nil"), true)
		eq(child.lua_get("clicked_btn"), "abXcdef:Yxyz")
	end)
end

T["focus"]["preserves zero-argument press callbacks for other elements"] = function()
	run([[view:render(m.block({ "click", on_press = vim.cmd.nohlsearch }))]])
	eq(child.lua_get("view:press()"), true)
	eq(child.lua_get("view:click({ line = 1, wincol = 1 })"), true)
end

T["focus"]["keeps Escape mapped when a component unmounts during focus"] = function()
	run([[
		visible = m.signal(true)
		local Comp = m.component(function()
			m.use_key("<Esc>", function() error("unmounted binding") end)
			return m.block("conditional")
		end)
		view:render(m.block({
			m.input({ auto_focus = true }),
			m.show(visible, function() return Comp() end),
		}))
		visible(false)
		reactive.flush()
	]])
	type_keys("<Esc><Esc>")
	eq(child.lua_get("view.focused_input == nil"), true)
	eq(child.lua_get("vim.fn.maparg('<Esc>', 'n')"), "")
end

T["focus"]["waits for a hidden view and cleans up after a throwing ref"] = function()
	run([[
		hidden = Markup.window({ position = "float", show = false, width = 30, height = 5, enter = false })
		later = Markup.view(hidden)
		rendered = pcall(later.render, later, m.input({ ref = function() error("ref failed") end }))
		remaining = #later.inputs + #later.commit_listeners + vim.tbl_count(later.handlers)
		later:render(m.input({ auto_focus = true }))
		before_show = later.focused_input ~= nil
		hidden:show()
		reactive.flush()
	]])
	eq(
		child.lua_get("{ rendered, remaining, before_show, later.focused_input ~= nil }"),
		{ false, 0, false, true }
	)
end

T["focus"]["j and k leave a wrapped input only after its first or last display row"] = function()
	run([[
		view:render(m.block({
			m.block("above"),
			m.input({
				value = "one two\nend", white_space = "pre-wrap", width = 4,
				ref = function(h) handle = h end,
			}),
			m.block("below"),
			m.block("next"),
		}))
		handle.focus({ insert = false, cursor = 0 })
	]])
	type_keys("j")
	eq(child.lua_get("handle.is_focused()"), true)
	eq(child.lua_get("handle.cursor()"), 4)
	type_keys("j")
	eq(child.lua_get("handle.is_focused()"), true)
	eq(child.lua_get("handle.cursor()"), 8)
	type_keys("j")
	eq(child.lua_get("handle.is_focused()"), false)
	eq(child.lua_get("vim.api.nvim_get_current_line()"), "below")

	run([[handle.focus({ insert = false, cursor = 8 })]])
	type_keys("k")
	eq(child.lua_get("handle.is_focused()"), true)
	eq(child.lua_get("handle.cursor()"), 4)
	type_keys("2k")
	eq(child.lua_get("handle.is_focused()"), false)
	eq(child.lua_get("vim.api.nvim_get_current_line()"), "above")

	run([[handle.focus({ insert = false, cursor = 0 })]])
	type_keys("4j")
	eq(child.lua_get("handle.is_focused()"), false)
	eq(child.lua_get("vim.api.nvim_get_current_line()"), "next")
end

T["focus"]["supports esc = 'blur', C-c cancel, Normal j/k blur, and rapid type_keys submit"] = function()
	run([[
			submitted, cancelled, blurred = nil, nil, 0
			view:render(m.block({
				m.input({
					width = 15,
					esc = "blur",
					auto_focus = true,
					ref = function(h) handle = h end,
					on_submit = function(v) submitted = v end,
					on_cancel = function(v) cancelled = v end,
					on_blur = function() blurred = blurred + 1 end,
				}),
				m.block("next line"),
			}))
		]])
	-- Rapid burst typing followed immediately by <CR> flushes latest text before on_submit
	type_keys("rapid<CR>")
	eq(child.lua_get("submitted"), "rapid")
	eq(child.lua_get("view.focused_input ~= nil"), true)

	-- With esc = "blur", single <Esc> blurs immediately and fires on_cancel
	type_keys("<Esc>")
	eq(child.lua_get("view.focused_input == nil"), true)
	eq(child.lua_get("cancelled"), "rapid")
	eq(child.lua_get("blurred"), 1)

	-- Refocus in Normal mode and move down with j to blur cleanly
	run([[handle.focus({ insert = false }); reactive.flush()]])
	eq(child.lua_get("view.focused_input ~= nil"), true)
	type_keys("j")
	eq(child.lua_get("view.focused_input == nil"), true)
	eq(child.lua_get("blurred"), 2)
	eq(child.api.nvim_win_get_cursor(0)[1], 2)
end

T["focus"]["supports strict controlled getter transforming or rejecting edits"] = function()
	run([[
		raw = m.signal("")
		view:render(m.input({
			width = 15,
			value = function() return raw() end,
			on_change = function(v)
				-- Uppercase letters only; reject digits!
				if not v:find("%d") then
					raw(v:upper())
				end
			end,
			auto_focus = true,
		}))
	]])
	type_keys("ab")
	eq(child.lua_get("raw()"), "AB")
	type_keys("5")
	eq(child.lua_get("raw()"), "AB")
	type_keys("c")
	eq(child.lua_get("raw()"), "ABC")
end

T["focus"]["restores modifiable = false, preserves m.use_key, and works with snap + hide_cursor"] = function()
	run([[
			vim.bo[win.buf].modifiable = false
			view:destroy()
			view = Markup.view(win, { snap = true, hide_cursor = true })
			user_esc_fired = 0
			local App = m.component(function()
				m.use_key("<Esc>", function() user_esc_fired = user_esc_fired + 1 end)
				return m.block({
					m.input({
						width = 12,
						default_value = "abc",
						auto_focus = true,
						ref = function(h) handle = h end,
					}),
				})
			end)
			view:render(App())
			reactive.flush()
		]])
	-- While focused: modifiable is true and Normal motions inside input are not snapped back
	eq(child.lua_get("vim.bo[win.buf].modifiable"), true)
	type_keys("<Esc>0ll")
	eq(child.lua_get("handle.cursor()"), 2)

	-- Blur restores modifiable = false and restores m.use_key("<Esc>")
	type_keys("<Esc>")
	eq(child.lua_get("vim.bo[win.buf].modifiable"), false)
	type_keys("<Esc>")
	eq(child.lua_get("user_esc_fired"), 1)
end

T["focus"]["click positions caret accurately on scrolled text and wide CJK characters"] = function()
	run([[
		ascii = m.signal("abcdefghij")
		cjk = m.signal("你好世界")
		view:render(m.block({
			m.input({ width = 5, border = "rounded", value = ascii, ref = function(h) h_ascii = h end }),
			m.input({ width = 10, border = "rounded", value = cjk, ref = function(h) h_cjk = h end }),
		}))
	]])
	with_screen(function(screen)
		-- Focus ASCII input at end -> scrolled so Normal mode shows "fghij" (scroll_idx = 5)
		run([[h_ascii.focus({ insert = false }); reactive.flush()]])
		screen:update(child)
		eq(screen_lines(screen, 6)[2], "│fghij│")
		-- Click on 'h' (screen row 2 -> 0-idx 1, col 4 -> 0-idx 3: │=0, f=1, g=2, h=3)
		child.api.nvim_input_mouse("left", "press", "", 0, 1, 3)
		child.api.nvim_input_mouse("left", "release", "", 0, 1, 3)
		run([[vim.wait(40, function() return false end, 5); reactive.flush()]])
		type_keys("!")
		eq(child.lua_get("ascii()"), "abcdefg!hij")

		-- Click on '世' in CJK input (row 5 -> 0-idx 4, col 6 -> 0-idx 5: │=0, 你=1..2, 好=3..4, 世=5..6)
		child.api.nvim_input_mouse("left", "press", "", 0, 4, 5)
		child.api.nvim_input_mouse("left", "release", "", 0, 4, 5)
		run([[vim.wait(40, function() return false end, 5); reactive.flush()]])
		type_keys("★")
		eq(child.lua_get("cjk()"), "你好★世界")
	end)
end

T["focus"]["supports imperative ref handle, uncontrolled callbacks, C-c cancel, and cursor_style"] = function()
	run([[
			changes, submitted, cancelled = {}, nil, nil
			cur_hl = m.signal("Search")
			view:render(m.input({
				width = 12,
				default_value = "hello",
				cursor_style = cur_hl,
				ref = function(h) handle = h end,
				on_change = function(v) changes[#changes + 1] = v end,
				on_submit = function(v) submitted = v end,
				on_cancel = function(v) cancelled = v end,
			}))
		]])
	eq(child.lua_get("handle.is_focused()"), false)
	eq(child.lua_get("handle.value()"), "hello")

	-- Focus in Normal mode at cluster 2 ('l')
	run([[handle.focus({ insert = false, cursor = 2 }); reactive.flush()]])
	eq(child.lua_get("handle.is_focused()"), true)
	eq(child.lua_get("handle.cursor()"), 2)

	-- Verify cursor_style extmark exists on row 0
	eq(
		child.lua_get(
			[[#vim.tbl_filter(function(m)
				return m[4].hl_group == "Search"
			end, vim.api.nvim_buf_get_extmarks(win.buf, view.input_ns, 0, -1, { details = true })) > 0]]
		),
		true
	)

	-- Reactive cursor_style updates live while focused
	run([[cur_hl("IncSearch"); reactive.flush()]])
	eq(
		child.lua_get(
			[[#vim.tbl_filter(function(m)
				return m[4].hl_group == "IncSearch"
			end, vim.api.nvim_buf_get_extmarks(win.buf, view.input_ns, 0, -1, { details = true })) > 0]]
		),
		true
	)

	-- Move cursor imperatively and edit
	run([[handle.set_cursor(0)]])
	eq(child.lua_get("handle.cursor()"), 0)
	type_keys("iX<CR>")
	eq(child.lua_get("handle.value()"), "Xhello")
	eq(child.lua_get("submitted"), "Xhello")
	eq(child.lua_get("changes[#changes]"), "Xhello")

	-- Programmatic handle.value(...) update while focused
	run([[handle.value("reset"); reactive.flush()]])
	eq(child.lua_get("handle.value()"), "reset")

	-- <C-c> cancels from Insert mode directly
	type_keys("<C-c>")
	eq(child.lua_get("handle.is_focused()"), false)
	eq(child.fn.mode(), "n")
	eq(child.lua_get("cancelled"), "reset")

	-- Handle calls after unmount are safe no-ops
	run([[view:unmount(); reactive.flush(); handle.focus(); handle.blur(); handle.set_cursor(0)]])
	eq(child.lua_get("view.focused_input == nil"), true)
end

-- =============================================================================
-- Concurrent Live Rendering Stress Tests
-- =============================================================================

T["concurrent"] = new_set()

T["concurrent"]["filters a reactive m.each list live on every keystroke and Vim edit"] = function()
	run([[
		query = m.signal("")
		items = { "apple", "apricot", "banana", "blueberry", "cherry" }
		filtered = m.memo(function()
			local q = query():lower()
			local out = {}
			for _, item in ipairs(items) do
				if q == "" or item:find(q, 1, true) then
					out[#out + 1] = item
				end
			end
			return out
		end)
		view:render(m.block({
			m.input({ value = query, width = 16, border = "rounded", auto_focus = true }),
			m.each(filtered, function(item)
				return m.block(function() return "- " .. item() end)
			end),
		}))
	]])
	type_keys("ap")
	eq(lines()[4], "- apple")
	eq(lines()[5], "- apricot")
	eq(#lines(), 5)

	-- Edit with real Vim ciw while m.each updates below
	type_keys("<Esc>ciwber<Esc>")
	eq(child.lua_get("query()"), "ber")
	eq(lines()[4], "- blueberry")
	eq(#lines(), 4)

	-- Clear with dd: all 5 items return
	type_keys("dd")
	eq(child.lua_get("query()"), "")
	eq(#lines(), 8)
end

T["concurrent"]["survives live timers and loaders on the SAME row and OTHER rows without shifting borders or E565"] = function()
	run([[
			errors = {}
			vim.notify = function(msg) errors[#errors + 1] = msg end
			val = m.signal("")
			ticks = m.signal(0)
			frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴" }
			view:render(m.block({
				m.flex({
					align = "center",
					gap = 1,
					m.input({ value = val, width = 10, border = "rounded", auto_focus = true }),
					m.inline(function()
						return frames[(ticks() % #frames) + 1] .. " #" .. ticks()
					end, "Special"),
				}),
				m.block(function() return "count=" .. ticks() .. " len=" .. #val() end),
			}))

			timer = assert(vim.uv.new_timer())
			timer:start(5, 5, vim.schedule_wrap(function()
				if not view.destroyed then
					ticks(ticks() + 1)
				end
			end))
		]])
	with_screen(function(screen)
		-- Type and perform Vim modal edits while background timer continuously re-renders!
		type_keys("hello world")
		run([[vim.wait(40, function() return ticks() >= 3 end, 5); reactive.flush()]])
		type_keys("<Esc>ciwmarkup<Esc>")
		run([[vim.wait(40, function() return ticks() >= 6 end, 5); reactive.flush()]])
		screen:update(child)

		local row2 = screen_lines(screen, 4)[2]
		local t = assert(tonumber(row2:match("#(%d+)$")))
		local expected_frame = ({ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴" })[(t % 6) + 1]
		-- Input is width 10, "hello markup" (12 chars) in Normal mode at end shows "llo markup"
		eq(row2, ("│llo markup│ %s #%d"):format(expected_frame, t))
		eq(child.lua_get("val()"), "hello markup")
		eq(child.lua_get("errors"), {})
	end)
	run([[timer:stop(); timer:close()]])
end

T["concurrent"]["preserves live input text, cursor, and Visual mode when rows appear/disappear ABOVE it"] = function()
	run([[
			show_banner = m.signal(false)
			val = m.signal("hello world")
			view:render(m.block({
				m.show(show_banner, function()
					return m.block({ m.block("Banner 1"), m.block("Banner 2") })
				end),
				m.input({ value = val, width = 15, border = "rounded", auto_focus = true }),
				m.block("footer"),
			}))
		]])
	-- Enter Visual mode selecting "hello"
	type_keys("<Esc>0v4l")
	eq(child.fn.mode(), "v")

	-- Insert 2 rows ABOVE the focused input while in Visual mode!
	run([[show_banner(true); reactive.flush()]])
	eq(child.fn.mode(), "v")
	eq(child.lua_get("view.focused_input.row"), 3)
	eq(child.lua_get("vim.fn.getpos('v')[2]"), 4)
	eq(child.lua_get("vim.fn.getpos('.')[2]"), 4)

	-- Complete Visual delete: must delete "hello" on the shifted row!
	type_keys("d")
	eq(child.lua_get("val()"), " world")

	-- Remove banner above while typing in Insert mode (0i inserts before leading space)
	type_keys("0ihi")
	run([[show_banner(false); reactive.flush()]])
	eq(child.fn.mode(), "i")
	eq(child.lua_get("view.focused_input.row"), 1)
	type_keys("!")
	eq(child.lua_get("val()"), "hi! world")

	-- Also verify backward Visual selection survives rows disappearing ABOVE!
	run([[show_banner(true); reactive.flush()]])
	type_keys("<Esc>$v4h")
	eq(child.fn.mode(), "v")
	run([[show_banner(false); reactive.flush()]])
	eq(child.fn.mode(), "v")
	eq(child.lua_get("vim.fn.getpos('v')[2]"), 2)
	eq(child.lua_get("vim.fn.getpos('.')[2]"), 2)
	type_keys("d")
	eq(child.lua_get("val()"), "hi! ")
end

T["concurrent"]["syncs external controlled value updates while blurred and while focused"] = function()
	run([[
			val = m.signal("one")
			view:render(m.input({ value = val, width = 15, ref = function(h) handle = h end }))
		]])
	-- While blurred
	run([[val("two"); reactive.flush()]])
	eq(lines(), { "two" })

	-- While focused in Insert mode
	run([[handle.focus(); reactive.flush()]])
	type_keys("!")
	eq(child.lua_get("val()"), "two!")
	run([[val("extern"); reactive.flush()]])
	eq(child.fn.mode(), "i")
	type_keys("X")
	eq(child.lua_get("val()"), "externX")
end

T["concurrent"]["flattens multiline values before focus and external live updates"] = function()
	run([[
		val = m.signal("abc\ndef")
		view:render(m.input({ value = val, auto_focus = true }))
	]])
	eq(lines(), { "abc def" })
	run([[val("ghi\r\njkl"); reactive.flush()]])
	eq(lines(), { "ghi jkl" })
	type_keys("!")
	eq(child.lua_get("val()"), "ghi jkl!")
end

T["concurrent"]["flattens multiline values returned by controlled getters after edits"] = function()
	run([[
		val = m.signal("abc")
		view:render(m.input({
			value = function() return val() end,
			on_change = function(text) val((text:gsub(" ", "\n"))) end,
			auto_focus = true,
		}))
	]])
	type_keys(" def")
	eq(lines(), { "abc def" })
	type_keys("!")
	eq(child.lua_get("val()"), "abc\ndef!")
end

T["concurrent"]["keeps editing state intact across window resize while focused"] = function()
	run([[
		-- Open a side split first so resizing win.win later does not trigger WinLeave.
		vim.cmd("vsplit")
		vim.api.nvim_set_current_win(win.win)
		vim.api.nvim_win_set_width(win.win, 40)
		val = m.signal("abcdefghijklmnop")
		view:render(m.flex({
			m.input({ value = val, grow = 1, border = "rounded", auto_focus = true }),
		}))
	]])
	with_screen(function(screen)
		screen:update(child)
		local before_w = child.lua_get("view.focused_input.content_width")
		eq(before_w, 38)

		-- Shrink window width while actively focused in Insert mode
		run([[
			vim.api.nvim_win_set_width(win.win, 14)
			view:sync_width(true)
			view:commit()
		]])
		screen:update(child)
		eq(child.fn.mode(), "i")
		eq(child.lua_get("view.focused_input.content_width"), 12)
		type_keys("Z")
		eq(child.lua_get("val()"), "abcdefghijklmnopZ")
	end)
end

T["concurrent"]["cleanly exits edit mode with zero leaks on m.show hide, unmount, and view:destroy"] = function()
	-- 1. Hide via m.show while focused
	run([[
			vim.bo[win.buf].modifiable = false
			visible = m.signal(true)
			blurs = 0
			view:render(m.block({
				m.show(visible, function()
					return m.input({
						width = 12,
						auto_focus = true,
						on_blur = function() blurs = blurs + 1 end,
					})
				end),
				m.block("after"),
			}))
		]])
	eq(child.fn.mode(), "i")
	eq(child.lua_get("vim.bo[win.buf].modifiable"), true)
	run([[visible(false); reactive.flush()]])
	eq(child.fn.mode(), "n")
	eq(child.lua_get("view.focused_input == nil"), true)
	eq(child.lua_get("#view.inputs"), 0)
	eq(child.lua_get("vim.bo[win.buf].modifiable"), false)
	eq(child.lua_get("blurs"), 1)
	eq(lines(), { "after" })

	-- 2. view:destroy() while focused leaves 0 views, Normal mode, and restored options
	run([[
			visible(true)
			reactive.flush()
		]])
	eq(child.fn.mode(), "i")
	eq(child.lua_get("view.focused_input ~= nil"), true)
	run([[view:destroy(); reactive.flush()]])
	eq(child.fn.mode(), "n")
	eq(child.lua_get("view.focused_input == nil"), true)
	eq(child.lua_get("vim.bo[win.buf].modifiable"), true)
	eq(child.lua_get("vim.fn.maparg('<CR>', 'n', false, true)"), vim.empty_dict())
	eq(child.lua_get("vim.tbl_count(Markup.views)"), 0)
	-- Verify no lingering markup_input augroup (nvim_get_autocmds errors when deleted)
	eq(
		child.lua_get(
			"pcall(vim.api.nvim_get_autocmds, { group = 'markup_input_' .. win.id .. '_3' })"
		),
		false
	)
end

T["concurrent"]["restores masked text when replacement paints the same row"] = function()
	run([[
		visible = m.signal(true)
		view:render(m.show(visible, function()
			return m.input({ value = "alpha", width = 5, mask = "*", auto_focus = true })
		end, function()
			return m.block("*****", { width = 5 })
		end))
	]])
	eq(lines(), { "*****" })
	run([[visible(false); reactive.flush()]])
	eq(child.lua_get("view.focused_input == nil"), true)
	eq(lines(), { "*****" })
end

T["concurrent"]["moves live text when keyed inputs trade identical rendered rows"] = function()
	run([[
		ids, handles = m.signal({ "one", "two" }), {}
		view:render(m.each(ids, function(item)
			local name = item()
			return m.input({ width = 4, value = "same-" .. name, ref = function(h) handles[name] = h end })
		end))
		handles.one.focus({ insert = false, cursor = 1 })
		ids({ "two", "one" })
		reactive.flush()
	]])
	eq(lines(), { "same", "same-one" })
	eq(child.api.nvim_win_get_cursor(0), { 2, 1 })
end

T["concurrent"]["refreshes inline framing when identical inputs swap horizontally on the same row"] = function()
	with_screen(function(screen)
		run([[
			ids, handles = m.signal({ "one", "two" }), {}
			view:render(m.flex({
				gap = 1,
				m.each(ids, function(item)
					local name = item()
					return m.input({
						width = 4,
						value = "same-" .. name,
						ref = function(h) handles[name] = h end,
					})
				end),
			}))
			handles.one.focus({ insert = false, cursor = 7 })
		]])
		screen:update(child)
		eq(screen_lines(screen, 1)[1], "-one same")

		run([[ids({ "two", "one" }); reactive.flush()]])
		screen:update(child)
		eq(screen_lines(screen, 1)[1], "same -one")
	end)
end

T["concurrent"]["keeps queued keys pending while a moving Visual selection is repaired"] = function()
	run([[
		banner, val = m.signal(false), m.signal("abcd")
		view:render(m.block({
			m.show(banner, function() return m.block("above") end),
			m.input({ value = val, auto_focus = true }),
			m.block("below"),
		}))
	]])
	type_keys("<Esc>0vl")
	run([[
		vim.api.nvim_feedkeys("d", "n", false)
		banner(true)
		reactive.flush()
		pending = vim.fn.getchar(0)
	]])
	eq(child.lua_get("pending"), string.byte("d"))
	type_keys("d")
	eq(child.lua_get("val()"), "cd")
	eq(lines(), { "above", "cd", "below" })
end

T["vim"]["preserves the caret and suffix after a multiline paste"] = function()
	run([[
		val = m.signal("abcd")
		view:render(m.input({ value = val, auto_focus = true }))
		vim.fn.setreg("a", "X\nY", "c")
	]])
	type_keys("<Home><Right><Right><C-r>a")
	eq(child.lua_get("val()"), "abX Ycd")
	type_keys("!")
	eq(child.lua_get("val()"), "abX Y!cd")
end

T["concurrent"]["works alongside a real m.loader spinning on the same row and view:render replacement"] = function()
	run([[
			errors = {}
			vim.notify = function(msg) errors[#errors + 1] = msg end
			Markup.animate.enabled = true
			val = m.signal("")
			view:render(m.flex({
				align = "center",
				gap = 1,
				m.input({ value = val, width = 8, border = "rounded", auto_focus = true }),
				m.loader({ name = "dots", interval = 15, style = "Special" }),
			}))
		]])
	with_screen(function(screen)
		type_keys("testing")
		run([[vim.wait(60, function() return false end, 10); reactive.flush()]])
		type_keys("<Esc>ciwdone<Esc>")
		run([[vim.wait(40, function() return false end, 10); reactive.flush()]])
		screen:update(child)
		local row = screen_lines(screen, 3)[2]
		eq(row:match("^│done    │ ") ~= nil, true)
		eq(child.lua_get("val()"), "done")
		eq(child.lua_get("errors"), {})
	end)

	-- Replacing the view with view:render() while focused cleanly exits editing
	run([[
			view:render(m.block("replaced"))
			reactive.flush()
		]])
	eq(child.fn.mode(), "n")
	eq(child.lua_get("view.focused_input == nil"), true)
	eq(lines(), { "replaced" })
end

return T
