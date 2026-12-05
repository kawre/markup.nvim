---@module 'mini.test'

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality
local child = MiniTest.new_child_neovim()

local T = new_set({
	hooks = {
		pre_case = function()
			child.restart({ "-u", "scripts/minimal_init.lua" })
			child.o.lines, child.o.columns = 30, 100
			child.lua([[
				require("mochi")
				prompt = Mochi.window({ show = false, enter = false })
				list = Mochi.window({ show = false, enter = false })
				layout = Mochi.layout({
					wins = { prompt = prompt, list = list },
					-- Shown below rather than on the next turn of the loop.
					show = false,
					layout = {
						box = "vertical",
						border = "rounded",
						title = " a layout ",
						{ win = "prompt", height = 1, border = "bottom" },
						{ win = "list" },
					},
				})
				layout:show()
				-- Whether each window of the layout is hidden, the box's own
				-- window first.
				function hidden()
					local out = {}
					for _, win in ipairs({ layout.root, prompt, list }) do
						if win:win_valid() then
							out[#out + 1] = vim.api.nvim_win_get_config(win.win).hide == true
						else
							out[#out + 1] = "closed"
						end
					end
					return out
				end
			]])
		end,
		post_once = function()
			child.stop()
		end,
	},
})

T["hide"] = new_set()

T["hide"]["hides every window and keeps them open"] = function()
	eq(child.lua_get("hidden()"), { false, false, false })
	child.lua("layout:hide()")
	eq(child.lua_get("hidden()"), { true, true, true })
	eq(child.lua_get("layout:valid()"), true)
end

T["hide"]["show brings back what hide hid"] = function()
	child.lua("layout:hide()")
	child.lua("layout:show()")
	eq(child.lua_get("hidden()"), { false, false, false })
end

T["hide"]["show after hide lays the windows out for the editor's new size"] = function()
	-- Without a width of its own, the layout takes the editor, its border aside.
	eq(child.lua_get("vim.api.nvim_win_get_width(layout.root.win)"), 98)
	child.lua("layout:hide()")
	child.o.columns = 60
	child.lua("layout:show()")
	eq(child.lua_get("hidden()"), { false, false, false })
	eq(child.lua_get("vim.api.nvim_win_get_width(layout.root.win)"), 58)
end

T["hide"]["show on a layout that shows changes nothing"] = function()
	local before = child.lua_get("{ layout.root.win, prompt.win, list.win }")
	child.lua("layout:show()")
	eq(child.lua_get("{ layout.root.win, prompt.win, list.win }"), before)
	eq(child.lua_get("hidden()"), { false, false, false })
end

return T
