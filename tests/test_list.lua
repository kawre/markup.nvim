---@module 'mini.test'

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality
local child = MiniTest.new_child_neovim()

local T = new_set({
	hooks = {
		pre_case = function()
			child.restart({ "-u", "scripts/minimal_init.lua" })
			child.lua([[require("mochi")]])
		end,
		post_once = function()
			child.stop()
		end,
	},
})

local function get(code)
	return child.lua_get(code)
end

T["calling it makes a list of the table, in place"] = function()
	eq(get([[(function() local t = { 1, 2 } return Mochi.list(t) == t end)()]]), true)
	eq(get([[Mochi.list.is(Mochi.list({ 1 }))]]), true)
	eq(get([[Mochi.list.is({ 1 })]]), false)
	eq(get([[#Mochi.list()]]), 0)
end

T["map passes the item and its index, and returns a new list"] = function()
	child.lua([[
		src = Mochi.list({ "a", "b" })
		out = src:map(function(v, i) return v .. i end)
	]])
	eq(get([[out]]), { "a1", "b2" })
	eq(get([[Mochi.list.is(out) and out ~= src]]), true)
	eq(get([[src]]), { "a", "b" })
end

T["filter keeps the items in order"] = function()
	eq(get([[Mochi.list({ 1, 2, 3, 4 }):filter(function(v) return v % 2 == 0 end)]]), { 2, 4 })
	eq(
		get([[Mochi.list({ "a", "b", "c" }):filter(function(_, i) return i ~= 2 end)]]),
		{ "a", "c" }
	)
end

T["methods chain"] = function()
	eq(
		get(
			[[Mochi.list({ 1, 2, 3 }):map(function(v) return v * 10 end):filter(function(v) return v > 10 end)]]
		),
		{ 20, 30 }
	)
end

T["contains, find, every and some"] = function()
	child.lua([[l = Mochi.list({ 1, 2, 3 })]])
	eq(get([[l:contains(2)]]), true)
	eq(get([[l:contains(5)]]), false)
	eq(get([[{ l:find(function(v) return v > 1 end) }]]), { 2, 2 })
	eq(get([[l:find(function(v) return v > 5 end)]]), vim.NIL)
	eq(get([[l:every(function(v) return v > 0 end)]]), true)
	eq(get([[l:every(function(v) return v > 1 end)]]), false)
	eq(get([[l:some(function(v) return v == 3 end)]]), true)
	eq(get([[l:some(function(v) return v == 4 end)]]), false)
	eq(get([[Mochi.list():every(function() return false end)]]), true)
	eq(get([[Mochi.list():some(function() return true end)]]), false)
end

T["extend joins lists and skips what is not a table"] = function()
	child.lua([[
		src = Mochi.list({ 1 })
		out = src:extend({ 2, 3 }, nil, "x", Mochi.list({ 4 }))
	]])
	eq(get([[out]]), { 1, 2, 3, 4 })
	eq(get([[src]]), { 1 })
end

T["unpack and the table library work as methods"] = function()
	eq(get([[{ Mochi.list({ 1, 2, 3 }):unpack(2) }]]), { 2, 3 })
	child.lua([[
		l = Mochi.list({ 3, 1 })
		l:insert(2)
		l:sort()
	]])
	eq(get([[l:concat(",")]]), "1,2,3")
end

T["renders as children"] = function()
	child.o.lines, child.o.columns = 15, 60
	child.lua([[
		m = require("mochi")
		win = Mochi.window({ position = "current", hijack = true, show = false, minimal = false })
		win.buf = vim.api.nvim_get_current_buf()
		win:show()
		view = Mochi.view(win)
		view:render(m.block({
			children = Mochi.list({ "one", "two" }):map(function(v) return m.block(v) end),
		}))
	]])
	eq(
		get(
			[[vim.tbl_map(function(l) return (l:gsub("%s+$", "")) end, vim.api.nvim_buf_get_lines(win.buf, 0, -1, false))]]
		),
		{ "one", "two" }
	)
end

T["renders as the only argument of an element"] = function()
	child.o.lines, child.o.columns = 15, 60
	child.lua([[
		m = require("mochi")
		win = Mochi.window({ position = "current", hijack = true, show = false, minimal = false })
		win.buf = vim.api.nvim_get_current_buf()
		win:show()
		view = Mochi.view(win)
		view:render(m.block(Mochi.list({ "a", "b" }):map(function(v) return m.block(v) end)))
	]])
	eq(
		get(
			[[vim.tbl_map(function(l) return (l:gsub("%s+$", "")) end, vim.api.nvim_buf_get_lines(win.buf, 0, -1, false))]]
		),
		{ "a", "b" }
	)
end

return T
