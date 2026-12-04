---@module 'mini.test'

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality
local child = MiniTest.new_child_neovim()

-- Release builds of Neovim bundle the Lua and Vim parsers, but some packages,
-- such as Arch's, leave them out of the clean runtime path the child starts
-- with. The child loads the ones this Neovim finds.
local parsers = {}
for _, lang in ipairs({ "lua", "vim" }) do
	parsers[lang] = vim.api.nvim_get_runtime_file(("parser/%s.so"):format(lang), false)[1]
end

local T = new_set({
	hooks = {
		pre_case = function()
			child.restart({ "-u", "scripts/minimal_init.lua" })
			child.o.lines, child.o.columns = 20, 60
			child.lua(
				[[for lang, path in pairs(...) do
					if not pcall(vim.treesitter.language.add, lang) or not vim.treesitter.language.add(lang) then
						vim.treesitter.language.add(lang, { path = path })
					end
				end]],
				{ parsers }
			)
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

--- Highlights as `{ row, start, end, group }`, tree-sitter groups only.
local function marks()
	return child.lua_get([[vim.iter(view:highlights())
		:filter(function(mark) return mark[4].hl_group:sub(1, 1) == "@" end)
		:map(function(mark) return { mark[2], mark[3], mark[4].end_col, mark[4].hl_group } end)
		:totable()]])
end

--- Groups of every highlight, in order.
local function groups()
	return child.lua_get(
		[[vim.tbl_map(function(mark) return mark[4].hl_group end, view:highlights())]]
	)
end

T["highlight()"] = new_set()

T["highlight()"]["splits text into runs by capture"] = function()
	eq(child.lua_get([[require("markup.view.components").highlight("local x = 1", "lua")]]), {
		{ "local", "@keyword.lua" },
		{ " " },
		{ "x", "@variable.lua" },
		{ " " },
		{ "=", "@operator.lua" },
		{ " " },
		{ "1", "@number.lua" },
	})
end

T["highlight()"]["is one run with no parser for the language"] = function()
	eq(
		child.lua_get([[require("markup.view.components").highlight("a b", "no_such_lang")]]),
		{ { "a b" } }
	)
end

T["highlight()"]["takes a filetype"] = function()
	child.lua([[vim.treesitter.language.register("lua", "my_lua_ft")]])
	eq(child.lua_get([[require("markup.view.components").highlight("return nil", "my_lua_ft")]]), {
		{ "return", "@keyword.return.lua" },
		{ " " },
		{ "nil", "@constant.builtin.lua" },
	})
end

T["highlight()"]["colors injected languages"] = function()
	local runs =
		child.lua_get([[require("markup.view.components").highlight("lua print(1)", "vim")]])
	eq(runs[1], { "lua", "@keyword.vim" })
	eq(runs[3], { "print", "@function.builtin.lua" })
end

T["highlight()"]["keeps empty text"] = function()
	eq(child.lua_get([[require("markup.view.components").highlight("", "lua")]]), {})
end

T["code"] = new_set()

T["code"]["colors code with tree-sitter"] = function()
	run([[view:render(m.block({ "see ", m.code({ lang = "lua", 'local x = "hi"' }) }))]])
	eq(lines()[1], "see local x = \"hi\"")
	eq(marks(), {
		{ 0, 4, 9, "@keyword.lua" },
		{ 0, 10, 11, "@variable.lua" },
		{ 0, 12, 13, "@operator.lua" },
		{ 0, 14, 18, "@string.lua" },
	})
end

T["code"]["breaks lines at newlines and keeps indent"] = function()
	run([[view:render(m.code({ lang = "lua", display = "block", "if x then\n  return 1\nend" }))]])
	eq(vim.list_slice(lines(), 1, 3), { "if x then", "  return 1", "end" })
	eq(marks(), {
		{ 0, 0, 2, "@keyword.conditional.lua" },
		{ 0, 3, 4, "@variable.lua" },
		{ 0, 5, 9, "@keyword.conditional.lua" },
		{ 1, 2, 8, "@keyword.return.lua" },
		{ 1, 9, 10, "@number.lua" },
		{ 2, 0, 3, "@keyword.conditional.lua" },
	})
end

T["code"]["is plain code without a lang"] = function()
	run([[view:render(m.block(m.code("local x")))]])
	eq(lines()[1], "local x")
	eq(marks(), {})
	eq(#groups(), 1)
end

T["code"]["is plain code with no parser for the lang"] = function()
	run([[view:render(m.block(m.code({ lang = "no_such_lang", "local x" })))]])
	eq(lines()[1], "local x")
	eq(marks(), {})
end

T["code"]["is under the code style, or the one given"] = function()
	run([[view:render(m.block(m.code({ lang = "lua", "x" })))]])
	eq(
		child.lua_get([[vim.api.nvim_get_hl(0, { name = view:highlights()[1][4].hl_group }).link]]),
		"MarkupCode"
	)

	run([[view:render(m.block(m.code({ lang = "lua", "x" }, "Title")))]])
	eq(groups()[1], "Title")

	run([[view:render(m.block(m.code({ lang = "lua", style = "Search", "x" })))]])
	eq(groups()[1], "Search")
end

T["code"]["joins children into one piece of code"] = function()
	run([[view:render(m.block(m.code({ lang = "lua", "local", " x" })))]])
	eq(lines()[1], "local x")
	eq(marks()[1], { 0, 0, 5, "@keyword.lua" })
end

T["code"]["passes other props on"] = function()
	run([[view:render(m.code({ lang = "lua", display = "block", padding_left = 2, "x" }))]])
	eq(lines()[1], "  x")
end

T["code"]["follows dynamic code"] = function()
	run([[
		source = reactive.signal("local x")
		view:render(m.block(m.code({ lang = "lua", function() return source() end })))
	]])
	eq(lines()[1], "local x")
	eq(marks()[1], { 0, 0, 5, "@keyword.lua" })

	run([[source("return 1")]])
	child.lua([[view:commit()]])
	eq(lines()[1], "return 1")
	eq(marks(), { { 0, 0, 6, "@keyword.return.lua" }, { 0, 7, 8, "@number.lua" } })
end

return T
