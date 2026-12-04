-- Review of what an AI agent changed, hunk by hunk: the files it touched, each
-- change as code colored by tree-sitter, and buttons to accept or reject it.
-- A rejected hunk folds away and goes back to the agent; when every hunk has
-- an answer, the accepted ones are applied. Sample data.
--
-- Keys: j / k hunk, y accept, n reject, u undo, A accept all, <Tab> next file,
-- <CR> apply the accepted hunks.
local m = require("markup")
local T = require("demos.theme")
local ic = T.ic

local M = {}

M.TASK = "add rate limiting to the gateway"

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
		ORDER[#ORDER + 1] = { fi = fi, hi = hi, id = fi .. "." .. hi, data = h }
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

local function highlights()
	local c = T.c
	local set = function(name, v)
		vim.api.nvim_set_hl(0, name, v)
	end
	set("RPillAcc", { fg = c.crust, bg = c.green, bold = true })
	set("RPillRej", { fg = c.crust, bg = c.red, bold = true })
	set("RPillWait", { fg = c.subtext, bg = c.surface1, bold = true })
	set("RAgent", { fg = c.crust, bg = c.peach, bold = true })
	set("RBtnAcc", { fg = c.crust, bg = c.green, bold = true })
	set("RBtnRej", { fg = c.crust, bg = c.red, bold = true })
	set("RBtnApply", { fg = c.crust, bg = c.mauve, bold = true })
	set("RBtnOff", { fg = c.overlay, bg = c.surface0, bold = true })
end

function M.open()
	T.setup()
	highlights()
	local view, win = T.screen({ snap = false, press_key = false })

	local state = m.signal({}) -- hunk id -> "accepted" | "rejected"
	local sel = m.signal(1) -- index into ORDER
	local toast = m.signal(nil)
	local applied = m.signal(false)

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
				margin_bottom = 0,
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
				m.collapse(function()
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
				on and m.flex({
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
					m.inline(" u undo", "XDim"),
				}) or nil,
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
				m.inline(#FILES .. " files  ", "XMuted"),
				m.inline("+" .. add .. " ", "Xgreen"),
				m.inline("-" .. del, "Xred"),
			}),
		})
	end

	local function Bottom()
		local acc, _, total = tally()
		return m.flex({
			justify = "between",
			padding = { 0, 1 },
			m.inline({
				m.progress({
					value = function()
						return reviewed() / #ORDER
					end,
					width = 24,
					style = "Xgreen",
					track = "XTrack",
				}),
				m.inline(function()
					return ("  %d / %d reviewed"):format(reviewed(), #ORDER)
				end, "Xsubtext"),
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
						local a = tally()
						return ("Apply %d accepted "):format(a)
					end),
					m.inline(" ⏎ ", "XKeyDim"),
				}),
			}),
		})
	end

	local function KeyBar()
		local keys = {
			{ "j/k", "hunk" },
			{ "y", "accept" },
			{ "n", "reject" },
			{ "u", "undo" },
			{ "tab", "next file" },
			{ "q", "quit" },
		}
		local spans = {}
		for _, k in ipairs(keys) do
			spans[#spans + 1] = m.inline(" " .. k[1] .. " ", "XKeyDim")
			spans[#spans + 1] = m.inline(" " .. k[2] .. "   ", "XMuted")
		end
		return m.flex({ justify = "center", m.inline(spans) })
	end

	local hunks_here = m.memo(function()
		local out = {}
		for n, h in ipairs(ORDER) do
			if h.fi == current().fi then
				out[#out + 1] = vim.tbl_extend("force", h, { n = n })
			end
		end
		return out
	end)

	view:render(m.block({
		TopBar(),
		m.flex({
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
		}),
		m.block({ margin_top = 1, Bottom() }),
		KeyBar(),
		m.show(
			function()
				return toast() ~= nil
			end,
			m.block({
				position = "absolute",
				top = 1,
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

	--- The next hunk without an answer after the current one, or the next one.
	local function advance()
		local n = #ORDER
		for step = 1, n do
			local i = (sel() - 1 + step) % n + 1
			if not state()[ORDER[i].id] then
				sel(i)
				return
			end
		end
		sel(math.min(n, sel() + 1))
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
		sel((sel() - 1 + d) % #ORDER + 1)
	end
	function A.next_file()
		local fi = current().fi % #FILES + 1
		for i, h in ipairs(ORDER) do
			if h.fi == fi then
				sel(i)
				return
			end
		end
	end
	function A.apply()
		local acc, rej = tally()
		applied(true)
		flash(
			ic(0xf00c)
				.. "  Applied "
				.. acc
				.. " hunks"
				.. (rej > 0 and (" · " .. rej .. " sent back to the agent") or "")
		)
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
		A.move(1)
	end)
	map("k", function()
		A.move(-1)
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
