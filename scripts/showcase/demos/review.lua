-- Review of what an AI agent changed, hunk by hunk: the files it touched, each
-- change as code colored by tree-sitter, and buttons to accept or reject it.
-- A rejected hunk folds away and goes back to the agent. Fullscreen (`f`) goes
-- through the code line by line, where a range of lines can be selected and
-- commented on. When every hunk has an answer, the accepted ones are applied.
-- Sample data.
--
-- Keys: j / k hunk (a line in fullscreen), y accept, n reject, u undo, A accept
-- all, <Tab> next file, f fullscreen, v select lines, c comment, <CR> apply.
local m = require("mochi")
local T = require("demos.theme")
local ic = T.ic

local M = {}

M.TASK = "add rate limiting to the gateway"
M.COMMENT = "Check that rate and burst are positive before building one."

-- Each hunk is a list of { sign, text }: "+" added, "-" removed, " " context.
local FILES = {
	{
		path = "lua/gateway/limiter.lua",
		kind = "A",
		hunks = {
			{
				header = "@@ -0,0 +1,5 @@ a token bucket",
				lines = {
					{ "+", "local Limiter = {}" },
					{ "+", "Limiter.__index = Limiter" },
					{ "+", "function Limiter.new(rate, burst)" },
					{
						"+",
						"  return setmetatable({ rate = rate, burst = burst, tokens = burst }, Limiter)",
					},
					{ "+", "end" },
				},
			},
			{
				header = "@@ -0,0 +6,7 @@ take a token",
				lines = {
					{ "+", "function Limiter:take(now)" },
					{
						"+",
						"  self.tokens = math.min(self.burst, self.tokens + (now - self.last) * self.rate)",
					},
					{ "+", "  self.last = now" },
					{ "+", "  if self.tokens < 1 then return false end" },
					{ "+", "  self.tokens = self.tokens - 1" },
					{ "+", "  return true" },
					{ "+", "end" },
				},
			},
		},
	},
	{
		path = "lua/gateway/init.lua",
		kind = "M",
		hunks = {
			{
				header = "@@ -41,4 +41,7 @@ function Gateway:handle(req)",
				lines = {
					{ " ", "  local route = self.router:match(req.path)" },
					{ "-", "  return route.handler(req)" },
					{ "+", "  if not self.limiter:take(vim.uv.now() / 1000) then" },
					{ "+", "    return { status = 429, body = \"slow down\" }" },
					{ "+", "  end" },
					{ "+", "  return route.handler(req)" },
				},
			},
		},
	},
	{
		path = "tests/limiter_spec.lua",
		kind = "A",
		hunks = {
			{
				header = "@@ -0,0 +1,6 @@ a burst goes through",
				lines = {
					{ "+", "describe(\"limiter\", function()" },
					{ "+", "  it(\"lets a burst through\", function()" },
					{ "+", "    local l = Limiter.new(1, 3)" },
					{ "+", "    for _ = 1, 3 do assert.is_true(l:take(0)) end" },
					{ "+", "  end)" },
				},
			},
			{
				header = "@@ -0,0 +7,6 @@ it refills",
				lines = {
					{ "+", "  it(\"refills over time\", function()" },
					{ "+", "    local l = Limiter.new(1, 1)" },
					{ "+", "    l:take(0)" },
					{ "+", "    assert.is_false(l:take(0.5))" },
					{ "+", "    assert.is_true(l:take(2))" },
					{ "+", "  end)" },
				},
			},
		},
	},
}

-- Every hunk in order, with where it is.
local ORDER = {}
for fi, f in ipairs(FILES) do
	for hi, h in ipairs(f.hunks) do
		ORDER[#ORDER + 1] = { fi = fi, hi = hi, n = #ORDER + 1, id = fi .. "." .. hi, data = h }
	end
end

local function counts(lines)
	local add, del = 0, 0
	for _, l in ipairs(lines) do
		add = add + (l[1] == "+" and 1 or 0)
		del = del + (l[1] == "-" and 1 or 0)
	end
	return add, del
end

--- The rows of a file for the fullscreen view: a header row for each hunk, then
--- its lines, numbered as in the new file (a removed line has no number).
local function build_lines(fi)
	local out = {}
	for _, h in ipairs(ORDER) do
		if h.fi == fi then
			local num = tonumber(h.data.header:match("%+(%d+)")) or 1
			out[#out + 1] = { head = true, text = h.data.header, n = h.n }
			for _, l in ipairs(h.data.lines) do
				local row = { sign = l[1], text = l[2], n = h.n }
				if l[1] ~= "-" then
					row.num = num
					num = num + 1
				end
				out[#out + 1] = row
			end
		end
	end
	for i, row in ipairs(out) do
		row.i = i
		row.key = fi .. ":" .. i
	end
	return out
end

--- The first line of a hunk, or of any, in `rows`.
local function first_code(rows, n)
	for i, row in ipairs(rows) do
		if not row.head and row.n == n then
			return i
		end
	end
	for i, row in ipairs(rows) do
		if not row.head then
			return i
		end
	end
	return 1
end

--- The line `d` away from `from`, passing over hunk headers; `from` at an end.
local function step(rows, from, d)
	local i = from + d
	while rows[i] and rows[i].head do
		i = i + d
	end
	return rows[i] and i or from
end

local function highlights()
	local c = T.c
	local set = function(name, v)
		vim.api.nvim_set_hl(0, name, v)
	end
	set("RPillAcc", { fg = c.crust, bg = c.green, bold = true })
	set("RPillRej", { fg = c.crust, bg = c.red, bold = true })
	set("RPillWait", { fg = c.subtext, bg = c.surface1, bold = true })
	set("RPillVisual", { fg = c.crust, bg = c.blue, bold = true })
	set("RAgent", { fg = c.crust, bg = c.peach, bold = true })
	set("RBtnAcc", { fg = c.crust, bg = c.green, bold = true })
	set("RBtnRej", { fg = c.crust, bg = c.red, bold = true })
	set("RBtnApply", { fg = c.crust, bg = c.mauve, bold = true })
	set("RBtnOff", { fg = c.subtext, bg = c.surface0, bold = true })
	set("RRange", { bg = "#5a3445" })
	set("RCursor", { bg = c.surface1 })
	set("RPop", { fg = c.text, bg = c.mantle })
	set("RPopBorder", { fg = c.mauve, bg = c.mantle })
	set("RPopTitle", { fg = c.crust, bg = c.mauve, bold = true })
end

function M.open()
	T.setup()
	highlights()
	local view, win = T.screen({ snap = false, press_key = false })

	local state = m.signal({}) -- hunk id -> "accepted" | "rejected"
	local sel = m.signal(1) -- index into ORDER
	local toast = m.signal(nil)
	local full = m.signal(false) -- the fullscreen view of a file's code
	local cur = m.signal(1) -- the line of the cursor, in the rows of the file
	local anchor = m.signal(nil) -- where a selection of lines started
	local comments = m.signal({}) -- { fi, from, to, label, text }
	local popup = nil -- the comment being written

	local function status(id)
		return state()[id] or "pending"
	end
	local function current()
		return ORDER[sel()]
	end
	local function tally()
		local acc, rej = 0, 0
		for _, h in ipairs(ORDER) do
			local s = state()[h.id]
			acc = acc + (s == "accepted" and 1 or 0)
			rej = rej + (s == "rejected" and 1 or 0)
		end
		return acc, rej, #ORDER
	end
	local reviewed = m.memo(function()
		local acc, rej = tally()
		return acc + rej
	end)
	local rows_here = m.memo(function()
		return build_lines(current().fi)
	end)

	local function range()
		local a = anchor() or cur()
		return math.min(a, cur()), math.max(a, cur())
	end
	local function in_range(i)
		local a = anchor()
		return a ~= nil and i >= math.min(a, cur()) and i <= math.max(a, cur())
	end
	local function comment_over(i)
		for _, c in ipairs(comments()) do
			if c.fi == current().fi and i >= c.from and i <= c.to then
				return c
			end
		end
	end
	local function comment_ending(i)
		for _, c in ipairs(comments()) do
			if c.fi == current().fi and c.to == i then
				return c
			end
		end
	end

	local A = {}

	---------------------------------------------------------------------
	-- Pieces

	local function Pill(id)
		return m.inline({
			style = function()
				local s = status(id)
				return s == "accepted" and "RPillAcc"
					or s == "rejected" and "RPillRej"
					or "RPillWait"
			end,
			m.inline(function()
				local s = status(id)
				return s == "accepted" and (" " .. ic(0xf00c) .. " ACCEPTED ")
					or s == "rejected" and (" " .. ic(0xf00d) .. " REJECTED ")
					or " PENDING "
			end),
		})
	end

	local function Button(label, key, hl, press)
		return m.button({
			on_press = press,
			style = hl,
			padding_left = 1,
			m.inline(label .. " "),
			m.inline(" " .. key .. " ", "XKeyDim"),
		})
	end

	--- Lines of code, colored by tree-sitter, over the background of their sign.
	local function Code(lines)
		local rows = {}
		for i, l in ipairs(lines) do
			local bg = l[1] == "+" and "XDiffAdd" or l[1] == "-" and "XDiffDel" or nil
			rows[i] = m.flex({
				style = bg,
				white_space = "nowrap",
				overflow_x = "hidden",
				m.inline({
					" " .. l[1] .. "  ",
					style = l[1] == "+" and "Xgreen" or l[1] == "-" and "Xred" or "XMuted",
				}),
				m.code({ l[2], lang = "lua" }, bg or "Xtext"),
			})
		end
		return m.block(rows)
	end

	local function Hunk(h)
		local id = h.id
		local function card(on)
			return m.block({
				border = "rounded",
				border_style = on and "XCardFocus" or "XCardBorder",
				m.flex({
					justify = "between",
					padding = { 0, 1 },
					m.block({
						h.data.header,
						style = "Xsky",
						white_space = "nowrap",
						overflow_x = "hidden",
						text_overflow = "…",
						grow = 1,
						basis = 0,
					}),
					Pill(id),
				}),
				m.motion.collapse(function()
					return status(id) ~= "rejected"
				end, Code(h.data.lines)),
				m.show(
					function()
						return status(id) == "rejected"
					end,
					m.block({
						padding = { 0, 1 },
						m.inline(" " .. ic(0xf0e2) .. " ", "Xred"),
						m.inline("sent back to the agent, which will try again", "XMuted"),
					})
				),
				on and m.show(
					function()
						return status(id) == "pending"
					end,
					m.flex({
						gap = 2,
						padding = { 0, 1 },
						Button(ic(0xf00c) .. " Accept", "y", "RBtnAcc", function()
							sel(h.n)
							A.accept()
						end),
						Button(ic(0xf00d) .. " Reject", "n", "RBtnRej", function()
							sel(h.n)
							A.reject()
						end),
						Button(ic(0xf0293) .. " Fullscreen", "f", "RBtnOff", function()
							sel(h.n)
							A.fullscreen(true)
						end),
					}),
					m.flex({
						padding = { 0, 1 },
						Button(ic(0xf0e2) .. " Undo", "u", "RBtnOff", function()
							sel(h.n)
							A.undo()
						end),
						Button(ic(0xf0293) .. " Fullscreen", "f", "RBtnOff", function()
							sel(h.n)
							A.fullscreen(true)
						end),
					})
				) or nil,
			})
		end
		return m.show(function()
			return current().id == id
		end, card(true), card(false))
	end

	local function Files()
		local rows = {}
		for fi, f in ipairs(FILES) do
			local mine = {}
			for _, h in ipairs(ORDER) do
				if h.fi == fi then
					mine[#mine + 1] = h
				end
			end
			local function done()
				local n = 0
				for _, h in ipairs(mine) do
					n = n + (state()[h.id] and 1 or 0)
				end
				return n
			end
			local function rejected()
				for _, h in ipairs(mine) do
					if state()[h.id] == "rejected" then
						return true
					end
				end
				return false
			end
			local add, del = 0, 0
			for _, h in ipairs(f.hunks) do
				local a, d = counts(h.lines)
				add, del = add + a, del + d
			end
			rows[fi] = m.block({
				style = function()
					return current().fi == fi and "XSel" or nil
				end,
				m.flex({
					justify = "between",
					m.inline({
						m.inline(function()
							return current().fi == fi and "▌" or " "
						end, "XSelBar"),
						m.inline(" " .. f.kind .. " ", f.kind == "A" and "Xgreen" or "Xyellow"),
						m.inline(vim.fn.fnamemodify(f.path, ":t"), "Xbtext"),
					}),
					m.inline(function()
						local d = done()
						if d < #mine then
							return d .. "/" .. #mine .. " "
						end
						return (rejected() and ic(0xf00d) or ic(0xf00c)) .. " "
					end, function()
						if done() < #mine then
							return "XMuted"
						end
						return rejected() and "Xred" or "Xgreen"
					end),
				}),
				m.flex({
					justify = "between",
					m.inline("   " .. vim.fn.fnamemodify(f.path, ":h"), "XDim"),
					m.inline({
						m.inline("+" .. add, "Xgreen"),
						m.inline(del > 0 and (" -" .. del) or "", "Xred"),
						m.inline(" "),
					}),
				}),
			})
		end
		return T.card(m, "Files", ic(0xf440), "Xyellow", rows, { width = 34 })
	end

	local function TopBar()
		local add, del = 0, 0
		for _, h in ipairs(ORDER) do
			local a, d = counts(h.data.lines)
			add, del = add + a, del + d
		end
		return m.flex({
			justify = "between",
			style = "XCard",
			padding = { 0, 1 },
			m.inline({
				m.inline(" " .. ic(0xf06a9) .. " Claude Code ", "RAgent"),
				m.inline("  finished: ", "XMuted"),
				m.inline(M.TASK, "Xbtext"),
			}),
			m.inline({
				m.inline(function()
					local n = #comments()
					return n > 0
							and (ic(0xf075) .. " " .. n .. " comment" .. (n > 1 and "s" or "") .. "   ")
						or ""
				end, "Xmauve"),
				m.inline(#FILES .. " files  ", "XMuted"),
				m.inline("+" .. add .. " ", "Xgreen"),
				m.inline("-" .. del, "Xred"),
			}),
		})
	end

	---------------------------------------------------------------------
	-- Fullscreen

	--- A comment, under the last line of the range it is about.
	local function Bubble(i)
		local function mine()
			return comment_ending(i)
		end
		return m.block({
			margin_left = 8,
			margin_right = 2,
			border = "rounded",
			border_style = "Xmauve",
			padding = { 0, 1 },
			m.inline({
				m.inline(ic(0xf075) .. " ", "Xmauve"),
				m.inline("You", "Xbtext"),
				m.inline(function()
					local c = mine()
					return c and ("  ·  lines " .. c.label) or ""
				end, "XMuted"),
			}),
			m.block(function()
				local c = mine()
				return c and c.text or ""
			end, "Xsubtext"),
		})
	end

	local function FullRow(row)
		if row.head then
			return m.flex({
				justify = "between",
				padding = { 0, 1 },
				margin_top = row.i > 1 and 1 or 0,
				m.block({
					row.text,
					style = "Xsky",
					white_space = "nowrap",
					overflow_x = "hidden",
					text_overflow = "…",
					grow = 1,
					basis = 0,
				}),
				Pill(ORDER[row.n].id),
			})
		end
		local bg = row.sign == "+" and "XDiffAdd" or row.sign == "-" and "XDiffDel" or nil
		return m.block({
			m.flex({
				style = function()
					if in_range(row.i) then
						return "RRange"
					end
					return cur() == row.i and "RCursor" or bg
				end,
				white_space = "nowrap",
				overflow_x = "hidden",
				m.inline(function()
					return (cur() == row.i or comment_over(row.i)) and "▌" or " "
				end, "Xmauve"),
				m.inline(("%4s "):format(row.num or ""), "XDim"),
				m.inline(
					" " .. row.sign .. "  ",
					row.sign == "+" and "Xgreen" or row.sign == "-" and "Xred" or "XMuted"
				),
				m.code({ row.text, lang = "lua" }, "Xtext"),
			}),
			m.show(function()
				return comment_ending(row.i) ~= nil
			end, Bubble(row.i)),
		})
	end

	local function Full()
		return m.block({
			m.flex({
				justify = "between",
				padding = { 0, 1 },
				margin_bottom = 1,
				m.inline({
					m.inline(function()
						return FILES[current().fi].path
					end, "Xbtext"),
					m.inline("   " .. ic(0xf0293) .. " fullscreen", "XMuted"),
				}),
				m.flex({
					gap = 2,
					m.inline(function()
						if anchor() then
							local lo, hi = range()
							return (" VISUAL · %d line%s "):format(
								hi - lo + 1,
								hi > lo and "s" or ""
							)
						end
						return " NORMAL "
					end, function()
						return anchor() and "RPillVisual" or "RPillWait"
					end),
					Button("Select", "v", "RBtnOff", function()
						A.visual()
					end),
					Button(ic(0xf075) .. " Comment", "c", "RBtnApply", function()
						A.comment()
					end),
					Button(ic(0xf0294) .. " Exit", "f", "RBtnOff", function()
						A.fullscreen(false)
					end),
				}),
			}),
			m.block({
				border = "rounded",
				border_style = "XCardBorder",
				m.each(rows_here, function(row)
					return FullRow(row())
				end, {
					key = function(row)
						return row.key
					end,
				}),
			}),
		})
	end

	local function Body()
		local hunks_here = m.memo(function()
			local out = {}
			for _, h in ipairs(ORDER) do
				if h.fi == current().fi then
					out[#out + 1] = h
				end
			end
			return out
		end)
		return m.flex({
			gap = 1,
			padding = { 1, 1, 0, 1 },
			Files(),
			m.block({
				grow = 1,
				basis = 0,
				overflow_x = "hidden",
				m.flex({
					justify = "between",
					padding = { 0, 1 },
					m.inline(function()
						return FILES[current().fi].path
					end, "Xbtext"),
					m.inline(function()
						return ("hunk %d of %d"):format(current().hi, #FILES[current().fi].hunks)
					end, "XMuted"),
				}),
				m.each(hunks_here, function(item)
					return Hunk(item())
				end, {
					key = function(h)
						return h.id
					end,
				}),
			}),
		})
	end

	---------------------------------------------------------------------
	-- The footer: one card for how far the review is and what to do next, and
	-- the keys under it, pinned to the bottom.

	local function Chip(key, label)
		return m.inline({
			m.inline(" " .. key .. " ", "XKeyDim"),
			m.inline(" " .. label .. "    ", "XMuted"),
		})
	end

	local function KeyBar()
		local function keys(list)
			local out = {}
			for i, k in ipairs(list) do
				out[i] = Chip(k[1], k[2])
			end
			return m.flex({ justify = "center", m.inline(out) })
		end
		return m.show(
			full,
			keys({
				{ "j/k", "line" },
				{ "v", "select" },
				{ "c", "comment" },
				{ "y", "accept" },
				{ "n", "reject" },
				{ "esc", "back" },
			}),
			keys({
				{ "j/k", "hunk" },
				{ "y", "accept" },
				{ "n", "reject" },
				{ "u", "undo" },
				{ "f", "fullscreen" },
				{ "tab", "file" },
				{ "q", "quit" },
			})
		)
	end

	local function Footer()
		-- a segment for each hunk, colored by what was answered
		local segments = {}
		for i, h in ipairs(ORDER) do
			segments[i] = m.inline("━━━ ", function()
				local s = status(h.id)
				if s == "accepted" then
					return "Xgreen"
				elseif s == "rejected" then
					return "Xred"
				end
				return sel() == i and "Xbtext" or "XDim"
			end)
		end
		local function Count(glyph, hl, value)
			return m.inline(function()
				return glyph .. " " .. value() .. "   "
			end, hl)
		end
		return m.block({
			position = "absolute",
			bottom = 0,
			left = 0,
			right = 0,
			padding = { 0, 1 },
			m.block({
				border = "rounded",
				border_style = "XCardBorder",
				padding = { 0, 1 },
				m.flex({
					justify = "between",
					white_space = "nowrap",
					m.inline({
						segments,
						m.inline("  "),
						m.inline(function()
							return ("%d of %d reviewed"):format(reviewed(), #ORDER)
						end, "Xbtext"),
						m.inline("    "),
						Count(ic(0xf00c), "Xgreen", function()
							return (tally())
						end),
						Count(ic(0xf00d), "Xred", function()
							local _, rej = tally()
							return rej
						end),
						Count("○", "XMuted", function()
							return #ORDER - reviewed()
						end),
					}),
					m.flex({
						gap = 2,
						Button("Accept all", "A", "RBtnOff", function()
							A.accept_all()
						end),
						m.button({
							on_press = function()
								A.apply()
							end,
							style = function()
								return reviewed() == #ORDER and "RBtnApply" or "RBtnOff"
							end,
							padding_left = 1,
							m.inline(function()
								return ("Apply %d accepted "):format((tally()))
							end),
							m.inline(" ⏎ ", "XKeyDim"),
						}),
					}),
				}),
			}),
			KeyBar(),
		})
	end

	-- As tall as the window, so the footer is pinned to its bottom.
	view:render(m.block({
		height = vim.o.lines,
		TopBar(),
		m.show(full, Full(), Body()),
		Footer(),
		m.show(
			function()
				return toast() ~= nil
			end,
			m.block({
				position = "absolute",
				bottom = 5,
				right = 2,
				z = 20,
				border = "rounded",
				border_style = "Xgreen",
				style = "XCard",
				padding = { 0, 1 },
				m.inline(function()
					return toast() or ""
				end, "Xbgreen"),
			})
		),
	}))

	---------------------------------------------------------------------
	-- Actions

	local toast_id = 0
	local function flash(text)
		toast_id = toast_id + 1
		local id = toast_id
		toast(text)
		T.after(2600, function()
			if toast_id == id then
				toast(nil)
			end
		end)
	end

	--- Selects a hunk; in fullscreen the cursor goes to its first line.
	local function select_hunk(i)
		sel(i)
		if full() then
			cur(first_code(build_lines(ORDER[i].fi), i))
			anchor(nil)
		end
	end

	--- The next hunk without an answer after the current one, or the next one.
	local function advance()
		local n = #ORDER
		for offset = 1, n do
			local i = (sel() - 1 + offset) % n + 1
			if not state()[ORDER[i].id] then
				select_hunk(i)
				return
			end
		end
		select_hunk(math.min(n, sel() + 1))
	end

	local function answer(value)
		local next_state = vim.deepcopy(state())
		next_state[current().id] = value
		state(next_state)
		-- let the card fold before the selection moves on
		T.after(value == "rejected" and 650 or 350, advance)
	end

	function A.accept()
		answer("accepted")
	end
	function A.reject()
		answer("rejected")
	end
	function A.undo()
		local next_state = vim.deepcopy(state())
		next_state[current().id] = nil
		state(next_state)
	end
	function A.accept_all()
		local next_state = {}
		for _, h in ipairs(ORDER) do
			next_state[h.id] = state()[h.id] or "accepted"
		end
		state(next_state)
	end
	function A.move(d)
		select_hunk((sel() - 1 + d) % #ORDER + 1)
	end
	function A.next_file()
		local fi = current().fi % #FILES + 1
		for i, h in ipairs(ORDER) do
			if h.fi == fi then
				select_hunk(i)
				return
			end
		end
	end
	function A.apply()
		local acc, rej = tally()
		local n = #comments()
		flash(
			ic(0xf00c)
				.. "  Applied "
				.. acc
				.. " hunks"
				.. (rej > 0 and (" · " .. rej .. " sent back to the agent") or "")
				.. (n > 0 and (" · " .. n .. " comment" .. (n > 1 and "s" or "")) or "")
		)
	end

	function A.fullscreen(on)
		if on then
			cur(first_code(build_lines(current().fi), current().n))
			anchor(nil)
		end
		full(on)
	end
	--- A line down or up in fullscreen. The hunk it is in is the selected one.
	function A.line(d)
		local rows = rows_here()
		cur(step(rows, cur(), d))
		sel(rows[cur()].n)
	end
	--- Starts a selection of lines at the cursor, or ends it.
	function A.visual()
		if full() then
			anchor(not anchor() and cur() or nil)
		end
	end

	--- Writes a comment on the selected lines, or on the line of the cursor, in a
	--- window of its own over a dimmed screen. `text` is typed into it, as
	--- somebody would.
	function A.comment(text)
		if not full() then
			A.fullscreen(true)
			return
		end
		if popup then
			return
		end
		local rows = build_lines(current().fi)
		local fi = current().fi
		local lo, hi = range()
		local first, last
		for k = lo, hi do
			if rows[k].num then
				first = first or rows[k].num
				last = rows[k].num
			end
		end
		local label = first and (first == last and tostring(first) or (first .. "–" .. last))
			or (lo .. "–" .. hi)
		local words = text or M.COMMENT

		local draft = m.signal("")
		local typed = 0
		local stop
		stop = T.every(28, function()
			typed = typed + 1
			draft(vim.fn.strcharpart(words, 0, typed))
			if typed >= vim.fn.strchars(words) then
				stop()
			end
		end)

		local preview = {}
		for k = lo, math.min(hi, lo + 3) do
			preview[#preview + 1] = { rows[k].sign, rows[k].text }
		end
		local pop = Mochi.window({
			position = "float",
			relative = "editor",
			width = 76,
			height = #preview + 6,
			row = 8,
			col = 27,
			border = "rounded",
			title = " " .. ic(0xf075) .. " Comment on lines " .. label .. " ",
			title_pos = "center",
			enter = true,
			minimal = true,
			dim = 0.5,
			wo = {
				winhighlight = "NormalFloat:RPop,MochiNormal:RPop,FloatBorder:RPopBorder,FloatTitle:RPopTitle",
			},
		})
		local pview = Mochi.view(pop, { hide_cursor = true, press_key = false })
		local closed = false
		local function close()
			if closed then
				return
			end
			closed = true
			stop()
			popup = nil
			pview:destroy()
			pop:close()
		end
		popup = { close = close }
		pview:render(m.block({
			style = "RPop",
			padding = { 0, 1 },
			m.block({ m.inline("in ", "XMuted"), m.inline(FILES[fi].path, "Xbtext") }),
			Code(preview),
			m.newl(),
			m.block({
				m.inline("❯ ", "Xbgreen"),
				m.inline(draft, "Xtext"),
				m.frames({ "█", " " }, { interval = 450, style = "Xmauve" }),
			}),
			m.newl(),
			m.flex({
				justify = "end",
				m.inline({
					m.inline(" enter ", "XKey"),
					m.inline(" post  ", "XMuted"),
					m.inline(" esc ", "XKeyDim"),
					m.inline(" cancel", "XMuted"),
				}),
			}),
		}))
		local function post()
			local list = vim.deepcopy(comments())
			list[#list + 1] = { fi = fi, from = lo, to = hi, label = label, text = words }
			comments(list)
			anchor(nil)
			close()
			flash(ic(0xf075) .. "  Comment added on lines " .. label)
		end
		local pmap = function(lhs, fn)
			vim.keymap.set("n", lhs, fn, { buffer = pop.buf, nowait = true })
		end
		pmap("<CR>", post)
		pmap("<Esc>", close)
		pmap("q", close)
	end

	M.actions = A
	local map = function(lhs, fn)
		vim.keymap.set("n", lhs, fn, { buffer = win.buf, nowait = true })
	end
	map("y", A.accept)
	map("n", A.reject)
	map("u", A.undo)
	map("A", A.accept_all)
	map("j", function()
		if full() then
			A.line(1)
		else
			A.move(1)
		end
	end)
	map("k", function()
		if full() then
			A.line(-1)
		else
			A.move(-1)
		end
	end)
	map("f", function()
		A.fullscreen(not full())
	end)
	map("v", A.visual)
	map("c", function()
		A.comment()
	end)
	map("<Esc>", function()
		if anchor() then
			anchor(nil)
		elseif full() then
			A.fullscreen(false)
		end
	end)
	map("<Tab>", A.next_file)
	map("<CR>", A.apply)
	map("q", function()
		view:destroy()
		win:close()
	end)
	return view
end

return M
