---@module 'mini.test'

-- The tools the design guide gives agents: a palette and groups mixed from the
-- colorscheme, and a screenshot of a UI as Neovim draws it.

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality
local child = MiniTest.new_child_neovim()

local T = new_set({
	hooks = {
		pre_case = function()
			child.restart({ "-u", "scripts/minimal_init.lua" })
			child.lua([[
				require("mochi")
				vim.cmd("hi clear")
				vim.api.nvim_set_hl(0, "Normal", { fg = "#ffffff", bg = "#000000" })
				vim.api.nvim_set_hl(0, "NormalFloat", { link = "Normal" })
				vim.api.nvim_set_hl(0, "Function", { fg = "#123456" })
				vim.api.nvim_set_hl(0, "DiagnosticOk", { fg = "#00ff00" })
			]])
		end,
		post_once = function()
			child.stop()
		end,
	},
})

T["palette"] = new_set()

T["palette"]["mixes shades between the background and the text"] = function()
	local p = child.lua_get("Mochi.util.palette()")
	eq(p.base, "#000000")
	eq(p.text, "#ffffff")
	eq(p.surface, "#0f0f0f")
	eq(p.raised, "#1f1f1f")
	eq(p.border, "#383838")
	eq(p.faint, "#595959")
	eq(p.muted, "#999999")
	eq(p.accent, "#123456")
	eq(p.ok, "#00ff00")
end

T["palette"]["takes the accent from another group"] = function()
	child.lua([[vim.api.nvim_set_hl(0, "Special", { fg = "#abcdef" })]])
	eq(child.lua_get([[Mochi.util.palette({ accent = "Special" }).accent]]), "#abcdef")
end

T["palette"]["a colorscheme without a background gets one by 'background'"] = function()
	child.lua([[vim.api.nvim_set_hl(0, "Normal", {}); vim.o.background = "dark"]])
	eq(child.lua_get("Mochi.util.palette().base"), "#1e1e2e")
	child.lua([[vim.o.background = "light"; vim.api.nvim_set_hl(0, "Normal", {})]])
	eq(child.lua_get("Mochi.util.palette().base"), "#eff1f5")
end

local function hl(name)
	local def = child.lua_get(("vim.api.nvim_get_hl(0, { name = %q })"):format(name))
	return { fg = def.fg, bg = def.bg, bold = def.bold }
end

local function colorscheme(normal_fg, normal_bg, accent)
	child.lua(
		[[
		local fg, bg, accent = ...
		vim.cmd("hi clear")
		vim.api.nvim_set_hl(0, "Normal", { fg = fg, bg = bg })
		vim.api.nvim_set_hl(0, "NormalFloat", { link = "Normal" })
		vim.api.nvim_set_hl(0, "Function", { fg = accent })
		vim.api.nvim_exec_autocmds("ColorScheme", {})
	]],
		{ normal_fg, normal_bg, accent }
	)
end

T["shared groups"] = new_set()

T["shared groups"]["are there once a window is, without a call"] = function()
	child.lua([[Mochi.window({ width = 10, height = 2 })]])
	colorscheme("#ffffff", "#000000", "#123456")
	eq(hl("MochiTitle"), { fg = 0x123456, bold = true })
	eq(hl("MochiSelected"), { bg = 0x1f1f1f })
	eq(hl("MochiKey"), { fg = 0x000000, bg = 0x123456, bold = true })
end

T["shared groups"]["follow the colorscheme"] = function()
	child.lua([[Mochi.window({ width = 10, height = 2 })]])
	colorscheme("#000000", "#ffffff", "#ff0000")
	eq(hl("MochiTitle").fg, 0xff0000)
	eq(hl("MochiSurface").bg, 0xf0f0f0)
end

T["shared groups"]["leave one the user set, and keep following for the rest"] = function()
	child.lua([[Mochi.window({ width = 10, height = 2 })]])
	child.lua([[vim.api.nvim_set_hl(0, "MochiTitle", { fg = "#abcdef" })]])
	-- A colorscheme that does not clear, so the user's group is still there.
	child.lua([[
		vim.api.nvim_set_hl(0, "Function", { fg = "#ff0000" })
		vim.api.nvim_exec_autocmds("ColorScheme", {})
	]])
	eq(hl("MochiTitle").fg, 0xabcdef)
	eq(hl("MochiKey").bg, 0xff0000)
end

T["theme"] = new_set()

T["theme"]["defines the roles and its own groups after the app's name, with its accent"] = function()
	child.lua([[
		vim.api.nvim_set_hl(0, "Constant", { fg = "#ff00ff" })
		Mochi.util.theme("Git", function(p)
			return { Chip = { fg = p.text, bg = p.raised }, Muted = { fg = p.accent } }
		end, { accent = "Constant" })
	]])
	eq(hl("MochiGit.Title"), { fg = 0xff00ff, bold = true })
	eq(hl("MochiGit.Key"), { fg = 0x000000, bg = 0xff00ff, bold = true })
	eq(hl("MochiGit.Chip"), { fg = 0xffffff, bg = 0x1f1f1f })
	-- A group of its own replaces the role of the same name.
	eq(hl("MochiGit.Muted"), { fg = 0xff00ff })
end

T["theme"]["needs the app's name, of letters, digits and _"] = function()
	eq(child.lua_get([[pcall(Mochi.util.theme)]]), false)
	eq(child.lua_get([[pcall(Mochi.util.theme, function() end)]]), false)
	eq(child.lua_get([[pcall(Mochi.util.theme, "my app")]]), false)
	eq(child.lua_get([[pcall(Mochi.util.theme, "Git.Sub")]]), false)
	eq(child.lua_get([[pcall(Mochi.util.theme, "my_app2")]]), true)
end

T["theme"]["leaves the groups of Neovim, of mochi and of other plugins alone"] = function()
	child.lua([[
		Mochi.window({ width = 10, height = 2 })
		vim.api.nvim_set_hl(0, "DiffText", { fg = "#010101" })
		vim.api.nvim_set_hl(0, "MochiPickerSelected", { fg = "#020202" })
		vim.api.nvim_set_hl(0, "GitTitle", { fg = "#030303" })
		Mochi.util.theme("Diff")
		Mochi.util.theme("Picker")
		Mochi.util.theme("Key")
		Mochi.util.theme("Git")
	]])
	eq(hl("DiffText").fg, 0x010101)
	eq(hl("MochiPickerSelected").fg, 0x020202)
	eq(hl("GitTitle").fg, 0x030303)
	-- A shared group stays the shared one.
	eq(hl("MochiKeyLabel"), { fg = 0x999999, bg = 0x0f0f0f })
	eq(hl("MochiDiff.Text"), { fg = 0xffffff })
end

T["theme"]["apps keep their own groups through a colorscheme change"] = function()
	child.lua([[
		Mochi.util.theme("One", function() return { Side = { fg = "#111111" } } end)
		Mochi.util.theme("Two", function() return { Side = { fg = "#222222" } } end)
	]])
	colorscheme("#ffffff", "#000000", "#123456")
	eq(hl("MochiOne.Side").fg, 0x111111)
	eq(hl("MochiTwo.Side").fg, 0x222222)
	eq(hl("MochiOne.Title").fg, 0x123456)
end

T["theme"]["called again with a name, replaces what the last call defined"] = function()
	child.lua([[
		Mochi.util.theme("App", function() return { A = { fg = "#111111" } } end)
		Mochi.util.theme("App", function() return { A = { fg = "#222222" } } end)
	]])
	eq(child.lua_get([[#vim.api.nvim_get_autocmds({ group = "mochi.theme.App" })]]), 1)
	child.lua([[vim.api.nvim_exec_autocmds("ColorScheme", {})]])
	eq(hl("MochiApp.A").fg, 0x222222)
end

T["screenshot"] = new_set()

local function script(code)
	local path = vim.fn.tempname() .. ".lua"
	vim.fn.writefile(vim.split(code, "\n"), path)
	return path
end

local function shoot(opts)
	child.lua("_G.shot_opts = ...", { opts })
	return child.lua_get([[(function()
		local r = Mochi.devkit.screenshot(vim.tbl_extend("force", {
			args = { "-u", "scripts/minimal_init.lua" },
			columns = 50,
			lines = 12,
		}, _G.shot_opts))
		r.page = table.concat(vim.fn.readfile(r.html), "\n")
		return r
	end)()]])
end

T["screenshot"]["writes the screen with its floats, borders and colors"] = function()
	local r = shoot({
		script = script([[
			local m = require("mochi")
			local win = Mochi.window({ width = 20, height = 3, border = "rounded" })
			Mochi.view(win):render(m.block({ m.inline("Hello", { fg = "#00ff88", bold = true }) }))
		]]),
	})
	eq(r.errors, {})
	local text = table.concat(r.text, "\n")
	eq(#r.text, 12)
	eq(text:find("╭", 1, true) ~= nil, true)
	eq(text:find("│Hello", 1, true) ~= nil, true)
	eq(r.page:find("color:#00ff88[^\"]*font%-weight:bold") ~= nil, true)
	eq(r.page:find("<x>╭</x>", 1, true) ~= nil, true)
end

T["screenshot"]["places every run at its column, so borders line up from row to row"] = function()
	local r = shoot({
		script = script([[
			local m = require("mochi")
			local win = Mochi.window({ width = 30, height = 3, border = "rounded" })
			Mochi.view(win):render(m.block({
				m.inline("plain text run", "Comment"), m.inline(" ✓ ", "Title"),
			}))
		]]),
	})
	eq(r.errors, {})
	eq(r.page:find("div{position:relative;width:50ch;", 1, true) ~= nil, true)
	eq(r.page:find("span{position:absolute;", 1, true) ~= nil, true)
	for row in r.page:gmatch("<div>(.-)</div>") do
		local next_col = 0
		for left, width in row:gmatch("<span style=\"left:(%d+)ch;width:(%d+)ch;") do
			eq(tonumber(left), next_col)
			next_col = next_col + tonumber(width)
		end
		eq(next_col, 50)
	end
end

T["screenshot"]["draws in monospaced Nerd Fonts, the font given first"] = function()
	local ui = script([[vim.api.nvim_buf_set_lines(0, 0, -1, false, { "x" })]])
	local page = shoot({ script = ui }).page
	local fonts = page:match("font:16px/1%.15 ([^}]*)}")
	eq(fonts:find("^'JetBrainsMono Nerd Font Mono'") ~= nil, true)
	eq(
		fonts:find("'Symbols Nerd Font Mono'", 1, true) < fonts:find("'JetBrains Mono'", 1, true),
		true
	)
	eq(fonts:find("monospace$") ~= nil, true)

	page = shoot({ script = ui, font = "Iosevka Nerd Font Mono" }).page
	eq(page:match("font:16px/1%.15 ([^,]*),"), "'Iosevka Nerd Font Mono'")
end

T["screenshot"]["types the keys and waits before it takes the screen"] = function()
	local r = shoot({
		script = script([[
			local m = require("mochi")
			local count = m.signal(0)
			local win = Mochi.window({ width = 20, height = 3, enter = true })
			Mochi.view(win):render(m.block({ "count ", count }))
			win:map("n", "j", function() count(count() + 1) end)
		]]),
		keys = "jjj",
		wait = 100,
	})
	eq(table.concat(r.text, "\n"):find("count 3", 1, true) ~= nil, true)
end

T["screenshot"]["reports an error in the script"] = function()
	local r = shoot({ script = script([[error("broken on purpose")]]) })
	eq(#r.errors, 1)
	eq(r.errors[1]:find("broken on purpose", 1, true) ~= nil, true)
end

T["screenshot"]["says so when there is no browser to take the PNG"] = function()
	child.lua([[vim.env.PATH = ""; vim.env.CHROME_BIN = nil]])
	local r = shoot({ script = script([[vim.cmd("enew")]]), png = true })
	eq(r.png, nil)
	eq(r.errors, { "no Chromium or Firefox to take the PNG; open the page instead" })
end

--- A browser that writes its arguments to `<png>.args` and an empty PNG.
local function fake_browser(name)
	local dir = vim.fn.tempname()
	vim.fn.mkdir(dir, "p")
	local path = dir .. "/" .. name
	vim.fn.writefile({
		"#!/bin/sh",
		"for a in \"$@\"; do",
		"  case \"$a\" in --screenshot=*) png=\"${a#--screenshot=}\";; esac",
		"  [ \"$prev\" = --screenshot ] && png=\"$a\"",
		"  prev=\"$a\"",
		"done",
		"printf \"%s\\n\" \"$@\" > \"$png.args\"",
		": > \"$png\"",
	}, path)
	vim.fn.setfperm(path, "rwxr-xr-x")
	return path
end

local function args_of(png)
	return vim.fn.readfile(png .. ".args")
end

T["screenshot"]["takes the PNG with the browser given"] = function()
	local bin = fake_browser("my-chrome")
	child.lua([[vim.env.PATH = ""; vim.env.CHROME_BIN = nil]])
	local r = shoot({ script = script([[vim.cmd("enew")]]), png = true, browser = bin })
	eq(r.errors, {})
	local args = args_of(r.png)
	eq(args[1], "--headless")
	eq(args[4], "--screenshot=" .. r.png)
end

T["screenshot"]["uses Firefox's arguments for a browser named firefox"] = function()
	local bin = fake_browser("firefox-nightly")
	child.lua([[vim.env.PATH = ""]])
	local r = shoot({ script = script([[vim.cmd("enew")]]), png = true, browser = bin })
	eq(r.errors, {})
	eq(vim.list_slice(args_of(r.png), 1, 3), { "--headless", "--screenshot", r.png })
end

T["screenshot"]["takes $CHROME_BIN when no browser is given"] = function()
	local bin = fake_browser("chrome-from-env")
	child.lua([[vim.env.PATH = ""; vim.env.CHROME_BIN = ...]], { bin })
	local r = shoot({ script = script([[vim.cmd("enew")]]), png = true })
	eq(r.errors, {})
	eq(vim.fn.filereadable(r.png .. ".args"), 1)
end

T["screenshot"]["says so when the browser given is not there"] = function()
	local r = shoot({ script = script([[vim.cmd("enew")]]), png = true, browser = "/nope/chrome" })
	eq(r.png, nil)
	eq(r.errors, { "browser /nope/chrome is not executable" })
end

return T
