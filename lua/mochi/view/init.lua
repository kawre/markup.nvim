--- Connects a window to the engine.
---
--- Effects record commands while they run. One commit per flush sends them to
--- the engine, and the patches that come back are the only buffer writes.

---@diagnostic disable: invisible -- part of mochi.nvim, it uses what is internal to it
local protocol = require("mochi.view.protocol")
local reactive = require("mochi.reactive")
local mount = require("mochi.view.mount")
local hl = require("mochi.view.hl")
local util = require("mochi.util")

local api = vim.api

---@class mochi.view.stats
---@field commands integer values sent in the last commit
---@field lines integer lines rewritten by the last commit
---@field layouts integer nodes the last commit laid out, rather than keeping their cached layout
---@field layout number ms
---@field paint number ms
---@field diff number ms
---@field engine number ms spent inside the engine call
---@field apply number ms spent writing the buffer

---@class mochi.view
---@field win mochi.window the window it draws into
---@field package stats mochi.view.stats
---@field package commands mochi.view.commands
---@field package devtool? boolean a view of the devkit's own, which `find` passes over
---@field package owner? mochi.reactive.owner what the last `render` mounted
---@field package committing? boolean whether the listeners after a commit are running
---@field package images table<integer, mochi.view.image> by the id of their element
---@field package input_ns integer
---@field package inputs mochi.view.input.instance[]
---@field package focused_input? mochi.view.input.instance
---@field package shadow_lines? string[]
---@field package commit_job fun()
---@overload fun(win: mochi.window, opts?: mochi.view.opts): mochi.view
local M = Mochi.object()

--- Context key that holds the view of the current component.
---@package
M.CONTEXT = "mochi.view"

local MARK = { end_col = 0, hl_group = "", hl_mode = "combine", hl_eol = true, ephemeral = true }

--- How often a window being resized, as when dragging its edge, is laid out
--- again: at once, then at most once in this many ms, and once more at the end.
---@package
M.RESIZE_MS = 40

-- When Neovim last drew the screen. It draws once its queue of events runs dry,
-- which a busy enough UI never lets happen: frames would keep coming and none
-- would show. Views then ask for the screen themselves.
local last_redraw = 0
api.nvim_set_decoration_provider(api.nvim_create_namespace("mochi_redraws"), {
	on_start = function()
		last_redraw = vim.uv.hrtime()
	end,
})

local ffi = require("ffi")
--- How the engine packs the highlights of a line: start, end and highlight.
local U32 = ffi.typeof("const uint32_t *")

--- Views by the buffer they write, for drawing their highlights.
local drawn = setmetatable({}, { __mode = "v" }) ---@type table<integer, mochi.view>

-- A frame rewrites hundreds of lines with thousands of highlights, of which a
-- window shows a few dozen. Placed on the buffer, each would cost a call on
-- every frame, seen or not. They are kept per line instead, and drawn as
-- Neovim draws each line, which it does again whenever the line changes.
api.nvim_set_decoration_provider(api.nvim_create_namespace("mochi_view_marks"), {
	on_win = function(_, _, buf)
		return drawn[buf] ~= nil
	end,
	on_line = function(_, _, buf, row)
		local view = drawn[buf]
		if
			view
			and view.focused_input
			and not view.focused_input.edit_win
			and view.focused_input.row == row
		then
			return
		end
		local marks = view and view.row_marks[row + 1]
		if not marks then
			return
		end
		local name, values = hl.name, ffi.cast(U32, marks)
		for j = 0, #marks / 4 - 1, 3 do
			MARK.end_col = values[j + 1]
			MARK.hl_group = name(values[j + 2])
			api.nvim_buf_set_extmark(buf, view.ns, row, values[j], MARK)
		end
	end,
})

--- The highlights drawn on the buffer, as `nvim_buf_get_extmarks` with
--- `details` would list them, for tests and tools.
---@return table[]
function M:highlights()
	local result = {}
	if not self.row_marks then
		return result
	end
	local name = hl.name
	for row = 1, self.row_count do
		local marks = self.row_marks[row]
		if marks then
			local line, values = {}, ffi.cast(U32, marks)
			for j = 0, #marks / 4 - 1, 3 do
				line[#line + 1] = {
					0,
					row - 1,
					values[j],
					-- Each is on the one row it starts on.
					{ end_row = row - 1, end_col = values[j + 1], hl_group = name(values[j + 2]) },
				}
			end
			-- In order of where they start, as Neovim lists them.
			for k, mark in ipairs(line) do
				mark[1] = k
			end
			table.sort(line, function(a, b)
				if a[3] ~= b[3] then
					return a[3] < b[3]
				end
				return a[1] < b[1]
			end)
			vim.list_extend(result, line)
		end
	end
	return result
end

--- Draws the screen if it has not been drawn for longer than a frame.
local function keep_drawing()
	local fps = Mochi.animate.fps
	local frame = fps == math.huge and 8 or math.max(1000 / fps, 8)
	if (vim.uv.hrtime() - last_redraw) / 1e6 > frame then
		last_redraw = vim.uv.hrtime()
		vim.cmd("redraw")
	end
end

---@class mochi.view.opts
---@field snap? boolean|"text" keep the cursor on interactive nodes, like a menu,
--- or with `"text"` on those and on text, like a document. Text under an element
--- with `snap = false` is passed over. Up and down keep to the column, and
--- sideways crosses to the box beside it, such as the next card of a grid; a
--- cursor on no node moves onto the nearest one in sight after every frame.
---@field hide_cursor? boolean hide the cursor in normal mode while in this window,
--- for views that show where it is by themselves
---@field press_key? string|string[]|false the keys that press what is under the
--- cursor, as a click does: `<CR>` unless set. Over anything without `on_press`
--- they do what they always do. `false` binds none.

--- A view that draws into `win`: `Mochi.view(win, opts)`. It shows nothing
--- until `render`.
---@param win mochi.window
---@param opts? mochi.view.opts
function M:new(win, opts)
	opts = opts or {}
	self.win = win
	self.snap = opts.snap
	self.snap_text = opts.snap == "text"
	self.hide_cursor = opts.hide_cursor
	Mochi.views[self] = true
	self.ns = api.nvim_create_namespace(("mochi_view_[%s]"):format(win.id))
	self.input_ns = api.nvim_create_namespace(("mochi_view_input_[%s]"):format(win.id))
	self.inputs = {}
	self.focused_input = nil ---@type mochi.view.input.instance?
	self.laid_width = self:width()
	self.engine = Mochi.core.create_engine(self.laid_width)
	self.commands = protocol.commands()
	self.handlers = {}
	self.clicks = {} ---@type table<integer, "single"|"double"|false>
	self.hover_handlers = {}
	self.images = {}
	self.key_stacks = {}
	self:bind_press(opts.press_key)
	self.commit_listeners = {}
	self.next_commit = {}
	self.fixed = {} ---@type mochi.view.fixed[]
	self.top_row = reactive.signal(0)
	self.width_cells = reactive.signal(self:width())
	self.height_cells = reactive.signal(self:height())
	self.stats = {
		commands = 0,
		lines = 0,
		layouts = 0,
		layout = 0,
		paint = 0,
		diff = 0,
		engine = 0,
		apply = 0,
	}
	self.last_id = protocol.ROOT
	self.commit_job = function()
		-- While animations move, what changes between their frames is drawn
		-- with the next one: a commit of its own would only take the time the
		-- frames need.
		if Mochi.animate.hold_for_frame(self.commit_job) then
			return
		end
		self:commit()
	end

	self.subscriptions = {}
	local function on(event, callback, options)
		table.insert(self.subscriptions, win:on(event, callback, options))
	end

	-- Dragging an edge resizes on every step, and each step laid out again would
	-- fall behind the mouse: the first is at once, the rest at most once every
	-- `RESIZE_MS`, and the last always.
	local resize, stop_resize = util.throttle(function()
		if self.destroyed or not win:valid() then
			return
		end
		self.height_cells(self:height())
		-- Laid out again whatever changed, which also keeps the scroll where
		-- it was when only the height did.
		self:sync_width(true)
		self:request_commit()
	end, M.RESIZE_MS)
	self.stop_resize = stop_resize
	on("WinResized", function()
		if win:valid() and vim.tbl_contains(vim.v.event.windows, win.win) then
			resize()
		end
	end, { pattern = "*" })
	-- The editor resized: a float sized to it changes too, and Neovim only says
	-- so with `WinResized` when it gets round to drawing, which a headless one
	-- never does.
	on("VimResized", function()
		resize()
	end, { pattern = "*" })

	if opts.hide_cursor then
		on("WinEnter", function()
			self:sync_cursor()
		end, { pattern = "*" })
	end

	on("WinScrolled", function()
		self:update_scroll()
		self:place_images()
	end, { pattern = "*" })

	-- Images are drawn on the screen, so anything that moves the window moves
	-- them, and a window out of sight takes them away.
	for _, event in ipairs({ "VimResized", "TabEnter", "WinClosed", "WinNew", "WinResized" }) do
		on(event, function()
			vim.schedule(function()
				self:place_images()
			end)
		end, { pattern = "*" })
	end

	if opts.snap == "text" then
		on("WinEnter", function()
			self:snap_cursor()
			self:update_hover()
		end, { buf = true })
	end

	on("CursorMoved", function()
		-- Held still, see `hold_cursor`: what moves under it is not the user.
		if self.held then
			return
		end
		if self.focused_input and self.focused_input:on_cursor_moved() then
			return
		end
		if opts.snap then
			self:snap_cursor()
		end
		self:update_hover()
	end, { buf = true })

	-- Snapping decides where the cursor sits, and `scrolloff` would push it off
	-- its node near an edge, which turns every scroll into a tug of war. Only
	-- this window gets 0, the global value stays.
	local function release_scrolloff()
		if opts.snap and win:win_valid() then
			for _, name in ipairs({ "scrolloff", "sidescrolloff" }) do
				-- Like `:setlocal`, since `vim.wo` would change the global value too.
				api.nvim_set_option_value(name, 0, { scope = "local", win = win.win })
			end
		end
	end
	release_scrolloff()

	-- A hidden window has no buffer yet, so the first frame waits for it.
	table.insert(
		self.subscriptions,
		win:on_show(function()
			release_scrolloff()
			self:attach()
		end)
	)
	if win:valid() then
		self:attach()
	end
end

--- Width to lay out at, which hidden windows can only estimate.
---@return integer
function M:width()
	return self.win:win_valid() and api.nvim_win_get_width(self.win.win) or vim.o.columns
end

--- Lays out for the window's width if it changed, or `always`, returning
--- whether it did.
---@param always? boolean
---@return boolean
---@package
function M:sync_width(always)
	local width = self:width()
	if width == self.laid_width and not always then
		return false
	end
	self.laid_width = width
	self.commands:resize(width)
	self.width_cells(width)
	self.height_cells(self:height())
	return true
end

--- Starts over from a blank buffer, which the engine's next frame then fills.
---@package
function M:attach()
	self.attached = true
	local buf = self.win.buf
	if buf and self.win:buf_valid() then
		if self.locked_buf ~= buf then
			self:restore_modifiable()
			self.locked_buf, self.was_modifiable = buf, vim.bo[buf].modifiable
		end
		if not self.focused_input then
			vim.bo[buf].modifiable = false
		end
	end
	self.engine:reset_frame()
	self:apply({ { 0, -1, lines = {}, marks = {} } })
	-- A view made before its window opens only now knows how wide it is.
	self:sync_width()
	self:request_commit()
end

---@package
function M:restore_modifiable()
	if self.locked_buf and api.nvim_buf_is_valid(self.locked_buf) then
		vim.bo[self.locked_buf].modifiable = self.was_modifiable
	end
	self.locked_buf, self.was_modifiable = nil, nil
end

--- Keeps the cursor on interactive nodes.
function M:snap_cursor()
	if not self.win:valid() or api.nvim_get_current_win() ~= self.win.win then
		return
	end

	local cursor = api.nvim_win_get_cursor(self.win.win)
	local row, col = cursor[1] - 1, vim.fn.virtcol(".") - 1
	local from = self.cursor or { row, col }
	-- `j` and `k` onto a shorter line stop at its end, which can be inside a
	-- button of another column. The column the cursor wants is where it aims.
	if row ~= from[1] then
		local want = vim.fn.winsaveview().curswant
		if want < 1e6 then
			col = math.max(col, want)
		end
	end

	local target_row, target_col = self.engine:snap(from[1], from[2], row, col, self.snap_text)
	-- The engine can be a frame ahead of the buffer, with rows the buffer does
	-- not have yet. The cursor waits for them.
	if not target_row or target_row >= api.nvim_buf_line_count(self.win.buf) then
		return
	end

	-- Scrolling pushes the cursor along, which is when the row it was on went out
	-- of sight. Pulling it back to a node out of sight would undo the scroll, so
	-- it stays until a node comes into view. Moving onto something just past
	-- the edge is different, and scrolls to it as usual.
	local top, bottom = vim.fn.line("w0") - 1, vim.fn.line("w$") - 1
	local function visible(at)
		return at >= top and at <= bottom
	end
	if not visible(from[1]) and not visible(target_row) then
		self.cursor = { row, col }
		return
	end

	self.cursor = { target_row, target_col }
	if target_row ~= row or target_col ~= col then
		local byte = vim.fn.virtcol2col(self.win.win, target_row + 1, target_col + 1) - 1
		api.nvim_win_set_cursor(self.win.win, { target_row + 1, math.max(byte, 0) })
	end

	-- With nothing more that way, show what is there instead, or it could never
	-- be seen: the cursor has to stay on screen.
	local stuck = target_row == from[1] and target_col == from[2] and row ~= from[1]
	if stuck then
		local down = row > from[1]
		if down and bottom + 1 < api.nvim_buf_line_count(self.win.buf) then
			vim.cmd("normal! \5")
		elseif not down and top > 0 then
			vim.cmd("normal! \25")
		end
	end
end

--- `guicursor` from before hiding it, and the view that hides it.
local shown_cursor, cursor_owner ---@type string?, mochi.view?

--- Shows the cursor again, if this view hid it.
function M:release_cursor()
	if cursor_owner == self then
		vim.o.guicursor = shown_cursor
		shown_cursor, cursor_owner = nil, nil
	end
end

--- Hides the cursor while this window is the current one.
---@package
function M:sync_cursor()
	local input = self.focused_input
	local hide = input and input.drawn_cursor or (not input and self.hide_cursor)
	if not hide or not (self.win:win_valid() and api.nvim_get_current_win() == self.win.win) then
		return self:release_cursor()
	end

	if not cursor_owner then
		shown_cursor, cursor_owner = vim.o.guicursor, self
		api.nvim_set_hl(0, "MochiHiddenCursor", { blend = 100, nocombine = true })
		local hidden = "n:MochiHiddenCursor"
		vim.o.guicursor = shown_cursor == "" and hidden or shown_cursor .. "," .. hidden
	else
		-- Another view hid it, and its own WinEnter may run after this one, so
		-- this view takes it over rather than let that one give it back.
		cursor_owner = self
	end
end

---@class mochi.view.image
---@field data string the bytes of a PNG
---@field width integer cells
---@field height integer cells
---@field placed? integer the backend's id for it while it shows
---@field at? string where it was placed, to tell when it moved

---@param id integer
---@param image? mochi.view.image
---@package
function M:set_image(id, image)
	local current = self.images[id]
	if current and current.placed and (not image or image.data ~= current.data) then
		Mochi.image.resolve().del(current.placed)
		current.placed = nil
	end

	if image then
		image.placed = current and current.data == image.data and current.placed or nil
		image.at = current and image.placed and current.at or nil
	end
	self.images[id] = image
end

--- Screen rectangles, from one, of the floats above `win`: the terminal draws
--- images over everything, so an image under one of them has to go.
---@param win integer
---@return { top: integer, left: integer, bottom: integer, right: integer }[]
local function covers(win)
	local own = api.nvim_win_get_config(win)
	local level = own.relative ~= "" and (own.zindex or 50) or nil
	local rects = {}
	for _, other in ipairs(api.nvim_tabpage_list_wins(0)) do
		local config = api.nvim_win_get_config(other)
		if
			other ~= win
			and config.relative ~= ""
			and not config.hide
			and (not level or (config.zindex or 50) > level)
		then
			local row, col = unpack(api.nvim_win_get_position(other))
			local border = config.border
			local edge = (
				type(border) == "table" and #border > 0
				or (type(border) == "string" and border ~= "none" and border ~= "")
			)
					and 1
				or 0
			rects[#rects + 1] = {
				top = row + 1 - edge,
				left = col + 1 - edge,
				bottom = row + api.nvim_win_get_height(other) + edge,
				right = col + api.nvim_win_get_width(other) + edge,
			}
		end
	end
	return rects
end

--- Shows each image over its box, moves it with the box, and takes it away
--- when the box is out of sight or cut, since an image cannot be cut, or when a
--- float is over it.
---@package
function M:place_images()
	if next(self.images) == nil or not Mochi.image.available() then
		return
	end

	-- `available` found one.
	local backend = Mochi.image.resolve() --[[@as mochi.image.backend]]
	local info = self.win:win_valid()
		and api.nvim_win_get_tabpage(self.win.win) == api.nvim_get_current_tabpage()
		and vim.fn.getwininfo(self.win.win)[1]
	local leftcol = info
			and api.nvim_win_call(self.win.win, function()
				return vim.fn.winsaveview().leftcol
			end)
		or 0

	local over = info and covers(self.win.win) or {}

	for id, image in pairs(self.images) do
		local where
		if info then
			local x, y, width, height, whole = self.engine:visible_rect(id)
			local top, bottom = info.topline - 1, info.botline - 1
			local col = x and x - leftcol
			local inside = x
				and whole
				and y >= top
				and y + height - 1 <= bottom
				and col >= 0
				and col + width <= info.width - info.textoff
			if inside then
				where = {
					row = info.winrow + y - top,
					col = info.wincol + info.textoff + col,
					width = image.width,
					height = image.height,
				}
				for _, rect in ipairs(over) do
					if
						rect.top <= where.row + where.height - 1
						and rect.bottom >= where.row
						and rect.left <= where.col + where.width - 1
						and rect.right >= where.col
					then
						where = nil
						break
					end
				end
			end
		end

		if where then
			local at = ("%d:%d:%d:%d"):format(where.row, where.col, where.width, where.height)
			if not image.placed then
				image.placed = backend.set(image.data, where)
			elseif image.at ~= at then
				backend.set(image.placed, where)
			end
			image.at = at
		elseif image.placed then
			backend.del(image.placed)
			image.placed, image.at = nil, nil
		end
	end
end

--- Width of the window. Reading it tracks resizes.
---@return integer
function M:columns()
	return self.width_cells()
end

--- Height of the window. Reading it tracks resizes.
---@return integer
function M:rows()
	return self.height_cells()
end

--- Height to lay out for, which hidden windows can only estimate.
---@return integer
function M:height()
	return self.win:win_valid() and api.nvim_win_get_height(self.win.win) or vim.o.lines
end

--- Keeps the cursor where it is while what is under it moves, such as during
--- a transition: rows added above it do not carry it along, nothing snaps it
--- onto what passes by, and nothing is hovered. `at` is where it waits, its
--- `{ row, col }` as `nvim_win_get_cursor` gives it, where it is by default.
--- Returns a function that lets it go, which snaps it to the nearest node.
---@param at? integer[]
---@return fun() release
function M:hold_cursor(at)
	if not self.win:win_valid() then
		return function() end
	end
	local held = at or api.nvim_win_get_cursor(self.win.win)
	self.held = held
	self:place_held()
	self:update_hover()

	return function()
		if self.held ~= held then
			return
		end
		self.held = nil
		self.cursor = nil
		if self.win:win_valid() and api.nvim_get_current_win() == self.win.win then
			if self.snap then
				self:snap_cursor()
			end
			self:update_hover()
		end
	end
end

--- Puts a held cursor back where it waits, after lines moved it.
---@package
function M:place_held()
	if not (self.held and self.win:win_valid()) then
		return
	end
	local last = api.nvim_buf_line_count(self.win.buf)
	api.nvim_win_set_cursor(self.win.win, { math.min(self.held[1], last), self.held[2] })
	self.cursor = nil
end

--- Rows scrolled past the top of the window. Reading it tracks the scrolling.
---@return integer
function M:scroll()
	return self.top_row()
end

---@package
function M:update_scroll()
	if self.win:win_valid() then
		self.top_row(vim.fn.line("w0", self.win.win) - 1)
		reactive.flush()
	end
end

--- After a frame, a cursor that snaps and is on no button moves onto the
--- nearest one in sight: buttons that came in later, such as rows of loaded
--- data or an entrance, take it without a key press, and so does the first
--- frame. A cursor scrolled past every button, or held, stays.
---@package
function M:keep_on_node()
	if self.snap ~= true or self.held or self.focused_input then
		return
	end
	if not self.win:valid() or api.nvim_get_current_win() ~= self.win.win then
		return
	end
	if self:node_at_cursor() then
		return
	end
	local cursor = api.nvim_win_get_cursor(self.win.win)
	local row, col = cursor[1] - 1, vim.fn.virtcol(".") - 1
	local target = self.engine:snap(row, col, row, col, false)
	if not target or target < vim.fn.line("w0") - 1 or target > vim.fn.line("w$") - 1 then
		return
	end
	self.cursor = { row, col }
	self:snap_cursor()
end

--- Tells nodes with `on_hover` that the cursor came or went.
---@package
function M:update_hover()
	if next(self.hover_handlers) == nil or not self.win:valid() then
		return
	end

	-- A held cursor hovers nothing: what passes under it is not the user's.
	local id = not self.held and self:node_at_cursor() or nil
	if id == self.hovered then
		return
	end

	local left = self.hover_handlers[self.hovered]
	self.hovered = id
	if left then
		left(false)
	end

	local entered = self.hover_handlers[id]
	if entered then
		entered(true)
	end
	reactive.flush()
end

--- Calls `listener` after the next commit.
---@param listener function
function M:after_commit(listener)
	table.insert(self.next_commit, listener)
	self:request_commit()
end

--- Calls `listener` after every commit, returning a function that removes it.
---@param listener function
---@return fun() unsubscribe
function M:on_commit(listener)
	table.insert(self.commit_listeners, listener)
	return function()
		for i, other in ipairs(self.commit_listeners) do
			if other == listener then
				table.remove(self.commit_listeners, i)
				break
			end
		end
	end
end

---@return integer
---@package
function M:next_id()
	self.last_id = self.last_id + 1
	return self.last_id
end

---@package
function M:request_commit()
	if self.destroyed then
		return
	end
	reactive.after_flush(self.commit_job)
end

---@param id integer
---@param handler? function
---@param click? "single"|"double"|false which click of the mouse presses it, single by default
---@package
function M:set_handler(id, handler, click)
	self.handlers[id] = handler
	self.clicks[id] = handler and (click == nil and "single" or click) or nil
end

---@param id integer
---@param handler? fun(hovered: boolean)
---@package
function M:set_hover_handler(id, handler)
	self.hover_handlers[id] = handler
end

--- Replaces what the view shows. `content` is rendered once, and stays live
--- until the next call or until `unmount`.
---@param content any
function M:render(content)
	protocol.check_cell_widths()
	self:unmount()

	local ok, err = pcall(function()
		local _, owner = reactive.scope(function()
			reactive.provide(M.CONTEXT, self)
			mount.mount(self, content, protocol.ROOT)
		end)
		self.owner = owner
	end)

	self:request_commit()
	reactive.flush()

	if not ok then
		error(err, 0)
	end
end

--- Takes down what `render` mounted, and leaves the view empty and ready for
--- the next `render`.
function M:unmount()
	if self.owner then
		reactive.dispose(self.owner)
		self.owner = nil
	end
	self.commands:clear(protocol.ROOT)
	-- Nothing else may commit for a while, and the old frame would stay up.
	self:request_commit()
end

--- Stops everything and forgets the view. The window is left to its owner.
function M:destroy()
	if self.destroyed then
		return
	end
	for _, unsubscribe in ipairs(self.subscriptions) do
		unsubscribe()
	end
	self.subscriptions = {}
	self.stop_resize()
	for id in pairs(self.images) do
		self:set_image(id, nil)
	end
	self.hide_cursor = false
	self:release_cursor()
	if self.focused_input then
		self.focused_input:blur({ unmounting = true })
	end
	-- What presses is bound on the window, which outlives the view: left there,
	-- it would keep the view alive and press nothing.
	for _, lhs in ipairs(self.press_keys or {}) do
		if self.key_stacks["n " .. lhs] then
			self.key_stacks["n " .. lhs] = nil
			pcall(self.win.unmap, self.win, "n", lhs)
		end
	end
	self.press_keys = {}
	self:unmount()
	self:commit()
	reactive.cancel_flush(self.commit_job)
	if self.marks_buf and drawn[self.marks_buf] == self then
		drawn[self.marks_buf] = nil
	end
	self:restore_modifiable()
	self.destroyed = true
	Mochi.views[self] = nil
end

--- The view shown in a window, or the first one in the current tab.
---@param win? integer
---@return mochi.view?
function M.find(win)
	win = win or api.nvim_get_current_win()
	local tab_wins = api.nvim_tabpage_list_wins(0)
	local in_tab
	for view in pairs(Mochi.views) do
		local id = view.win.win
		if id == win then
			return view
		end
		if not view.devtool and vim.tbl_contains(tab_wins, id) then
			in_tab = in_tab or view
		end
	end
	return in_tab
end

--- Sends pending commands and applies the resulting patches.
---@package
function M:commit()
	if self.destroyed then
		return
	end
	-- Neovim only says a window was resized when it gets round to drawing, which
	-- a busy view can keep it from for good, so every frame checks for itself.
	if self.attached then
		self:sync_width()
	end
	local commands = self.commands
	local len = commands.len
	commands.len = 0

	local started = vim.uv.hrtime()
	local frame = self.engine:commit(commands.ops, len)
	local stats = self.stats
	stats.engine = (vim.uv.hrtime() - started) / 1e6
	stats.commands = len

	stats.layouts = frame.layouts
	stats.layout, stats.paint, stats.diff = frame.layout, frame.paint, frame.diff

	-- What the engine left out, each said once, since it is a bug somewhere
	-- that would otherwise say it on every frame.
	if frame.errors then
		self.said = self.said or {}
		for _, message in ipairs(frame.errors) do
			if not self.said[message] then
				self.said[message] = true
				local text = ("mochi: a command was left out: %s"):format(message)
				vim.notify(text, vim.log.levels.ERROR)
			end
		end
	end

	started = vim.uv.hrtime()
	stats.lines = self.attached and self:apply(frame.patches) or 0
	stats.apply = (vim.uv.hrtime() - started) / 1e6
	if stats.lines > 0 then
		keep_drawing()
	end

	self:place_held()
	self:keep_on_node()

	if #self.commit_listeners > 0 then
		for _, listener in ipairs(vim.list_slice(self.commit_listeners, 1)) do
			listener()
		end
	end

	self:update_hover()
	self:place_images()

	if self.hide_cursor then
		self:sync_cursor()
	end

	local next_commit = self.next_commit
	self.next_commit = {}
	-- What they write is drawn with the next commit, but what they read is laid out.
	self.committing = true
	for _, listener in ipairs(next_commit) do
		local ok, err = pcall(listener)
		if not ok then
			self.committing = false
			error(err, 0)
		end
	end
	self.committing = false

	api.nvim_exec_autocmds("User", { pattern = "MochiViewCommit" .. self.win.id })
end

--- Patch ranges refer to the previous frame, so last to first keeps them valid.
---@param patches table[]
---@return integer lines rewritten
---@package
function M:apply(patches)
	local buf = self.win.buf
	-- A closed window lets go of its buffer, though what is still running keeps
	-- committing. Opening it again starts over from a blank buffer.
	if not buf or not api.nvim_buf_is_valid(buf) then
		return 0
	end

	-- Writes from the API all join one undo step, as nothing typed in between
	-- closes it, so with undo on every frame would keep growing it forever.
	-- Nothing undoes into a view anyway.
	if self.undo_off ~= buf then
		self.undo_off = buf
		vim.bo[buf].undolevels = -1
	end

	local focused = self.focused_input
	if focused and focused.edit_win then
		focused = nil
	end
	local old_row = focused and focused.row or nil
	local new_row = old_row
	if focused and focused:refresh_rect() then
		new_row = focused.row
	end
	if #patches == 0 and old_row == new_row then
		return 0
	end

	-- Neovim keeps a cursor at the same byte of its line when the line is
	-- replaced, and puts it back at the top when the lines around it are, so
	-- with text of wide characters changing on every frame the cursor would
	-- wander, or jump to the start, and take the scroll along. Every window
	-- showing the buffer keeps where it was on screen instead.
	local windows = {}
	self.wanted = self.wanted or {} ---@type table<integer, { lnum: integer, at: integer }>
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		-- Leave the focused input's window alone so active Insert/Visual/Normal
		-- cursor and selection stay intact across concurrent frames.
		if not (focused and win == self.win.win) then
			windows[win] = api.nvim_win_call(win, function()
				local view = vim.fn.winsaveview()
				-- A row the buffer was too short for comes back with the lines,
				-- unless the cursor has moved since.
				local wanted = self.wanted[win]
				if wanted and wanted.at == view.lnum then
					view.lnum = wanted.lnum
				end
				self.wanted[win] = nil
				return view
			end)
		end
	end

	vim.bo[buf].modifiable = true

	-- The highlights of each line, drawn only where Neovim draws: see
	-- `drawn`. A buffer of its own starts with none.
	if self.marks_buf ~= buf then
		self.marks_buf, self.row_marks, self.row_count = buf, {}, api.nvim_buf_line_count(buf)
	end
	drawn[buf] = self
	local rows, count = self.row_marks, self.row_count

	local total = 0
	if not focused or old_row == nil or new_row == nil then
		for i = #patches, 1, -1 do
			local patch = patches[i]
			local first, last, lines, marks = patch[1], patch[2], patch.lines, patch.marks
			if last < 0 then
				last = count
			end

			api.nvim_buf_set_lines(buf, first, last, false, lines)
			total = total + #lines

			-- The same rows as the lines, moving what is after them along.
			local added = #lines - (last - first)
			if added ~= 0 then
				table.move(rows, last + 1, count, last + 1 + added)
				for row = count + added + 1, count do
					rows[row] = nil
				end
				-- A buffer always keeps a line, empty when all of them went.
				count = math.max(count + added, 1)
			end
			for row = 1, #lines do
				rows[first + row] = marks[row]
			end
		end
		self.row_count = count
	else
		local shadow = self.shadow_lines
		local shadow_count = shadow and #shadow or count
		local delta_before = {}
		local acc = 0
		for i = 1, #patches do
			delta_before[i] = acc
			local p = patches[i]
			local p_last = p[2] < 0 and count or p[2]
			acc = acc + (#p.lines - (p_last - p[1]))
		end

		local live_row = old_row
		local preserved = true
		local migrated_text, migrated_col
		local active_win = self.win:win_valid() and api.nvim_get_current_win() == self.win.win
		local saved_col = active_win and api.nvim_win_get_cursor(self.win.win)[2] or nil
		local visual
		if active_win then
			local mode = vim.fn.mode()
			if mode == "v" or mode == "V" or mode == "\22" then
				local v_pos = vim.fn.getpos("v")
				local c_pos = vim.fn.getpos(".")
				if v_pos[2] == old_row + 1 and c_pos[2] == old_row + 1 then
					visual = { mode = mode, v_col = v_pos[3], c_col = c_pos[3] }
				end
			end
		end

		focused._internal_edit = true
		for i = #patches, 1, -1 do
			local patch = patches[i]
			local first, last, lines, marks = patch[1], patch[2], patch.lines, patch.marks
			if last < 0 then
				last = count
			end

			if not preserved or first > live_row then
				api.nvim_buf_set_lines(buf, first, last, false, lines)
				total = total + #lines
			elseif last <= live_row then
				api.nvim_buf_set_lines(buf, first, last, false, lines)
				total = total + #lines
				live_row = live_row + (#lines - (last - first))
			else
				-- Patch overlaps `live_row`: write around it without touching the live line.
				local new_first = first + delta_before[i]
				local k = new_row - new_first + 1
				if k >= 1 and k <= #lines then
					if live_row + 1 < last or k < #lines then
						local after = vim.list_slice(lines, k + 1, #lines)
						api.nvim_buf_set_lines(buf, live_row + 1, last, false, after)
						total = total + #after
					end
					if first < live_row or k > 1 then
						local before = vim.list_slice(lines, 1, k - 1)
						api.nvim_buf_set_lines(buf, first, live_row, false, before)
						total = total + #before
					end
					live_row = first + (k - 1)
				else
					migrated_text = api.nvim_buf_get_lines(buf, live_row, live_row + 1, false)[1]
						or ""
					migrated_col = self.win:win_valid() and api.nvim_win_get_cursor(self.win.win)[2]
						or 0
					api.nvim_buf_set_lines(buf, first, last, false, lines)
					total = total + #lines
					preserved = false
				end
			end

			local added = #lines - (last - first)
			if added ~= 0 then
				table.move(rows, last + 1, count, last + 1 + added)
				for row = count + added + 1, count do
					rows[row] = nil
				end
				count = math.max(count + added, 1)
			end
			for row = 1, #lines do
				rows[first + row] = marks[row]
			end

			if shadow then
				if added ~= 0 then
					table.move(shadow, last + 1, shadow_count, last + 1 + added)
					for row = shadow_count + added + 1, shadow_count do
						shadow[row] = nil
					end
					shadow_count = math.max(shadow_count + added, 1)
					if #lines == 0 and shadow_count == 1 and shadow[1] == nil then
						shadow[1] = ""
					end
				end
				for row = 1, #lines do
					shadow[first + row] = lines[row]
				end
			end
		end

		self.row_count = count
		local buf_count = api.nvim_buf_line_count(buf)
		if new_row < buf_count then
			if preserved and live_row ~= new_row then
				migrated_text = api.nvim_buf_get_lines(buf, live_row, live_row + 1, false)[1] or ""
				migrated_col = self.win:win_valid() and api.nvim_win_get_cursor(self.win.win)[2]
					or 0
				if live_row < buf_count and shadow then
					api.nvim_buf_set_lines(
						buf,
						live_row,
						live_row + 1,
						false,
						{ shadow[live_row + 1] or "" }
					)
				end
				preserved = false
			end
			if not preserved and migrated_text ~= nil then
				api.nvim_buf_set_lines(buf, new_row, new_row + 1, false, { migrated_text })
				if self.win:win_valid() then
					pcall(
						api.nvim_win_set_cursor,
						self.win.win,
						{ new_row + 1, math.min(migrated_col or 0, #migrated_text) }
					)
				end
			end
			if
				active_win
				and self.win:win_valid()
				and api.nvim_get_current_win() == self.win.win
			then
				if visual then
					-- Neovim 0.10/0.11 does not shift the Visual anchor (`v`) when
					-- `nvim_buf_set_lines` inserts or removes lines above the active row.
					-- Re-anchor whenever the input row moved so all Neovim versions behave identically.
					local cur_v = vim.fn.getpos("v")
					local cur_c = vim.fn.getpos(".")
					if
						not preserved
						or old_row ~= new_row
						or cur_v[2] ~= new_row + 1
						or cur_c[2] ~= new_row + 1
					then
						local line = api.nvim_buf_get_lines(buf, new_row, new_row + 1, false)[1]
							or ""
						local max_col = math.max(#line - 1, 0)
						vim.cmd.normal({ "\27", bang = true })
						pcall(
							api.nvim_win_set_cursor,
							self.win.win,
							{ new_row + 1, math.min(math.max(visual.v_col - 1, 0), max_col) }
						)
						vim.cmd.normal({ visual.mode, bang = true })
						pcall(
							api.nvim_win_set_cursor,
							self.win.win,
							{ new_row + 1, math.min(math.max(visual.c_col - 1, 0), max_col) }
						)
					end
				elseif preserved and saved_col ~= nil then
					local cur = api.nvim_win_get_cursor(self.win.win)
					if cur[1] ~= new_row + 1 then
						local line = api.nvim_buf_get_lines(buf, new_row, new_row + 1, false)[1]
							or ""
						pcall(
							api.nvim_win_set_cursor,
							self.win.win,
							{ new_row + 1, math.min(saved_col, #line) }
						)
					end
				end
			end
			focused.row = new_row
			if shadow then
				focused.engine_line = shadow[new_row + 1] or ""
			end
			focused.engine_marks = rows[new_row + 1]
			focused._internal_edit = false
			focused:render_decorations()
		else
			focused._internal_edit = false
			focused:blur({ unmounting = true })
		end
	end

	-- Keep the buffer locked for direct editing except while an `m.input` is focused.
	local active = self.focused_input
	vim.bo[buf].modifiable = active ~= nil and not active.edit_win

	local count = api.nvim_buf_line_count(buf)
	for win, view in pairs(windows) do
		if api.nvim_win_is_valid(win) then
			api.nvim_win_call(win, function()
				local lnum = math.min(view.lnum, count)
				if lnum < view.lnum then
					self.wanted[win] = { lnum = view.lnum, at = lnum }
				end
				-- The column wanted rather than the one it is at, which a line
				-- that was short for a frame would have pulled in for good.
				-- After `$` that is the end of the line, however long it gets.
				local virtcol = view.curswant >= vim.v.maxcol and math.huge or view.curswant + 1
				local last = vim.fn.virtcol({ lnum, "$" }) - 1
				view.lnum = lnum
				view.col = math.max(
					vim.fn.virtcol2col(win, lnum, math.min(virtcol, math.max(last, 1))) - 1,
					0
				)
				view.topline = math.min(view.topline, count)
				vim.fn.winrestview(view)
			end)
		end
	end
	return total
end

--- Innermost interactive node under the cursor.
---@return integer?
function M:node_at_cursor()
	local cursor = api.nvim_win_get_cursor(self.win.win)
	local col = vim.fn.virtcol(".") - 1
	return self.engine:node_at(cursor[1] - 1, col)
end

--- Presses what is under the mouse, which `mouse` from `getmousepos()` points at,
--- if it takes this kind of click.
---@param mouse table
---@param kind? "single"|"double" any when left out
---@return boolean pressed
function M:click(mouse, kind)
	if not self.win:win_valid() then
		return false
	end

	local info = vim.fn.getwininfo(self.win.win)[1]
	local leftcol = api.nvim_win_call(self.win.win, function()
		return vim.fn.winsaveview().leftcol
	end)

	local row = mouse.line - 1
	local col = mouse.wincol - 1 - info.textoff + leftcol
	local id = self.engine:node_at(row, col)
	local input
	if id then
		for _, inp in ipairs(self.inputs) do
			if inp.id == id and not inp.disposed and not inp:is_disabled() then
				input = inp
				break
			end
		end
	end
	if self.focused_input and not input then
		self.focused_input:blur()
		reactive.flush()
	end
	local handler = id and self.handlers[id]
	if not handler or (kind and self.clicks[id] ~= kind) then
		return false
	end

	if input then
		handler({ row = row, col = col })
	else
		handler()
	end
	reactive.flush()
	return true
end

--- The release ends each click. A double click is <LeftMouse> <LeftRelease>
--- <2-LeftMouse> <2-LeftRelease>, and Neovim selects the word again on the last
--- one, so pressing on <2-LeftMouse> and ending the selection there left it
--- selected once the button came up.
local CLICKS = {
	[vim.keycode("<LeftRelease>")] = "single",
	[vim.keycode("<2-LeftRelease>")] = "double",
}

--- Presses whatever was clicked, in whichever view holds it, when the view
--- presses on that kind of click. One listener for every view, since a mapping
--- only reaches the window that already has the focus, and windows that cannot
--- have it, such as some floats, never do.
---@param kind "single"|"double"
local function on_click(kind)
	local selecting = vim.fn.mode():match("^[vV\22]")
	-- A release that ends a selection is for the text, not for what is under it.
	if kind == "single" and selecting then
		return
	end

	local mouse = vim.fn.getmousepos()
	if mouse.winid == 0 or mouse.line == 0 then
		return
	end

	-- More than one view may have been made for a window, so each gets a go.
	for view in pairs(Mochi.views) do
		if view.win.win == mouse.winid and view:click(mouse, kind) then
			-- Neovim selects the word on a double click, which a press leaves out.
			-- This runs once the last key of the click was seen, which can be
			-- before or after Neovim has handled it, so the selection is ended now
			-- if it is there, and again once Neovim has handled what was typed.
			-- Once, so a selection made on purpose later stays.
			if kind == "double" then
				local function deselect()
					if vim.fn.mode():match("^[vV\22]") then
						api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
					end
				end
				deselect()
				api.nvim_create_autocmd("SafeState", { once = true, callback = deselect })
			end
			return
		end
	end
end

vim.on_key(function(key)
	local kind = CLICKS[key]
	if kind then
		vim.schedule(function()
			on_click(kind)
		end)
	end
end, api.nvim_create_namespace("mochi_clicks"))

--- Binds the keys that press, under whatever `m.use_key` binds to them later:
--- a component can take one over while it is mounted.
---@param keys? string|string[]|false
---@package
function M:bind_press(keys)
	if keys == false then
		return
	end
	keys = keys or "<CR>"
	local list = type(keys) == "table" and keys or { keys } ---@type string[]
	for _, lhs in ipairs(list) do
		local stack = {
			{
				fn = function()
					if not self:press() then
						-- Nothing to press: the key keeps its own meaning.
						api.nvim_feedkeys(vim.keycode(lhs), "n", false)
					end
				end,
			},
		}
		self.key_stacks["n " .. lhs] = stack
		self.win:map("n", lhs, function()
			stack[#stack].fn()
		end)
		self.press_keys = self.press_keys or {}
		table.insert(self.press_keys, lhs)
	end
end

--- Calls the `on_press` handler under the cursor, returning whether there was one.
---@return boolean
function M:press()
	if self.focused_input then
		self.focused_input:submit()
		return true
	end
	local handler = self.handlers[self:node_at_cursor()]
	if handler then
		handler()
		return true
	end
	return false
end

return M
