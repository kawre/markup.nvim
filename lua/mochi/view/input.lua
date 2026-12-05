--- In-view text input edited directly inside a `Mochi.view` buffer.
---
--- When blurred, the input renders as an ordinary layout node. When focused,
--- its row holds the real editable text in the view buffer while everything to
--- its left and right on that row is drawn with inline virtual text, and any
--- overflow or password masking uses buffer-local conceal extmarks. Standard
--- Neovim modal editing (Normal, Insert, Visual, operator-pending, registers,
--- counts, motions, text objects, and user mappings) operates natively on the
--- input text while surrounding borders, siblings, and live re-renders remain
--- intact.
---
--- Known limitations of sharing a live-rendering view buffer:
--- - Single-line inputs flatten newlines. Inputs with `white_space = "pre-wrap"`
---   edit in a window over the content box so wrapped screen lines stay inside it.
---   Masked inputs and very long single-line values on older Neovim also use it.
--- - View buffers run with `undolevels = -1` so background frame renders never
---   grow undo history or let `u` undo unrelated view patches.
--- - Password masking relies on `conceallevel = 2` / `concealcursor = "nvic"`
---   while focused; the editor's scratch buffer holds the real text so
---   native Vim motions and operators work on it.

---@diagnostic disable: invisible -- part of mochi.nvim, it uses what is internal to it
local ffi = require("ffi")
local hl = require("mochi.view.hl")
local protocol = require("mochi.view.protocol")
local reactive = require("mochi.reactive")

local api = vim.api
local DISPLAY = protocol.display
local U32 = ffi.typeof("const uint32_t *")
local byte, sub = string.byte, string.sub
local legacy_conceal_wrap = vim.fn.has("nvim-0.13") == 0

---@class mochi.view.input
local M = {}

local groups = {
	MochiInputPlaceholder = { link = "Comment" },
	MochiInputDisabled = { link = "Comment" },
	MochiInputCursor = { reverse = true },
}

local groups_defined = false
local function define_groups()
	if groups_defined then
		return
	end
	groups_defined = true
	for name, definition in pairs(groups) do
		api.nvim_set_hl(0, name, vim.tbl_extend("force", definition, { default = true }))
	end
end

vim.api.nvim_create_autocmd("ColorScheme", {
	group = vim.api.nvim_create_augroup("mochi.view.input.hl", { clear = true }),
	callback = function()
		groups_defined = false
		define_groups()
	end,
})

---@class mochi.input.cluster
---@field text string
---@field byte_start integer 0-indexed inclusive
---@field byte_end integer 0-indexed exclusive
---@field width integer display cells (>= 1)

--- Byte length of the UTF-8 codepoint starting at 1-indexed `offset`.
---@param text string
---@param offset integer
---@return integer
local function utf8_len(text, offset)
	local b = byte(text, offset)
	if not b or b < 0x80 then
		return 1
	elseif b >= 0xC2 and b <= 0xDF then
		return 2
	elseif b >= 0xE0 and b <= 0xEF then
		return 3
	elseif b >= 0xF0 and b <= 0xF4 then
		return 4
	end
	return 1
end

--- Splits `text` into display grapheme clusters with 0-indexed byte ranges.
---@param text string
---@return mochi.input.cluster[]
local function split_clusters(text)
	local len = #text
	if len == 0 then
		return {}
	end

	local clusters = {}
	if not text:find("[\128-\255]") then
		for i = 1, len do
			clusters[i] = {
				text = sub(text, i, i),
				byte_start = i - 1,
				byte_end = i,
				width = 1,
			}
		end
		return clusters
	end

	local ends = Mochi.core.grapheme_ends(text)
	if not ends then
		ends = {}
		for i = 1, len do
			ends[i] = i
		end
	end
	local start = 0
	for i, finish in ipairs(ends) do
		local grapheme = sub(text, start + 1, finish)
		clusters[i] = {
			text = grapheme,
			byte_start = start,
			byte_end = finish,
			width = math.max(vim.fn.strdisplaywidth(grapheme), 1),
		}
		start = finish
	end
	return clusters
end

--- First grapheme cluster of `text` and its display width.
---@param text string
---@return string, integer
local function first_grapheme(text)
	local clusters = split_clusters(text)
	if #clusters == 0 then
		return "•", 1
	end
	return clusters[1].text, clusters[1].width
end

--- Clips `text` to fit within `max_cells` display columns without splitting
--- wide characters or UTF-8 byte sequences.
---@param text string
---@param max_cells integer
---@return string, integer
local function clip_text(text, max_cells)
	if max_cells <= 0 or #text == 0 then
		return "", 0
	end
	local clusters = split_clusters(text)
	local out, width = {}, 0
	for i = 1, #clusters do
		local c = clusters[i]
		if width + c.width > max_cells then
			break
		end
		out[#out + 1] = c.text
		width = width + c.width
	end
	return table.concat(out), width
end

--- Strips carriage returns and newlines from single-line input text.
---@param text string
---@return string
local function sanitize_single_line(text)
	if not text:find("[\r\n]") then
		return text
	end
	return (text:gsub("\r\n", " "):gsub("[\r\n]", " "))
end

--- Computes the horizontal scroll window `[vis_start, vis_end]` (1-indexed
--- cluster range) so `cursor_idx` (0-indexed in `0..#clusters`) stays visible
--- within `width` display cells.
---@param widths integer[]
---@param cursor_idx integer
---@param scroll_idx integer
---@param width integer
---@param reserve_end boolean reserve 1 cell past the last char for Insert cursor
---@return integer scroll_idx, integer vis_start, integer vis_end, integer vis_width
local function visible_window(widths, cursor_idx, scroll_idx, width, reserve_end)
	local n = #widths
	if n == 0 or width <= 0 then
		return 0, 1, 0, 0
	end

	local prefix = { [0] = 0 }
	for i = 1, n do
		prefix[i] = prefix[i - 1] + widths[i]
	end

	cursor_idx = math.max(0, math.min(cursor_idx, n))
	scroll_idx = math.max(0, math.min(scroll_idx, n))

	if cursor_idx < scroll_idx then
		scroll_idx = cursor_idx
	end

	local at_end = cursor_idx == n
	local tail_pad = (reserve_end and at_end and width >= 2) and 1 or 0
	local caret_w = at_end and tail_pad or widths[cursor_idx + 1]

	while scroll_idx < cursor_idx and (prefix[cursor_idx] - prefix[scroll_idx] + caret_w) > width do
		scroll_idx = scroll_idx + 1
	end

	while scroll_idx > 0 and (prefix[n] - prefix[scroll_idx - 1] + tail_pad) <= width do
		scroll_idx = scroll_idx - 1
	end

	local vis_start = scroll_idx + 1
	local vis_end = vis_start - 1
	local vis_width = 0
	local limit = (at_end and tail_pad > 0) and (width - tail_pad) or width

	for i = vis_start, n do
		if vis_width + widths[i] > limit then
			break
		end
		vis_end = i
		vis_width = vis_width + widths[i]
	end

	return scroll_idx, vis_start, vis_end, vis_width
end

--- Slices a painted engine line and its packed highlight ranges over cell range
--- `[from_cell, to_cell)` into `virt_text` chunks `{ text, hl_group }`.
---@param line string
---@param marks? string packed uint32_t triples (start_byte, end_byte, hl_id)
---@param from_cell integer 0-indexed inclusive
---@param to_cell integer 0-indexed exclusive (`math.huge` for end of line)
---@param pad_to? integer if set, pad with spaces so total width reaches `pad_to - from_cell`
---@return table[]
local function slice_line_chunks(line, marks, from_cell, to_cell, pad_to)
	local chunks = {}
	local len = #line

	local start_byte, end_byte
	local cell = 0
	local at = 1

	if from_cell == 0 then
		start_byte = 0
	end

	while at <= len do
		local size = utf8_len(line, at)
		if at + size - 1 > len then
			size = 1
		end
		local ch = sub(line, at, at + size - 1)
		local cw = size == 1 and byte(ch, 1) < 128 and 1 or math.max(protocol.char_width(ch), 0)

		if cw > 0 and not start_byte and cell >= from_cell then
			start_byte = at - 1
		end
		if cw > 0 and cell >= to_cell then
			end_byte = at - 1
			break
		end

		-- If a wide char straddles `to_cell`, stop before it.
		if cell + cw > to_cell then
			end_byte = at - 1
			break
		end

		cell = cell + cw
		at = at + size
	end

	start_byte = start_byte or len
	end_byte = end_byte or len

	if start_byte < end_byte then
		if not marks or #marks == 0 then
			chunks[#chunks + 1] = { sub(line, start_byte + 1, end_byte) }
		else
			local values = ffi.cast(U32, marks)
			local total = #marks / 4
			local bounds_set = { [start_byte] = true, [end_byte] = true }
			local overlapping = {}

			for j = 0, total - 1, 3 do
				local ms, me, hid = values[j], values[j + 1], values[j + 2]
				if me > start_byte and ms < end_byte then
					local cs = math.max(ms, start_byte)
					local ce = math.min(me, end_byte)
					bounds_set[cs] = true
					bounds_set[ce] = true
					overlapping[#overlapping + 1] = { cs, ce, hl.name(hid) }
				end
			end

			local bounds = {}
			for b in pairs(bounds_set) do
				bounds[#bounds + 1] = b
			end
			table.sort(bounds)

			for i = 1, #bounds - 1 do
				local a, b = bounds[i], bounds[i + 1]
				if a < b then
					local active
					for _, m in ipairs(overlapping) do
						if m[1] <= a and m[2] >= b then
							active = active or {}
							active[#active + 1] = m[3]
						end
					end
					local group = active and (#active == 1 and active[1] or active) or nil
					chunks[#chunks + 1] = { sub(line, a + 1, b), group }
				end
			end
		end
	end

	if pad_to and pad_to > cell then
		chunks[#chunks + 1] = { (" "):rep(pad_to - cell) }
	end

	return chunks
end

--- Evaluates a possibly-reactive prop value.
---@param prop any
---@return any
local function read_prop(prop)
	if type(prop) == "function" then
		return prop()
	end
	return prop
end

--- Resolves a style (group name, highlight table, or getter) to a group name.
---@param style any
---@return string?
local function resolve_hl_name(style)
	local val = read_prop(style)
	local id = hl.id(val)
	if id ~= 0 then
		return hl.name(id)
	end
	return nil
end

--- Combines two optional highlight group names for a `virt_text` chunk.
---@param base? string
---@param overlay? string
---@return string|string[]|nil
local function combine_hl(base, overlay)
	if base and overlay then
		return { base, overlay }
	end
	return overlay or base
end

--- Saves any existing buffer-local mapping for `(mode, lhs)` before setting ours.
---@param saved table[]
---@param buf integer
---@param mode string
---@param lhs string
---@param rhs string|function
---@param opts? vim.keymap.set.Opts
local function save_and_map(saved, buf, mode, lhs, rhs, opts)
	local existing = api.nvim_buf_call(buf, function()
		return vim.fn.maparg(lhs, mode, false, true)
	end)
	local prev = (type(existing) == "table" and existing.buffer == 1) and existing or nil
	local entry = { mode = mode, lhs = lhs, prev = prev }
	saved[#saved + 1] = entry
	if saved.view then
		local id = mode .. " " .. lhs
		local stack = saved.view.key_stacks[id]
		entry.had_stack = stack ~= nil
		entry.stack = stack or {}
		saved.view.key_stacks[id] = entry.stack
		-- Keep the component dispatcher registered while the input owns this key.
		table.insert(entry.stack, entry)
	end

	local map_opts = vim.tbl_extend("force", {
		buffer = buf,
		nowait = true,
		silent = true,
	}, opts or {})
	vim.keymap.set(mode, lhs, rhs, map_opts)
end

--- Removes focus-scoped buffer mappings and restores any prior buffer mappings.
---@param saved table[]
local function restore_maps(saved)
	local buf = saved.buf
	local valid = api.nvim_buf_is_valid(buf)
	for i = #saved, 1, -1 do
		local entry = saved[i]
		local view, stack = saved.view, entry.stack
		local remove = true
		if stack then
			for j, item in ipairs(stack) do
				if item == entry then
					table.remove(stack, j)
					break
				end
			end
			if #stack == 0 then
				view.key_stacks[entry.mode .. " " .. entry.lhs] = nil
				if entry.had_stack then
					view.win:unmap(entry.mode, entry.lhs)
					entry.prev = nil
					remove = false
				end
			elseif not entry.had_stack then
				view.win:map(entry.mode, entry.lhs, function()
					stack[#stack].fn()
				end, stack[1].opts)
				entry.prev = nil
				remove = false
			end
		end
		if remove and valid then
			pcall(vim.keymap.del, entry.mode, entry.lhs, { buffer = buf })
		end
		if entry.prev and valid then
			pcall(api.nvim_buf_call, buf, function()
				vim.fn.mapset(entry.mode, false, entry.prev)
			end)
		end
	end
end

---@class mochi.input.handle
---@field focus fun(opts?: { insert?: boolean, cursor?: integer }) gives it the focus, in Insert mode unless `insert = false`; `cursor` puts the cursor there
---@field blur fun() takes the focus away
---@field is_focused fun(): boolean whether it has the focus
---@field value fun(next?: string): string reads the text, or sets it
---@field cursor fun(): integer where the cursor is, in characters from 0
---@field set_cursor fun(pos: integer) moves the cursor, in characters from 0

---@class mochi.input.props: mochi.node.props
---@field white_space? "normal"|"nowrap"|"pre-wrap"|fun(): "normal"|"nowrap" `"pre-wrap"` for several lines: the text wraps and keeps its line breaks
---@field value? string|(fun(): string)|(fun(value?: string): string) a signal that holds what is typed and changes the input when set, a function to read it from, or the text to start with
---@field default_value? string the text to start with, for an input without `value`
---@field placeholder? string|fun(): string shown when the input is empty
---@field placeholder_style? mochi.factory.element.style|fun(): mochi.factory.element.style? style of the placeholder, `"MochiInputPlaceholder"` by default
---@field mask? boolean|string|fun(): (boolean|string) hides what is typed: `true` shows each character as `"•"`, a string as that character
---@field disabled? boolean|fun(): boolean no focus and no typing, in `disabled_style`
---@field disabled_style? mochi.factory.element.style|fun(): mochi.factory.element.style? style while disabled, `"MochiInputDisabled"` by default
---@field max_length? integer|fun(): integer? the most characters it takes, each as many code points as it shows as one
---@field focus_style? mochi.factory.element.style|fun(): mochi.factory.element.style? style while it has the focus
---@field focus_border_style? mochi.factory.element.style|fun(): mochi.factory.element.style? style of the border while it has the focus
---@field cursor_style? mochi.factory.element.style|fun(): mochi.factory.element.style? style of the cell under the cursor while it has the focus
---@field auto_focus? boolean take the focus when it mounts
---@field esc? "normal"|"blur" what `<Esc>` does in Insert mode: `"normal"`, by default, goes to Normal mode inside the input, for Vim motions and operators, and a second `<Esc>` leaves it; `"blur"` leaves it at once
---@field ref? fun(handle: mochi.input.handle) called on mount with a handle to focus it, read and set its value and move its cursor from code
---@field on_change? fun(value: string) called with the text after each edit
---@field on_submit? fun(value: string) called on `<CR>`, or on `<C-CR>` while typing in a wrapped input
---@field on_cancel? fun(value: string) called when `<Esc>` or `<C-c>` leaves it
---@field on_focus? fun() called when it takes the focus
---@field on_blur? fun() called when it loses the focus

---@class mochi.view.input.instance
---@field view mochi.view
---@field id integer
---@field props mochi.input.props
---@field wraps boolean
---@field edit_win? integer
---@field edit_buf? integer
---@field edit_config? vim.api.keyset.win_config
---@field edit_height_node? integer
---@field edit_rows? integer
---@field overflow_pending? boolean
---@field is_signal boolean
---@field is_getter boolean
---@field internal? fun(value?: string): string
---@field row? integer 0-indexed buffer row of content
---@field content_x integer 0-indexed content start column
---@field content_width integer content width in cells
---@field content_height integer content height in rows
---@field scroll_idx integer 0-indexed cluster scroll offset
---@field viewport_width fun(value?: integer): integer?
---@field engine_line string latest full engine-painted line for `row`
---@field engine_marks? string latest packed highlights for `row`
---@field last_synced string
---@field last_cursor_byte integer
---@field focused fun(value?: boolean): boolean
---@field drawn_cursor? boolean
---@field disposed boolean
---@field _internal_edit? boolean
---@field _blurring? boolean
---@field buffer_changes? { first?: integer, last?: integer, all?: boolean }
---@field augroup? integer
---@field saved_maps? table[]
---@field saved_conceallevel? integer
---@field saved_concealcursor? string
---@field saved_wrap? boolean
local Input = {}
Input.__index = Input

---@return boolean
function Input:is_disabled()
	return not not read_prop(self.props.disabled)
end

---@return integer?
function Input:max_length()
	local n = read_prop(self.props.max_length)
	if type(n) == "number" then
		return math.max(math.floor(n), 0)
	end
	return nil
end

---@return string?
function Input:mask_char()
	local mask = read_prop(self.props.mask)
	if type(mask) == "string" and #mask > 0 then
		local glyph = first_grapheme(mask)
		if
			vim.fn.strchars(glyph) == 1
			and vim.fn.strdisplaywidth(glyph) == 1
			and not glyph:find("%c")
		then
			return glyph
		end
	elseif mask ~= true then
		return nil
	end
	return vim.fn.strdisplaywidth("•") == 1 and "•" or "*"
end

function Input:normalize(text)
	text = protocol.expand_tabs(text)
	if self.wraps then
		return (text:gsub("\r\n", "\n"):gsub("\r", "\n"))
	end
	return sanitize_single_line(text)
end

--- Reads the current value (tracking reactive dependencies when inside an effect).
---@return string
function Input:read_value()
	local val
	if self.internal then
		val = self.internal()
	else
		val = self.props.value()
	end
	return val ~= nil and self:normalize(tostring(val)) or ""
end

--- Reads the current value without subscribing to reactive signals.
---@return string
function Input:read_value_untracked()
	return reactive.untrack(function()
		return self:read_value()
	end)
end

--- Updates the backing signal (if writable) and fires `on_change`, returning the
--- settled value afterwards.
---@param next_text string
---@return string
function Input:write_value(next_text)
	if self.internal then
		self.internal(next_text)
	elseif self.is_signal then
		self.props.value(next_text)
	end
	if self.props.on_change then
		self.props.on_change(next_text)
	end
	return self:read_value_untracked()
end

--- Refreshes the content box from the engine's latest layout.
---@return boolean ok
function Input:refresh_rect()
	local ok, node = pcall(self.view.engine.describe, self.view.engine, self.id)
	if not ok or not node or not node.x then
		return false
	end
	self.row = node.y + node.margin[1] + node.border[1] + node.padding[1]
	self.content_x = node.x + node.margin[4] + node.border[4] + node.padding[4]
	self.content_width = math.max(node.content_width or 0, 0)
	self.content_height = math.max(node.content_height or 0, 0)
	return true
end

--- Current 0-indexed cluster offset for `byte_col` in `clusters`.
---@param clusters mochi.input.cluster[]
---@param byte_col integer
---@return integer
local function byte_to_cluster(clusters, byte_col)
	for i = 1, #clusters do
		if byte_col < clusters[i].byte_end then
			return i - 1
		end
	end
	return #clusters
end

--- 0-indexed byte offset for 0-indexed cluster index `pos`.
---@param clusters mochi.input.cluster[]
---@param pos integer
---@param line_len integer
---@return integer
local function cluster_to_byte(clusters, pos, line_len)
	if pos <= 0 or #clusters == 0 then
		return 0
	end
	if pos >= #clusters then
		return line_len
	end
	return clusters[pos + 1].byte_start
end

--- Maps a 0-indexed cell column relative to `content_x` to a 0-indexed cluster index.
---@param clusters mochi.input.cluster[]
---@param widths integer[]
---@param rel_col integer
---@return integer
function Input:col_to_cluster(clusters, widths, rel_col)
	if rel_col <= 0 then
		return self.scroll_idx
	end
	local acc = 0
	for i = self.scroll_idx + 1, #clusters do
		local w = widths[i]
		if rel_col < acc + w then
			return i - 1
		end
		acc = acc + w
	end
	return #clusters
end

--- Computes the active highlight group name for the input box when focused.
---@return string?
function Input:active_hl()
	return reactive.untrack(function()
		if self:is_disabled() then
			return resolve_hl_name(self.props.disabled_style or "MochiInputDisabled")
		end
		if self.props.focus_style ~= nil then
			return resolve_hl_name(self.props.focus_style)
		end
		return resolve_hl_name(self.props.style)
	end)
end

--- Positions the editor over the visible part of the content box.
function Input:editor_config()
	local parent = self.view.win.win
	local info = parent and vim.fn.getwininfo(parent)[1]
	if not info or not self.row then
		return nil
	end
	local row = self.row - (info.topline - 1)
	local leftcol = api.nvim_win_call(parent, function()
		return vim.fn.winsaveview().leftcol
	end)
	local start = self.content_x + info.textoff - leftcol
	local col = math.max(info.textoff, start)
	local width = math.min(start + self.content_width, info.width) - col
	local height = math.min(self.wraps and self.content_height or 1, info.height - row)
	if row < 0 or width <= 0 or height <= 0 then
		return nil
	end
	return {
		relative = "win",
		win = parent,
		row = row,
		col = col,
		width = width,
		height = height,
		zindex = (api.nvim_win_get_config(parent).zindex or 49) + 1,
	}
end

function Input:place_editor()
	if not self.edit_win or not api.nvim_win_is_valid(self.edit_win) then
		return
	end
	local config = self:editor_config()
	if not config then
		self:blur()
	elseif not vim.deep_equal(config, self.edit_config) then
		local grew = config.height > self.edit_config.height
		local width_changed = config.width ~= self.edit_config.width
		api.nvim_win_set_config(self.edit_win, config)
		self.edit_config = config
		if width_changed then
			self:render_editor()
		end
		self:measure_editor()
		if grew and self.edit_rows and config.height >= self.edit_rows then
			api.nvim_win_call(self.edit_win, function()
				vim.fn.winrestview({ topline = 1, skipcol = 0 })
			end)
		end
	end
end

--- Gives the auto-height layout room for Neovim's actual wrap.
function Input:measure_editor()
	local win = self.edit_win
	if not self.wraps or not win or not api.nvim_win_is_valid(win) then
		return false
	end
	local rows = api.nvim_win_text_height(win, {}).all
	if rows == self.edit_rows then
		return false
	end
	self.edit_rows = rows
	self.view.commands:set_style(self.edit_height_node, "min_height", rows)
	self.view:request_commit()
	return true
end

--- Legacy redraw wraps concealed columns along with the visible input row.
function Input:needs_editor(text)
	if type(self.props.mask) == "function" or self:mask_char() then
		return true
	end
	if not legacy_conceal_wrap or #text == 0 then
		return false
	end
	local win = self.view.win.win
	local info = win and vim.fn.getwininfo(win)[1]
	if not info then
		return false
	end
	local occupied =
		math.max(vim.fn.strdisplaywidth(self.engine_line), self.content_x + self.content_width)
	local raw_width = vim.fn.strdisplaywidth(text, math.max(self.content_x, 0))
	return occupied - self.content_width + raw_width >= info.width - info.textoff
end

function Input:editor_value()
	return table.concat(api.nvim_buf_get_lines(self.edit_buf, 0, -1, false), "\n")
end

function Input:editor_cursor()
	local cursor = api.nvim_win_get_cursor(self.edit_win)
	local prefix = api.nvim_buf_get_lines(self.edit_buf, 0, cursor[1], false)
	prefix[cursor[1]] = prefix[cursor[1]]:sub(1, cursor[2])
	return #split_clusters(self:normalize(table.concat(prefix, "\n")))
end

function Input:set_editor_cursor(pos)
	local lines = api.nvim_buf_get_lines(self.edit_buf, 0, -1, false)
	pos = math.max(pos, 0)
	for row, line in ipairs(lines) do
		local clusters = split_clusters(line)
		if pos <= #clusters or row == #lines then
			api.nvim_win_set_cursor(self.edit_win, { row, cluster_to_byte(clusters, pos, #line) })
			return
		end
		pos = pos - #clusters - 1
	end
end

function Input:editor_position_at(row, col)
	local screen = vim.fn.win_screenpos(self.edit_win)
	local target_row = screen[1] + math.max(row - self.row, 0)
	local leftcol = api.nvim_win_call(self.view.win.win, function()
		return vim.fn.winsaveview().leftcol
	end)
	local target_col = screen[2] + math.max(col - math.max(self.content_x, leftcol), 0)
	local offset = 0
	local last = 0
	for lnum, line in ipairs(api.nvim_buf_get_lines(self.edit_buf, 0, -1, false)) do
		local clusters = split_clusters(line)
		for i = 0, #clusters do
			local byte_col = cluster_to_byte(clusters, i, #line)
			local cell = vim.fn.screenpos(self.edit_win, lnum, byte_col + 1)
			if cell.row == 0 or cell.row > target_row then
				return last
			end
			if cell.row == target_row and cell.endcol >= target_col then
				return offset + i
			end
			last = offset + i
		end
		offset = last + 1
	end
	return last
end

function Input:render_editor()
	local buf, win = self.edit_buf, self.edit_win
	if not (buf and win and api.nvim_win_is_valid(win)) then
		return
	end
	local ns = self.view.input_ns
	api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	local style = self:active_hl() or "Normal"
	local winhl = "Normal:" .. style .. ",NormalFloat:" .. style .. ",EndOfBuffer:" .. style
	if vim.wo[win].winhighlight ~= winhl then
		vim.wo[win].winhighlight = winhl
	end
	local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
	local empty = #lines == 1 and lines[1] == ""
	local blend = empty and 100 or 0
	if vim.wo[win].winblend ~= blend then
		vim.wo[win].winblend = blend
	end
	if empty then
		return
	end
	local mask = self:mask_char()
	local cursor = api.nvim_win_get_cursor(win)
	local caret = resolve_hl_name(self.props.cursor_style)
	if not self.wraps and api.nvim_get_current_win() == win then
		local line = lines[1]
		local clusters = split_clusters(line)
		local widths = {}
		for i, cluster in ipairs(clusters) do
			widths[i] = cluster.width
		end
		local insert = vim.fn.mode():match("^[iR]") ~= nil
		local pos = byte_to_cluster(clusters, cursor[2])
		self.scroll_idx =
			visible_window(widths, pos, self.scroll_idx, api.nvim_win_get_width(win), insert)
		local first_byte = cluster_to_byte(clusters, self.scroll_idx, #line)
		local leftcol = vim.fn.strdisplaywidth(line:sub(1, first_byte))
		if vim.fn.winsaveview().leftcol ~= leftcol then
			vim.fn.winrestview({ leftcol = leftcol })
		end
	end
	if
		self.wraps
		and api.nvim_get_current_win() == win
		and vim.fn.mode():match("^[iR]")
		and cursor[2] > 0
		and cursor[2] == #lines[cursor[1]]
		and (vim.fn.virtcol(".") - 1) % api.nvim_win_get_width(win) == 0
	then
		-- An EOL caret at the wrap boundary needs a drawable cell on the
		-- next row. Right gravity leaves the caret before this virtual space.
		api.nvim_buf_set_extmark(buf, ns, cursor[1] - 1, cursor[2], {
			virt_text = { { " ", caret } },
			virt_text_pos = "inline",
			right_gravity = true,
		})
	end
	if mask or caret then
		for row, line in ipairs(lines) do
			for _, c in ipairs(split_clusters(line)) do
				local under_cursor = caret and row == cursor[1] and c.byte_start == cursor[2]
				if mask or under_cursor then
					api.nvim_buf_set_extmark(buf, ns, row - 1, c.byte_start, {
						end_col = c.byte_end,
						conceal = mask,
						hl_group = under_cursor and caret or nil,
					})
				end
			end
		end
	end
end

--- Draws prefix/suffix inline virt_text, horizontal-scroll/mask conceal extmarks,
--- placeholder, and optional caret highlight for the focused input row.
function Input:render_decorations()
	if self.disposed or self.view.focused_input ~= self then
		return
	end
	if self.edit_win then
		self:render_editor()
		return
	end
	local win = self.view.win
	if not (win:valid() and self.row ~= nil) then
		return
	end
	local buf = win.buf ---@cast buf integer
	local line_count = api.nvim_buf_line_count(buf)
	if self.row >= line_count then
		return
	end

	local ns = self.view.input_ns
	api.nvim_buf_clear_namespace(buf, ns, 0, -1)

	local line = api.nvim_buf_get_lines(buf, self.row, self.row + 1, false)[1] or ""
	local width = self.content_width
	local box_hl = self:active_hl()

	local prefix_chunks = slice_line_chunks(
		self.engine_line or "",
		self.engine_marks,
		0,
		self.content_x,
		self.content_x
	)
	local suffix_chunks = slice_line_chunks(
		self.engine_line or "",
		self.engine_marks,
		self.content_x + width,
		math.huge
	)

	if #prefix_chunks > 0 then
		api.nvim_buf_set_extmark(buf, ns, self.row, 0, {
			virt_text = prefix_chunks,
			virt_text_pos = "inline",
			right_gravity = false,
			priority = 100,
		})
	end

	local cursor_style = reactive.untrack(function()
		return self.props.cursor_style ~= nil and resolve_hl_name(self.props.cursor_style) or nil
	end)

	-- On an empty line Neovim puts the Normal cursor before inline virtual text.
	-- Draw it at the input instead, keeping the real buffer line empty.
	local draw_cursor = #line == 0 and width > 0 and self.content_x > 0 and vim.fn.mode() == "n"
	if draw_cursor ~= self.drawn_cursor then
		self.drawn_cursor = draw_cursor
		self.view:sync_cursor()
	end

	if #line == 0 then
		self.scroll_idx = 0
		cursor_style = cursor_style or (draw_cursor and "MochiInputCursor" or nil)
		local right_chunks = {}
		local placeholder = reactive.untrack(function()
			local p = read_prop(self.props.placeholder)
			return p ~= nil and tostring(p) or ""
		end)
		local used = 0
		if #placeholder > 0 and width > 0 then
			local ph_hl = reactive.untrack(function()
				return resolve_hl_name(self.props.placeholder_style or "MochiInputPlaceholder")
			end)
			local clipped, cw = clip_text(placeholder, width)
			used = cw
			if cursor_style and #clipped > 0 then
				local pclusters = split_clusters(clipped)
				local first = pclusters[1]
				right_chunks[#right_chunks + 1] = { first.text, combine_hl(box_hl, cursor_style) }
				if #pclusters > 1 then
					right_chunks[#right_chunks + 1] =
						{ sub(clipped, first.byte_end + 1), combine_hl(box_hl, ph_hl) }
				end
			elseif #clipped > 0 then
				right_chunks[#right_chunks + 1] = { clipped, combine_hl(box_hl, ph_hl) }
			end
		end
		if used == 0 and cursor_style and width > 0 then
			right_chunks[#right_chunks + 1] = { " ", combine_hl(box_hl, cursor_style) }
			used = 1
		end
		if width > used then
			right_chunks[#right_chunks + 1] = { (" "):rep(width - used), box_hl }
		end
		vim.list_extend(right_chunks, suffix_chunks)

		if #right_chunks > 0 then
			api.nvim_buf_set_extmark(buf, ns, self.row, 0, {
				virt_text = right_chunks,
				virt_text_pos = "inline",
				right_gravity = true,
				priority = 100,
			})
		end
		return
	end

	local clusters = split_clusters(line)
	local mask_ch = reactive.untrack(function()
		return self:mask_char()
	end)
	local mask_w = mask_ch and select(2, first_grapheme(mask_ch)) or nil

	local widths = {}
	for i = 1, #clusters do
		widths[i] = mask_w or clusters[i].width
	end

	local cursor = api.nvim_win_get_cursor(win.win)
	local cursor_byte = cursor[1] - 1 == self.row and cursor[2] or #line
	local cursor_idx = byte_to_cluster(clusters, cursor_byte)
	local mode = vim.fn.mode()
	local is_insert = mode:sub(1, 1) == "i" or mode:sub(1, 1) == "R"
	if is_insert and cursor_byte >= #line then
		cursor_idx = #clusters
	end

	local vis_start, vis_end, vis_width
	self.scroll_idx, vis_start, vis_end, vis_width =
		visible_window(widths, cursor_idx, self.scroll_idx, width, is_insert)

	if box_hl then
		api.nvim_buf_set_extmark(buf, ns, self.row, 0, {
			end_col = #line,
			hl_group = box_hl,
			hl_mode = "combine",
			priority = 110,
		})
	end

	if vis_end < vis_start then
		api.nvim_buf_set_extmark(buf, ns, self.row, 0, {
			end_col = #line,
			conceal = "",
			priority = 200,
		})
	elseif vis_start > 1 and clusters[vis_start] then
		api.nvim_buf_set_extmark(buf, ns, self.row, 0, {
			end_col = clusters[vis_start].byte_start,
			conceal = "",
			priority = 200,
		})
	end

	if mask_ch and vis_end >= vis_start then
		for i = vis_start, vis_end do
			local c = clusters[i]
			local cell_hl = box_hl
			if cursor_style and (i - 1) == cursor_idx then
				cell_hl = cursor_style
			end
			api.nvim_buf_set_extmark(buf, ns, self.row, c.byte_start, {
				end_col = c.byte_end,
				conceal = mask_ch,
				hl_group = cell_hl,
				priority = 200,
			})
		end
	elseif cursor_style and vis_end >= vis_start and cursor_idx < #clusters then
		local c = clusters[cursor_idx + 1]
		if c and cursor_idx + 1 >= vis_start and cursor_idx + 1 <= vis_end then
			api.nvim_buf_set_extmark(buf, ns, self.row, c.byte_start, {
				end_col = c.byte_end,
				hl_group = cursor_style,
				hl_mode = "combine",
				priority = 210,
			})
		end
	end

	if vis_end >= vis_start and vis_end < #clusters then
		api.nvim_buf_set_extmark(buf, ns, self.row, clusters[vis_end].byte_end, {
			end_col = #line,
			conceal = "",
			priority = 200,
		})
	end

	local right_chunks = {}
	local pad = math.max(width - vis_width, 0)
	if cursor_style and cursor_idx >= #clusters and pad > 0 then
		right_chunks[#right_chunks + 1] = { " ", combine_hl(box_hl, cursor_style) }
		if pad > 1 then
			right_chunks[#right_chunks + 1] = { (" "):rep(pad - 1), box_hl }
		end
	elseif pad > 0 then
		right_chunks[#right_chunks + 1] = { (" "):rep(pad), box_hl }
	end
	vim.list_extend(right_chunks, suffix_chunks)

	if #right_chunks > 0 then
		api.nvim_buf_set_extmark(buf, ns, self.row, #line, {
			virt_text = right_chunks,
			virt_text_pos = "inline",
			right_gravity = true,
			priority = 100,
		})
	end
end

--- Tracks physical rows touched by native editing while the view buffer is live.
function Input:track_buffer_changes(buf)
	local changes = {}
	self.buffer_changes = changes
	api.nvim_buf_attach(buf, false, {
		on_lines = function(_, _, _, first, old_last, new_last)
			if self.buffer_changes ~= changes then
				return true
			end
			if self._internal_edit then
				if changes.first and old_last ~= new_last then
					changes.all = true
				end
				return
			end
			changes.first = math.min(changes.first or first, first)
			changes.last = math.max(changes.last or new_last, new_last)
			changes.all = changes.all or old_last ~= new_last
		end,
	})
end

--- Restores surrounding view lines after an edit crosses the input row.
---@return string? recovered_value
function Input:enforce_line_invariant()
	local shadow = self.view.shadow_lines
	if not shadow then
		return nil
	end
	local buf = self.view.win.buf ---@cast buf integer
	local win = self.view.win.win ---@cast win integer
	local row = self.row
	if not row then
		return nil
	end
	local cur_count = api.nvim_buf_line_count(buf)
	local expected = #shadow
	local changes = self.buffer_changes
	local first = changes and changes.first
	local last = changes and changes.last
	if changes then
		if changes.all then
			first, last = 0, cur_count
		end
		changes.first, changes.last, changes.all = nil, nil, nil
	end
	if cur_count == expected then
		if first and (first ~= row or last ~= row + 1) then
			local lines = api.nvim_buf_get_lines(buf, first, last, false)
			self._internal_edit = true
			for offset, line in ipairs(lines) do
				local i = first + offset
				if i ~= row + 1 and line ~= shadow[i] then
					api.nvim_buf_set_lines(buf, i - 1, i, false, { shadow[i] })
				end
			end
			self._internal_edit = false
		end
		return nil
	end

	self._internal_edit = true
	if cur_count > expected then
		-- Lines were inserted (e.g. `o`, `O`, multiline paste). Collapse the
		-- inserted lines at `row` back into one single-line string.
		local delta = cur_count - expected
		local first = math.min(row, cur_count - 1)
		local last = math.min(row + delta + 1, cur_count)
		local inserted = api.nvim_buf_get_lines(buf, first, last, false)
		local cursor = api.nvim_win_get_cursor(win)
		local parts, bytes, caret = {}, 0, nil
		for i, part in ipairs(inserted) do
			if #part > 0 then
				bytes = bytes + (#parts > 0 and 1 or 0)
				parts[#parts + 1] = part
			end
			if cursor[1] == first + i then
				caret = bytes + math.min(cursor[2], #part)
			end
			bytes = bytes + #part
		end
		local joined = table.concat(parts, " ")
		-- Restore all surrounding lines cleanly around `row` in case `O` inserted above.
		local rebuilt = {}
		for i = 1, expected do
			rebuilt[i] = i == row + 1 and joined or shadow[i]
		end
		api.nvim_buf_set_lines(buf, 0, -1, false, rebuilt)
		pcall(api.nvim_win_set_cursor, win, { row + 1, caret or #joined })
		self._internal_edit = false
		return joined
	else
		-- Lines were removed (e.g. `dd`, `J`, `dG`, `dk`).
		local cleared = cur_count == expected - 1
		local replacement = cleared and "" or self.last_synced
		-- If `J` joined `row` with `row + 1` (the line below is now appended to `row`),
		-- keep `last_synced` rather than pulling border text into the input.
		if cleared then
			local cur_at_row = api.nvim_buf_get_lines(
				buf,
				math.min(row, cur_count - 1),
				math.min(row, cur_count - 1) + 1,
				false
			)[1]
			local below = shadow[row + 2]
			if below and cur_at_row ~= below then
				-- Joined rather than deleted line (`dd` puts `below` onto `row`).
				local above = shadow[row]
				if not (row == expected - 1 and cur_at_row == above) then
					replacement = self.last_synced
				end
			end
		end

		local rebuilt = {}
		for i = 1, expected do
			rebuilt[i] = i == row + 1 and replacement or shadow[i]
		end
		api.nvim_buf_set_lines(buf, 0, -1, false, rebuilt)
		pcall(api.nvim_win_set_cursor, win, { row + 1, math.min(#replacement, 0) })
		self._internal_edit = false
		return replacement
	end
end

--- Enforces the limit on user edits while letting an existing value shrink.
function Input:limit_edit(text)
	local max_len = reactive.untrack(function()
		return self:max_length()
	end)
	if max_len == nil then
		return text, false
	end
	local clusters = split_clusters(text)
	if #clusters <= max_len then
		return text, false
	end
	local previous = split_clusters(self.last_synced)
	local previous_length = #previous
	if previous_length >= max_len then
		if #clusters < previous_length then
			return text, false
		end
		return self.last_synced, true
	end
	local prefix = 0
	while prefix < previous_length and previous[prefix + 1].text == clusters[prefix + 1].text do
		prefix = prefix + 1
	end
	local suffix = 0
	while
		suffix < previous_length - prefix
		and previous[previous_length - suffix].text == clusters[#clusters - suffix].text
	do
		suffix = suffix + 1
	end
	local kept = clusters[max_len - suffix].byte_end
	local tail = suffix > 0 and text:sub(clusters[#clusters - suffix + 1].byte_start + 1) or ""
	return text:sub(1, kept) .. tail, false, kept
end

function Input:replace_editor_value(text, pos)
	self._internal_edit = true
	api.nvim_buf_set_lines(self.edit_buf, 0, -1, false, vim.split(text, "\n", { plain = true }))
	self:set_editor_cursor(pos)
	self._internal_edit = false
end

function Input:update_editor()
	self:render_decorations()
	if self:measure_editor() then
		-- The native editor redraws as soon as the key is handled. Resize its
		-- box in the same frame, even when animations are batching view commits.
		reactive.flush()
	end
end

function Input:sync_editor()
	if not self.edit_win or not api.nvim_win_is_valid(self.edit_win) then
		return
	end
	local raw = self:editor_value()
	local text, _, caret = self:limit_edit(self:normalize(raw))
	if text ~= raw then
		self:replace_editor_value(
			text,
			caret and #split_clusters(text:sub(1, caret)) or self:editor_cursor()
		)
	end
	if text ~= self.last_synced then
		self.last_synced = text
		local settled = self:write_value(text)
		if settled ~= text and self.view.focused_input == self and self.edit_win then
			self:replace_editor_value(settled, self:editor_cursor())
			self.last_synced = settled
		end
	end
	self:update_editor()
end

function Input:schedule_overflow_editor()
	if self.overflow_pending or self._blurring or not self:needs_editor(self.last_synced) then
		return
	end
	self.overflow_pending = true
	-- Change windows after Neovim finishes processing the edit in the view buffer.
	vim.schedule(function()
		if self.view.focused_input == self and not self.edit_win and not self.disposed then
			self:sync_from_buffer()
			if
				self.view.focused_input == self
				and self:needs_editor(self.last_synced)
				and self:editor_config()
			then
				local opts = {
					insert = vim.fn.mode():match("^[iR]") ~= nil,
					cursor = byte_to_cluster(
						split_clusters(self.last_synced),
						self.last_cursor_byte
					),
				}
				self:blur({ switching = true, transfer = true })
				self:focus_editor(opts, true)
			end
		end
		self.overflow_pending = false
	end)
end

--- Reads the live buffer line for this focused input, enforces invariants and
--- `max_length`, updates the backing signal / `on_change`, and refreshes extmarks.
function Input:sync_from_buffer()
	if self._internal_edit or self.disposed or self.view.focused_input ~= self then
		return
	end
	if self.edit_win then
		self:sync_editor()
		return
	end
	local win = self.view.win
	if not (win:valid() and self.row ~= nil) then
		return
	end
	local buf = win.buf ---@cast buf integer

	self:enforce_line_invariant()

	local line_count = api.nvim_buf_line_count(buf)
	if self.row >= line_count then
		return
	end

	local raw = api.nvim_buf_get_lines(buf, self.row, self.row + 1, false)[1] or ""
	local final_text, reverted, caret = self:limit_edit(self:normalize(raw))

	if final_text ~= raw then
		local cursor = api.nvim_win_get_cursor(win.win)
		self._internal_edit = true
		api.nvim_buf_set_lines(buf, self.row, self.row + 1, false, { final_text })
		local col = reverted and math.min(self.last_cursor_byte or #final_text, #final_text)
			or caret
			or math.min(#self:normalize(raw:sub(1, cursor[2])), #final_text)
		pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, col })
		self._internal_edit = false
	end

	if final_text ~= self.last_synced then
		local prev_text = self.last_synced
		self.last_synced = final_text
		local settled = self:write_value(final_text)
		if settled ~= final_text and not self.disposed and self.view.focused_input == self then
			-- Controlled getter transformed or rejected the edit.
			local cursor = api.nvim_win_get_cursor(win.win)
			self._internal_edit = true
			api.nvim_buf_set_lines(buf, self.row, self.row + 1, false, { settled })
			local col = settled == prev_text
					and math.min(self.last_cursor_byte or #settled, #settled)
				or math.min(cursor[2], #settled)
			pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, col })
			self._internal_edit = false
			self.last_synced = settled
		end
	end

	local cur = api.nvim_win_get_cursor(win.win)
	if cur[1] - 1 == self.row then
		self.last_cursor_byte = cur[2]
	end
	self:render_decorations()
	self:schedule_overflow_editor()
end

--- Updates the live buffer line when a controlled value changes externally.
---@param new_val string
function Input:apply_external_value(new_val)
	if self.disposed or self.view.focused_input ~= self or self._internal_edit then
		return
	end
	if self.edit_win then
		if api.nvim_win_is_valid(self.edit_win) then
			local old = self:editor_value()
			if old ~= new_val then
				local pos = self:editor_cursor()
				if vim.fn.mode():match("^[iR]") and pos >= #split_clusters(old) then
					pos = #split_clusters(new_val)
				end
				self:replace_editor_value(new_val, pos)
			end
			self.last_synced = new_val
			self:render_decorations()
			self:measure_editor()
		end
		return
	end
	local win = self.view.win
	if not (win:valid() and self.row ~= nil) then
		return
	end
	local buf = win.buf ---@cast buf integer
	local line = api.nvim_buf_get_lines(buf, self.row, self.row + 1, false)[1] or ""
	if line == new_val then
		self.last_synced = new_val
		self:render_decorations()
		self:schedule_overflow_editor()
		return
	end

	local cursor = api.nvim_win_get_cursor(win.win)
	local mode = vim.fn.mode()
	local is_insert = mode:sub(1, 1) == "i" or mode:sub(1, 1) == "R"
	local was_at_end = is_insert and cursor[2] >= #line
	self._internal_edit = true
	api.nvim_buf_set_lines(buf, self.row, self.row + 1, false, { new_val })
	local col
	if was_at_end then
		col = #new_val
	else
		local clusters = split_clusters(new_val)
		col = math.min(cursor[2], #new_val)
		-- Snap to a valid UTF-8 cluster boundary.
		if col < #new_val then
			local idx = byte_to_cluster(clusters, col)
			col = cluster_to_byte(clusters, idx, #new_val)
		end
	end
	pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, col })
	self._internal_edit = false
	self.last_synced = new_val
	self.last_cursor_byte = col
	self:render_decorations()
	self:schedule_overflow_editor()
end

--- Called by `Mochi.view` on `CursorMoved` while this input is focused.
--- Returns `true` if the cursor stayed on the input row (suppressing view snap),
--- or blurs and returns `false` if the user moved onto another row in Normal mode.
---@return boolean stayed
function Input:on_cursor_moved()
	if self.disposed or self.view.focused_input ~= self then
		return false
	end
	if self.edit_win then
		return false
	end
	if self._internal_edit then
		return true
	end
	local win = self.view.win
	if not (win:valid() and self.row ~= nil) then
		return false
	end
	if self:enforce_line_invariant() ~= nil then
		self:sync_from_buffer()
		return true
	end
	local cursor = api.nvim_win_get_cursor(win.win)
	if cursor[1] - 1 ~= self.row then
		-- Moving off the input line in Normal/Visual mode blurs cleanly.
		self:blur()
		return false
	end
	self.last_cursor_byte = cursor[2]
	self:render_decorations()
	return true
end

--- Keeps Insert mode cursor pinned to `self.row` and updates horizontal scroll.
function Input:on_cursor_moved_insert()
	if self._internal_edit or self.disposed or self.view.focused_input ~= self then
		return
	end
	local win = self.view.win
	if not (win:valid() and self.row ~= nil) then
		return
	end
	if self:enforce_line_invariant() ~= nil then
		self:sync_from_buffer()
		return
	end
	local cursor = api.nvim_win_get_cursor(win.win)
	if cursor[1] - 1 ~= self.row then
		local line = api.nvim_buf_get_lines(win.buf, self.row, self.row + 1, false)[1] or ""
		local target_col = cursor[1] - 1 < self.row and 0 or #line
		self._internal_edit = true
		pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, target_col })
		self._internal_edit = false
		self.last_cursor_byte = target_col
	else
		self.last_cursor_byte = cursor[2]
	end
	self:render_decorations()
end

--- Fires `on_submit` with the latest value (flushing any queued keystrokes).
function Input:submit()
	if self.disposed or self.view.focused_input ~= self then
		return
	end
	self:sync_from_buffer()
	if self.props.on_submit then
		self.props.on_submit(self:read_value_untracked())
	end
end

--- Moves focus to the next (`delta = 1`) or previous (`delta = -1`) enabled
--- input in the same view.
---@param delta integer
function Input:cycle_focus(delta)
	if self.disposed or self.view.focused_input ~= self then
		return
	end
	local list = self.view.inputs
	if #list <= 1 then
		return
	end
	local index
	for i, other in ipairs(list) do
		if other == self then
			index = i
			break
		end
	end
	if not index then
		return
	end
	for step = 1, #list - 1 do
		local next_idx = ((index - 1 + delta * step) % #list) + 1
		local target = list[next_idx]
		if target and not target.disposed and not target:is_disabled() then
			target:focus()
			return
		end
	end
end

--- Moves through display rows, then continues into the surrounding view.
function Input:move_editor_vertical(delta)
	local editor = self.edit_win
	if not editor or api.nvim_get_current_win() ~= editor then
		return
	end
	local function display_row()
		return api.nvim_win_text_height(editor, {
			end_row = api.nvim_win_get_cursor(editor)[1] - 1,
			end_vcol = vim.fn.virtcol("."),
		}).all
	end

	local count = vim.v.count1
	local before = display_row()
	vim.cmd.normal({ count .. (delta < 0 and "gk" or "gj"), bang = true })
	local remaining = count - math.abs(display_row() - before)
	if remaining <= 0 then
		return
	end

	local parent = self.view.win
	local last = api.nvim_buf_line_count(parent.buf)
	local top = self.row + 1
	local bottom = self.wraps and self.row + self.content_height or top
	if (delta < 0 and top == 1) or (delta > 0 and bottom >= last) then
		return
	end
	local target = delta < 0 and math.max(1, top - remaining) or math.min(last, bottom + remaining)
	self:blur()
	if parent:win_valid() and api.nvim_get_current_win() == parent.win then
		api.nvim_win_set_cursor(
			parent.win,
			{ math.min(target, api.nvim_buf_line_count(parent.buf)), 0 }
		)
	end
end

--- Installs focus-scoped buffer autocmds and minimal keymaps.
function Input:attach_focus_handlers()
	local win = self.view.win
	local buf = self.edit_buf or win.buf ---@cast buf integer

	self.augroup = api.nvim_create_augroup(("mochi_input_%d_%d"):format(win.id, self.id), {
		clear = true,
	})

	api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
		group = self.augroup,
		buffer = buf,
		callback = function()
			self:sync_from_buffer()
		end,
	})

	api.nvim_create_autocmd(self.edit_win and { "CursorMoved", "CursorMovedI" } or "CursorMovedI", {
		group = self.augroup,
		buffer = buf,
		callback = function()
			if self.edit_win then
				self:update_editor()
			else
				self:on_cursor_moved_insert()
			end
		end,
	})

	api.nvim_create_autocmd({ "InsertLeave", "InsertEnter", "ModeChanged" }, {
		group = self.augroup,
		buffer = buf,
		callback = function()
			if not self._blurring and self.view.focused_input == self then
				self:sync_from_buffer()
			end
		end,
	})

	api.nvim_create_autocmd({ "WinLeave", "BufLeave", "BufWipeout" }, {
		group = self.augroup,
		buffer = buf,
		callback = function()
			if self.edit_win then
				-- WinLeave runs before the window changes; close the editor afterward.
				vim.schedule(function()
					if self.edit_win and api.nvim_get_current_win() ~= self.edit_win then
						self:blur()
					end
				end)
			elseif not self._blurring and self.view.focused_input == self then
				self:blur()
			end
		end,
	})
	if self.edit_win then
		api.nvim_create_autocmd("WinScrolled", {
			group = self.augroup,
			pattern = tostring(win.win),
			callback = function()
				self:place_editor()
			end,
		})
	end

	local saved = { buf = buf, view = not self.edit_win and self.view or nil }
	self.saved_maps = saved

	local function submit()
		self:submit()
	end
	local function cancel()
		self:blur({ cancel = true })
	end
	local function tab_next()
		self:cycle_focus(1)
	end
	local function tab_prev()
		self:cycle_focus(-1)
	end

	-- Wrapped inputs keep Insert-mode Enter for hard line breaks.
	save_and_map(saved, buf, "i", self.wraps and "<C-CR>" or "<CR>", submit)
	save_and_map(saved, buf, "n", "<CR>", submit)

	-- Cancel/blur on <Esc> (in Normal mode by default, or Insert too when esc = "blur") and <C-c>.
	save_and_map(saved, buf, "n", "<Esc>", cancel)
	save_and_map(saved, buf, "n", "<C-c>", cancel)
	save_and_map(saved, buf, "i", "<C-c>", cancel)
	if self.props.esc == "blur" then
		save_and_map(saved, buf, "i", "<Esc>", cancel)
	end

	-- Focus cycling between multiple inputs in the same view.
	save_and_map(saved, buf, "i", "<Tab>", tab_next)
	save_and_map(saved, buf, "n", "<Tab>", tab_next)
	save_and_map(saved, buf, "i", "<S-Tab>", tab_prev)
	save_and_map(saved, buf, "n", "<S-Tab>", tab_prev)

	if self.edit_win then
		for key, delta in pairs({ j = 1, k = -1, ["<Down>"] = 1, ["<Up>"] = -1 }) do
			save_and_map(saved, buf, "n", key, function()
				self:move_editor_vertical(delta)
			end)
		end
	end
	if self.wraps then
		save_and_map(saved, buf, "i", "<Up>", "<C-o>gk")
		save_and_map(saved, buf, "i", "<Down>", "<C-o>gj")
		return
	end

	-- Prevent Insert mode from joining adjacent view rows or wandering onto borders.
	save_and_map(saved, buf, "i", "<BS>", function()
		return vim.fn.col(".") <= 1 and "" or "<BS>"
	end, { expr = true })
	save_and_map(saved, buf, "i", "<C-h>", function()
		return vim.fn.col(".") <= 1 and "" or "<C-h>"
	end, { expr = true })
	save_and_map(saved, buf, "i", "<Del>", function()
		local line = api.nvim_get_current_line()
		return vim.fn.col(".") > #line and "" or "<Del>"
	end, { expr = true })
	save_and_map(saved, buf, "i", "<Up>", "<Nop>")
	save_and_map(saved, buf, "i", "<Down>", "<Nop>")
	-- Prevent Normal mode `o`/`O` from opening extra lines inside a single-line input.
	save_and_map(saved, buf, "n", "o", "<Nop>")
	save_and_map(saved, buf, "n", "O", "<Nop>")

	-- Readline shortcuts in Insert mode (default Neovim meanings copy/insert from
	-- adjacent rendered lines or start digraphs, which aren't useful in an input).
	save_and_map(saved, buf, "i", "<C-a>", "<Home>")
	save_and_map(saved, buf, "i", "<C-e>", "<End>")
	save_and_map(saved, buf, "i", "<C-k>", function()
		if self.disposed or self.view.focused_input ~= self or self.row == nil then
			return
		end
		local editor = self.edit_win or win.win
		local row = self.edit_win and 0 or self.row
		local cursor = api.nvim_win_get_cursor(editor)
		local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
		local kept = sub(line, 1, cursor[2])
		self._internal_edit = true
		api.nvim_buf_set_lines(buf, row, row + 1, false, { kept })
		pcall(api.nvim_win_set_cursor, editor, { row + 1, #kept })
		self._internal_edit = false
		self:sync_from_buffer()
	end)
end

function Input:focus_editor(opts, transfer)
	local parent = self.view.win.win
	if api.nvim_get_current_win() ~= parent then
		api.nvim_set_current_win(parent)
	end
	local info = vim.fn.getwininfo(parent)[1]
	if info and (self.row + 1 < info.topline or self.row + 1 > info.botline) then
		api.nvim_win_set_cursor(parent, { self.row + 1, 0 })
	end
	local config = self:editor_config()
	if not config then
		return
	end
	local text = self:read_value_untracked()
	local buf = api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text, "\n", { plain = true }))
	local editor = api.nvim_open_win(
		buf,
		false,
		vim.tbl_extend("force", config, {
			style = "minimal",
			border = "none",
		})
	)
	self.edit_buf, self.edit_win, self.edit_config = buf, editor, config
	for _, mode in ipairs({ "n", "i", "v", "x", "s", "o" }) do
		local maps = api.nvim_buf_get_keymap(self.view.win.buf, mode)
		api.nvim_buf_call(buf, function()
			for _, map in ipairs(maps) do
				if not self.view.key_stacks[mode .. " " .. map.lhs] then
					vim.fn.mapset(mode, false, map)
				end
			end
		end)
	end
	local wo = vim.wo[editor]
	wo.wrap, wo.linebreak, wo.breakindent = self.wraps, self.wraps, false
	wo.showbreak = ""
	wo.scrolloff, wo.sidescrolloff = 0, 0
	wo.smoothscroll = self.wraps
	wo.fillchars = "eob: "
	wo.conceallevel, wo.concealcursor = 2, "nvic"
	self.last_synced = text
	self.view.focused_input = self
	self.focused(true)
	api.nvim_set_current_win(editor)
	self.view:sync_cursor()
	self:attach_focus_handlers()
	self:move_editor_cursor(opts)
	self:render_decorations()
	self:measure_editor()
	if not transfer and self.props.on_focus then
		self.props.on_focus()
	end
	self.view:request_commit()
	if reactive.forced() then
		reactive.flush()
	end
end

function Input:move_editor_cursor(opts)
	local pos = opts.cursor
	if opts.col ~= nil and pos == nil then
		pos = self:editor_position_at(opts.row or self.row, opts.col)
	end
	pos = pos or #split_clusters(self:editor_value())
	self:set_editor_cursor(pos)
	if opts.insert ~= false and not vim.fn.mode():match("^[iR]") then
		local at = api.nvim_win_get_cursor(self.edit_win)
		local line = api.nvim_buf_get_lines(self.edit_buf, at[1] - 1, at[1], false)[1]
		local prefix = api.nvim_buf_get_lines(self.edit_buf, 0, at[1], false)
		local end_pos = #split_clusters(table.concat(prefix, "\n"))
		vim.cmd.startinsert({ bang = pos >= end_pos and #line > 0 })
	end
end

--- Positions the caret at a 0-indexed buffer column `col` (e.g. from mouse click).
---@param col integer
---@param enter_insert? boolean
function Input:place_cursor_at_col(col, enter_insert)
	local win = self.view.win
	if not (win:valid() and self.row ~= nil) then
		return
	end
	local line = api.nvim_buf_get_lines(win.buf, self.row, self.row + 1, false)[1] or ""
	local clusters = split_clusters(line)
	local mask_ch = self:mask_char()
	local mask_w = mask_ch and select(2, first_grapheme(mask_ch)) or nil
	local widths = {}
	for i = 1, #clusters do
		widths[i] = mask_w or clusters[i].width
	end

	local rel_col = col - self.content_x
	local cluster_idx = self:col_to_cluster(clusters, widths, rel_col)
	local target_byte = cluster_to_byte(clusters, cluster_idx, #line)

	local at_end = cluster_idx >= #clusters
	local mode = vim.fn.mode()
	local is_insert = mode:sub(1, 1) == "i" or mode:sub(1, 1) == "R"
	if enter_insert then
		if is_insert then
			pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, target_byte })
		elseif at_end then
			pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, math.max(#line - 1, 0) })
			vim.cmd.startinsert({ bang = true })
		else
			pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, target_byte })
			vim.cmd.startinsert()
		end
	else
		local max_col = is_insert and #line or math.max(#line - 1, 0)
		pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, math.min(target_byte, max_col) })
	end
	self.last_cursor_byte = target_byte
	self:render_decorations()
end

--- Focuses this input, entering real Neovim editing directly on its row.
---@param opts? { row?: integer, col?: integer, cursor?: integer, insert?: boolean }
function Input:focus(opts)
	opts = opts or {}
	if self.disposed or self:is_disabled() then
		return
	end
	local win = self.view.win
	if not win:valid() then
		return
	end

	if self.view.focused_input == self then
		if self.edit_win then
			api.nvim_set_current_win(self.edit_win)
			if opts.col ~= nil or opts.cursor ~= nil then
				self:move_editor_cursor(opts)
			elseif opts.insert ~= false and not vim.fn.mode():match("^[iR]") then
				vim.cmd.startinsert()
			end
		elseif opts.col ~= nil then
			self:place_cursor_at_col(opts.col, opts.insert ~= false)
		elseif opts.cursor ~= nil then
			local line = api.nvim_buf_get_lines(win.buf, self.row, self.row + 1, false)[1] or ""
			local clusters = split_clusters(line)
			local target = cluster_to_byte(clusters, opts.cursor, #line)
			local at_end = opts.cursor >= #clusters
			local in_insert = vim.fn.mode():sub(1, 1) == "i"
			if opts.insert ~= false and in_insert then
				pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, target })
			elseif opts.insert ~= false and at_end then
				pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, math.max(#line - 1, 0) })
				vim.cmd.startinsert({ bang = true })
			else
				pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, target })
				if opts.insert ~= false then
					vim.cmd.startinsert()
				end
			end
			self.last_cursor_byte = target
			self:render_decorations()
		elseif opts.insert ~= false and vim.fn.mode():sub(1, 1) ~= "i" then
			vim.cmd.startinsert()
		end
		return
	end

	-- Blur any other currently focused input in this view first without stopping
	-- Insert mode so switching directly between inputs stays seamlessly in Insert.
	local keep_insert = opts.insert ~= false
	if self.view.focused_input then
		self.view.focused_input:blur({ switching = keep_insert })
		reactive.flush()
	end

	if not self:refresh_rect() then
		self.view:after_commit(function()
			if not self.disposed and not self:is_disabled() then
				self:focus(opts)
			end
		end)
		return
	end
	if self.wraps then
		self:focus_editor(opts)
		return
	end

	local buf = win.buf ---@cast buf integer
	if self.row >= api.nvim_buf_line_count(buf) then
		return
	end

	if api.nvim_get_current_win() ~= win.win then
		pcall(api.nvim_set_current_win, win.win)
	end
	local current = self:read_value_untracked()

	-- Snapshot the rendered lines so we can restore surrounding lines if needed.
	local all_lines = api.nvim_buf_get_lines(buf, 0, -1, false)
	self.view.shadow_lines = all_lines
	self.engine_line = all_lines[self.row + 1] or ""
	self.engine_marks = self.view.row_marks and self.view.row_marks[self.row + 1] or nil
	if self:needs_editor(current) then
		self.view.shadow_lines = nil
		self:focus_editor(opts)
		return
	end

	self.saved_conceallevel =
		api.nvim_get_option_value("conceallevel", { scope = "local", win = win.win })
	self.saved_concealcursor =
		api.nvim_get_option_value("concealcursor", { scope = "local", win = win.win })
	self.saved_wrap = api.nvim_get_option_value("wrap", { scope = "local", win = win.win })

	vim.bo[buf].modifiable = true
	api.nvim_set_option_value("conceallevel", 2, { scope = "local", win = win.win })
	api.nvim_set_option_value("concealcursor", "nvic", { scope = "local", win = win.win })
	-- With nowrap, Neovim scrolls the window to the cursor's raw column before
	-- it applies conceal. The input already scrolls its visible text separately.
	api.nvim_set_option_value("wrap", true, { scope = "local", win = win.win })

	self.last_synced = current
	self.view.focused_input = self
	self.focused(true)
	self:track_buffer_changes(buf)

	-- Swap only this row to hold the live editable text.
	self._internal_edit = true
	api.nvim_buf_set_lines(buf, self.row, self.row + 1, false, { current })
	self._internal_edit = false

	-- Ensure hidden cursor is shown while editing.
	self.view:sync_cursor()

	-- Place cursor at clicked column, requested cluster offset, or end of value.
	local enter_insert = opts.insert ~= false
	if opts.col ~= nil then
		self:place_cursor_at_col(opts.col, enter_insert)
	else
		local clusters = split_clusters(current)
		local target_idx = opts.cursor ~= nil and math.max(0, math.min(opts.cursor, #clusters))
			or #clusters
		local target_byte = cluster_to_byte(clusters, target_idx, #current)
		local at_end = target_idx >= #clusters
		local already_insert = vim.fn.mode():sub(1, 1) == "i"
		if enter_insert then
			if already_insert then
				pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, target_byte })
			elseif at_end then
				pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, math.max(#current - 1, 0) })
				vim.cmd.startinsert({ bang = true })
			else
				pcall(api.nvim_win_set_cursor, win.win, { self.row + 1, target_byte })
				vim.cmd.startinsert()
			end
		else
			pcall(
				api.nvim_win_set_cursor,
				win.win,
				{ self.row + 1, math.min(target_byte, math.max(#current - 1, 0)) }
			)
		end
		self.last_cursor_byte = target_byte
		self:render_decorations()
	end

	self:attach_focus_handlers()

	if self.props.on_focus then
		self.props.on_focus()
	end
	self.view:request_commit()
	if reactive.forced() then
		reactive.flush()
	end
end

--- Blurs this input, restoring the row to normal rendered view text.
---@param opts? { cancel?: boolean, unmounting?: boolean, switching?: boolean, transfer?: boolean }
function Input:blur(opts)
	opts = opts or {}
	if self.view.focused_input ~= self or self._blurring then
		return
	end
	self._blurring = true

	local win = self.view.win
	local editor = self.edit_win
	local buf = win.buf
	local buf_valid = buf and api.nvim_buf_is_valid(buf)
	local win_valid = win:win_valid()

	if not opts.unmounting and not opts.transfer and (editor or (buf_valid and win_valid)) then
		self:sync_from_buffer()
	end

	if self.augroup then
		pcall(api.nvim_del_augroup_by_id, self.augroup)
		self.augroup = nil
	end
	if self.saved_maps then
		restore_maps(self.saved_maps)
	end
	self.saved_maps = nil

	self.view.focused_input = nil
	self.view.shadow_lines = nil
	self.buffer_changes = nil

	if buf_valid then
		---@cast buf integer
		api.nvim_buf_clear_namespace(buf, self.view.input_ns, 0, -1)
	end

	-- Exit Insert / Replace / Visual mode cleanly if active in this window,
	-- unless switching directly into another input in Insert mode.
	local current_win = api.nvim_get_current_win()
	if
		not opts.switching and (current_win == editor or (not editor and current_win == win.win))
	then
		local mode = vim.fn.mode()
		local m0 = mode:sub(1, 1)
		if m0 == "i" or m0 == "R" then
			vim.cmd.stopinsert()
		elseif m0 == "v" or m0 == "V" or m0 == "\22" then
			vim.cmd.normal({ "\27", bang = true })
		end
	end

	if editor then
		self.edit_win, self.edit_buf, self.edit_config = nil, nil, nil
		self.edit_rows = nil
		if self.wraps and not opts.unmounting then
			self.view.commands:set_style(self.edit_height_node, "min_height", "auto")
		end
		if editor and api.nvim_win_is_valid(editor) then
			api.nvim_win_close(editor, true)
		end
	end

	-- The next frame may paint an identical row and emit no patch for it.
	if not editor and buf_valid and self.row ~= nil then
		---@cast buf integer
		local count = api.nvim_buf_line_count(buf)
		if self.row < count then
			vim.bo[buf].modifiable = true
			api.nvim_buf_set_lines(buf, self.row, self.row + 1, false, { self.engine_line or "" })
		end
	end

	if buf_valid then
		vim.bo[buf].modifiable = false
	end
	if win_valid then
		if self.saved_conceallevel ~= nil then
			api.nvim_set_option_value(
				"conceallevel",
				self.saved_conceallevel,
				{ scope = "local", win = win.win }
			)
		end
		if self.saved_concealcursor ~= nil then
			api.nvim_set_option_value(
				"concealcursor",
				self.saved_concealcursor,
				{ scope = "local", win = win.win }
			)
		end
		if self.saved_wrap ~= nil then
			api.nvim_set_option_value("wrap", self.saved_wrap, { scope = "local", win = win.win })
		end
	end
	self.saved_conceallevel, self.saved_concealcursor, self.saved_wrap = nil, nil, nil

	self.scroll_idx = 0
	if not opts.transfer then
		self.focused(false)
	end
	self.view:sync_cursor()
	if not opts.unmounting then
		self.view:request_commit()
	end

	self._blurring = false

	if not opts.transfer and self.props.on_blur then
		self.props.on_blur()
	end
	if opts.cancel and self.props.on_cancel then
		self.props.on_cancel(self:read_value_untracked())
	end
end

--- Mounts an `m.input` control node into `view`.
---@param view mochi.view
---@param parent integer
---@param before? integer
---@param props mochi.input.props
function M.mount(view, parent, before, props)
	define_groups()
	props = props or {}
	local wraps = props.white_space == "pre-wrap"

	local display_name = props.display or "block"
	if display_name ~= "block" and display_name ~= "inline" then
		error(("input display `%s` must be `block` or `inline`"):format(tostring(display_name)), 0)
	end

	local id = view:next_id()
	view.commands:create(id, DISPLAY[display_name])
	view.commands:insert(parent, id, before)

	-- Build box props for `mount.apply_props`, letting our effects own style,
	-- border highlight, interactive, and press handler cleanly.
	local box_props = {}
	for k, v in pairs(props) do
		if
			k ~= "style"
			and k ~= "border"
			and k ~= "border_style"
			and k ~= "border_sides"
			and k ~= "on_press"
			and k ~= "interactive"
			and k ~= "children"
		then
			box_props[k] = v
		end
	end
	if box_props.height == nil then
		box_props.height = wraps and "auto" or 1
	end
	if wraps then
		box_props.white_space = "normal"
		box_props.min_height = box_props.min_height or 1
		if box_props.overflow_y == nil and box_props.overflow == nil then
			box_props.overflow_y = "clip"
		end
	elseif box_props.white_space == nil then
		box_props.white_space = "nowrap"
	end
	if box_props.overflow_x == nil and box_props.overflow == nil then
		box_props.overflow_x = "hidden"
	end
	if
		display_name == "inline"
		and box_props.width == nil
		and box_props.grow == nil
		and box_props.basis == nil
		and box_props.min_width == nil
	then
		box_props.width = 20
	end

	local mount_mod = require("mochi.view.mount")
	mount_mod.apply_props(view, id, "input", box_props)

	local is_signal = reactive.is_signal(props.value)
	local is_getter = type(props.value) == "function" and not is_signal
	local initial = type(props.value) == "string" and props.value or (props.default_value or "")

	local self = setmetatable({
		view = view,
		id = id,
		props = props,
		wraps = wraps,
		is_signal = is_signal,
		is_getter = is_getter,
		internal = (not is_signal and not is_getter) and reactive.signal(initial) or nil,
		focused = reactive.signal(false),
		viewport_width = reactive.signal(nil),
		scroll_idx = 0,
		content_x = 0,
		content_width = 0,
		content_height = 0,
		engine_line = "",
		engine_marks = nil,
		last_synced = "",
		last_cursor_byte = 0,
		disposed = false,
	}, Input)

	-- The content block can follow the native editor's wrap while focused.
	if wraps then
		self.edit_height_node = view:next_id()
		view.commands:create(self.edit_height_node, DISPLAY.block)
		view.commands:insert(id, self.edit_height_node)
	end

	-- Inner span + text node for blurred rendering.
	local span_id = view:next_id()
	view.commands:create(span_id, DISPLAY.inline)
	view.commands:insert(self.edit_height_node or id, span_id)

	local text_id = view:next_id()
	view.commands:create_text(text_id, "")
	view.commands:insert(span_id, text_id)

	-- Register in view's ordered input list for Tab/S-Tab cycling.
	table.insert(view.inputs, self)

	-- Click or <CR> press on the box focuses the input (at clicked column if mouse).
	view:set_handler(id, function(event)
		if self:is_disabled() then
			return
		end
		self:focus(event)
	end, props.click)

	-- Track layout content position and width changes (responsive flex/grid/resize/reorder).
	local prev_x, prev_w
	local autofocus = props.auto_focus
	local unsubscribe_commit = view:on_commit(function()
		if self.disposed then
			return
		end
		if not self:refresh_rect() then
			return
		end
		if self.edit_win then
			self:place_editor()
		elseif not wraps and self.view.focused_input == self then
			self:schedule_overflow_editor()
		end
		if not wraps and (self.content_width ~= prev_w or self.content_x ~= prev_x) then
			local width_changed = self.content_width ~= prev_w
			prev_x, prev_w = self.content_x, self.content_width
			if width_changed then
				self.viewport_width(prev_w)
			end
			if self.view.focused_input == self then
				self:render_decorations()
			end
			if width_changed and reactive.forced() then
				reactive.flush()
			end
		end
		if autofocus and view.win:valid() then
			autofocus = false
			self:focus()
		end
	end)

	reactive.on_cleanup(function()
		self.disposed = true
		unsubscribe_commit()
		view:set_handler(id, nil)
		for i, other in ipairs(view.inputs) do
			if other == self then
				table.remove(view.inputs, i)
				break
			end
		end
		if view.focused_input == self then
			self:blur({ unmounting = true })
		end
	end)

	-- Reactive container style (disabled > focus_style > style).
	reactive.effect(function()
		local disabled = self:is_disabled()
		local is_focused = self.focused()
		local active
		if disabled then
			active = read_prop(props.disabled_style)
			if active == nil then
				active = "MochiInputDisabled"
			end
		elseif is_focused and props.focus_style ~= nil then
			active = read_prop(props.focus_style)
		else
			active = read_prop(props.style)
		end
		view.commands:set_style(id, "hl", hl.id(active))
		view:request_commit()
		if is_focused and self.view.focused_input == self then
			reactive.untrack(function()
				self:render_decorations()
				return nil
			end)
		end
	end)

	if type(props.cursor_style) == "function" then
		reactive.effect(function()
			props.cursor_style()
			if self.focused() and self.view.focused_input == self then
				reactive.untrack(function()
					self:render_decorations()
					return nil
				end)
			end
		end)
	end

	-- Reactive border (supports focus_border_style and reactive border/border_sides/border_style).
	if props.border then
		reactive.effect(function()
			local border = read_prop(props.border) ---@type string|false|mochi.view.border_preset?
			local sides = read_prop(props.border_sides) ---@type string[]?
			local is_focused = self.focused()
			local border_style
			if is_focused and props.focus_border_style ~= nil then
				border_style = read_prop(props.focus_border_style)
			else
				border_style = read_prop(props.border_style)
			end
			if border_style == nil and border == "half" then
				local bg = is_focused and props.focus_style ~= nil and read_prop(props.focus_style)
					or read_prop(props.style)
				if type(bg) == "string" then
					border_style = hl.edge(bg)
				end
			end
			view.commands:set_border(id, border, sides, hl.id(border_style))
			view:request_commit()
		end)
	end

	-- Reactive disabled state: updates interactivity and blurs immediately if disabled while focused.
	reactive.effect(function()
		local disabled = self:is_disabled()
		view.commands:set_style(id, "interactive", not disabled)
		view:request_commit()
		if disabled and self.view.focused_input == self then
			reactive.untrack(function()
				self:blur()
				return nil
			end)
		end
	end)

	-- Reactive value / placeholder / mask / viewport rendering (and live external sync).
	reactive.effect(function()
		local val = self:read_value()
		local placeholder = read_prop(props.placeholder)
		placeholder = placeholder ~= nil and tostring(placeholder) or ""
		local mask_ch = self:mask_char()
		local vw = self.viewport_width()
		local is_focused = self.focused()
		local ph_style = read_prop(props.placeholder_style)
		if ph_style == nil then
			ph_style = "MochiInputPlaceholder"
		end

		if is_focused then
			-- External controlled update while focused syncs straight into the live buffer line.
			reactive.untrack(function()
				self:apply_external_value(val)
				return nil
			end)
		end

		local shown, span_hl = "", 0
		if #val == 0 then
			if #placeholder > 0 then
				shown = not wraps and vw and vw > 0 and (clip_text(placeholder, vw)) or placeholder
				span_hl = hl.id(ph_style)
			end
		else
			local display_val = val
			if mask_ch then
				if wraps then
					display_val = (
						val:gsub("[^\n]+", function(line)
							return mask_ch:rep(#split_clusters(line))
						end)
					)
				else
					display_val = mask_ch:rep(#split_clusters(val))
				end
			end
			shown = not wraps and vw and vw > 0 and (clip_text(display_val, vw)) or display_val
			span_hl = 0
		end

		view.commands:set_text(text_id, shown)
		view.commands:set_style(span_id, "hl", span_hl)
		view:request_commit()
	end)

	-- Expose imperative handle via `props.ref`.
	if props.ref then
		---@type mochi.input.handle
		local handle = {
			focus = function(opts)
				self:focus(opts)
			end,
			blur = function()
				self:blur()
			end,
			is_focused = function()
				return self.focused()
			end,
			value = function(next_val)
				if next_val == nil then
					if self.view.focused_input == self then
						self:sync_from_buffer()
					end
					return self:read_value_untracked()
				end
				next_val = self:normalize(tostring(next_val))
				if self.internal then
					self.internal(next_val)
				elseif self.is_signal then
					self.props.value(next_val)
				elseif self.props.on_change then
					self.props.on_change(next_val)
				end
				if self.view.focused_input == self then
					self:apply_external_value(self:read_value_untracked())
				end
				return self:read_value_untracked()
			end,
			cursor = function()
				if self.edit_win and api.nvim_win_is_valid(self.edit_win) then
					return self:editor_cursor()
				end
				if self.view.focused_input == self and view.win:valid() and self.row ~= nil then
					local line = api.nvim_buf_get_lines(view.win.buf, self.row, self.row + 1, false)[1]
						or ""
					local clusters = split_clusters(line)
					local cur = api.nvim_win_get_cursor(view.win.win)
					local byte_col = cur[1] - 1 == self.row and cur[2] or #line
					if vim.fn.mode():sub(1, 1) == "i" and byte_col >= #line then
						return #clusters
					end
					return byte_to_cluster(clusters, byte_col)
				end
				return #split_clusters(self:read_value_untracked())
			end,
			set_cursor = function(pos)
				if self.edit_win then
					if api.nvim_win_is_valid(self.edit_win) then
						self:set_editor_cursor(pos)
						self:render_decorations()
					end
					return
				end
				if self.view.focused_input == self and view.win:valid() and self.row ~= nil then
					local line = api.nvim_buf_get_lines(view.win.buf, self.row, self.row + 1, false)[1]
						or ""
					local clusters = split_clusters(line)
					local clamped = math.max(0, math.min(pos, #clusters))
					local target = cluster_to_byte(clusters, clamped, #line)
					local mode = vim.fn.mode()
					local is_insert = mode:sub(1, 1) == "i" or mode:sub(1, 1) == "R"
					local max_col = is_insert and #line or math.max(#line - 1, 0)
					pcall(
						api.nvim_win_set_cursor,
						view.win.win,
						{ self.row + 1, math.min(target, max_col) }
					)
					self.last_cursor_byte = target
					self:render_decorations()
				end
			end,
		}
		props.ref(handle)
	end
end

return M
