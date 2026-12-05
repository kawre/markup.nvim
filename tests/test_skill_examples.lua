---@module 'mini.test'

-- The code the skill gives to agents, run: every block of docs/recipes.md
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
	["Footer pinned to the bottom"] = "q quit",
	["A start screen centered in the window"] = "Welcome back",
	["Fullscreen for one panel"] = "Files",
	["A popup that changes its parent"] = "api is running",
	["A line cursor and a range of lines"] = "local function take",
	["A canvas animation inside a layout"] = "●",
	["Live data from a command"] = "Output",
	["Entrances one after another, and a number that counts up"] = "sessions this week",
	["A panel that opens and closes"] = "Details",
	["Rows that come and go"] = "apples",
	["A toast that slides in"] = "press s to save",
	["Colors from the colorscheme"] = "passing",
	["Check a UI without looking at it"] = "count: 3",
}

local T = new_set({
	hooks = {
		pre_case = function()
			child.restart({ "-u", "scripts/minimal_init.lua" })
			child.o.lines, child.o.columns = 30, 100
			child.lua([[
				require("mochi")
				reactive = require("mochi.reactive")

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
					for view in pairs(Mochi.views) do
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

				--- The lines of the buffer of the last view that was made.
				function view_lines()
					reactive.flush()
					local out
					for view in pairs(Mochi.views) do
						out = vim.api.nvim_buf_get_lines(view.win.buf, 0, -1, false)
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

--- The code of the block under this heading in a Markdown file.
local function recipe_in(path, heading)
	for _, block in ipairs(blocks(path)) do
		if block.heading == heading then
			return block.code
		end
	end
	error("no block '" .. heading .. "' in " .. path)
end

--- The code of the recipe with this heading.
local function recipe(heading)
	return recipe_in("docs/recipes.md", heading)
end

local function wait(ms)
	child.lua(("vim.wait(%d, function() return false end)"):format(ms))
end

local function run(code)
	child.lua(code)
	child.lua("reactive.flush()")
end

-- Every recipe runs as it is, and shows what it is for.
for _, block in ipairs(blocks("docs/recipes.md")) do
	T["recipe: " .. block.heading] = function()
		local shows = SHOWS[block.heading]
		assert(shows, "recipe '" .. block.heading .. "' has no line in SHOWS")
		run(block.code)
		eq(child.lua_get("screen_text()"):find(shows, 1, true) ~= nil, true)
	end
end

-- The design guide has no code, so an agent designs from its ideas, not from
-- an example it copies.
T["the design guide has no Lua code to copy"] = function()
	eq(#blocks("docs/design.md"), 0)
	eq(read("docs/design.md"):find("for reference only", 1, true) ~= nil, true)
	eq(
		read("scripts/skill.md"):find("All code in this skill is for reference only", 1, true)
			~= nil,
		true
	)
end

T["every recipe is in the contents"] = function()
	local text = read("docs/recipes.md")
	local contents = text:match("Contents:(.-)\n\n")
	for _, block in ipairs(blocks("docs/recipes.md")) do
		local first = block.heading:sub(1, 1):lower() .. block.heading:sub(2)
		eq(contents:lower():find(first:lower():sub(1, 12), 1, true) ~= nil, true)
	end
end

T["the list moves its selection with j and k"] = function()
	run(blocks("docs/recipes.md")[3].code)
	eq(child.lua_get([[marked("Visual")]]), { "Files" })
	child.type_keys("j")
	eq(child.lua_get([[marked("Visual")]]), { "Git" })
	child.type_keys("k", "k")
	eq(child.lua_get([[marked("Visual")]]), { "Docker" })
end

T["the start screen is centered, and the cursor keeps to the rows that do something"] = function()
	child.o.lines, child.o.columns = 30, 100
	run(recipe("A start screen centered in the window"))
	wait(50)
	local lines = child.lua_get("vim.api.nvim_buf_get_lines(0, 0, -1, false)")
	local first, last
	for i, line in ipairs(lines) do
		if line:find("%S") then
			first = first or i
			last = i
		end
	end
	-- as many empty rows above as below, and as many columns left as right
	eq(math.abs((first - 1) - (#lines - last)) <= 1, true)
	local title = lines[first]
	local left = #title:match("^ *")
	eq(left, math.floor((100 - 56) / 2))
	-- the first row that opens is selected and says so; the others do not
	eq(child.lua_get("vim.api.nvim_win_get_cursor(0)[1]"), first + 3)
	eq(lines[first + 3]:find("› open", 1, true) ~= nil, true)
	eq(lines[first + 4]:find("› open", 1, true), nil)
	-- the cursor on a heading moves to the next button
	child.lua(("vim.api.nvim_win_set_cursor(0, { %d, 0 })"):format(first + 7))
	child.lua([[vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })]])
	wait(30)
	eq(child.lua_get("vim.api.nvim_win_get_cursor(0)[1]"), first + 8)
	-- an action runs from its key
	child.lua("_G.found = nil; vim.notify = function(msg) _G.found = msg end")
	child.type_keys("f")
	eq(child.lua_get("_G.found"), "find a file")
end

T["a key focuses its button, and <CR> presses the focused one"] = function()
	run(blocks("docs/recipes.md")[4].code)
	child.lua("pressed = nil; vim.notify = function(msg) pressed = msg end")
	child.type_keys("g")
	eq(child.lua_get([[marked("Visual")]]), { "Git g" })
	child.type_keys("<CR>")
	eq(child.lua_get("pressed"), "open Git")
end

T["a toast shows and clears itself, an older one does not clear a newer, and q cleans up its timer"] = function()
	run(blocks("docs/recipes.md")[5].code)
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
	eq(child.lua_get("next(Mochi.views) == nil"), true)
	eq(child.lua_get("timers()"), 0)
end

T["the timer stops and the view unregisters on destroy, and does not when only the window closes"] = function()
	local code = blocks("docs/recipes.md")[6].code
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
	run(blocks("docs/recipes.md")[7].code)
	child.type_keys("l")
	child.lua("vim.wait(600, function() return false end)")
	eq(child.lua_get("screen_text()"):find("Details", 1, true) ~= nil, true)
	child.type_keys("h")
	child.lua("vim.wait(600, function() return false end)")
	eq(child.lua_get("screen_text()"):find("Overview", 1, true) ~= nil, true)
end

T["a reactive border_style switches its border highlight in place"] = function()
	run(blocks("docs/recipes.md")[9].code)
	eq(#child.lua_get([[marked("FloatBorder")]]) > 0, true)
	eq(#child.lua_get([[marked("Title")]]), 0)
	child.type_keys("t")
	eq(#child.lua_get([[marked("Title")]]) > 0, true)
	eq(#child.lua_get([[marked("FloatBorder")]]), 0)
end

T["nowrap text in a row pushes the rest out unless its box is hidden"] = function()
	child.lua([[
		local m = require("mochi")
		local win = Mochi.window({ width = 30, height = 3, enter = true })
		local long = ("x"):rep(60)
		Mochi.view(win):render(m.block({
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
		local m = require("mochi")
		local win = Mochi.window({ width = 30, height = 4, enter = true })
		local items = m.signal({ { id = 1, name = "a" } })
		local key = function(item) return item.id end
		Mochi.view(win):render(m.block({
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
		Mochi.window({ position = "float", width = 0, height = 0, border = "none", enter = true })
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
	eq(child.lua_get("next(Mochi.views) == nil"), true)
	eq(child.lua_get("timers()"), 0)
end

-- The recipes with a trap: each test is the trap, or what the text promises.

T["the footer is on the last row of the window, and height = full does not put it there"] = function()
	local code = recipe("Footer pinned to the bottom")
	run(code)
	local lines = child.lua_get("view_lines()")
	local function footer_row(rows)
		for i, line in ipairs(rows) do
			if line:find("q quit", 1, true) then
				return i
			end
		end
	end
	eq(#lines, 12)
	eq(footer_row(lines), 12)

	-- the same, with `height = "full"` for the root block, in a fresh Neovim
	child.restart({ "-u", "scripts/minimal_init.lua" })
	child.o.lines, child.o.columns = 30, 100
	child.lua([[
		function view_lines()
			require("mochi.reactive").flush()
			local out
			for view in pairs(Mochi.views) do
				out = vim.api.nvim_buf_get_lines(view.win.buf, 0, -1, false)
			end
			return out
		end
	]])
	local full_code = code:gsub("height = HEIGHT, %-%-[^\n]*", "height = \"full\",")
	child.lua(full_code)
	local full_lines = child.lua_get("view_lines()")
	eq(footer_row(full_lines) ~= nil and footer_row(full_lines) < 12, true)
end

T["f shows the logs big and brings the files back"] = function()
	run(recipe("Fullscreen for one panel"))
	local function text()
		return child.lua_get("screen_text()")
	end
	eq(text():find("Files", 1, true) ~= nil, true)
	eq(text():find("12:00:08", 1, true) == nil, true)
	child.type_keys("f")
	eq(text():find("Files", 1, true) == nil, true)
	eq(text():find("12:00:08", 1, true) ~= nil, true)
	child.type_keys("f")
	eq(text():find("Files", 1, true) ~= nil, true)
end

T["a popup answers into its parent, and leaves no view behind"] = function()
	run(recipe("A popup that changes its parent"))
	eq(child.lua_get("vim.tbl_count(Mochi.views)"), 1)
	child.type_keys("<CR>")
	eq(child.lua_get("vim.tbl_count(Mochi.views)"), 2)
	eq(child.lua_get("screen_text()"):find("Restart", 1, true) ~= nil, true)
	child.type_keys("s")
	local text = child.lua_get("screen_text()")
	eq(text:find("api is stopped", 1, true) ~= nil, true)
	eq(text:find("Restart", 1, true) == nil, true)
	eq(child.lua_get("vim.tbl_count(Mochi.views)"), 1)
end

T["the cursor moves a line, v starts a range, c puts a note under its end"] = function()
	run(recipe("A line cursor and a range of lines"))
	eq(#child.lua_get([[marked("CursorLine")]]), 1)
	child.type_keys("j")
	eq(child.lua_get([[marked("CursorLine")[1] ]]):match("^%d+"), "2")
	child.type_keys("v", "j")
	eq(#child.lua_get([[marked("Visual")]]), 2)
	child.type_keys("c")
	local text = child.lua_get("screen_text()")
	eq(text:find("lines 2–3: why not use math.min here?", 1, true) ~= nil, true)
	-- the note is under line 3, and the selection ends with it
	eq(#child.lua_get([[marked("Visual")]]), 0)
end

T["a canvas redraws on every tick, and its timer stops with the view"] = function()
	run(recipe("A canvas animation inside a layout"))
	eq(child.lua_get("screen_text()"):find("●", 1, true) ~= nil, true)
	local before = child.lua_get("screen_text()")
	wait(350)
	eq(child.lua_get("screen_text()") ~= before, true)
	eq(child.lua_get("timers()"), 1)
	child.type_keys("q")
	eq(child.lua_get("timers()"), 0)
end

T["the output of a command shows when it is done, and again after r"] = function()
	run(recipe("Live data from a command"))
	wait(500)
	local text = child.lua_get("screen_text()")
	eq(text:find("second", 1, true) ~= nil, true)
	eq(text:find("third", 1, true) ~= nil, true)
	eq(text:find("running", 1, true) == nil, true)
	child.type_keys("r")
	wait(500)
	eq(child.lua_get("screen_text()"):find("third", 1, true) ~= nil, true)
end

T["the rows come one by one and the number counts up to its value"] = function()
	run(recipe("Entrances one after another, and a number that counts up"))
	local text = child.lua_get("screen_text()")
	eq(text:find("Projects", 1, true) == nil, true)
	eq(text:find("1284", 1, true) == nil, true)
	wait(1800)
	text = child.lua_get("screen_text()")
	eq(text:find("Today", 1, true) ~= nil, true)
	eq(text:find("1284", 1, true) ~= nil, true)
end

T["the panel moves open and closed"] = function()
	run(recipe("A panel that opens and closes"))
	local function text()
		return child.lua_get("screen_text()")
	end
	eq(text():find("Owner", 1, true) == nil, true)
	child.type_keys("<CR>")
	wait(400)
	eq(text():find("Owner", 1, true) ~= nil, true)
	child.type_keys("<CR>")
	wait(400)
	eq(text():find("Owner", 1, true) == nil, true)
end

T["rows grow in and shrink out"] = function()
	run(recipe("Rows that come and go"))
	child.type_keys("a")
	wait(400)
	eq(child.lua_get("screen_text()"):find("item 4", 1, true) ~= nil, true)
	child.type_keys("d")
	wait(400)
	local text = child.lua_get("screen_text()")
	eq(text:find("apples", 1, true) == nil, true)
	eq(text:find("bread", 1, true) ~= nil, true)
end

T["the toast slides in, goes, and its timer stops on q"] = function()
	run(recipe("A toast that slides in"))
	child.type_keys("s")
	wait(400)
	eq(child.lua_get("screen_text()"):find("Saved", 1, true) ~= nil, true)
	wait(1900)
	eq(child.lua_get("screen_text()"):find("Saved", 1, true) == nil, true)
	child.type_keys("q")
	eq(child.lua_get("timers()"), 0)
end

T["the colors follow the colorscheme, and come back after one clears them"] = function()
	run(recipe("Colors from the colorscheme"))
	local function fg(group)
		return child.lua_get(
			([[vim.api.nvim_get_hl(0, { name = %q, link = false }).fg]]):format(group)
		)
	end
	eq(fg("MochiBuild.Accent"), fg("Function"))
	-- a colorscheme clears the groups of the user
	child.lua([[vim.cmd("highlight clear")]])
	eq(fg("MochiBuild.Accent"), vim.NIL)
	child.lua([[
		vim.api.nvim_set_hl(0, "Function", { fg = 0xff0000 })
		vim.api.nvim_exec_autocmds("ColorScheme", {})
	]])
	eq(fg("MochiBuild.Accent"), 0xff0000)
end

-- What the skill names must exist and be public, or an agent calls what is
-- not there, or what the next release takes away.
local SKILL_TEXT = { "scripts/skill.md", "docs/recipes.md" }

T["every view method the skill names is public"] = function()
	local source = read("lua/mochi/view/init.lua")
	for _, path in ipairs(SKILL_TEXT) do
		for name in read(path):gmatch("view:([%w_]+)%(") do
			local head = source:match("\n([^\n]*\n[^\n]*\n[^\n]*)\nfunction M:" .. name .. "%(")
			MiniTest.expect.no_equality(
				head,
				nil,
				("%s names view:%s, which is not a method"):format(path, name)
			)
			eq(
				head:find("@package", 1, true),
				nil,
				("%s names view:%s, which is internal"):format(path, name)
			)
		end
	end
end

T["every command the skill names exists"] = function()
	local commands = require("mochi.cmd").commands
	for _, path in ipairs(SKILL_TEXT) do
		local text = read(path)
		eq(
			text:match(":Mochi%a+"),
			nil,
			path .. " names a :Mochi... command; they are :Mochi <name>"
		)
		for name in text:gmatch(":Mochi ([%w_]+)") do
			MiniTest.expect.no_equality(commands[name], nil, path .. " names :Mochi " .. name)
		end
	end
end

T["a reactive helper that is not on m is an error, as the skill says"] = function()
	eq(child.lua_get([[pcall(function() return require("mochi").scope end)]]), false)
	eq(child.lua_get([[type(require("mochi.reactive").scope)]]), "function")
	eq(child.lua_get([[type(require("mochi.reactive").dispose)]]), "function")
end

T["the build script the skill tells agents to run is there"] = function()
	eq(vim.fn.filereadable("build.lua"), 1)
	MiniTest.expect.no_equality(read("scripts/skill.md"):find("nvim -l build.lua", 1, true), nil)
end

return T
