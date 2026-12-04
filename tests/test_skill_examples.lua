---@module 'mini.test'

-- The code the skill gives to agents, run: every block of scripts/skill/recipes.md
-- and the whole of scripts/skill/example.lua, so the examples keep working as
-- the API changes, and what the text says about them stays true.

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality
local child = MiniTest.new_child_neovim()

local function read(path)
	local file = assert(io.open(path, "rb"))
	local text = file:read("*a")
	file:close()
	return text
end

--- The `lua` blocks of a Markdown file, each with the `##` heading above it.
local function blocks(path)
	local out, heading, code = {}, nil, nil
	for line in (read(path) .. "\n"):gmatch("([^\n]*)\n") do
		if code then
			if line == "```" then
				out[#out + 1] = { heading = heading, code = table.concat(code, "\n") }
				code = nil
			else
				code[#code + 1] = line
			end
		elseif line:match("^## ") then
			heading = line:sub(4)
		elseif line == "```lua" then
			code = {}
		end
	end
	return out
end

-- What each recipe must show once it has run. A new recipe needs a line here.
local SHOWS = {
	["Full-screen app"] = "My app",
	["Card with a title"] = "Projects",
	["List moved with keys"] = "Docker",
	["Buttons focused with keys"] = "Files",
	["Toast"] = "press s to save",
	["Live data from a timer"] = "It is ",
	["Pages that slide"] = "Overview",
	["One line that ends in an ellipsis"] = "…",
	["Border that lights up"] = "content",
	["Popup over a dimmed screen"] = "Restart",
	["Animated progress bar"] = "%",
	["Check a UI without looking at it"] = "count: 3",
}

local T = new_set({
	hooks = {
		pre_case = function()
			child.restart({ "-u", "scripts/minimal_init.lua" })
			child.o.lines, child.o.columns = 30, 100
			child.lua([[
				require("markup")
				reactive = require("markup.reactive")

				function screen_text()
					reactive.flush()
					local out = {}
					for _, win in ipairs(vim.api.nvim_list_wins()) do
						vim.list_extend(out, vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false))
					end
					return table.concat(out, "\n")
				end

				--- The text under each highlight of `group`, in every view, as
				--- `view:highlights()` lists them.
				function marked(group)
					reactive.flush()
					local out = {}
					for view in pairs(Markup.views) do
						local buf = view.win.buf
						for _, mark in ipairs(view:highlights()) do
							if mark[4].hl_group == group then
								local line = vim.api.nvim_buf_get_lines(buf, mark[2], mark[2] + 1, false)[1] or ""
								out[#out + 1] = vim.trim(line:sub(mark[3] + 1, mark[4].end_col))
							end
						end
					end
					return out
				end

				local created_timers = {}
				local orig_new_timer = vim.uv.new_timer
				vim.uv.new_timer = function(...)
					local t = orig_new_timer(...)
					if t then
						created_timers[#created_timers + 1] = t
					end
					return t
				end

				function timers()
					local n = 0
					for _, handle in ipairs(created_timers) do
						if not handle:is_closing() then
							n = n + 1
						end
					end
					return n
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
	child.lua("reactive.flush()")
end

-- Every recipe runs as it is, and shows what it is for.
for _, block in ipairs(blocks("scripts/skill/recipes.md")) do
	T["recipe: " .. block.heading] = function()
		local shows = SHOWS[block.heading]
		assert(shows, "recipe '" .. block.heading .. "' has no line in SHOWS")
		run(block.code)
		eq(child.lua_get("screen_text()"):find(shows, 1, true) ~= nil, true)
	end
end

T["every recipe is in the contents"] = function()
	local text = read("scripts/skill/recipes.md")
	local contents = text:match("Contents:(.-)\n\n")
	for _, block in ipairs(blocks("scripts/skill/recipes.md")) do
		local first = block.heading:sub(1, 1):lower() .. block.heading:sub(2)
		eq(contents:lower():find(first:lower():sub(1, 12), 1, true) ~= nil, true)
	end
end

T["the list moves its selection with j and k"] = function()
	run(blocks("scripts/skill/recipes.md")[3].code)
	eq(child.lua_get([[marked("Visual")]]), { "Files" })
	child.type_keys("j")
	eq(child.lua_get([[marked("Visual")]]), { "Git" })
	child.type_keys("k", "k")
	eq(child.lua_get([[marked("Visual")]]), { "Docker" })
end

T["a key focuses its button, and <CR> presses the focused one"] = function()
	run(blocks("scripts/skill/recipes.md")[4].code)
	child.lua("pressed = nil; vim.notify = function(msg) pressed = msg end")
	child.type_keys("g")
	eq(child.lua_get([[marked("Visual")]]), { "Git g" })
	child.type_keys("<CR>")
	eq(child.lua_get("pressed"), "open Git")
end

T["a toast shows and clears itself, an older one does not clear a newer, and q cleans up its timer"] = function()
	run(blocks("scripts/skill/recipes.md")[5].code)
	child.type_keys("s")
	eq(child.lua_get("screen_text()"):find("Saved", 1, true) ~= nil, true)
	-- a second toast 1 s into the first one's 1.5 s: the first timer was reset, the second stays
	child.lua("vim.wait(1000, function() return false end)")
	child.type_keys("s")
	child.lua("vim.wait(700, function() return false end)")
	eq(child.lua_get("screen_text()"):find("Saved", 1, true) ~= nil, true)
	child.lua("vim.wait(1100, function() return false end)")
	eq(child.lua_get("screen_text()"):find("Saved", 1, true) == nil, true)
	-- closing while a toast is active leaves no open views or leaked timers
	child.type_keys("s", "q")
	eq(child.lua_get("next(Markup.views) == nil"), true)
	eq(child.lua_get("timers()"), 0)
end

T["the timer stops and the view unregisters on destroy, and does not when only the window closes"] = function()
	local code = blocks("scripts/skill/recipes.md")[6].code
	run(code)
	eq(child.lua_get("timers()"), 1)
	-- what the text warns about: closing the window leaves the view running
	child.lua("vim.cmd('close')")
	eq(child.lua_get("timers()"), 1)
	-- and what it tells you to do instead
	child.lua("timers_before = timers()")
	run(code)
	eq(child.lua_get("timers()"), 2)
	child.type_keys("q")
	eq(child.lua_get("timers()"), 1)
end

T["pages slide with l and h"] = function()
	run(blocks("scripts/skill/recipes.md")[7].code)
	child.type_keys("l")
	child.lua("vim.wait(600, function() return false end)")
	eq(child.lua_get("screen_text()"):find("Details", 1, true) ~= nil, true)
	child.type_keys("h")
	child.lua("vim.wait(600, function() return false end)")
	eq(child.lua_get("screen_text()"):find("Overview", 1, true) ~= nil, true)
end

T["a function for border_style is an error, which is why the recipe swaps boxes"] = function()
	local ok = child.lua_get([[
		(function()
			local m = require("markup")
			local win = Markup.window({ width = 20, height = 3, enter = true })
			return pcall(function()
				Markup.view(win):render(m.block({
					border = "rounded",
					border_style = function() return "Title" end,
					"x",
				}))
			end)
		end)()
	]])
	eq(ok, false)
end

T["nowrap text in a row pushes the rest out unless its box is hidden"] = function()
	child.lua([[
		local m = require("markup")
		local win = Markup.window({ width = 30, height = 3, enter = true })
		local long = ("x"):rep(60)
		Markup.view(win):render(m.block({
			m.flex({ m.block({ long, white_space = "nowrap", grow = 1, basis = 0 }), m.inline("[R]") }),
			m.flex({
				m.block({ long, white_space = "nowrap", grow = 1, basis = 0, overflow_x = "hidden" }),
				m.inline("[R]"),
			}),
		}))
		reactive.flush()
		lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
	]])
	local lines = child.lua_get("lines")
	eq(#lines[1] > 30, true)
	eq(#lines[2] <= 30 and lines[2]:find("[R]", 1, true) ~= nil, true)
end

T["a keyed row reads its item in a function, or it keeps what it was made with"] = function()
	child.lua([[
		local m = require("markup")
		local win = Markup.window({ width = 30, height = 4, enter = true })
		local items = m.signal({ { id = 1, name = "a" } })
		local key = function(item) return item.id end
		Markup.view(win):render(m.block({
			m.each(items, function(item) return m.block("once " .. item().name) end, { key = key }),
			m.each(items, function(item)
				return m.block(function() return "reads " .. item().name end)
			end, { key = key }),
		}))
		items({ { id = 1, name = "b" } })
	]])
	local text = child.lua_get("screen_text()")
	eq(text:find("once a", 1, true) ~= nil, true)
	eq(text:find("reads b", 1, true) ~= nil, true)
end

T["a full-screen window fills the editor width and height"] = function()
	child.lua([[
		Markup.window({ position = "float", width = 0, height = 0, border = "none", enter = true })
		w, h = vim.api.nvim_win_get_width(0), vim.api.nvim_win_get_height(0)
		cols, lines, cmdh = vim.o.columns, vim.o.lines, vim.o.cmdheight
	]])
	eq(child.lua_get("w"), child.lua_get("cols"))
	-- Neovim 0.12+ clamps floats above the command line; 0.10/0.11 allow all `vim.o.lines`.
	eq(child.lua_get("h >= lines - cmdh and h <= lines"), true)
end

T["example.lua runs, follows j, opens its actions and cleans up on q"] = function()
	run(read("scripts/skill/example.lua"))
	local text = child.lua_get("screen_text()")
	eq(text:find("services", 1, true) ~= nil, true)
	eq(text:find("api", 1, true) ~= nil, true)
	eq(child.lua_get([[marked("Visual")[1] ]]):match("^%S+"), "api")
	child.type_keys("j")
	eq(child.lua_get([[marked("Visual")[1] ]]):match("^%S+"), "worker")

	-- <CR> opens the popup over the app; Stop marks the service down and shows a toast
	child.type_keys("<CR>")
	eq(child.lua_get("screen_text()"):find("Restart", 1, true) ~= nil, true)
	child.type_keys("j", "<CR>")
	local after = child.lua_get("screen_text()")
	eq(after:find("worker stopped", 1, true) ~= nil, true)
	eq(after:find("DOWN", 1, true) ~= nil, true)

	-- the logs fill from the timer, and q stops all timers and unregisters all views
	child.lua("vim.wait(1500, function() return false end)")
	eq(child.lua_get("screen_text()"):find("GET", 1, true) ~= nil, true)
	eq(child.lua_get("timers() >= 1"), true)
	child.type_keys("q")
	eq(child.lua_get("next(Markup.views) == nil"), true)
	eq(child.lua_get("timers()"), 0)
end

return T
