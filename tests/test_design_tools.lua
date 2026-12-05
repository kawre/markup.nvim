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

T["theme"] = new_set()

T["theme"]["defines the groups, and those of its function, after the prefix"] = function()
	child.lua([[
		Mochi.util.theme(function(p)
			return { Chip = { fg = p.text, bg = p.raised }, Muted = { fg = p.accent } }
		end)
	]])
	local function get(name)
		local hl = child.lua_get(("vim.api.nvim_get_hl(0, { name = %q })"):format(name))
		return { fg = hl.fg, bg = hl.bg, bold = hl.bold }
	end
	eq(get("AppTitle"), { fg = 0x123456, bold = true })
	eq(get("AppSelected"), { bg = 0x1f1f1f })
	eq(get("AppKey"), { fg = 0x000000, bg = 0x123456, bold = true })
	eq(get("AppOkBadge"), { fg = 0x000000, bg = 0x00ff00, bold = true })
	eq(get("AppChip"), { fg = 0xffffff, bg = 0x1f1f1f })
	-- A group of its own replaces the one of the same name.
	eq(get("AppMuted"), { fg = 0x123456 })
end

T["theme"]["follows the colorscheme"] = function()
	child.lua([[Mochi.util.theme(nil, { prefix = "Ui" })]])
	child.lua([[
		vim.cmd("hi clear")
		vim.api.nvim_set_hl(0, "Normal", { fg = "#000000", bg = "#ffffff" })
		vim.api.nvim_set_hl(0, "NormalFloat", { link = "Normal" })
		vim.api.nvim_set_hl(0, "Function", { fg = "#ff0000" })
		vim.api.nvim_exec_autocmds("ColorScheme", {})
	]])
	eq(child.lua_get([[vim.api.nvim_get_hl(0, { name = "UiTitle" }).fg]]), 0xff0000)
	eq(child.lua_get([[vim.api.nvim_get_hl(0, { name = "UiSurface" }).bg]]), 0xf0f0f0)
end

T["theme"]["called again with a prefix, replaces what the last call defined"] = function()
	child.lua([[
		Mochi.util.theme(function() return { A = { fg = "#111111" } } end)
		Mochi.util.theme(function() return { A = { fg = "#222222" } } end)
	]])
	eq(child.lua_get([[#vim.api.nvim_get_autocmds({ group = "mochi.theme.App" })]]), 1)
	child.lua([[vim.api.nvim_exec_autocmds("ColorScheme", {})]])
	eq(child.lua_get([[vim.api.nvim_get_hl(0, { name = "AppA" }).fg]]), 0x222222)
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
	child.lua([[vim.env.PATH = ""]])
	local r = shoot({ script = script([[vim.cmd("enew")]]), png = true })
	eq(r.png, nil)
	eq(r.errors, { "no Chromium or Firefox to take the PNG; open the page instead" })
end

return T
