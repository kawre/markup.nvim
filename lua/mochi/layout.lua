-- Adapted from folke/snacks.nvim (https://github.com/folke/snacks.nvim),
-- licensed under the Apache License, Version 2.0, with modifications.

---@diagnostic disable: invisible -- part of mochi.nvim, it uses what is internal to it

---@class mochi.layout
---@field opts mochi.layout.config what it was made with
---@field root mochi.window the window of the outermost box, its border and title
---@field wins table<string, mochi.window|{enabled?:boolean, layout?:boolean}> the windows it lays out, by name
---@field package box_wins mochi.window[]
---@field package win_opts table<string, mochi.window.config>
---@field closed? boolean whether it has closed
---@field package split? boolean
---@field package screenpos number[]?
---@field package hiding? boolean hidden by `hide`, its windows still open
---@overload fun(opts: mochi.layout.config): mochi.layout
local M = Mochi.object()

M.meta = {
	desc = "Window layouts",
}

--- A window in a box, sized and placed by the window options it takes:
--- `width` and `height` in cells or as a fraction of the box, 0 for all of it.
---@class mochi.layout.window: mochi.window.config,{}
---@field package depth? number
---@field win string layout window name

--- Windows and boxes side by side or one above the other, in a window of its
--- own when it has a border or a title.
---@class mochi.layout.box: mochi.layout.window,{}
---@field box "horizontal" | "vertical" which way its children go
---@field package id? number
---@field [number] mochi.layout.window | mochi.layout.box children

---@alias mochi.layout.widget mochi.layout.window | mochi.layout.box a window or a box of a layout

---@class mochi.layout.config
---@field show? boolean show the layout on creation (default: true)
---@field wins table<string, mochi.window> windows to include in the layout
---@field layout mochi.layout.box layout definition
---@field fullscreen? boolean open in fullscreen
---@field hidden? string[] list of windows that will be excluded from the layout (but can be toggled)
---@field on_update? fun(layout: mochi.layout) after every time it lays the windows out
---@field on_update_pre? fun(layout: mochi.layout) before every time it lays the windows out
local defaults = {
	layout = {
		width = 0.6,
		height = 0.6,
		zindex = 50,
	},
}

--- Windows laid out in boxes: `Mochi.layout(opts)`. Each `win` in `layout`
--- names one of `wins`.
---@param opts mochi.layout.config
function M:new(opts)
	self.opts = vim.tbl_extend("force", defaults, opts)
	self.win_opts = {}
	self.wins = self.opts.wins or {}
	self.box_wins = {}

	local zindex = self.opts.layout.zindex or 50
	for _, win in ipairs(vim.api.nvim_list_wins()) do
		if vim.w[win].mochi_layout then
			local winc = vim.api.nvim_win_get_config(win)
			if winc.zindex and winc.zindex >= zindex then
				zindex = winc.zindex + 1
			end
		end
	end
	self.opts.layout.zindex = zindex + 2

	-- wrap the split layout in a vertical box
	-- this is needed since a simple split window can't have borders/titles
	if self.opts.layout.position and self.opts.layout.position ~= "float" then
		self.split = true
		local inner = self.opts.layout
		self.opts.layout = {
			zindex = 30,
			box = "vertical",
			position = inner.position,
			width = inner.width,
			height = inner.height,
			backdrop = inner.backdrop,
			inner,
		}
		inner.width, inner.height, inner.col, inner.row, inner.position = 0, 0, 0, 0, nil
	end

	-- assign ids to boxes and create box wins if needed
	local id = 1
	self:each(function(box, parent)
		box.depth = (parent and parent.depth + 1) or 0
		if box.box then
			---@cast box mochi.layout.box
			box.id, id = id, id + 1
			local has_border = box.border and box.border ~= "" and box.border ~= "none"
			local is_root = box.id == 1
			if is_root or has_border then
				local backdrop = false
				if is_root then
					backdrop = nil
				end
				self.box_wins[box.id] = Mochi.window(Mochi.window.resolve(box, {
					relative = is_root and (box.relative or "editor") or "win",
					focusable = false,
					enter = false,
					show = false,
					resize = false,
					noautocmd = true,
					backdrop = backdrop,
					zindex = (self.opts.layout.zindex or 50) + box.depth,
					bo = { filetype = "mochi_layout_box", buftype = "nofile" },
					w = { mochi_layout = true },
					border = box.border,
				}))
			end
		end
	end)
	self.root = self.box_wins[1]
	assert(self.root, "no root box found")

	for w, win in pairs(self.wins) do
		self.win_opts[w] = vim.deepcopy(win.opts)
		if win.opts.relative == "win" then
			win.layout = false
		end
	end

	-- close layout when any win is closed
	self.root:on("WinClosed", function(_, ev)
		if self.closed then
			return true
		end
		local wid = tonumber(ev.match)
		for _, win in pairs(self:get_wins()) do
			if win.win == wid then
				self:close()
				return true
			end
		end
	end)

	-- Placed again as the editor or its split resizes: at once, then at most
	-- once every `RESIZE_MS` while it keeps resizing, as when dragging an edge.
	local update
	update, self.stop_update = require("mochi.util").throttle(function()
		if not self.closed then
			self:update()
		end
	end, require("mochi.view").RESIZE_MS)

	self.root:on("WinResized", function(_, ev)
		if self.closed then
			return true
		end
		if not self.root:on_current_tab() then
			return
		end
		local sp = vim.fn.screenpos(self.root.win, 1, 1)
		if not vim.deep_equal(sp, self.screenpos) then
			self.screenpos = sp
			update()
		elseif vim.tbl_contains(vim.v.event.windows, self.root.win) then
			update()
		end
	end)

	-- update layout on VimResized
	self.root:on("VimResized", function()
		if not self.root:on_current_tab() then
			return
		end
		update()
	end)
	if self.opts.show ~= false then
		vim.schedule(function()
			self:show()
		end)
	end
end

--- Calls `cb` for every window and box in `layout`, or in `opts.box`, with
--- the box around it. `wins = false` or `boxes = false` leaves those out.
---@param cb fun(widget: mochi.layout.widget, parent?: mochi.layout.box)
---@param opts? { wins?: boolean, boxes?: boolean, box?: mochi.layout.box }
function M:each(cb, opts)
	opts = opts or {}
	---@param widget mochi.layout.widget
	---@param parent? mochi.layout.box
	local function _each(widget, parent)
		if widget.box then
			if opts.boxes ~= false then
				cb(widget, parent)
			end
			---@cast widget mochi.layout.box
			for _, child in ipairs(widget) do
				_each(child, widget)
			end
		elseif opts.wins ~= false then
			cb(widget, parent)
		end
	end
	_each(opts.box or self.opts.layout)
end

---@param win string
---@package
function M:needs_layout(win)
	local w = self.wins[win]
	return w and w.layout ~= false and not self:is_hidden(win)
end

--- Whether the window by that name is left out of the layout: see `toggle`.
---@param win string
---@return boolean
function M:is_hidden(win)
	return self.opts.hidden ~= nil and vim.tbl_contains(self.opts.hidden, win)
end

--- Takes the window by that name out of the layout, or puts it back, and lays
--- the rest out again. `enable` says which, the other of what it is by default.
---@param win string
---@param enable? boolean
---@param on_update? fun(enabled: boolean) called when the layout will be updated
function M:toggle(win, enable, on_update)
	self.opts.hidden = self.opts.hidden or {}
	local enabled = not self:is_hidden(win)
	if enable == nil then
		enable = not enabled
	end
	if enable == enabled then
		return
	end
	if enable then
		self.opts.hidden = vim.tbl_filter(function(w)
			return w ~= win
		end, self.opts.hidden)
	else
		table.insert(self.opts.hidden, win)
	end
	if on_update then
		on_update(enable)
	end
	self:update()
end

---@package
function M:update()
	if self.closed then
		return
	end
	vim.o.lazyredraw = true
	for _, win in pairs(self.wins) do
		win.enabled = false
	end
	local layout = vim.deepcopy(self.opts.layout)
	if self.opts.fullscreen then
		layout.width = 0
		layout.height = 0
		layout.col = 0
		layout.row = 0
	end
	if not self.root:valid() then
		self.root:show()
		self.screenpos = vim.fn.screenpos(self.root.win, 1, 1)
	end

	-- Calculate offsets for vertical splits
	local top, bottom = 0, 0
	local pos = self.opts.layout.position
	if pos and (pos == "left" or pos == "right") or self.opts.fullscreen then
		bottom = (vim.o.cmdheight + (vim.o.laststatus == 3 and 1 or 0)) or 0
		top = (
			vim.o.showtabline == 2 or (vim.o.showtabline == 1 and #vim.api.nvim_list_tabpages() > 1)
		)
				and 1
			or 0
	end
	self:update_box(layout, {
		col = 0,
		row = self.opts.fullscreen and self.split and top or 0, -- only needed for fullscreen splits
		width = vim.o.columns,
		height = vim.o.lines - top - bottom,
	})

	-- fix fullscreen float layouts
	if self.opts.fullscreen and not self.split then
		self.root.opts.row = self.root.opts.row + top
	end

	if self.opts.on_update_pre then
		self.opts.on_update_pre(self)
	end

	for _, win in pairs(self:get_wins()) do
		if win:valid() then
			-- update windows with eventignore=all
			-- to fix issues with syntax being reset
			local ei = vim.o.eventignore
			vim.o.eventignore = "all"
			win:update()
			vim.o.eventignore = ei
		else
			win:show()
		end
	end
	for w, win in pairs(self.wins) do
		if not self:is_enabled(w) and win:win_valid() then
			win:close()
		end
	end
	vim.o.lazyredraw = false
	if self.opts.on_update then
		self.opts.on_update(self)
	end
end

---@param box mochi.layout.box
---@param parent mochi.window.Dim
---@private
function M:update_box(box, parent)
	local size_main = box.box == "horizontal" and "width" or "height"
	local pos_main = box.box == "horizontal" and "col" or "row"
	local is_root = box.id == 1

	if not is_root then
		box.col = box.col or 0
		box.row = box.row or 0
	end

	local children = {} ---@type mochi.layout.widget[]
	for c, child in ipairs(box) do
		if not child.win or self:needs_layout(child.win) then
			children[#children + 1] = child
		end
		box[c] = nil
	end
	for c, child in ipairs(children) do
		box[c] = child
	end

	local dim, border = self:dim_box(box, parent)
	local orig_dim = vim.deepcopy(dim)
	if is_root then
		dim.col = parent.col
		dim.row = parent.row
	else
		dim.col = dim.col + border.left + parent.col
		dim.row = dim.row + border.top + parent.row
	end
	local free = vim.deepcopy(dim)

	local function size(child)
		return child[size_main] or 0
	end

	local dims = {} ---@type table<number, mochi.window.Dim>
	local flex = 0

	-- fixed
	for c, child in ipairs(box) do
		if size(child) > 0 then
			dims[c] = self:resolve(child, dim)
			free[size_main] = free[size_main] - dims[c][size_main]
		else
			flex = flex + 1
		end
	end

	-- flex
	local free_main = free[size_main]
	for c, child in ipairs(box) do
		if not dims[c] then
			free[size_main] = math.floor(free_main / flex)
			flex = flex - 1
			free_main = free_main - free[size_main]
			dims[c] = self:resolve(child, free)
		end
	end

	-- fix positions
	local offset = 0
	for c, child in ipairs(box) do
		dims[c][pos_main] = offset
		local wins = self:get_wins(child, { layout = true })
		for _, win in ipairs(wins) do
			win.opts[pos_main] = win.opts[pos_main] + offset
		end
		offset = offset + dims[c][size_main]
	end

	-- update box win
	local box_win = self.box_wins[box.id]
	if box_win then
		if not is_root then
			box_win.opts.win = self.root.win
		end
		box_win.opts.col = parent.col + orig_dim.col
		box_win.opts.row = parent.row + orig_dim.row
		box_win.opts.width = orig_dim.width
		box_win.opts.height = orig_dim.height
	end

	-- return outer dimensions
	orig_dim.width = orig_dim.width + border.left + border.right
	orig_dim.height = orig_dim.height + border.top + border.bottom
	return orig_dim
end

---@param widget? mochi.layout.widget
---@param opts? { layout: boolean }
---@package
function M:get_wins(widget, opts)
	opts = opts or {}
	local ret = {} ---@type mochi.window[]
	self:each(function(w)
		if w.box and self.box_wins[w.id] then
			table.insert(ret, self.box_wins[w.id])
		elseif w.win and self:is_enabled(w.win) then
			local win = self.wins[w.win]
			if not (opts.layout and win.layout == false) then
				table.insert(ret, self.wins[w.win])
			end
		end
	end, { box = widget })
	return ret
end

---@param widget mochi.layout.widget
---@param parent mochi.window.Dim
---@private
function M:resolve(widget, parent)
	if widget.box then
		---@cast widget mochi.layout.box
		return self:update_box(widget, parent)
	else
		assert(widget.win, "widget must have win or box")
		---@cast widget mochi.layout.window
		return self:update_win(widget, parent)
	end
end

---@param widget mochi.layout.box
---@param parent mochi.window.Dim
---@private
function M:dim_box(widget, parent)
	-- honor the actual window size for split layouts
	if not self.opts.fullscreen and widget.id == 1 and self.split and self.root:valid() then
		return {
			height = vim.api.nvim_win_get_height(self.root.win)
				- (vim.wo[self.root.win].winbar == "" and 0 or 1),
			width = vim.api.nvim_win_get_width(self.root.win),
			col = 0,
			row = 0,
		}, { left = 0, right = 0, top = 0, bottom = 0 }
	end
	local opts = vim.deepcopy(widget) --[[@as mochi.window.config]]
	-- adjust max width / height
	opts.max_width = math.min(parent.width, opts.max_width or parent.width)
	opts.max_height = math.min(parent.height, opts.max_height or parent.height)
	local fake_win = setmetatable({ opts = opts }, Mochi.window)
	local ret = fake_win:dim(parent)
	return ret, fake_win:border_size()
end

---@param win mochi.layout.window
---@param parent mochi.window.Dim
---@private
function M:update_win(win, parent)
	local w = self.wins[win.win]
	w.enabled = true
	assert(w, ("win %s not part of layout"):format(win.win))
	-- add win opts from layout
	w.opts = Mochi.config.merge(
		vim.deepcopy(self.win_opts[win.win] or {}),
		{
			width = 0,
			height = 0,
			enter = false,
		},
		win,
		{
			relative = "win",
			win = self.root.win,
			backdrop = false,
			resize = false,
			zindex = (self.opts.layout.zindex or 50) + win.depth + 1,
			w = { mochi_layout = true },
		}
	)
	-- fix fullscreen for splits
	if self.opts.fullscreen and self.split then
		w.opts.relative = "editor"
		w.opts.win = nil
	end
	-- adjust max width / height
	w.opts.max_width = math.max(math.min(parent.width, w.opts.max_width or parent.width), 1)
	w.opts.max_height = math.max(math.min(parent.height, w.opts.max_height or parent.height), 1)
	-- resolve width / height relative to parent box
	local dim = w:dim(parent)
	w.opts.width, w.opts.height = dim.width, dim.height
	local border = w:border_size()
	w.opts.col, w.opts.row = parent.col, parent.row
	dim.width = dim.width + border.left + border.right
	dim.height = dim.height + border.top + border.bottom
	return dim
end

--- Closes the layout and the windows of its boxes, and its own windows
--- unless `wins = false`, which go back to their own options.
---@param opts? { wins?: boolean }
function M:close(opts)
	if self.closed then
		return
	end
	opts = opts or {}
	self.closed = true
	if self.stop_update then
		self.stop_update()
	end
	for w, win in pairs(self.wins) do
		if opts.wins ~= false then
			win:destroy()
		end
		-- Windows go back to their own options, so another layout can use them.
		win.opts = self.win_opts[w]
	end
	for _, win in pairs(self.box_wins) do
		win:destroy()
	end
	vim.schedule(function()
		self.opts = nil
		self.root = nil
		self.wins = nil
		self.box_wins = nil
		self.win_opts = nil
	end)
end

--- Whether it is open.
function M:valid()
	return not self.closed and self.root:valid()
end

--- Whether the window by that name has a place in the layout now.
---@param w string
function M:is_enabled(w)
	return not self:is_hidden(w) and (self.wins[w].enabled or self.wins[w].layout == false)
end

---@package
---@param hide boolean
function M:set_hidden(hide)
	for _, win in ipairs(self:get_wins()) do
		if win:valid() then
			vim.api.nvim_win_set_config(win.win, { hide = hide })
			if win.backdrop and win.backdrop:valid() then
				vim.api.nvim_win_set_config(win.backdrop.win, { hide = hide })
			end
		end
	end
end

--- Hides its windows without closing them, for `show` to bring back.
function M:hide()
	self.hiding = true
	self:set_hidden(true)
end

--- Opens the layout, or brings it back after `hide`, laid out for the
--- editor as it is now.
function M:show()
	-- Hidden windows are still open, so `valid` alone would leave them hidden.
	if self:valid() and not self.hiding then
		return
	end
	if self.hiding then
		self.hiding = false
		self:set_hidden(false)
	end
	-- Laid out again, for an editor that may have changed size meanwhile.
	self:update()
end

return M
