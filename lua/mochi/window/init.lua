-- Adapted from folke/snacks.nvim (https://github.com/folke/snacks.nvim),
-- licensed under the Apache License, Version 2.0, with modifications.

---@diagnostic disable: invisible -- part of mochi.nvim, it uses what is internal to it
local styles = require("mochi.window.styles")

---@class mochi.window
---@field id number unique to this window object, kept while it closes and opens again
---@field buf? number the buffer it shows, while there is one
---@field package scratch_buf? number
---@field win? number the Neovim window, while it is open
---@field opts mochi.window.config what it was made with
---@field package augroup? number
---@field package backdrop? mochi.window
---@field package keys mochi.window.Keys[]
---@field package events { event: string|string[], opts: mochi.window.Event, id?: integer }[]
---@field package meta table<string, any>
---@field package closed? boolean
---@overload fun(opts?: mochi.window.config|{}): mochi.window
local M = Mochi.object()

---@class mochi.window.Keys: vim.api.keyset.keymap
---@field [1]? string the key
---@field [2]? string|string[]|fun(self: mochi.window): string? what it does: keys, the name of an action, or a function
---@field mode? string|string[] modes, normal by default

---@class mochi.window.Event: vim.api.keyset.create_autocmd
---@field buf? true only for the window's buffer
---@field win? true only for the window
---@field callback? fun(self: mochi.window, ev:vim.api.keyset.create_autocmd.callback_args):boolean? return true to remove it

---@class mochi.window.Backdrop
---@field bg? string color, black by default
---@field blend? number how see-through from 0 to 100, 60 by default
---@field transparent? boolean defaults to true
---@field win? mochi.window.config overrides the backdrop window config

---@class mochi.window.Dim
---@field width number width of the window, without borders
---@field height number height of the window, without borders
---@field row number row of the window (0-indexed)
---@field col number column of the window (0-indexed)
---@field border? boolean whether the window has a border

--- Runs for a key mapped to the action. Returning something stops the actions
--- mapped after it; a string is what the key does then.
---@alias mochi.window.Action.fn fun(self: mochi.window):(boolean|string?)
--- An action, or its function alone.
---@alias mochi.window.Action.spec mochi.window.Action|mochi.window.Action.fn
---@class mochi.window.Action
---@field action mochi.window.Action.fn what it does
---@field desc? string description of the keys mapped to it

---@class mochi.window.config: vim.api.keyset.win_config
---@field style? string a preset of options to start from, as `"minimal"`; these options go over it
---@field show? boolean open at once, true by default; `show()` opens it later
---@field height? number|fun(self:mochi.window):number rows, a fraction of the editor below 1, or 0 for all of it: 0.9 for a float by default, 0.4 for a split
---@field width? number|fun(self:mochi.window):number columns, a fraction of the editor below 1, or 0 for all of it: 0.9 for a float by default, 0.4 for a split
---@field min_height? number the fewest rows it takes
---@field max_height? number the most rows it takes
---@field min_width? number the fewest columns it takes
---@field max_width? number the most columns it takes
---@field col? number|fun(self:mochi.window):number column of a float: cells from the left, a fraction of the editor below 1, or cells from the right when negative; centered by default
---@field row? number|fun(self:mochi.window):number row of a float: cells from the top, a fraction of the editor below 1, or cells from the bottom when negative; centered by default
---@field minimal? boolean no number column, sign column, cursorline, folds, wrap or `~` lines; true by default
---@field position? "float"|"bottom"|"top"|"left"|"right"|"current" a float, a split along that side, or the current window; "float" by default
---@field border? "none"|"top"|"right"|"bottom"|"left"|"hpad"|"vpad"|"rounded"|"single"|"double"|"solid"|"shadow"|string[]|false as Neovim takes it, or one side alone; `hpad` and `vpad` are a blank column on each side or a blank row above and below
---@field buf? number a buffer to show, instead of a scratch buffer of its own
---@field file? string a file to show, instead of a scratch buffer of its own
---@field enter? boolean make it the current window when it opens, true by default
---@field backdrop? number|false|mochi.window.Backdrop a dark layer under a float: how see-through from 0 to 100, 60 by default, or its options
---@field dim? boolean|number dims everything under the window, floats included: `true`, or how dark from 0 to 1; over `backdrop`
---@field wo? vim.wo|{} window options, as `vim.wo`
---@field bo? vim.bo|{} buffer options, as `vim.bo`
---@field b? table<string, any> buffer variables, as `vim.b`
---@field w? table<string, any> window variables, as `vim.w`
---@field ft? string filetype to highlight the text as, for a buffer that has none
---@field scratch_ft? string filetype of its scratch buffer
---@field keys? table<string, false|string|fun(self: mochi.window)|mochi.window.Keys> keys of its buffer, by key; `q` closes it unless set to `false`
---@field on_buf? fun(self: mochi.window) called each time it opens, once its buffer is set up and before the window
---@field on_win? fun(self: mochi.window) called each time it opens
---@field on_close? fun(self: mochi.window) called once it has closed
---@field fixbuf? boolean keep other buffers out of it, true by default
---@field text? string|string[]|fun():(string[]|string) lines its buffer starts with
---@field actions? table<string, mochi.window.Action.spec> named actions, for `keys` to name
---@field resize? boolean size it again when the editor changes size, true by default

local SCROLL_UP, SCROLL_DOWN = Mochi.util.keycode("<c-u>"), Mochi.util.keycode("<c-d>")

local split_commands = {
	editor = {
		top = "topleft",
		right = "vertical botright",
		bottom = "botright",
		left = "vertical topleft",
	},
	win = {
		top = "aboveleft",
		right = "vertical rightbelow",
		bottom = "belowright",
		left = "vertical leftabove",
	},
}

local win_opts = {
	"anchor",
	"border",
	"bufpos",
	"col",
	"external",
	"fixed",
	"focusable",
	"footer",
	"footer_pos",
	"height",
	"hide",
	"noautocmd",
	"relative",
	"row",
	"style",
	"title",
	"title_pos",
	"width",
	"win",
	"zindex",
}

---@type table<string, string[]>
local borders = {
	left = { "", "", "", "", "", "", "", "│" },
	right = { "", "", "", "│", "", "", "", "" },
	top = { "", "─", "", "", "", "", "", "" },
	bottom = { "", "", "", "", "", "─", "", "" },
	hpad = { "", "", "", " ", "", "", "", " " },
	vpad = { "", " ", "", "", "", " ", "", "" },
}

Mochi.util.set_hl({
	Backdrop = { bg = "#000000" },
	Normal = "NormalFloat",
	NormalNC = "NormalFloat",
	WinBar = "Title",
	WinBarNC = "MochiWinBar",
	WinKey = "Keyword",
	WinKeySep = "NonText",
	WinKeyDesc = "Function",
}, { prefix = "Mochi", default = true })
Mochi.util.shared_theme()

local id = 0
local event_stack = {} ---@type string[]

--@private
---@param ...? mochi.window.config|string|{}
---@return mochi.window.config
---@package
function M.resolve(...)
	local done = {} ---@type table<string, boolean>
	local merge = {} ---@type mochi.window.config[]
	local stack = {}
	for i = 1, select("#", ...) do
		local next = select(i, ...) ---@type mochi.window.config|string?
		if next then
			table.insert(stack, next)
		end
	end
	while #stack > 0 do
		local next = table.remove(stack)
		next = type(next) == "string" and styles[next] or next
		---@cast next mochi.window.config?
		if next and type(next) == "table" then
			table.insert(merge, 1, next)
			if next.style and not done[next.style] then
				done[next.style] = true
				table.insert(stack, next.style)
			end
		end
	end
	local ret = #merge == 0 and {}
		or #merge == 1 and merge[1]
		or vim.tbl_deep_extend("force", {}, unpack(merge))
	ret.style = nil
	return ret
end

--- A window: `Mochi.window(opts)`. A float in the middle of the editor unless
--- `position` says otherwise, shown at once unless `show = false`, with a
--- scratch buffer of its own unless given `buf` or `file`.
---@param opts? mochi.window.config|table
function M:new(opts)
	id = id + 1
	self.id = id
	self.meta = {}
	opts = M.resolve(styles.default, opts)
	if opts.minimal then
		opts = M.resolve("minimal", opts)
	end

	if opts.position == "float" then
		opts = M.resolve("float", opts)
	else
		opts = M.resolve("split", opts)
		local vertical = opts.position == "left" or opts.position == "right"
		opts.wo.winfixheight = not vertical
		opts.wo.winfixwidth = vertical
	end
	if opts.relative == "win" then
		opts.win = opts.win or vim.api.nvim_get_current_win()
	end

	self.keys = {}
	self.events = {}
	local done = {} ---@type table<string, mochi.window.Keys>
	for key, spec in pairs(opts.keys) do
		if spec then
			if type(spec) == "string" then
				spec = { key, spec, desc = spec }
			elseif type(spec) == "function" then
				spec = { key, spec }
			elseif type(spec) == "table" and spec[1] and not spec[2] then
				spec = vim.deepcopy(spec) -- deepcopy just in case
				spec[1], spec[2] = key, spec[1]
			end
			---@cast spec mochi.window.Keys
			local lhs = Mochi.util.normkey(spec[1] or "")
			local mode = type(spec.mode) == "table" and spec.mode or { spec.mode or "n" }
			---@cast mode string[]
			mode = #mode == 0 and { "n" } or mode
			for _, m in ipairs(mode) do
				local k = m .. ":" .. lhs
				if done[k] then
					Mochi.log.warn(
						("# Duplicate key mapping for `%s` mode=%s (check case):\n```lua\n%s\n```\n```lua\n%s\n```"):format(
							lhs,
							m,
							vim.inspect(done[k]),
							vim.inspect(spec)
						)
					)
				end
				done[k] = spec
			end
			table.insert(self.keys, spec)
		end
	end

	self:on("WinClosed", self.on_close, { win = true })

	-- update window size when resizing
	self:on("VimResized", self.on_resize)

	---@cast opts mochi.window.config
	self.opts = opts
	if opts.show ~= false then
		self:show()
	end
end

---@package
function M:on_resize()
	if self.opts.resize ~= false then
		self:update()
	end
end

---@param actions string|string[]
---@return (fun(): boolean|string?) action, string? desc
---@package
function M:action(actions)
	actions = type(actions) == "string" and { actions } or actions
	---@cast actions string[]
	local desc = {} ---@type string[]
	for a, name in ipairs(actions) do
		desc[a] = name:gsub("_", " ")
		if self.opts.actions and self.opts.actions[name] then
			local action = self.opts.actions[name]
			desc[a] = type(action) == "table" and action.desc and action.desc or desc[a]
		end
	end
	return function()
		for _, name in ipairs(actions) do
			if self.opts.actions and self.opts.actions[name] then
				local a = self.opts.actions[name]
				local fn = type(a) == "function" and a or a.action
				local ret = fn(self)
				if ret then
					return type(ret) == "string" and ret or nil
				end
			elseif self[name] then
				self[name](self)
				return
			else
				return name
			end
		end
	end,
		table.concat(desc, ", ")
end

local function remove_entry(entries, entry)
	for i, value in ipairs(entries) do
		if value == entry then
			table.remove(entries, i)
			return
		end
	end
end

--- Calls `listener` every time the window opens.
---@param listener fun(self: mochi.window)
---@return function unsubscribe
function M:on_show(listener)
	self.show_listeners = self.show_listeners or {}
	local registration = { callback = listener }
	table.insert(self.show_listeners, registration)
	return function()
		registration.callback = nil
		remove_entry(self.show_listeners, registration)
	end
end

--- Calls `cb` on an autocommand event, for the buffer with `opts.buf` or the
--- window with `opts.win`, as long as the window lives; set again each time it
--- opens. Returns a function that removes it.
---@param event string|string[]
---@param cb fun(self: mochi.window, ev:vim.api.keyset.create_autocmd.callback_args):boolean?
---@param opts? mochi.window.Event
---@return function unsubscribe
function M:on(event, cb, opts)
	local registration =
		{ event = event, opts = vim.tbl_extend("force", opts or {}, { callback = cb }) }
	table.insert(self.events, registration)
	if self:valid() then
		registration.id = self:_on(event, registration.opts)
	end
	return function()
		remove_entry(self.events, registration)
		if registration.id then
			pcall(vim.api.nvim_del_autocmd, registration.id)
			registration.id = nil
		end
	end
end

---@param event string|string[]
---@package
---@param opts mochi.window.Event
function M:_on(event, opts)
	local event_opts = {} ---@type vim.api.keyset.create_autocmd
	local skip = { "buf", "win", "event" }
	for k, v in pairs(opts) do
		if not vim.tbl_contains(skip, k) then
			event_opts[k] = v
		end
	end
	event_opts.group = event_opts.group or self.augroup
	event_opts.callback = function(ev)
		table.insert(event_stack, ev.event)
		local ok, err = pcall(opts.callback, self, ev)
		table.remove(event_stack)
		return not ok and error(err) or err
	end
	if event_opts.pattern or event_opts.buffer then
	-- don't alter the pattern or buffer
	elseif opts.win then
		event_opts.pattern = self.win .. ""
	elseif opts.buf then
		event_opts.buffer = self.buf
	end

	return vim.api.nvim_create_autocmd(event, event_opts)
end

--- Makes it the current window.
function M:focus()
	if self:valid() then
		vim.api.nvim_set_current_win(self.win)
	end
end

--- Draws the window now, rather than when Neovim next gets round to it.
function M:redraw()
	if vim.api.nvim__redraw then
		vim.api.nvim__redraw({ win = self.win, valid = false, flush = true, cursor = false })
	else
		vim.cmd("redraw")
	end
end

--- Closes it for good: its keys and events go with it.
function M:destroy()
	self:close()
	self.events = {}
	self.keys = {}
	self.meta = {}
end

--- Closes the window, and wipes its scratch buffer unless `buf = false`.
--- `show` opens it again.
---@param opts? { buf?: boolean }
function M:close(opts)
	opts = opts or {}
	local wipe = opts.buf ~= false and self.buf == self.scratch_buf

	local win = self.win
	local buf = wipe and self.buf
	local scratch_buf = self.scratch_buf ~= self.buf and self.scratch_buf or nil
	self:on_close()

	self.win = nil
	self.scratch_buf = nil
	if buf then
		self.buf = nil
	end

	local close = function()
		if win and vim.api.nvim_win_is_valid(win) then
			local ok, err = pcall(vim.api.nvim_win_close, win, true)
			if not ok and (err and err:find("E444")) then
				-- last window, so creat a split and close it again
				vim.cmd("silent! vsplit")
				pcall(vim.api.nvim_win_close, win, true)
			elseif not ok then
				error(err)
			end
		end
		if buf and vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
		if scratch_buf and vim.api.nvim_buf_is_valid(scratch_buf) then
			vim.api.nvim_buf_delete(scratch_buf, { force = true })
		end
		if self.augroup then
			pcall(vim.api.nvim_del_augroup_by_id, self.augroup)
			self.augroup = nil
		end
	end
	local retries = 0
	local try_close ---@type fun()
	try_close = function()
		local ok, err = pcall(close)
		if ok or not err then
			return
		end

		-- command window is open
		if err:find("E11") then
			vim.defer_fn(try_close, 200)
			return
		end

		-- text lock
		if err:find("E565") and retries < 20 then
			retries = retries + 1
			vim.defer_fn(try_close, 50)
			return
		end

		if not ok then
			Mochi.log.error("Failed to close window: " .. err)
		end
	end
	-- HACK: WinClosed is not recursive, so we need to schedule it
	-- if we're in a WinClosed event
	if vim.tbl_contains(event_stack, "WinClosed") or not pcall(close) then
		vim.schedule(try_close)
	end
end

--- Closes the window and keeps its buffer, for `show` to bring back as it was.
function M:hide()
	self:close({ buf = false })
	return self
end

--- Hides it when it shows, and shows it when it does not.
function M:toggle()
	if self:valid() then
		self:hide()
	else
		self:show()
	end
	return self
end

---@private
function M:open_buf()
	if self.buf and vim.api.nvim_buf_is_valid(self.buf) then
		-- keep existing buffer
		self.buf = self.buf
	elseif self.scratch_buf and vim.api.nvim_buf_is_valid(self.scratch_buf) then
		-- keep existing scratch buffer
		self.buf = self.scratch_buf
	elseif self.opts.file then
		self.buf = vim.fn.bufadd(self.opts.file)
		if not vim.api.nvim_buf_is_loaded(self.buf) then
			vim.bo[self.buf].readonly = true
			vim.bo[self.buf].swapfile = false
			vim.fn.bufload(self.buf)
			vim.bo[self.buf].modifiable = false
		end
	elseif self.opts.buf then
		self.buf = self.opts.buf
	else
		self:scratch()
	end
	return self.buf
end

---@package
function M:scratch()
	if self.buf == self.scratch_buf and self:buf_valid() then
		return
	end
	self.buf = vim.api.nvim_create_buf(false, true)
	vim.bo[self.buf].swapfile = false
	self.scratch_buf = self.buf
	local text = type(self.opts.text) == "function" and self.opts.text() or self.opts.text
	text = type(text) == "string" and vim.split(text, "\n") or text
	if text then
		---@cast text string[]
		vim.api.nvim_buf_set_lines(self.buf, 0, -1, false, text)
	end
	if not self.opts.bo.filetype then
		if self.opts.scratch_ft then
			vim.bo[self.buf].filetype = self.opts.scratch_ft
		else
			vim.bo[self.buf].filetype = "mochi_win"
		end
		vim.bo[self.buf].syntax = ""
	end
	if self:win_valid() then
		vim.api.nvim_win_set_buf(self.win, self.buf)
	end
end

---@private
function M:open_win()
	local relative = self.opts.relative or "editor"
	local position = self.opts.position or "float"
	local enter = self.opts.enter == nil or self.opts.enter or false
	if self.opts.focusable == false then
		enter = false
	end
	local opts = self:win_opts()
	if position == "float" then
		self.win = vim.api.nvim_open_win(self.buf, enter, opts)
	elseif position == "current" then
		self.win = vim.api.nvim_get_current_win()
	else
		local parent = self.opts.win or 0
		local vertical = position == "left" or position == "right"
		if parent == 0 then
			for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
				if
					vim.w[win].mochi_win
					and vim.w[win].mochi_win.relative == relative
					and vim.w[win].mochi_win.position == position
				then
					parent = win
					relative = "win"
					position = vertical and "bottom" or "right"
					vertical = not vertical
					break
				end
			end
		end
		local cmd = split_commands[relative][position]
		local size = vertical and opts.width or opts.height
		vim.api.nvim_win_call(parent, function()
			vim.cmd("silent noswapfile " .. cmd .. " " .. size .. "split")
			vim.api.nvim_win_set_buf(0, self.buf)
			self.win = vim.api.nvim_get_current_win()
		end)
		if enter then
			vim.api.nvim_set_current_win(self.win)
		end
		vim.schedule(function()
			self:equalize()
		end)
	end
	vim.w[self.win].mochi_win = {
		id = self.id,
		position = self.opts.position,
		relative = self.opts.relative,
		parent = self.opts.win,
	}
end

---@private
function M:equalize()
	if self:is_floating() then
		return
	end
	local all = vim.tbl_filter(function(win)
		return vim.w[win].mochi_win
			and vim.w[win].mochi_win.relative == self.opts.relative
			and vim.w[win].mochi_win.position == self.opts.position
			and vim.w[win].mochi_win.parent == self.opts.win
	end, vim.api.nvim_tabpage_list_wins(0))
	if #all <= 1 then
		return
	end
	local vertical = self.opts.position == "left" or self.opts.position == "right"
	local parent_size = self:parent_size()[vertical and "height" or "width"]
	local size = math.floor(parent_size / #all)
	for _, win in ipairs(all) do
		vim.api.nvim_win_call(win, function()
			vim.cmd(("%s resize %s"):format(vertical and "horizontal" or "vertical", size))
		end)
	end
end

--- Applies `opts` again, after changing them: buffer and window options, and
--- for a float its size and place.
function M:update()
	if self:valid() then
		Mochi.util.bo(self.buf, self.opts.bo)
		Mochi.util.wo(self.win, self.opts.wo)
		if self:is_floating() then
			local opts = self:win_opts()
			opts.noautocmd = nil
			vim.api.nvim_win_set_config(self.win, opts)
		end
	end
end

---@package
function M:on_current_tab()
	return self:win_valid()
		and vim.api.nvim_get_current_tabpage() == vim.api.nvim_win_get_tabpage(self.win)
end

--- Opens the window, or applies `opts` again when it is open.
function M:show()
	if self:valid() then
		self:update()
		return self
	end
	self.augroup = vim.api.nvim_create_augroup("mochi_win_" .. self.id, { clear = true })

	self:open_buf()

	-- buffer local variables
	for k, v in pairs(self.opts.b or {}) do
		vim.b[self.buf][k] = v
	end

	-- OPTIM: prevent treesitter or syntax highlighting to attach on FileType if it's not already enabled
	local optim_hl = not vim.b[self.buf].ts_highlight and vim.bo[self.buf].syntax == ""
	vim.b[self.buf].ts_highlight = optim_hl or vim.b[self.buf].ts_highlight
	Mochi.util.bo(self.buf, self.opts.bo)
	vim.b[self.buf].ts_highlight = not optim_hl and vim.b[self.buf].ts_highlight or nil

	if self.opts.on_buf then
		self.opts.on_buf(self)
	end

	self:open_win()
	self.closed = false
	-- window local variables
	for k, v in pairs(self.opts.w or {}) do
		vim.w[self.win][k] = v
	end
	if Mochi.util.is_transparent() then
		self.opts.wo.winblend = 0
	end
	Mochi.util.wo(self.win, self.opts.wo)
	if self.opts.on_win then
		self.opts.on_win(self)
	end

	for _, registration in ipairs(vim.list_slice(self.show_listeners or {})) do
		if registration.callback then
			registration.callback(self)
		end
	end

	-- syntax highlighting
	local ft = self.opts.ft or vim.bo[self.buf].filetype
	if
		ft
		and not ft:find("^mochi_")
		and not vim.b[self.buf].ts_highlight
		and vim.bo[self.buf].syntax == ""
	then
		local lang = vim.treesitter.language.get_lang(ft)
		if not (lang and pcall(vim.treesitter.start, self.buf, lang)) then
			vim.bo[self.buf].syntax = ft
		end
	end

	for _, event in ipairs(self.events) do
		if event.id then
			pcall(vim.api.nvim_del_autocmd, event.id)
		end
		event.id = self:_on(event.event, event.opts)
	end

	-- swap buffers when opening a new buffer in the same window
	vim.api.nvim_create_autocmd("BufWinEnter", {
		group = self.augroup,
		nested = true,
		callback = function()
			return self:fixbuf()
		end,
	})

	self:_map()
	self:drop()

	return self
end

---@package
function M:fixbuf()
	-- window closes, so delete the autocmd
	if not self:win_valid() then
		return true
	end

	if not self:on_current_tab() then
		return
	end

	local buf = vim.api.nvim_win_get_buf(self.win)

	-- same buffer
	if buf == self.buf then
		return
	end

	-- don't swap if fixbuf is disabled
	if self.opts.fixbuf == false then
		self.buf = buf
		-- update window options
		Mochi.util.wo(self.win, self.opts.wo)
		return
	end

	-- another buffer was opened in this window
	-- find another window to swap with
	local main ---@type number?
	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
		local win_buf = vim.api.nvim_win_get_buf(win)
		local is_float = vim.api.nvim_win_get_config(win).zindex ~= nil
		if win ~= self.win and not is_float then
			if
				vim.bo[win_buf].buftype == ""
				or vim.b[win_buf].mochi_main
				or vim.w[win].mochi_main
			then
				main = win
				break
			end
		end
	end

	if main then
		vim.api.nvim_win_set_buf(self.win, self.buf)
		vim.api.nvim_win_set_buf(main, buf)
		vim.api.nvim_set_current_win(main)
		vim.cmd.stopinsert()
	else
		-- no main window found, so close this window
		vim.api.nvim_win_set_buf(self.win, self.buf)
		vim.schedule(function()
			vim.cmd.stopinsert()
			vim.cmd("sbuffer " .. buf)
			if self.win and vim.api.nvim_win_is_valid(self.win) then
				vim.api.nvim_win_close(self.win, true)
			end
		end)
	end
end

--- Maps a key in the window's buffer, kept when the buffer changes. `rhs` can
--- be the name of one of `opts.actions`.
---@param mode string|string[]
---@param lhs string
---@param rhs string|string[]|fun(self: mochi.window): string?
---@param opts? vim.api.keyset.keymap
function M:map(mode, lhs, rhs, opts)
	opts = opts or {}

	---@cast opts mochi.window.Keys
	opts.mode = mode
	opts[1] = lhs
	opts[2] = rhs

	table.insert(self.keys, opts)
	if self:buf_valid() then
		return self:_keymap_set(opts)
	end
end

--- Removes a key set with `map`.
---@param mode string
---@param lhs string
---@param opts? vim.keymap.del.Opts
function M:unmap(mode, lhs, opts)
	for i, spec in ipairs(self.keys) do
		if spec[1] == lhs and (not mode or spec.mode == mode) then
			table.remove(self.keys, i)
			break
		end
	end
	if self:buf_valid() then
		vim.keymap.del(mode, lhs, vim.tbl_extend("keep", opts or {}, { buffer = self.buf }))
	end
end

---@package
function M:_keymap_set(spec)
	local opts = vim.deepcopy(spec)
	opts[1] = nil
	opts[2] = nil
	opts.mode = nil
	-- `buffer`, not `buf`, which only Neovim 0.13 and later know.
	---@diagnostic disable-next-line: cast-type-mismatch
	---@cast opts vim.keymap.set.Opts|{ buffer?: integer }
	opts.buffer = self.buf
	opts.nowait = true
	local rhs = spec[2]
	local is_action = type(rhs) == "string" or type(rhs) == "table"
	if is_action then
		local desc = spec.desc
		---@cast rhs string|string[]
		rhs, desc = self:action(rhs)
		opts.desc = opts.desc or desc
	else
		rhs = function()
			return spec[2](self)
		end
	end
	spec.desc = spec.desc or opts.desc
	---@cast spec mochi.window.Keys
	spec.mode = spec.mode or "n"
	vim.keymap.set(spec.mode, spec[1], rhs, opts)

	return function()
		-- easly unmap the key
		self:unmap(spec.mode, spec[1], opts)
	end
end

---@private
function M:_map()
	if not self:buf_valid() then
		return
	end
	for _, spec in pairs(self.keys) do
		self:_keymap_set(spec)
	end
end

---@private
function M:on_close()
	-- close the backdrop
	if self.backdrop then
		self.backdrop:close()
		self.backdrop = nil
	end
	self:undim()
	if self.closed then
		return
	end
	self.closed = true
	if self.opts.on_close then
		self.opts.on_close(self)
	end
	-- Go back to the previous window when closing,
	-- and it's the current window
	if vim.api.nvim_get_current_win() == self.win then
		pcall(vim.cmd.wincmd, "p")
	end
end

--- Windows dimming the floats under them, oldest first.
local dimmers = {} ---@type mochi.window[]

--- The namespace each dimmed float had of its own, such as the one its
--- `winhighlight` makes, to give back once nothing dims it any more.
local own_namespaces = {} ---@type table<integer, integer>

--- Gives the floats this window dimmed their colors back, or the dimming of
--- another popup still over them, whichever order the popups close in.
function M:undim()
	if not self.dimmed then
		return
	end
	for i, other in ipairs(dimmers) do
		if other == self then
			table.remove(dimmers, i)
			break
		end
	end

	for win in pairs(self.dimmed) do
		local ns
		for i = #dimmers, 1, -1 do
			ns = dimmers[i].dimmed[win]
			if ns then
				break
			end
		end
		if not ns then
			-- -1 when it never had one.
			ns = math.max(own_namespaces[win] or 0, 0)
			own_namespaces[win] = nil
		end
		if vim.api.nvim_win_is_valid(win) then
			vim.api.nvim_win_set_hl_ns(win, ns)
		end
	end
	self.dimmed, self.dim_ns = nil, nil
end

--- A highlight namespace with every group as it is, only darker: `brightness`
--- of each color, which is what a black backdrop of that opacity leaves.
---
--- With `source`, the namespace of a window, its groups are dimmed instead of
--- the global ones of the same name. That is how `winhighlight` keeps coloring
--- a window while it is dimmed.
---@param brightness number
---@param source? integer
---@return integer
---@package
function M.dim_namespace(brightness, source)
	local own = source and source > 0 and vim.api.nvim_get_hl(source, {}) or {}
	local name = "mochi_dim_" .. math.floor(brightness * 100)
	if next(own) then
		name = name .. "_" .. vim.fn.sha256(vim.inspect(own)):sub(1, 16)
	end
	local ns = vim.api.nvim_create_namespace(name)

	local function dim(color)
		if not color then
			return nil
		end
		local r, g, b = math.floor(color / 65536) % 256, math.floor(color / 256) % 256, color % 256
		return math.floor(r * brightness) * 65536
			+ math.floor(g * brightness) * 256
			+ math.floor(b * brightness)
	end
	local function set(group, definition)
		definition.fg, definition.bg, definition.sp =
			dim(definition.fg), dim(definition.bg), dim(definition.sp)
		definition.default = nil
		pcall(vim.api.nvim_set_hl, ns, group, definition)
	end

	for group in pairs(vim.api.nvim_get_hl(0, {})) do
		local definition = vim.api.nvim_get_hl(0, { name = group, link = false })
		-- An empty group stays out: in a namespace it would be a group with no
		-- colors, while the global one means the colors of another. An empty
		-- `NormalNC` would draw every window but the current one in the
		-- default colors, rather than in those of its `Normal`, dimmed.
		if not own[group] and next(definition) then
			set(group, definition)
		end
	end
	for group, definition in pairs(own) do
		local shown = definition.link
				and vim.api.nvim_get_hl(0, { name = definition.link, link = false })
			or vim.deepcopy(definition)
		-- A color the group leaves out comes from the global one, as on screen:
		-- `NormalFloat` without a foreground draws with that of `Normal`.
		local global = vim.api.nvim_get_hl(0, { name = group, link = false })
		shown.fg, shown.bg = shown.fg or global.fg, shown.bg or global.bg
		set(group, shown)
	end
	return ns
end

--- Whether it is open as a float.
---@return boolean
function M:is_floating()
	return self:valid() and vim.api.nvim_win_get_config(self.win).zindex ~= nil
end

---@private
function M:drop()
	if self.backdrop then
		self.backdrop:close()
		self.backdrop = nil
	end
	local backdrop = self.opts.backdrop
	-- `dim = true`, or how dark from 0 to 1, says the same in plainer words.
	local dim = self.opts.dim
	if dim ~= nil then
		backdrop = dim == true and 60 or dim and math.floor((1 - dim) * 100 + 0.5) or false
	end
	if not backdrop then
		return
	end
	backdrop = type(backdrop) == "number" and { blend = backdrop } or backdrop
	backdrop = backdrop == true and {} or backdrop
	backdrop = vim.tbl_extend("force", { bg = "#000000", blend = 60, transparent = true }, backdrop)
	---@cast backdrop mochi.window.Backdrop

	if not vim.o.termguicolors or backdrop.blend == 100 or not self:is_floating() then
		return
	end

	-- A float only blends with the colors under it, which a transparent
	-- background does not have: what the terminal shows there is unknown. The
	-- windows under the popup dim through their highlights instead, the way
	-- floats always do, every window of the tab rather than only the floats.
	local see_through = Mochi.util.is_transparent() and backdrop.transparent

	local bg, winblend = backdrop.bg or "#000000", backdrop.blend
	if not backdrop.transparent then
		if Mochi.util.is_transparent() then
			bg = nil
		else
			bg = Mochi.util.blend(Mochi.util.color("Normal", "bg"), bg, winblend / 100)
		end
		winblend = 0
	end

	-- A blended float only blends with the windows of the grid, so laid over
	-- other floats it would hide them rather than dim them. It goes under every
	-- float instead, and the floats already open dim through a highlight
	-- namespace of their own. This one goes above all of them.
	local top, bottom = 0, math.huge
	local beneath = {} ---@type integer[] windows the popup dims
	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
		local config = vim.api.nvim_win_get_config(win)
		if win ~= self.win and config.relative ~= "" and config.zindex then
			top = math.max(top, config.zindex)
			bottom = math.min(bottom, config.zindex)
			beneath[#beneath + 1] = win
		elseif win ~= self.win and see_through then
			beneath[#beneath + 1] = win
		end
	end
	if self.opts.zindex <= top then
		self.opts.zindex = top + 1
		vim.api.nvim_win_set_config(self.win, { zindex = self.opts.zindex })
	end
	local under = math.max(math.min(bottom, self.opts.zindex) - 1, 1)

	-- As dark as the backdrop makes the grid: it lets `blend` of each color
	-- through. Each float keeps its own groups, which windows with the same
	-- ones share.
	local brightness = backdrop.blend / 100
	self:undim()
	self.dimmed, self.dim_ns = {}, M.dim_namespace(brightness)
	dimmers[#dimmers + 1] = self
	local made = {} ---@type table<integer, integer>
	for _, win in ipairs(beneath) do
		local own = own_namespaces[win]
		if own == nil then
			own = vim.api.nvim_get_hl_ns({ winid = win })
			own_namespaces[win] = own
		end
		made[own] = made[own] or (own > 0 and M.dim_namespace(brightness, own) or self.dim_ns)
		self.dimmed[win] = made[own]
		vim.api.nvim_win_set_hl_ns(win, made[own])
	end

	if see_through then
		return
	end

	local group = ("MochiBackdrop_%s"):format(bg and bg:sub(2) or "T")
	vim.api.nvim_set_hl(0, group, { bg = bg })

	self.backdrop = Mochi.window(M.resolve({
		enter = false,
		backdrop = false,
		relative = "editor",
		height = 0,
		width = 0,
		style = "minimal",
		border = "none",
		focusable = false,
		zindex = under,
		wo = {
			winhighlight = "Normal:" .. group,
			winblend = winblend,
			colorcolumn = "",
		},
		bo = {
			buftype = "nofile",
			filetype = "mochi_backdrop",
		},
	}, backdrop.win))
end

--- Line `line` of the buffer, from 1, or `""`.
---@param line integer
---@return string
function M:line(line)
	return self:lines(line, line)[1] or ""
end

--- Lines of the buffer, all of them by default.
---@param from? number 1-indexed, inclusive
---@param to? number 1-indexed, inclusive
---@return string[]
function M:lines(from, to)
	return self:buf_valid()
			and vim.api.nvim_buf_get_lines(self.buf, from and from - 1 or 0, to or -1, false)
		or {}
end

--- The same lines as `lines`, joined by "\n".
---@param from? number 1-indexed, inclusive
---@param to? number 1-indexed, inclusive
---@return string
function M:text(from, to)
	return table.concat(self:lines(from, to), "\n")
end

---@return { height: number, width: number }
---@package
function M:parent_size()
	return {
		height = self.opts.relative == "win" and vim.api.nvim_win_get_height(self.opts.win)
			or vim.o.lines,
		width = self.opts.relative == "win" and vim.api.nvim_win_get_width(self.opts.win)
			or vim.o.columns,
	}
end

---@private
function M:win_opts()
	local opts = {} ---@type vim.api.keyset.win_config
	for _, k in ipairs(win_opts) do
		opts[k] = self.opts[k]
	end

	opts.border = opts.border and (borders[opts.border] or opts.border) or "none"

	if opts.relative == "cursor" then
		self.opts.row = self.opts.row or 0
		self.opts.col = self.opts.col or 0
	end

	local dim = self:dim()
	opts.height, opts.width = dim.height, dim.width
	opts.row, opts.col = dim.row, dim.col

	if opts.title_pos and not opts.title then
		opts.title_pos = nil
	end
	if opts.footer_pos and not opts.footer then
		opts.footer_pos = nil
	end

	if vim.fn.has("nvim-0.10") == 0 then
		opts.footer, opts.footer_pos = nil, nil
	end

	if not self:has_border() then
		opts.title, opts.footer = nil, nil
		opts.title_pos, opts.footer_pos = nil, nil
	end
	return opts
end

--- Its size in cells, the border included.
---@return { height: number, width: number }
function M:size()
	local opts = self:win_opts()
	local height = opts.height
	local width = opts.width
	if self:has_border() then
		height = height + 2
		width = width + 2
	end
	return { height = height, width = width }
end

---@package
function M:has_border()
	return self.opts.border and self.opts.border ~= "" and self.opts.border ~= "none"
end

--- Calculate the size of the border
---@package
function M:border_size()
	-- The array specifies the eight
	-- chars building up the border in a clockwise fashion
	-- starting with the top-left corner.
	-- { "╔", "═" ,"╗", "║", "╝", "═", "╚", "║" }
	local border = self:has_border() and self.opts.border or { "" }
	border = type(border) == "string" and borders[border] or border
	border = type(border) == "string" and { "x" } or border
	assert(type(border) == "table", "Invalid border type")
	---@cast border string[]
	while #border < 8 do
		vim.list_extend(border, border)
	end
	-- remove border hl groups
	border = vim.tbl_map(function(b)
		return type(b) == "table" and b[1] or b
	end, border)
	local function size(from, to)
		for i = from, to do
			if border[i] ~= "" then
				return 1
			end
		end
		return 0
	end
	---@type { top: number, right: number, bottom: number, left: number }
	return {
		top = size(1, 3),
		right = size(3, 5),
		bottom = size(5, 7),
		left = math.max(size(7, 8), size(1, 1)),
	}
end

--- Whether its buffer still exists.
---@return boolean
function M:buf_valid()
	return self.buf and vim.api.nvim_buf_is_valid(self.buf)
end

--- Whether its window is open.
---@return boolean
function M:win_valid()
	return self.win and vim.api.nvim_win_is_valid(self.win)
end

--- Whether it is open and shows its own buffer.
---@return boolean
function M:valid()
	return self:win_valid() and self:buf_valid() and vim.api.nvim_win_get_buf(self.win) == self.buf
end

---@package
---@param parent? mochi.window.Dim
function M:dim(parent)
	parent = parent or self:parent_size()
	---@type mochi.window.Dim
	local ret = {
		height = 0,
		width = 0,
		col = 0,
		row = 0,
		border = self:has_border(),
	}

	---@param s? number|fun(win:mochi.window):number? size
	---@param ps number parent size
	local function size(s, ps, border_offset)
		s = type(s) == "function" and s(self) or s or 0
		---@cast s number
		if s == 0 then -- full size
			return ps - border_offset
		elseif s < 1 then -- relative size
			return math.floor(ps * s) - border_offset
		end
		return s
	end

	---@param p? number|fun(win:mochi.window):number? pos
	---@param s number size
	---@param ps number parent size
	local function pos(p, s, ps, border_from, border_to)
		p = type(p) == "function" and p(self) or p
		---@cast p number?
		if self.opts.relative == "cursor" then
			return p or 0
		end
		if not p then -- center
			return math.floor((ps - s) / 2) - border_from
		end
		---@cast p number
		if p < 0 then -- negative position
			return ps - s + p - border_from - border_to
		elseif p < 1 and p > 0 then -- relative position
			return math.floor(ps * p) + border_from
		end
		return p
	end

	local border = self:border_size()

	ret.height = size(self.opts.height, parent.height, border.top + border.bottom)
	ret.height = math.max(ret.height, self.opts.min_height or 0, 1)
	ret.height = math.min(ret.height, self.opts.max_height or ret.height, parent.height)
	ret.height = math.max(ret.height, 1)

	ret.width = size(self.opts.width, parent.width, border.left + border.right)
	ret.width = math.max(ret.width, self.opts.min_width or 0, 1)
	ret.width = math.min(ret.width, self.opts.max_width or ret.width, parent.width)
	ret.width = math.max(ret.width, 1)

	ret.row = pos(self.opts.row, ret.height, parent.height, border.top, border.bottom)
	ret.col = pos(self.opts.col, ret.width, parent.width, border.left, border.right)

	return ret
end

return M
